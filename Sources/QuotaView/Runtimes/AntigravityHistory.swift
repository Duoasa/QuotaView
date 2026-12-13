import AppKit
import CryptoKit
import OSLog
import Foundation
import QuotaViewCore
import SQLite3
#if SWIFT_PACKAGE
import QuotaViewActivityHookSupport
#endif

/// Local display projections. The hook only supplies a conversation identifier and client hint.
enum AntigravityHistory {
    static let clients = ["antigravity", "antigravity-cli", "antigravity-ide"]

    static func logs(root: URL, session: String, client: String?) -> URL? {
        guard UUID(uuidString: session) != nil else { return nil }
        let matches = clients.filter { client == nil || client == $0 }.map {
            root.appendingPathComponent($0 + "/brain/" + session + "/.system_generated/logs", isDirectory: true)
        }.filter { safe($0) && FileManager.default.fileExists(atPath: $0.path) }
        return matches.count == 1 ? matches[0] : nil
    }

    static func safe(_ url: URL) -> Bool {
        url.standardizedFileURL.path == url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func readDatabase<T>(_ database: URL, lookup: (OpaquePointer?) -> T?) -> T? {
        guard safe(database), FileManager.default.fileExists(atPath: database.path) else { return nil }
        func read(_ path: String) -> T? {
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { return nil }
            return lookup(db)
        }
        if FileManager.default.fileExists(atPath: database.path + "-wal") { return read(database.path) }
        return read(database.absoluteString + "?immutable=1")
    }

    private static func row(_ db: OpaquePointer?, _ sql: String, session: String) -> [String?]? {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        return session.withCString { id in
            guard sqlite3_bind_text(statement, 1, id, -1, nil) == SQLITE_OK,
                  sqlite3_step(statement) == SQLITE_ROW else { return nil }
            return (0..<sqlite3_column_count(statement)).map { sqlite3_column_text(statement, $0).map { String(cString: $0) } }
        }
    }

    static func title(database: URL, session: String) -> String? {
        let sql = "SELECT substr(coalesce(nullif(trim(title), ''), preview), 1, 256) FROM conversation_summaries WHERE conversation_id = ?"
        return readDatabase(database) { db in
            guard let value = row(db, sql, session: session)?[0] else { return nil }
            let clean = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return clean.isEmpty ? nil : clean
        }
    }

    enum Lineage: Equatable, Sendable {
        case root
        case child(parent: String, role: String?)
    }

    static func lineage(root: URL, session: String, client: String?) -> Lineage? {
        guard let id = UUID(uuidString: session) else { return nil }
        let directories = clients.filter { client == nil || client == $0 }
        var matches: [Lineage?] = []
        for name in directories {
            let base = root.appendingPathComponent(name)
            let database = base.appendingPathComponent("conversation_summaries.db")
            let relation: (parent: String?, role: String?)? = readDatabase(database) { db in
                let summary = row(db, "SELECT parent_conversation_id, substr(trim(agent_name),1,128) FROM conversation_summaries WHERE conversation_id IN (?1, lower(?1), upper(?1))", session: session)
                let primary = summary?[0]?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let primary, !primary.isEmpty { return (primary, summary?[1]) }
                let auxiliary = row(db, "SELECT trim(parent_id) FROM conversation_parents WHERE conversation_id IN (?1, lower(?1), upper(?1))", session: session)
                guard summary != nil || auxiliary != nil else { return nil }
                return (auxiliary?[0], summary?[1])
            }
            if let parent = relation?.parent, !parent.isEmpty {
                let parentID = UUID(uuidString: parent)
                let role = relation?.role
                matches.append(parentID != nil && parentID != id ? .child(parent: parent.lowercased(), role: role == "" ? nil : role) : nil)
            } else if let logs = logs(root: root, session: session, client: name) {
                matches.append(firstLineage(logs.appendingPathComponent("transcript.jsonl"), session: id))
            } else if relation != nil {
                matches.append(nil)
            }
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private static let systemEnvelope = "The following is a <SYSTEM_MESSAGE> not actually sent by the user. It is provided by the system as important information to pay attention to.\n\n<SYSTEM_MESSAGE>\n"

    private static func firstLineage(_ file: URL, session: UUID) -> Lineage? {
        guard safe(file), let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4096), let end = data.firstIndex(of: 10),
              let record = try? JSONSerialization.jsonObject(with: data[..<end]) as? [String: Any],
              record["step_index"] as? Int == 0 else { return nil }
        if record["source"] as? String == "USER_EXPLICIT", record["type"] as? String == "USER_INPUT" { return .root }
        guard record["source"] as? String == "SYSTEM", record["type"] as? String == "SYSTEM_MESSAGE",
              let text = record["content"] as? String,
              text.hasPrefix(systemEnvelope) else { return nil }
        let line = text.dropFirst(systemEnvelope.count).prefix { !$0.isNewline }
        let fields = line.split(separator: " ", maxSplits: 3)
        guard fields.count >= 3, fields[0] == "[Message]", fields[1].hasPrefix("timestamp="),
              fields[2].hasPrefix("sender="), let parent = UUID(uuidString: String(fields[2].dropFirst(7))),
              parent != session else { return nil }
        return .child(parent: parent.uuidString.lowercased(), role: nil)
    }

    private static let plannerType = Data(#""PLANNER_RESPONSE""#.utf8)
    private static let unicodeEscape = Data(#"\u"#.utf8)

    /// A UTF-8 row must contain the literal type or a Unicode escape that spells it.
    /// UTF-16/32 records and potential matches go through the original Foundation parser.
    static func plannerResponse(_ line: Data) -> [String: Any]? {
        guard line.range(of: plannerType) != nil || line.range(of: unicodeEscape) != nil
                || line.prefix(4).contains(0) || line.first == 0xFE || line.first == 0xFF,
              let row = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              row["type"] as? String == "PLANNER_RESPONSE" else { return nil }
        return row
    }

    struct Focus: Equatable, Sendable {
        let step: Int
        let call: Int
        let title: String
    }

    struct ProgressBatch: Sendable {
        var focuses: [Focus] = []
        var plan: CodexActivityPlanProgress?
        var planChanged = false
    }

    // Follow complete records in this turn and keep the cursor between polls.
    struct ProgressReader: Sendable {
        private var tail: ClaudeCodeTranscriptTail?
        private var lastPlanPosition = (-1, -1)

        mutating func read(root: URL, session: String, client: String?, first: Int?, start: Date) -> ProgressBatch {
            var result = ProgressBatch()
            guard let logs = AntigravityHistory.logs(root: root, session: session, client: client) else { return result }
            let file = logs.appendingPathComponent("transcript_full.jsonl")
            guard AntigravityHistory.safe(file) else { return result }
            if tail?.path != file.path {
                guard let size = ClaudeCodeTranscriptTail.fileSize(file.path) else { return result }
                tail = .init(path: file.path, offset: size > 4_194_304 ? size - 4_194_304 : 0)
            }
            let lines = tail?.readLines() ?? []
            guard !lines.isEmpty else { return result }
            for line in lines {
                guard let row = AntigravityHistory.plannerResponse(line), row["status"] as? String == "DONE",
                      let step = row["step_index"] as? Int, step >= (first ?? 0),
                      let stamp = row["created_at"] as? String, let date = LocalLogTimestamp.wholeSecondsDate(stamp),
                      date.timeIntervalSince1970 >= floor(start.timeIntervalSince1970) - (first == nil ? 0 : 1),
                      date <= Date(), let calls = row["tool_calls"] as? [[String: Any]] else { continue }
                for (index, call) in calls.enumerated() {
                    if call["name"] as? String == "update_steps", (step, index) >= lastPlanPosition,
                       let args = call["args"] as? [String: Any], let steps = args["steps"] as? [[String: Any]],
                       steps.count <= CodexActivityPlanProgress.maximumStepCount {
                        let statuses = steps.compactMap { $0["status"] as? String }
                        guard statuses.count == steps.count else { continue }
                        let plan = CodexActivityPlanProgress(statuses: statuses, completedStatus: "done")
                        guard steps.isEmpty || plan != nil else { continue }
                        result.plan = plan
                        result.planChanged = true
                        lastPlanPosition = (step, index)
                        continue
                    }
                    guard call["name"] as? String == "update_focus" else { continue }
                    guard let args = call["args"] as? [String: Any], let raw = args["focus"] as? String else { continue }
                    let title = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    if !title.isEmpty { result.focuses.append(.init(step: step, call: index, title: String(title.prefix(256)))) }
                }
            }
            result.focuses.sort { ($0.step, $0.call) < ($1.step, $1.call) }
            return result
        }
    }

    struct Reply {
        let index: Int
        let text: String
        let truncated: Bool
        let hasTools: Bool
        let date: Date
    }

    static func replies(logs: URL, firstStep: Int?, start: Date, end: Date) -> [Reply] {
        let file = logs.appendingPathComponent("transcript_full.jsonl")
        guard safe(file), let size = ClaudeCodeTranscriptTail.fileSize(file.path) else { return [] }
        var reader = ClaudeCodeTranscriptTail(path: file.path, offset: size > 4_194_304 ? size - 4_194_304 : 0)
        var result: [Int: Reply] = [:]
        for line in reader.readLines() {
            guard let row = AntigravityHistory.plannerResponse(line), row["status"] as? String == "DONE",
                  let index = row["step_index"] as? Int, firstStep.map({ index >= $0 }) ?? true,
                  let stamp = row["created_at"] as? String, let date = LocalLogTimestamp.wholeSecondsDate(stamp),
                  date.timeIntervalSince1970 >= floor(start.timeIntervalSince1970) - (firstStep == nil ? 0 : 1), date <= end,
                  let raw = row["content"] as? String, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let prefix = String(raw.prefix(65_536))
            result[index] = Reply(index: index, text: prefix, truncated: raw.count > 65_536,
                hasTools: !(row["tool_calls"] as? [Any] ?? []).isEmpty, date: date)
        }
        return result.values.sorted { $0.index < $1.index }
    }

    static func tokens(_ row: [String: Any]) -> Int64? {
        func count(_ key: String) -> Int64? {
            guard let n = AgentRateObservation.integer(row[key]), (0...1_000_000_000).contains(n) else { return nil }
            return n
        }
        guard let input = count("input_tokens"), let output = count("output_tokens"),
              let cached = (row["cache_read_tokens"] == nil ? 0 : count("cache_read_tokens")) else { return nil }
        return input + cached + output
    }
}

struct AntigravityUsage: Equatable, Sendable {
    var account: AntigravityAccount?
    var didCheckAccount = false
    var days: [DailyTokenActivity] = []
    var updatedAt: Date?
    var total: Int64? { days.isEmpty ? nil : days.reduce(0) { $0 + $1.tokens } }
}

/// Cache unchanged transcripts. Chunk mirrors and repeated writes share a conversation/step identity.
actor AntigravityUsageScanner {
    private struct Sample {
        let day: Date
        let tokens: Int64
        let timestamp: Date
    }
    private struct Source: Equatable {
        let file: URL
        let revision: LocalLogFileStamp
    }
    private struct Append {
        let previous: LocalLogFileStamp
        var samples: [Int: Sample] = [:]
    }
    private struct Transcript {
        var revision: LocalLogFileStamp?
        var tail = VerifiedLocalLogTail()
        var samples: [Int: Sample] = [:]

        mutating func read(_ source: Source, labels: inout LocalUsageDayLabels, append: inout Append?) -> Bool {
            let success = tail.read(source.file, revision: source.revision, reset: {
                samples = [:]
                append = nil
            }) { line in
                guard let row = AntigravityHistory.plannerResponse(line),
                      let index = row["step_index"] as? Int, let count = AntigravityHistory.tokens(row),
                      let stamp = row["created_at"] as? String, let date = LocalLogTimestamp.wholeSecondsDate(stamp) else { return }
                let sample = Sample(day: labels.day(for: date), tokens: count, timestamp: date)
                samples[index] = sample
                append?.samples[index] = sample
                // A large catch-up can reuse the full aggregation without duplicating its history.
                if let count = append?.samples.count, count > 2048 { append = nil }
            }
            if success { revision = source.revision }
            return success
        }
    }
    private struct Conversation: Sendable {
        var sources: [Source] = []
        var transcripts: [URL: Transcript] = [:]
        var days: [Date: Int64] = [:]
        var latest: Date?
        var maximumStep: Int?

        mutating func read(_ files: [Source], calendar: Calendar) {
            var labels = LocalUsageDayLabels(calendar: calendar)
            let hasTranscriptState = !transcripts.isEmpty
            var available: [Source] = []
            var appends: [URL: Append] = [:]
            for source in files {
                guard !Task.isCancelled else { return }
                let file = source.file
                if transcripts[file]?.revision != source.revision {
                    var transcript: Transcript
                    var append: Append?
                    if let existing = transcripts.removeValue(forKey: file) {
                        transcript = existing
                        append = existing.revision.map { Append(previous: $0) }
                    } else if let mirror = available.last, mirror.revision.size == source.revision.size,
                              let previous = transcripts[mirror.file] {
                        // The cursor verifies every byte before reusing an exact chunk mirror.
                        transcript = previous
                    } else { transcript = Transcript() }
                    guard transcript.read(source, labels: &labels, append: &append) else {
                        // Preserve the published days and the other files' verified cursors.
                        // Discard this partial read; a fresh enumeration will retry it.
                        return
                    }
                    transcripts[file] = transcript
                    if let append { appends[file] = append }
                }
                available.append(source)
            }
            guard !Task.isCancelled else { return }
            if transcripts.count != available.count {
                let retained = Set(available.map(\.file))
                transcripts = transcripts.filter { retained.contains($0.key) }
            }
            if hasTranscriptState && advance(to: available, appends: appends) { return }
            sources = available
            days.removeAll(keepingCapacity: true)
            latest = nil
            maximumStep = nil
            var counted = Set<Int>()
            // Later clients and live rows take precedence over older chunks.
            for source in available.reversed() {
                if let transcript = transcripts[source.file] {
                    for (index, sample) in transcript.samples where counted.insert(index).inserted {
                        include(sample, at: index)
                    }
                }
            }
        }

        mutating func include(_ sample: Sample, at index: Int) {
            days[sample.day, default: 0] += sample.tokens
            latest = max(latest ?? sample.timestamp, sample.timestamp)
            maximumStep = max(maximumStep ?? index, index)
        }

        mutating func advance(to files: [Source], appends: [URL: Append]) -> Bool {
            guard files.count == sources.count else { return false }
            var added: [Int: Sample] = [:]
            for (old, new) in zip(sources, files) where old != new {
                guard old.file == new.file, let append = appends[new.file], append.previous == old.revision else { return false }
                for (index, sample) in append.samples {
                    if let maximumStep, index <= maximumStep { return false }
                    // Sources are ordered from archive to live, matching the full merge.
                    added[index] = sample
                }
            }
            for (index, sample) in added { include(sample, at: index) }
            sources = files
            return true
        }
    }
    private struct SavedDays: Codable {
        let days: [Date: Int64]
        let latest: Date?
    }
    private struct Checkpoint: Codable {
        let version: Int
        let calendar: Calendar
        let timeZoneVersion: String
        let systemVersion: String
        let entries: [Data: SavedDays]
    }

    private let checkpointURL: URL?
    private var lastCheckpointWrite: TimeInterval?

    private let archiveURL: URL?
    private var archiveRoot: URL?
    private var savedConversations: [String: SavedDays] = [:]
    private var archiveDirty = false

    init(checkpointURL: URL? = nil, archiveURL: URL? = nil) {
        self.archiveURL = archiveURL
        self.checkpointURL = checkpointURL
    }

    private func durableFile(root: URL) -> URL? {
        archiveURL?.appendingPathComponent(String(CodexActivityPrivacy.hashIdentifier(root.standardizedFileURL.path).prefix(20)) + ".plist")
    }

    func savedUsage(root: URL) -> AntigravityUsage {
        if archiveRoot != root {
            archiveRoot = root
            savedConversations = durableFile(root: root).flatMap { try? Data(contentsOf: $0) }
                .flatMap { try? PropertyListDecoder().decode([String: SavedDays].self, from: $0) } ?? [:]
            archiveDirty = false
        }
        var totals: [Date: Int64] = [:], latest: Date?
        for session in savedConversations.values {
            for (day, count) in session.days {
                let sum = totals[day, default: 0].addingReportingOverflow(count)
                totals[day] = sum.overflow ? .max : sum.partialValue
            }
            if let date = session.latest { latest = max(latest ?? date, date) }
        }
        return .init(days: totals.keys.sorted().map { .init(date: $0, tokens: totals[$0]!) }, updatedAt: latest)
    }

    private func archive(_ conversations: [UUID: Conversation], root: URL) {
        guard let file = durableFile(root: root) else { return }
        for (id, conversation) in conversations where !conversation.days.isEmpty {
            let key = CodexActivityPrivacy.hashIdentifier(id.uuidString)
            let previous = savedConversations[key]
            let days = (previous?.days ?? [:]).merging(conversation.days, uniquingKeysWith: max)
            let latest = [previous?.latest, conversation.latest].compactMap { $0 }.max()
            if days != previous?.days || latest != previous?.latest {
                savedConversations[key] = SavedDays(days: days, latest: latest)
                archiveDirty = true
            }
        }
        guard archiveDirty else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try PropertyListEncoder().encode(savedConversations).write(to: file, options: .atomic)
            archiveDirty = false
        } catch { return }
    }

    private func signature(of files: [Source]) -> Data {
        var bytes = Data()
        for source in files {
            bytes.append(contentsOf: source.file.path.utf8)
            bytes.append(0)
            source.revision.appendRevisionBytes(to: &bytes)
        }
        return Data(SHA256.hash(data: bytes))
    }

    private func loadCheckpoint(calendar: Calendar) -> [Data: SavedDays] {
        guard let file = checkpointURL, let stamp = LocalLogFileStamp(file, owned: true),
              stamp.size > 32, stamp.size <= 8_388_608, let handle = try? FileHandle(forReadingFrom: file) else { return [:] }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: Int(stamp.size) + 1), data.count == Int(stamp.size) else { return [:] }
        let payload = data.dropFirst(32)
        guard data.prefix(32).elementsEqual(SHA256.hash(data: payload)),
              let saved = try? PropertyListDecoder().decode(Checkpoint.self, from: payload),
              saved.version == 1, saved.calendar == calendar, saved.timeZoneVersion == TimeZone.timeZoneDataVersion,
              saved.systemVersion == ProcessInfo.processInfo.operatingSystemVersionString
        else { return [:] }
        return saved.entries
    }

    private func saveCheckpoint(calendar: Calendar, discovered: [UUID: [Source]]) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let file = checkpointURL, now - (lastCheckpointWrite ?? -.infinity) >= 60 else { return }
        var entries: [Data: SavedDays] = [:]
        for (id, state) in conversations where discovered[id] == state.sources {
            entries[signature(of: state.sources)] = SavedDays(days: state.days, latest: state.latest)
        }
        let saved = Checkpoint(version: 1, calendar: calendar, timeZoneVersion: TimeZone.timeZoneDataVersion,
                               systemVersion: ProcessInfo.processInfo.operatingSystemVersionString, entries: entries)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let payload = try? encoder.encode(saved), payload.count <= 8_388_608 - 32 else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try (Data(SHA256.hash(data: payload)) + payload).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            lastCheckpointWrite = now
        } catch { return }
    }

