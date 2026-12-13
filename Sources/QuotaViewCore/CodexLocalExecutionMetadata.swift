import Darwin
import Foundation
import SQLite3

/// Some Codex background turns are intentionally neither persisted as threads
/// nor exposed by a Desktop owner. Their native start metadata is still logged.
/// This adapter reads only identity/start metadata; it never projects log text.
public enum CodexLocalExecutionMetadata {
    public struct Identity: Hashable, Sendable {
        public let threadID: String
        public let sessionHash: String
        public let turnHash: String
        public init(threadID: String, sessionHash: String, turnHash: String) {
            self.threadID = threadID; self.sessionHash = sessionHash; self.turnHash = turnHash
        }
    }
    public struct Execution: Hashable, Sendable {
        public let sessionHash: String
        public let turnHash: String?
        public init(sessionHash: String, turnHash: String?) {
            self.sessionHash = sessionHash; self.turnHash = turnHash
        }
    }
    public struct ReadResult: Sendable {
        public enum Status: Equatable, Sendable { case complete, partial, failed }
        public let identities: [Identity]
        /// These threads had their latest start checked. An absent identity
        /// means no memory proof, including an unsupported/oversized new start.
        public let resolvedSessions: Set<String>
        public let failedSessions: Set<String>
        public let status: Status
        public init(identities: [Identity], resolvedSessions: Set<String>, failedSessions: Set<String>, status: Status) {
            self.identities = identities; self.resolvedSessions = resolvedSessions
            self.failedSessions = failedSessions; self.status = status
        }
    }
    /// One service belongs to one configured directory/generation. An idle reader
    /// holds no SQLite connection, so the writer can checkpoint or change journal mode.
    public actor Service {
        private let databaseURL: URL
        private var sourceStamp: LocalLogFileStamp?
        private var threadIDs: [String: String] = [:]
        private var order: [String] = []
        private var cursor: DiscoveryCursor?
        private var preferredPivot: String?
        private var cached: (commit: LocalSQLiteSnapshot.Commit, window: TimeWindow, resolved: Set<String>, identities: [String: Identity])?

        public init(codexHome: URL) { databaseURL = codexHome.standardizedFileURL.appendingPathComponent("logs_2.sqlite") }

        /// A native lifecycle record identifies its own thread. One indexed read
        /// checks its latest start without advancing background or Hook discovery.
        func readThread(_ threadID: String, sessionHash: String, now: Date) -> ReadResult? {
            guard !threadID.isEmpty, threadID.utf8.count <= 1024, !threadID.utf8.contains(0),
                  CodexActivityPrivacy.hashIdentifier(threadID) == sessionHash,
                  let stamp = LocalLogFileStamp(databaseURL),
                  let connection = LocalSQLiteSnapshot.ReadConnection(databaseURL, stamp: stamp) else { return nil }
            let database = connection.database
            let budget = Budget()
            budget.installProgressHandler(on: database)
            var query: OpaquePointer?
            defer {
                sqlite3_finalize(query)
                sqlite3_progress_handler(database, 0, nil, nil)
                withExtendedLifetime(connection) {}
            }
            switch CodexLocalExecutionMetadata.latestStart(database: database, statement: &query, threadID: threadID,
                sessionHash: sessionHash, lower: Int64(now.timeIntervalSince1970 - 86_400),
                upper: Int64(now.timeIntervalSince1970 + 2), budget: budget) {
            case .resolved(let identity):
                return .init(identities: identity.map { [$0] } ?? [], resolvedSessions: [sessionHash],
                             failedSessions: [], status: .complete)
            case .failed: return nil
            }
        }

        func close() {
            cached = nil
            sourceStamp = nil
            threadIDs.removeAll()
            order.removeAll()
            cursor = nil
            preferredPivot = nil
        }

        public func read(preferred: [Execution] = [], now: Date = Date()) -> ReadResult {
            let executions = preferred.count <= maximumRecords ? preferred : Array(preferred.prefix(maximumRecords))
            let stamp = LocalLogFileStamp(databaseURL)
            if sourceStamp != stamp {
                if let old = sourceStamp, let stamp, old.device == stamp.device, old.inode == stamp.inode {
                    cached = nil
                } else { close() }
                sourceStamp = stamp
            }
            guard let stamp, let connection = LocalSQLiteSnapshot.ReadConnection(databaseURL, stamp: stamp) else {
                cached = nil
                return .init(identities: [], resolvedSessions: [], failedSessions: Set(executions.map(\.sessionHash)), status: .failed)
            }
            defer { withExtendedLifetime(connection) {} }
            let commit = connection.beginSnapshot(databaseURL: databaseURL)
            if let cached, let commit, commit.matches(cached.commit), cached.window.contains(now) {
                var wanted = Set<String>()
                let requests = executions.filter { wanted.insert($0.sessionHash).inserted }
                let ranked = CodexLocalExecutionMetadata.prioritized(requests, after: preferredPivot)
                let mapped = ranked.map(\.sessionHash).filter { cached.resolved.contains($0) }
                if let last = mapped.last { preferredPivot = last }
                let identities = mapped.compactMap { cached.identities[$0] } + order.reversed().compactMap {
                    wanted.contains($0) ? nil : cached.identities[$0]
                }
                let missing = wanted.subtracting(cached.resolved)
                return .init(identities: identities, resolvedSessions: cached.resolved, failedSessions: missing,
                             status: missing.isEmpty ? .complete : cached.resolved.isEmpty ? .failed : .partial)
            }
            cached = nil
            connection.enableMappedScan()
            var window: TimeWindow?
            let result = CodexLocalExecutionMetadata.readMetadata(database: connection.database, preferred: executions, now: now,
                threadIDs: &threadIDs, order: &order, cursor: &cursor, preferredPivot: &preferredPivot,
                captureWindow: { window = $0 })
            if let window, let commit {
                let identities = Dictionary(uniqueKeysWithValues: result.identities.map { ($0.sessionHash, $0) })
                cached = (commit, window, result.resolvedSessions, identities)
            }
            return result
        }
    }

