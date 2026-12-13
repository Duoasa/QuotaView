import AppKit
import Combine
import Darwin
import QuotaViewCore

@MainActor
final class DesktopTaskRuntime: ObservableObject {
    enum Status { case waiting, connected, unavailable }
    @Published private(set) var status: Status = .waiting

    private let provider: IslandAgentProvider
    private let model: IslandLiveStore
    private let read: @Sendable (Int64?, [String]) throws -> DesktopTaskSnapshot
    private let database: URL?
    private var poll: Task<Void, Never>?
    private var enabled = false
    private var since = Date()
    private var cursor: Int64?
    private var disconnectedRuns = Set<String>()
    private var observed: [String: Turn] = [:]

    private struct Turn {
        let key: String
        let turn: String
        var phase: DesktopTaskObservation.Phase
        var updated: Date
        var executor: DesktopExecutorTurn?
        var waitID: String?
    }

    init(provider: IslandAgentProvider, model: IslandLiveStore, t3Database: URL? = nil,
         reader: (@Sendable (Int64?, [String]) throws -> DesktopTaskSnapshot)? = nil) {
        precondition(provider.readsDesktopTasks)
        self.provider = provider
        self.model = model
        if let reader {
            self.database = provider == .t3Code ? t3Database : nil
            self.read = reader
            return
        }
        if provider == .workBuddy {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let database = home.appendingPathComponent(".workbuddy-ai/workbuddy.db")
            let bundle = "com.workbuddy.workbuddy-ai"
            self.database = database
            self.read = { _, _ in
                // A persisted running row is not proof that the client is still alive.
                guard let launch = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
                    .compactMap(\.launchDate).min() else { return .init(rows: []) }
                return try DesktopTaskReader.workBuddy(database: database, launched: launch)
            }
        } else if provider == .orca {
            self.database = nil
            self.read = { _, _ in
                guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.stablyai.orca") else {
                    throw DesktopTaskReader.Failure.unavailable
                }
                return try DesktopTaskReader.orca(app.appendingPathComponent("Contents/Resources/bin/orca"))
            }
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let base = ProcessInfo.processInfo.environment["T3CODE_HOME"].flatMap {
                $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil
            } ?? home.appendingPathComponent(".t3")
            let database = t3Database ?? base.appendingPathComponent("userdata/statev2.sqlite")
            self.database = database
            self.read = { cursor, tracking in try DesktopTaskReader.t3(database: database, cursor: cursor, tracking: tracking) }
        }
    }

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        poll?.cancel()
        observed.removeAll()
        disconnectedRuns.removeAll()
        cursor = nil
        since = Date()
        if status != .waiting { status = .waiting }
        model.setProviderEnabled(provider, enabled: value)
        if value { startPolling() }
    }

    func retry() {
        guard enabled else { return }
        poll?.cancel()
        startPolling()
    }

    private func startPolling() {
        let preceding = poll
        poll = Task { [weak self, database] in
            await preceding?.value
            guard !Task.isCancelled else { return }
            let changes = database.map(T3DatabaseChanges.init)
            var events = changes?.events.makeAsyncIterator()
            defer { changes?.stop() }
            var busySince: TimeInterval?
            while !Task.isCancelled, let self {
                changes?.cancelCheck()
                changes?.refresh()
                let activeIDs = observed.compactMap { $0.value.phase.isActive ? $0.key : nil }
                // A short T3 run can finish before its native identity projection arrives.
                let awaitingIdentity = observed.compactMap { id, state in
                    state.executor == nil && state.updated.timeIntervalSinceNow > -30 ? id : nil
                }
                let tracking = Array(disconnectedRuns.union(activeIDs).union(awaitingIdentity))
                let result = await Task.detached(priority: .utility) { [read, cursor] in
                    Result { try read(cursor, tracking) }
                }.value
                guard !Task.isCancelled, enabled else { return }
                let delay: Int
                switch result {
                case .success(let snapshot):
                    busySince = nil
                    apply(snapshot)
                    delay = observed.values.contains { $0.phase.isActive } ? 2 : (changes?.watchingWAL == true ? 15 : 5)
                case .failure(DesktopTaskReader.Failure.busy) where
                    ProcessInfo.processInfo.systemUptime - (busySince ?? ProcessInfo.processInfo.systemUptime) < 15:
                    let now = ProcessInfo.processInfo.systemUptime
                    if busySince == nil { busySince = now }
                    let elapsed = now - (busySince ?? now)
                    delay = elapsed < 1 ? 1 : (elapsed < 5 ? 2 : 5)
                case .failure:
                    // A disconnected host has no authoritative terminal outcome.
                    disconnectedRuns.formUnion(activeIDs)
                    for turn in observed.values where turn.phase.isActive {
                        model.withdrawHookExecution(session: turn.key, turn: turn.turn)
                    }
                    observed.removeAll()
                    if status != .unavailable { status = .unavailable }
                    delay = 5
                }
                if case .failure(DesktopTaskReader.Failure.busy) = result {
                    // A busy journal can continue emitting writes while the reader backs off.
                    try? await Task.sleep(for: .seconds(delay))
                    continue
                }
                if let changes {
                    changes.scheduleCheck(in: delay)
                    guard await events?.next() != nil else { return }
                } else {
                    try? await Task.sleep(for: .seconds(delay))
                }
            }
        }
    }

    private func apply(_ snapshot: DesktopTaskSnapshot) {
        cursor = snapshot.cursor
        var seen = Set<String>()
        var hasActivity = false
        for row in snapshot.rows.sorted(by: { $0.updated > $1.updated }) where seen.insert(row.id).inserted {
            let old = observed[row.id]
            if let old, row.updated < old.updated { continue }
            if row.phase == .unknownEnd {
                if let old, old.phase.isActive { model.withdrawHookExecution(session: old.key, turn: old.turn) }
                observed.removeValue(forKey: row.id)
                continue
            }
            guard old != nil || disconnectedRuns.contains(row.id) || row.phase.isActive || row.updated >= since else { continue }
            hasActivity = true
            var state: Turn
            let replacedExecution = old?.executor != nil && row.executor != nil && old?.executor != row.executor
            if let old, !replacedExecution, old.phase.isActive || !row.phase.isActive {
                state = old
            } else {
                let key = CodexActivityPrivacy.hashIdentifier(provider.rawValue + ":" + row.id)
                let turn = CodexActivityPrivacy.hashIdentifier(key + ":" + (row.executor?.turnHash ?? String(row.started.timeIntervalSince1970)))
                model.startDesktopTask(row, provider: provider, key: key, turn: turn)
                state = Turn(key: key, turn: turn, phase: .running, updated: row.updated)
            }
            if let executor = row.executor { state.executor = executor }
            model.setDesktopExecutor(row.executor, running: row.executorRunning, reportedModel: row.executionModel, for: state.key, turn: state.turn)
            if state.phase != row.phase {
                let eventDate = row.phase.isActive ? Date() : max(state.updated, row.updated)
                if let wait = state.waitID {
                    model.receiveLegacy(.init(event: .postToolUse, sessionHash: state.key, turnHash: state.turn,
                                              source: .hook, toolCallHash: wait, occurredAt: eventDate))
                    state.waitID = nil
                }
                switch row.phase {
                case .needsInput, .needsApproval:
                    let wait = UUID().uuidString
                    model.receiveLegacy(.init(event: .permissionRequest, sessionHash: state.key, turnHash: state.turn, source: .hook,
                        waitReason: row.phase == .needsApproval ? .approval : .userInput, toolCallHash: wait, occurredAt: eventDate))
                    state.waitID = wait
                case .succeeded, .interrupted, .failed:
                    let outcome: CodexActivityTurnCompletionStatus = row.phase == .succeeded ? .completed
                        : row.phase == .failed ? .failed : .interrupted
                    model.receiveLegacy(.init(event: .stop, sessionHash: state.key, turnHash: state.turn, source: .hook,
                                              turnCompletionStatus: outcome, occurredAt: eventDate))
                case .running, .unknownEnd: break
                }
            }
            state.phase = row.phase
            state.updated = row.updated
            observed[row.id] = state
            model.setTitle(row.title ?? provider.displayName, for: state.key, source: .threadTitle)
            if provider == .orca {
                let target = row.terminal.flatMap { handle -> IslandConversationTarget? in
                    guard row.id.hasPrefix("session:"), handle.hasPrefix("term_") else { return nil }
                    return .orcaTerminal(session: String(row.id.dropFirst("session:".count)), handle: handle)
                }
                model.setConversation(target, for: state.key, provider: provider)
            } else if let thread = row.thread, let env = row.environment {
                model.setConversation(.t3Code(environment: env, thread: thread), for: state.key, provider: provider)
            }
        }
        disconnectedRuns.subtract(seen)
        if snapshot.complete {
            disconnectedRuns.removeAll()
            for (id, turn) in observed where !seen.contains(id) {
                if turn.phase.isActive { model.withdrawHookExecution(session: turn.key, turn: turn.turn) }
                observed.removeValue(forKey: id)
            }
        }
        let next: Status = hasActivity || status == .connected ? .connected : .waiting
        if status != next { status = next }
    }
}