    private var conversations: [UUID: Conversation] = [:]
    private var previousUsage = AntigravityUsage()
    private var totalsCurrent = true
    private var previousRoot: URL?
    private var previousCalendar: Calendar?

    private var scanning = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private func archivedSources(in directory: URL) -> [Source] {
        guard let stream = opendir(directory.path) else { return [] }
        defer { closedir(stream) }
        guard AntigravityHistory.safe(directory) else { return [] }
        var entries: [(name: String, stamp: LocalLogFileStamp)] = []
        while !Task.isCancelled {
            errno = 0
            guard let entry = readdir(stream) else { break }
            let type = Int32(entry.pointee.d_type)
            guard type == DT_REG || type == DT_UNKNOWN else { continue }
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: &entry.pointee.d_name) { bytes in
                FileManager.default.string(withFileSystemRepresentation: bytes.bindMemory(to: CChar.self).baseAddress!, length: length)
            }
            guard (name as NSString).pathExtension == "jsonl",
                  let stamp = LocalLogFileStamp(ownedEntry: name, inDirectory: dirfd(stream)) else { continue }
            entries.append((name, stamp))
        }
        guard errno == 0 else { return [] }
        return entries.sorted { $0.name < $1.name }.map {
            Source(file: directory.appendingPathComponent($0.name, isDirectory: false), revision: $0.stamp)
        }
    }

    func scan(root: URL) async -> AntigravityUsage {
        // Another caller can enter the actor while its conversation reads are running.
        if scanning { await withCheckedContinuation { waiters.append($0) } }
        scanning = true
        defer {
            if waiters.isEmpty { scanning = false }
            else { waiters.removeFirst().resume() }
        }
        var needsRetry = false
        let usage = await scanOnce(root: root, needsRetry: &needsRetry)
        guard needsRetry, !Task.isCancelled else { return usage }
        do { try await Task.sleep(for: .milliseconds(100)) } catch { return usage }
        return await scanOnce(root: root, needsRetry: &needsRetry)
    }

    private func scanOnce(root: URL, needsRetry: inout Bool) async -> AntigravityUsage {
        let calendar = Calendar.current
        if Task.isCancelled { return root == previousRoot && previousCalendar == calendar ? previousUsage : .init() }
        let opening = root != previousRoot || previousCalendar != calendar
        if opening {
            lastCheckpointWrite = nil
            conversations.removeAll()
            previousUsage = savedUsage(root: root)
            previousRoot = nil
            previousCalendar = nil
        }
        let fm = FileManager.default
        var sources: [UUID: [Source]] = [:]
        for client in AntigravityHistory.clients {
            let brain = root.appendingPathComponent(client + "/brain")
            for folder in (try? fm.contentsOfDirectory(at: brain, includingPropertiesForKeys: nil)) ?? [] {
                guard !Task.isCancelled else { return previousUsage }
                guard let uuid = UUID(uuidString: folder.lastPathComponent) else { continue }
                let logs = folder.appendingPathComponent(".system_generated/logs")
                let chunks = logs.appendingPathComponent("chunks/transcript_full")
                let archived = archivedSources(in: chunks)
                if !archived.isEmpty { sources[uuid, default: []].append(contentsOf: archived) }
                let live = logs.appendingPathComponent("transcript_full.jsonl")
                if let stamp = LocalLogFileStamp(live, owned: true), AntigravityHistory.safe(live) {
                    sources[uuid, default: []].append(Source(file: live, revision: stamp))
                }
            }
        }
        guard !Task.isCancelled else { return previousUsage }
        if sources.isEmpty {
            if opening || !conversations.isEmpty, let file = checkpointURL, LocalLogFileStamp(file, owned: true) != nil {
                try? fm.removeItem(at: file)
            }
            conversations.removeAll()
            previousUsage = savedUsage(root: root)
            previousRoot = root
            previousCalendar = calendar
            totalsCurrent = true
            return previousUsage
        }
        var restored = 0
        var pruneCheckpoint = false
        if opening {
            let saved = loadCheckpoint(calendar: calendar)
            if !saved.isEmpty {
                for (id, files) in sources {
                    if let value = saved[signature(of: files)], files.allSatisfy({ access($0.file.path, R_OK) == 0 }) {
                        conversations[id] = Conversation(sources: files, days: value.days, latest: value.latest)
                        restored += 1
                    }
                }
                if restored > 0 { totalsCurrent = false }
                pruneCheckpoint = saved.count > restored
            }
        }
        let changed = sources.filter { conversations[$0.key]?.sources != $0.value }
        if totalsCurrent, changed.isEmpty, conversations.count == sources.count { return previousUsage }
        totalsCurrent = false
        conversations = conversations.filter { sources[$0.key] != nil }
        if changed.count > 1 {
            await withTaskGroup(of: (UUID, Conversation).self) { group in
                var running = 0
                for (id, files) in changed {
                    if running == 4, let (ready, state) = await group.next() {
                        conversations[ready] = state
                        running -= 1
                    }
                    guard !Task.isCancelled else { break }
                    let prior = conversations.removeValue(forKey: id) ?? Conversation()
                    group.addTask {
                        var state = prior
                        state.read(files, calendar: calendar)
                        return (id, state)
                    }
                    running += 1
                }
                for await (id, state) in group { conversations[id] = state }
            }
        } else if let (id, files) = changed.first {
            var state = conversations.removeValue(forKey: id) ?? Conversation()
            state.read(files, calendar: calendar)
            conversations[id] = state
        }
        guard !Task.isCancelled else {
            // Interrupted reads can have advanced a cursor before updating its day totals.
            for id in changed.keys { conversations.removeValue(forKey: id) }
            return previousUsage
        }
        previousRoot = root
        previousCalendar = calendar
        needsRetry = changed.contains { conversations[$0.key]?.sources != $0.value }
        var days: [Date: Int64] = [:]
        var latest: Date?
        for conversation in conversations.values {
            for (day, tokens) in conversation.days { days[day, default: 0] += tokens }
            if let date = conversation.latest { latest = max(latest ?? date, date) }
        }
        previousUsage = .init(days: days.keys.sorted().map { .init(date: $0, tokens: days[$0]!) }, updatedAt: latest)
        if archiveURL != nil {
            archive(conversations, root: root)
            previousUsage = savedUsage(root: root)
        }
        totalsCurrent = true
        if !needsRetry, restored < sources.count || pruneCheckpoint { saveCheckpoint(calendar: calendar, discovered: sources) }
        return previousUsage
    }
}