    private struct TimeWindow {
        let checked: Date
        let oldest: Int64?
        let next: Int64?
        func contains(_ now: Date) -> Bool {
            now >= checked && (oldest.map { Int64(now.timeIntervalSince1970 - 86_400) <= $0 } ?? true)
                && (next.map { Int64(now.timeIntervalSince1970 + 2) < $0 } ?? true)
        }
    }

    private static func prioritized(_ executions: [Execution], after preferredPivot: String?) -> [Execution] {
        guard let preferredPivot, let pivot = executions.firstIndex(where: { $0.sessionHash == preferredPivot }) else { return executions }
        return Array(executions[(pivot + 1)...]) + Array(executions[...pivot])
    }
    static let maximumRecordBytes = 65_536
    static let maximumReadBytes = 2_097_152
    static let maximumRecords = 128

    private struct DiscoveryCursor {
        let timestamp: Int64
        let nanoseconds: Int64
        let rowID: Int64
    }
    private final class Budget {
        let deadline: UnsafeMutablePointer<TimeInterval>
        let end: TimeInterval
        var bytes = 0
        var records = 0
        var limit = CodexLocalExecutionMetadata.maximumReadBytes
        init() {
            end = ProcessInfo.processInfo.systemUptime + 0.05
            deadline = .allocate(capacity: 1)
            deadline.initialize(to: end)
        }
        deinit { deadline.deinitialize(count: 1); deadline.deallocate() }
        var available: Bool { ProcessInfo.processInfo.systemUptime < deadline.pointee }
        func installProgressHandler(on database: OpaquePointer) {
            sqlite3_progress_handler(database, 1000, { raw in
                guard let raw else { return 1 }
                return ProcessInfo.processInfo.systemUptime >= raw.assumingMemoryBound(to: TimeInterval.self).pointee ? 1 : 0
            }, deadline)
        }
        func charge(_ count: Int) -> Bool {
            guard count >= 0, bytes + count <= limit, available else { return false }
            bytes += count
            return true
        }
    }

    /// Compatibility for one-shot callers. Live transports share Service so
    /// discovery can advance and preferred executions are never globally ranked.
    static func memoryIdentities(codexHome: URL, now: Date = Date()) -> [Identity] {
        var threadIDs: [String: String] = [:], order: [String] = []
        var cursor: DiscoveryCursor?, preferredPivot: String?
        let url = codexHome.appendingPathComponent("logs_2.sqlite")
        guard let stamp = LocalLogFileStamp(url), let connection = LocalSQLiteSnapshot.ReadConnection(url, stamp: stamp) else { return [] }
        defer { withExtendedLifetime(connection) {} }
        connection.enableMappedScan()
        return readMetadata(database: connection.database, preferred: [], now: now,
            threadIDs: &threadIDs, order: &order, cursor: &cursor, preferredPivot: &preferredPivot).identities
    }