/// Filesystem notifications wake the read-only SQL projection. The directory
/// detects sidecar replacement. A dedicated descriptor on the main database
/// would interfere with SQLite's process-wide file locks when closed.
@MainActor
private final class T3DatabaseChanges {
    private let database: URL
    private let wal: URL
    private let journal: URL
    private var watches: [URL: DispatchSourceFileSystemObject] = [:]
    private var mainStamp: LocalLogFileStamp?
    private var walStamp: LocalLogFileStamp?
    private let wake = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private let timer = DispatchSource.makeTimerSource(queue: .main)
    private let writes: DispatchSourceUserDataAdd
    private let settled: DispatchSourceTimer
    var events: AsyncStream<Void> { wake.stream }

    init(database: URL) {
        self.database = database
        wal = URL(fileURLWithPath: database.path + "-wal")
        journal = URL(fileURLWithPath: database.path + "-journal")
        let queue = DispatchQueue(label: "QuotaView.T3Journal", qos: .utility)
        writes = DispatchSource.makeUserDataAddSource(queue: queue)
        settled = DispatchSource.makeTimerSource(queue: queue)
        // Coalesce journal notifications before taking a SQLite snapshot. A burst
        // gets a bounded wait and another delivery only for subsequent writes.
        var firstPending: DispatchTime?
        var lastWrite = -Double.infinity
        writes.setEventHandler { [settled] in
            let now = DispatchTime.now()
            let first = firstPending ?? now
            firstPending = first
            let uptime = ProcessInfo.processInfo.systemUptime
            let isolated = uptime - lastWrite >= 0.16
            lastWrite = uptime
            let quietPeriod: DispatchTimeInterval = .milliseconds(isolated ? 2 : 100)
            settled.schedule(deadline: min(now + quietPeriod, first + .milliseconds(750)),
                             leeway: .milliseconds(isolated ? 1 : 15))
        }
        settled.setEventHandler { [signal = wake.continuation] in
            guard firstPending != nil else { return }
            firstPending = nil
            signal.yield()
        }
        timer.setEventHandler { [signal = wake.continuation] in signal.yield() }
        writes.resume()
        settled.resume()
        timer.resume()
    }