enum AntigravityCLI {
    static func executable(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                           path: String = ProcessInfo.processInfo.environment["PATH"] ?? "",
                           systemBins: [String] = ["/opt/homebrew/bin", "/usr/local/bin"],
                           systemApplications: URL = URL(fileURLWithPath: "/Applications")) -> URL? {
        let directories = [home.appendingPathComponent(".local/bin").path] + systemBins
            + path.split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init)
        let bundled = [systemApplications, home.appendingPathComponent("Applications")]
            .map { $0.appendingPathComponent("Gemini.app/Contents/Helpers/agy") }
        let candidates = directories.map { URL(fileURLWithPath: $0).appendingPathComponent("agy") } + bundled
        return candidates.first { url in
            FileManager.default.isExecutableFile(atPath: url.path)
                && (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    static func install() -> Bool {
        if executable() != nil { return true }
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch { return false }
        defer { try? manager.removeItem(at: directory) }
        let script = directory.appendingPathComponent("install.sh").path
        guard BoundedStatusLineCommand.execute("/usr/bin/curl", arguments: [
            "--disable", "--fail", "--silent", "--show-error", "--location", "--proto", "=https",
            "--proto-redir", "=https", "--output", script, "https://antigravity.google/cli/install.sh"
        ], timeoutSeconds: 45) != nil else { return false }
        let target = manager.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
        return BoundedStatusLineCommand.execute("/bin/bash", arguments: [script, "--dir", target.path],
                                                timeoutSeconds: 600, maximumOutputBytes: 1_048_576) != nil
            && executable() != nil
    }

    static func read() -> AntigravityAccount? {
        guard let executable = executable() else { return nil }
        return read(executable: executable)
    }

    static func read(executable: URL) -> AntigravityAccount? {
        guard let data = usageResponse(executable: executable) else { return nil }
        return decode(data)
    }

    static func usageResponse(executable: URL) -> Data? {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        defer { try? manager.removeItem(at: directory) }
        // agy uses either BROWSER or PATH to launch its OAuth UI. These overrides
        // belong only to the passive probe and its descendants.
        for name in ["open", "xdg-open"] {
            do { try manager.createSymbolicLink(atPath: directory.appendingPathComponent(name).path,
                                                withDestinationPath: "/usr/bin/false") } catch { return nil }
        }
        let environment = ["BROWSER": directory.appendingPathComponent("open").path,
                           "PATH": directory.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"),
                           "AGY_CLI_DISABLE_AUTO_UPDATE": "true"]
        guard let version = BoundedStatusLineCommand.execute(executable.path, arguments: ["--version"],
                timeoutSeconds: 3, environmentOverrides: environment, directory: directory),
              let number = String(decoding: version, as: UTF8.self).range(of: #"\b[0-9]+\.[0-9]+\.[0-9]+\b"#, options: .regularExpression),
              String(decoding: version, as: UTF8.self)[number].compare("1.1.11", options: .numeric) != .orderedAscending,
              let data = BoundedStatusLineCommand.execute(executable.path, arguments: ["-p", "/usage", "--output-format", "json"],
                timeoutSeconds: 30, requireSuccess: false, environmentOverrides: environment, directory: directory) else { return nil }
        return data
    }

    static func decode(_ data: Data) -> AntigravityAccount? {
        guard let report = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              report["status"] as? String == "SUCCESS", let command = report["command"] as? [String: Any],
              command["name"] as? String == "usage", let summary = command["data"] as? [String: Any],
              let groups = summary["groups"] as? [[String: Any]] else { return nil }
        var windows: [AntigravityAccount.Window] = []
        let clock = ISO8601DateFormatter()
        for group in groups {
            guard let name = group["name"] as? String, !name.isEmpty,
                  let buckets = group["buckets"] as? [[String: Any]] else { continue }
            let family = switch name {
            case "Gemini Models": "Gemini"
            case "Claude and GPT models": "Claude/GPT"
            default: name
            }
            for bucket in buckets {
                guard bucket["disabled"] as? Bool != true, let fraction = bucket["remaining_fraction"] as? NSNumber,
                      CFGetTypeID(fraction) != CFBooleanGetTypeID(), (0...1).contains(fraction.doubleValue),
                      let period = bucket["window"] as? String, !period.isEmpty else { continue }
                let reset = (bucket["reset_time"] as? String).flatMap {
                    clock.date(from: $0) ?? (try? Date($0, strategy: .iso8601.time(includingFractionalSeconds: true)))
                }.flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
                let title = family + " " + (period == "5h" ? "5-hour" : period)
                windows.append(.init(title: title, remaining: Int((fraction.doubleValue * 100).rounded()), resetsAt: reset))
            }
        }
        guard !windows.isEmpty else { return nil }
        return .init(plan: summary["plan"] as? String, windows: windows, updatedAt: Date())
    }
}

/// Measured quota windows and subscription metadata for the active account.
struct AntigravityAccount: Equatable, Sendable, Codable {
    struct Window: Equatable, Sendable, Codable {
        let title: String
        let remaining: Int
        let resetsAt: Date?
    }
    var displayPlan: String? {
        guard let plan else { return nil }
        var words = plan.split(whereSeparator: \.isWhitespace)[...]
        if words.first?.lowercased() == "antigravity" { words = words.dropFirst() }
        if words.last?.lowercased() == "quota" { words = words.dropLast() }
        return words.isEmpty ? plan : words.joined(separator: " ")
    }

    let plan: String?
    let windows: [Window]
    let updatedAt: Date

    enum ReadResult {
        case current(AntigravityAccount)
        case signedOut
        case unavailable

        func account(retaining previous: AntigravityAccount?, now: Date = Date()) -> AntigravityAccount? {
            switch self {
            case .current(let account): return account
            case .signedOut: return nil
            case .unavailable:
                guard let previous, (0...7 * 86_400).contains(now.timeIntervalSince(previous.updatedAt)) else { return nil }
                return previous
            }
        }
    }

    static func sample(manual: Bool, response: Data?, desktop: (Bool) -> Self? = AntigravityDesktopQuota.read) -> ReadResult {
        if let account = read(manual: manual, cli: { response.flatMap(AntigravityCLI.decode) }, desktop: desktop) {
            return .current(account)
        }
        if let response, let body = try? JSONSerialization.jsonObject(with: response) as? [String: Any],
           body["status"] as? String == "ERROR", let error = body["error"] as? [String: Any],
           (error["status"] as? String == "UNAUTHENTICATED" || error["code"] as? Int == 401) { return .signedOut }
        return .unavailable
    }

    static func read(manual: Bool = false, cli: () -> Self? = AntigravityCLI.read,
                     desktop: (Bool) -> Self? = AntigravityDesktopQuota.read) -> Self? {
        if let account = cli() {
            Logger(subsystem: "com.quotaview", category: "AntigravityQuota").info("Read agy quota windows: \(account.windows.count, privacy: .public)")
            return account
        }

        if let desktop = desktop(manual) {
            Logger(subsystem: "com.quotaview", category: "AntigravityQuota").info("Read desktop quota windows: \(desktop.windows.count, privacy: .public)")
            return desktop
        }
        return nil
    }
}

/// Read the model settings in the official desktop app using macOS Accessibility.
enum AntigravityDesktopQuota {
    struct PageItem {
        let heading: Bool
        let text: String
    }

    static func parse(_ items: [PageItem], at now: Date) -> AntigravityAccount? {
        var family: String?
        var cadence: String?
        var reset: Date?
        var plan: String?
        var nextIsPlan = false
        var windows: [AntigravityAccount.Window] = []
        for item in items {
            let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if item.heading {
                switch text.lowercased() {
                case "gemini models", "gemini 模型": family = "Gemini"
                case "claude and gpt models", "claude 和 gpt 模型": family = "Claude/GPT"
                default: family = text.range(of: #"^Gemini [0-9]"#, options: .regularExpression) == nil ? nil : text
                }
                cadence = nil; nextIsPlan = false
                continue
            }
            if nextIsPlan {
                if !text.isEmpty, text.count <= 64 { plan = text }
                nextIsPlan = false
            }
            if let label = ["Your plan: ", "Your Plan: ", "你的套餐：", "您的套餐："].first(where: { text.hasPrefix($0) && text.count > $0.count }) {
                let name = text.dropFirst(label.count).trimmingCharacters(in: .whitespaces)
                if !name.isEmpty, name.count <= 64 { plan = name }
                continue
            }
            if ["Your Plan:", "你的套餐：", "您的套餐："].contains(text) { nextIsPlan = true; continue }
            guard let family else { continue }
            if family.hasPrefix("Gemini "), text == family + " Weekly Limit" {
                cadence = "weekly"; reset = nil
                continue
            }
            switch text.lowercased() {
            case "weekly limit remaining", "每周剩余额度": cadence = "weekly"; reset = nil
            case "five hour limit remaining", "5 小时剩余额度": cadence = "5-hour"; reset = nil
            default:
                guard let period = cadence else { continue }
                if text.hasPrefix("You have hit your "), text.contains("does not currently apply") {
                    cadence = nil
                    continue
                }
                if text.hasPrefix("You have used ") || text.hasPrefix("You have hit your "),
                   let range = text.range(of: "fully refresh in ") ?? text.range(of: "it refreshes in ") {
                    // Explanatory text may follow the reset time. The percentage
                    // remains authoritative, including an explicit zero.
                    let duration = String(text[range.upperBound...].prefix { $0 != "." })
                    let units = ["day": 86400, "hour": 3600, "minute": 60, "second": 1]
                    var seconds = 0
                    for part in duration.components(separatedBy: ",") {
                        let words = part.split(separator: " ")
                        guard words.count == 2, let n = Int(words[0]), (0...366).contains(n),
                              let unit = units[String(words[1].hasSuffix("s") ? words[1].dropLast() : words[1])] else { seconds = 0; break }
                        seconds += n * unit
                    }
                    if seconds > 0 { reset = now.addingTimeInterval(Double(seconds)) }
                } else {
                    if text.hasSuffix("%"), let value = Int(text.dropLast()), (0...100).contains(value) {
                        let title = family + " " + period
                        guard !windows.contains(where: { $0.title == title }) else { return nil }
                        windows.append(.init(title: title, remaining: value, resetsAt: reset))
                    }
                    cadence = nil
                }
            }
        }
        guard !windows.isEmpty else { return nil }
        return .init(plan: plan, windows: windows, updatedAt: now)
    }

    private static func value(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, key as CFString, &result) == .success else { return nil }
        return result
    }

    private static func children(_ node: AXUIElement) -> [AXUIElement] {
        value(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func label(_ node: AXUIElement) -> String {
        for key in [kAXTitleAttribute, kAXDescriptionAttribute] {
            if let s = value(node, key) as? String, !s.isEmpty { return s }
        }
        return ""
    }

    /// Search control names only. Skip conversation messages, editor content and text fields.
    private static func find(_ root: AXUIElement, role: String, names: [String]) -> AXUIElement? {
        var stack = [root]
        let deadline = ProcessInfo.processInfo.systemUptime + 1
        for _ in 0..<1600 {
            guard let node = stack.popLast(), ProcessInfo.processInfo.systemUptime < deadline else { break }
            let kind = value(node, kAXRoleAttribute) as? String
            if kind == role, names.contains(label(node)) { return node }
            if ["AXStaticText", "AXTextArea", "AXTextField", "AXLink", "AXButton", "AXImage"].contains(kind ?? "") { continue }
            stack.append(contentsOf: children(node).reversed())
        }
        return nil
    }

    private static func settings(_ window: AXUIElement) -> AXUIElement? {
        find(window, role: "AXGroup", names: ["Settings", "设置"])
    }
    private static func button(_ root: AXUIElement, _ names: [String]) -> AXUIElement? {
        find(root, role: kAXButtonRole, names: names)
    }
    private static func press(_ button: AXUIElement) -> Bool {
        AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
    }
    private static func page(_ settings: AXUIElement) -> AXUIElement? {
        guard let heading = find(settings, role: "AXHeading", names: [
            "Models & Usage Refresh quota and credits data", "Models & Usage", "模型与用量", "模型与用量 刷新额度和点数数据"
        ]), let parent = value(heading, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
        return (parent as! AXUIElement)
    }
    private static func readPage(_ page: AXUIElement) -> AntigravityAccount? {
        var items: [PageItem] = []
        var stack = Array(children(page).reversed())
        let deadline = ProcessInfo.processInfo.systemUptime + 1
        for _ in 0..<500 {
            guard let node = stack.popLast() else { return parse(items, at: Date()) }
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            switch value(node, kAXRoleAttribute) as? String {
            case "AXHeading": items.append(.init(heading: true, text: label(node)))
            case "AXStaticText":
                if let s = value(node, kAXValueAttribute) as? String { items.append(.init(heading: false, text: s)) }
            case "AXGroup": stack.append(contentsOf: children(node).reversed())
            default: break
            }
        }
        return nil
    }

    private static func refreshedAccount(in sheet: AXUIElement, page models: AXUIElement) -> AntigravityAccount? {
        let labels = ["Refresh quota and credits data", "刷新额度和点数数据"]
        // A remounted Models page starts loading on its own. Do not discard
        // an already rendered reading just because the button is cooling down.
        let initial = readPage(models)
        if let refresh = button(models, labels), value(refresh, kAXEnabledAttribute) as? Bool == true {
            guard press(refresh) else { return initial }
        } else if let initial { return initial }
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        repeat {
            Thread.sleep(forTimeInterval: 0.15)
            guard !Task.isCancelled else { return nil }
            if let current = page(sheet), let result = readPage(current) { return result }
        } while ProcessInfo.processInfo.systemUptime < deadline
        return initial
    }

    static func read(manual: Bool = false) -> AntigravityAccount? {
        guard AXIsProcessTrusted() else { return nil }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.antigravity")
        guard apps.count == 1, let app = apps.first else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.15)
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let windows = value(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
        for window in windows {
            guard !Task.isCancelled else { return nil }
            let minimized = value(window, kAXMinimizedAttribute) as? Bool == true
            // Electron can expose a stale tree while minimized. Only explicit
            // refreshes may wake a window. Never press dormant controls on a timer.
            if minimized {
                if !manual {
                    if let sheet = settings(window), let models = page(sheet), let reading = readPage(models) { return reading }
                    continue
                }
                guard AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success else { continue }
                Thread.sleep(forTimeInterval: 0.35)
            }
            defer {
                if minimized { AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue) }
            }
            if let sheet = settings(window) {
                if let models = page(sheet) { return refreshedAccount(in: sheet, page: models) }
                continue
            }
            // Never switch the page of a foreground app on a timer.
            guard manual || !app.isActive, let open = button(window, ["Settings", "设置"]), press(open) else { continue }
            var ownedSheet: AXUIElement?
            defer {
                if let ownedSheet, let current = settings(window), CFEqual(ownedSheet, current),
                   let close = button(current, ["Close", "关闭"]) { _ = press(close) }
            }
            var selected = false
            let deadline = ProcessInfo.processInfo.systemUptime + 4
            repeat {
                guard !Task.isCancelled else { return nil }
                if let sheet = settings(window) {
                    ownedSheet = sheet
                    if let models = page(sheet) {
                        return refreshedAccount(in: sheet, page: models)
                    } else if !selected, let models = button(sheet, ["Models", "模型"]) {
                        selected = press(models)
                    }
                }
                Thread.sleep(forTimeInterval: 0.12)
            } while ProcessInfo.processInfo.systemUptime < deadline
            return nil
        }
        return nil
    }
}