    private static func readMetadata(database: OpaquePointer, preferred: [Execution], now: Date,
                                     threadIDs: inout [String: String], order: inout [String],
                                     cursor: inout DiscoveryCursor?, preferredPivot: inout String?,
                                     captureWindow: ((TimeWindow) -> Void)? = nil) -> ReadResult {
        var wanted = Set<String>()
        let executions = preferred.prefix(maximumRecords).filter { wanted.insert($0.sessionHash).inserted }
        let prioritized = Self.prioritized(executions, after: preferredPivot)
        let budget = Budget()
        budget.installProgressHandler(on: database)
        defer { sqlite3_progress_handler(database, 0, nil, nil) }
        let lower = Int64(now.timeIntervalSince1970 - 86_400), upper = Int64(now.timeIntervalSince1970 + 2)
        var identities: [Identity] = [], resolved = Set<String>(), failed = Set<String>()
        var startQuery: OpaquePointer?
        defer { sqlite3_finalize(startQuery) }
        func read(_ hash: String, preferredTarget: Bool = false) {
            guard !resolved.contains(hash), !failed.contains(hash), let thread = threadIDs[hash] else { return }
            guard budget.available, budget.records < maximumRecords else { return }
            if preferredTarget { preferredPivot = hash }
            switch latestStart(database: database, statement: &startQuery, threadID: thread, sessionHash: hash,
                               lower: lower, upper: upper, budget: budget) {
            case .resolved(let identity):
                resolved.insert(hash)
                if let identity { identities.append(identity) }
            case .failed: failed.insert(hash)
            }
        }
        // Known current executions run before discovery or unrelated requests.
        // Leave half the existing time budget for discovery/new mappings. A
        // fixed provider order cannot starve its later targets on every poll.
        if prioritized.count > 1 {
            budget.deadline.pointee = min(budget.end, ProcessInfo.processInfo.systemUptime + 0.025)
            budget.limit = maximumReadBytes - maximumRecords * (1024 + 24)
        }
        for execution in prioritized { read(execution.sessionHash, preferredTarget: true) }
        budget.deadline.pointee = budget.end; budget.limit = maximumReadBytes

        func remember(_ thread: String) {
            let hash = CodexActivityPrivacy.hashIdentifier(thread)
            if threadIDs[hash] == nil, threadIDs.count >= maximumRecords {
                guard let oldest = order.first(where: { !wanted.contains($0) }) else { return }
                threadIDs.removeValue(forKey: oldest); order.removeAll { $0 == oldest }
            }
            threadIDs[hash] = thread
            order.removeAll { $0 == hash }; order.append(hash)
        }
        // A small head pass notices new threads; the rest walks older metadata
        // with a keyset cursor. Only IDs/clocks are read, not message payloads.
        let headCount = cursor == nil ? maximumRecords : 16
        let head = discover(database: database, lower: lower, upper: upper, cursor: nil, limit: headCount, budget: budget)
        for row in head.rows { remember(row.thread) }
        var discoveryComplete = head.complete
        if let previous = cursor {
            let page = discover(database: database, lower: lower, upper: upper, cursor: previous,
                limit: maximumRecords - headCount, budget: budget)
            for row in page.rows { remember(row.thread) }
            if let last = page.lastCursor { cursor = last }
            if page.complete, page.scannedCount < maximumRecords - headCount { cursor = nil }
            discoveryComplete = discoveryComplete && page.complete && cursor == nil
        } else {
            if let last = head.lastCursor, !head.complete || head.scannedCount == headCount { cursor = last }
            discoveryComplete = discoveryComplete && cursor == nil
        }
        // Newly discovered preferred hashes also precede every other thread.
        for execution in prioritized { read(execution.sessionHash, preferredTarget: true) }
        for hash in order.reversed() { read(hash) }
        failed.formUnion(wanted.union(threadIDs.keys).subtracting(resolved))
        let complete = failed.isEmpty && discoveryComplete
        // A finished last page still omits earlier pages. Only a complete, single-page
        // view can be reused, and only until a row enters or leaves the time window.
        if discoveryComplete, headCount == maximumRecords, resolved.count == threadIDs.count,
           threadIDs.count < maximumRecords, let captureWindow, budget.available {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            if sqlite3_prepare_v2(database, "SELECT ts FROM logs WHERE ts > ? ORDER BY ts LIMIT 1", -1, &statement, nil) == SQLITE_OK {
                sqlite3_bind_int64(statement, 1, upper)
                let code = sqlite3_step(statement)
                if code == SQLITE_DONE || (code == SQLITE_ROW && sqlite3_column_type(statement, 0) == SQLITE_INTEGER) {
                    captureWindow(.init(checked: now, oldest: head.lastCursor?.timestamp,
                                        next: code == SQLITE_ROW ? sqlite3_column_int64(statement, 0) : nil))
                }
            }
        }
        return .init(identities: identities, resolvedSessions: resolved, failedSessions: failed,
                     status: complete ? .complete : resolved.isEmpty ? .failed : .partial)
    }