    var watchingWAL: Bool { watches[wal] != nil && watches[database.deletingLastPathComponent()] != nil }

    func cancelCheck() { timer.schedule(deadline: .distantFuture) }

    func scheduleCheck(in seconds: Int) {
        timer.schedule(deadline: .now() + .seconds(seconds), leeway: .milliseconds(seconds >= 5 ? 500 : 150))
    }

    func stop() {
        timer.cancel()
        writes.cancel()
        settled.cancel()
        for source in watches.values { source.cancel() }
        watches.removeAll()
        wake.continuation.finish()
    }

    func refresh(directoryChanged: Bool = false) {
        observe(database.deletingLastPathComponent(), directory: true)
        observe(wal)
        observe(journal)
        let main = LocalLogFileStamp(database)
        // A read-only SQLite open may create and remove empty sidecars.
        let writtenWAL = LocalLogFileStamp(wal).flatMap { $0.size > 32 ? $0 : nil }
        if directoryChanged, main != mainStamp || writtenWAL != walStamp {
            writes.add(data: 1)
        }
        mainStamp = main
        walStamp = writtenWAL
    }

    private func observe(_ url: URL, directory: Bool = false) {
        var current = stat(), opened = stat()
        guard stat(url.path, &current) == 0,
              current.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG) else {
            watches.removeValue(forKey: url)?.cancel()
            return
        }
        if let existing = watches[url], fstat(Int32(existing.handle), &opened) == 0,
           opened.st_dev == current.st_dev, opened.st_ino == current.st_ino { return }
        watches.removeValue(forKey: url)?.cancel()
        let fd = Darwin.open(url.path, O_EVTONLY | O_CLOEXEC | (directory ? O_DIRECTORY : O_NOFOLLOW))
        guard fd >= 0 else { return }
        guard fstat(fd, &opened) == 0, opened.st_dev == current.st_dev, opened.st_ino == current.st_ino else {
            Darwin.close(fd)
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .delete, .revoke], queue: directory ? .main : .global(qos: .utility))
        if directory {
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.refresh(directoryChanged: true) }
            }
        } else {
            source.setEventHandler { [writes, isWAL = url == wal] in
                var info = stat()
                if !isWAL || (fstat(fd, &info) == 0 && info.st_size > 32) { writes.add(data: 1) }
            }
        }
        source.setCancelHandler { Darwin.close(fd) }
        watches[url] = source
        source.resume()
    }
}