    private enum ThreadRead { case resolved(Identity?), failed }
    private static func latestStart(database: OpaquePointer, statement query: inout OpaquePointer?,
                                    threadID: String, sessionHash: String, lower: Int64, upper: Int64, budget: Budget) -> ThreadRead {
        guard budget.available, budget.records < maximumRecords else { return .failed }
        budget.records += 1
        let sql = """
        SELECT
          CASE WHEN length(CAST(feedback_log_body AS BLOB)) <= 65536 THEN feedback_log_body ELSE NULL END,
          length(CAST(feedback_log_body AS BLOB)) FROM logs
        WHERE thread_id = ? AND ts >= ? AND ts <= ? AND target = 'codex_core::session::handlers'
          AND module_path = 'codex_core::session::handlers'
          AND file = 'core/src/session/handlers.rs'
          AND CAST(substr(CAST(feedback_log_body AS BLOB), 1, 2048) AS TEXT)
            LIKE 'session_loop{thread_id=%}: Submission sub=Submission { id:%op: TurnInput %'
        ORDER BY ts DESC, ts_nanos DESC, id DESC LIMIT 1
        """
        if query == nil, sqlite3_prepare_v2(database, sql, -1, &query, nil) != SQLITE_OK { return .failed }
        guard let statement = query else { return .failed }
        defer { sqlite3_reset(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(statement, 1, threadID, -1, transient) == SQLITE_OK,
              sqlite3_bind_int64(statement, 2, lower) == SQLITE_OK,
              sqlite3_bind_int64(statement, 3, upper) == SQLITE_OK else { return .failed }
        let outcome = sqlite3_step(statement)
        if outcome == SQLITE_DONE { return .resolved(nil) }
        guard outcome == SQLITE_ROW else { return .failed }
        let count = Int(sqlite3_column_int64(statement, 1))
        // An oversized newest start invalidates this thread's old proof only.
        // NULL bodies do not consume another thread's transfer budget.
        guard count > 0, count <= maximumRecordBytes else { return .resolved(nil) }
        guard budget.charge(count), let bytes = sqlite3_column_blob(statement, 0) else { return .failed }
        let body = UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self), count: count)
        guard let turn = memoryTurnID(threadID: threadID, bytes: body) else { return .resolved(nil) }
        return .resolved(.init(threadID: threadID, sessionHash: sessionHash,
                              turnHash: CodexActivityPrivacy.hashIdentifier(turn)))
    }

    private struct DiscoveryRow { let thread: String; let cursor: DiscoveryCursor }
    private struct DiscoveryResult {
        var rows: [DiscoveryRow] = []
        var complete = false
        var scannedCount = 0
        var lastCursor: DiscoveryCursor?
    }
    private static func discover(database: OpaquePointer, lower: Int64, upper: Int64,
                                 cursor: DiscoveryCursor?, limit: Int, budget: Budget) -> DiscoveryResult {
        guard budget.available, limit > 0 else { return .init() }
        let older = cursor == nil ? "" : " AND (ts < ? OR (ts = ? AND (ts_nanos < ? OR (ts_nanos = ? AND id < ?))))"
        let sql = """
        SELECT thread_id, ts, ts_nanos, id FROM logs
        WHERE ts >= ? AND ts <= ? AND target = 'codex_core::session::handlers'
          AND module_path = 'codex_core::session::handlers'
          AND file = 'core/src/session/handlers.rs' AND thread_id IS NOT NULL
        \(older)
        ORDER BY ts DESC, ts_nanos DESC, id DESC LIMIT ?
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return .init() }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, lower)
        // Seek into the timestamp index at this page; the tie-breakers below handle equal seconds.
        sqlite3_bind_int64(statement, 2, min(upper, cursor?.timestamp ?? upper))
        var index: Int32 = 3
        if let cursor {
            for value in [cursor.timestamp, cursor.timestamp, cursor.nanoseconds, cursor.nanoseconds, cursor.rowID] {
                sqlite3_bind_int64(statement, index, value); index += 1
            }
        }
        sqlite3_bind_int(statement, index, Int32(limit))
        var result = DiscoveryResult()
        while budget.available {
            let outcome = sqlite3_step(statement)
            if outcome == SQLITE_DONE { result.complete = true; return result }
            guard outcome == SQLITE_ROW else { return result }
            let location = DiscoveryCursor(timestamp: sqlite3_column_int64(statement, 1),
                nanoseconds: sqlite3_column_int64(statement, 2), rowID: sqlite3_column_int64(statement, 3))
            result.scannedCount += 1; result.lastCursor = location
            guard let bytes = sqlite3_column_text(statement, 0) else { continue }
            let count = Int(sqlite3_column_bytes(statement, 0))
            guard count > 0, count <= 1024 else { continue }
            guard budget.charge(count + 24) else { return result }
            let thread = String(cString: bytes)
            result.rows.append(.init(thread: thread, cursor: location))
        }
        return result
    }

    /// Parse the Rust Debug envelope by structure. Quoted prompt/tool content is
    /// opaque, so it cannot forge a start field or an execution identity.
    static func memoryTurnID(threadID: String, bytes: [UInt8]) -> String? {
        bytes.withUnsafeBufferPointer { memoryTurnID(threadID: threadID, bytes: $0) }
    }

    private static func memoryTurnID(threadID: String, bytes: UnsafeBufferPointer<UInt8>) -> String? {
        guard bytes.count <= maximumRecordBytes, threadID.utf8.count <= 1024 else { return nil }
        let prefix = Array("session_loop{thread_id=\(threadID)}: Submission sub=Submission { id: ".utf8)
        guard bytes.starts(with: prefix) else { return nil }
        var cursor = prefix.count
        guard let turn = quoted(bytes, cursor: &cursor), !turn.isEmpty, turn.utf8.count <= 1024 else { return nil }
        let opening = Array(", op: TurnInput { request: TurnInputRequest {".utf8)
        guard bytes[cursor...].starts(with: opening) else { return nil }
        cursor += opening.count
        var depth = 3, matches = 0
        let marker = Array("start: TurnStartOptions { turn_trigger: Some(\"memory_consolidation\"),".utf8)
        while cursor < bytes.count {
            if bytes[cursor] == 34 {
                guard skipQuoted(bytes, cursor: &cursor) else { return nil }
                continue
            }
            if bytes[cursor] == marker[0], depth == 3, bytes[cursor...].starts(with: marker),
               cursor == 0 || bytes[cursor - 1] == 32 || bytes[cursor - 1] == 44 {
                matches += 1
            }
            if bytes[cursor] == 123 { depth += 1 }
            else if bytes[cursor] == 125 { depth -= 1; if depth < 0 { return nil } }
            cursor += 1
        }
        return depth == 0 && matches == 1 ? turn : nil
    }

    private static func quoted(_ bytes: UnsafeBufferPointer<UInt8>, cursor: inout Int) -> String? {
        let start = cursor
        guard skipQuoted(bytes, cursor: &cursor), cursor > start + 1 else { return nil }
        let value = bytes[(start + 1)..<(cursor - 1)]
        // IDs never need escaped Rust Debug strings; reject ambiguous encodings.
        guard !value.contains(92) else { return nil }
        return String(bytes: value, encoding: .utf8)
    }

    private static func skipQuoted(_ bytes: UnsafeBufferPointer<UInt8>, cursor: inout Int) -> Bool {
        guard let start = bytes.baseAddress, cursor < bytes.count, bytes[cursor] == 34 else { return false }
        cursor += 1
        while cursor < bytes.count, let match = memchr(start + cursor, 34, bytes.count - cursor) {
            let quote = start.distance(to: UnsafePointer(match.assumingMemoryBound(to: UInt8.self)))
            // An odd run of backslashes escapes this quote. Everything else in
            // a quoted field is opaque to the Rust Debug envelope parser.
            var firstSlash = quote
            while firstSlash > cursor, bytes[firstSlash - 1] == 92 { firstSlash -= 1 }
            let span = quote - cursor
            cursor = quote + 1
            if (quote - firstSlash).isMultiple(of: 2) { return true }
            // Code and JSON can contain many nearby escaped quotes. In that case
            // one scalar pass costs less than a search call for each escape.
            if span < 32 {
                while cursor < bytes.count {
                    if bytes[cursor] == 92 { cursor += 2 }
                    else if bytes[cursor] == 34 { cursor += 1; return true }
                    else { cursor += 1 }
                }
                return false
            }
        }
        return false
    }
}

/// Short read transactions let both Codex databases checkpoint while the app is idle.
enum LocalSQLiteSnapshot {
    /// SQLite snapshots may only be compared within the same WAL file. An event-only
    /// descriptor keeps that inode from being recycled without locking either database.
    final class WALSnapshot {
        let snapshot: UnsafeMutablePointer<sqlite3_snapshot>
        let file: Int32
        let stamp: LocalLogFileStamp
        init?(_ snapshot: UnsafeMutablePointer<sqlite3_snapshot>, walPath: String) {
            let fd = Darwin.open(walPath, O_EVTONLY | O_CLOEXEC)
            var info = stat()
            guard fd >= 0, fstat(fd, &info) == 0, let stamp = LocalLogFileStamp(info) else {
                if fd >= 0 { Darwin.close(fd) }
                sqlite3_snapshot_free(snapshot)
                return nil
            }
            self.snapshot = snapshot
            file = fd
            self.stamp = stamp
        }
        deinit { sqlite3_snapshot_free(snapshot); Darwin.close(file) }
    }

    enum Commit {
        case wal(WALSnapshot)
        case rollback(UInt32)

        func matches(_ other: Self) -> Bool {
            switch (self, other) {
            case let (.wal(lhs), .wal(rhs)):
                return lhs.stamp.device == rhs.stamp.device && lhs.stamp.inode == rhs.stamp.inode
                    && sqlite3_snapshot_cmp(lhs.snapshot, rhs.snapshot) == 0
            case let (.rollback(lhs), .rollback(rhs)): return lhs == rhs
            default: return false
            }
        }
    }

    final class ReadConnection {
        let database: OpaquePointer
        init?(_ url: URL, stamp: LocalLogFileStamp, busyTimeout: Int32 = 20) {
            var handle: OpaquePointer?
            guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
                  let handle, let opened = LocalLogFileStamp(url),
                  opened.device == stamp.device, opened.inode == stamp.inode else {
                if let handle { sqlite3_close(handle) }
                return nil
            }
            database = handle
            sqlite3_busy_timeout(handle, busyTimeout)
        }
        deinit { sqlite3_close(database) }

        // Large discovery scans benefit from mapped pages. Short indexed reads
        // and unchanged snapshot checks use SQLite's default pager.
        func enableMappedScan() {
            sqlite3_exec(database, "PRAGMA mmap_size=33554432", nil, nil, nil)
        }

        func beginSnapshot(databaseURL: URL) -> Commit? {
            guard sqlite3_exec(database, "BEGIN", nil, nil, nil) == SQLITE_OK else { return nil }
            var snapshot: UnsafeMutablePointer<sqlite3_snapshot>?
            if sqlite3_snapshot_get(database, "main", &snapshot) == SQLITE_OK, let snapshot {
                return WALSnapshot(snapshot, walPath: databaseURL.path + "-wal").map(Commit.wal)
            }
            // Rollback journals have a public file-change counter at header offset 24.
            // Read it under SQLite's own read lock and through its own descriptor.
            var mode: OpaquePointer?
            defer { sqlite3_finalize(mode) }
            guard sqlite3_prepare_v2(database, "PRAGMA journal_mode", -1, &mode, nil) == SQLITE_OK,
                  sqlite3_step(mode) == SQLITE_ROW, let text = sqlite3_column_text(mode, 0),
                  ["delete", "truncate", "persist"].contains(String(cString: text)),
                  sqlite3_exec(database, "PRAGMA schema_version", nil, nil, nil) == SQLITE_OK,
                  sqlite3_txn_state(database, "main") == SQLITE_TXN_READ else { return nil }
            var file: UnsafeMutablePointer<sqlite3_file>?
            var counter: UInt32 = 0
            guard sqlite3_file_control(database, "main", SQLITE_FCNTL_FILE_POINTER, &file) == SQLITE_OK,
                  let file, let read = file.pointee.pMethods?.pointee.xRead,
                  read(file, &counter, 4, 24) == SQLITE_OK else { return nil }
            return .rollback(counter)
        }
    }
}
