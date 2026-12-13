import AppKit
import Foundation
import SQLite3
import QuotaViewCore
#if SWIFT_PACKAGE
import QuotaViewActivityHookSupport
#endif

// Match the same wire identifiers that the local Codex observer hashes.
struct DesktopExecutorTurn: Hashable, Sendable {
    let sessionHash: String
    let turnHash: String

    init?(codexThread: String, turn: String) {
        guard UUID(uuidString: codexThread) != nil, UUID(uuidString: turn) != nil else { return nil }
        sessionHash = CodexActivityPrivacy.hashIdentifier(codexThread)
        turnHash = CodexActivityPrivacy.hashIdentifier(turn)
    }
}

struct DesktopAgentModel: Equatable, Sendable {
    let name: String
    let effort: String

    init(_ name: String? = nil, _ effort: String? = nil) {
        self.name = String((name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(192))
        self.effort = String((effort ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
    }

    // Partial observations may complement each other only for the same model.
    func fillingMissing(from other: Self) -> Self {
        if !name.isEmpty && !other.name.isEmpty && name != other.name { return self }
        return .init(name.isEmpty ? other.name : name, effort.isEmpty ? other.effort : effort)
    }
}

struct DesktopTaskObservation: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case running, needsInput, needsApproval, succeeded, failed, interrupted, unknownEnd

        var isActive: Bool {
            self == .running || self == .needsInput || self == .needsApproval
        }
    }

    let id: String
    let title: String?
    let phase: Phase
    let started: Date
    let updated: Date
    var thread: String?
    var environment: String?
    var terminal: String?
    var executor: DesktopExecutorTurn?
    var executorRunning = false
    var executionModel = DesktopAgentModel()
}

struct DesktopTaskSnapshot: Sendable {
    var rows: [DesktopTaskObservation]
    var complete = true
    var cursor: Int64?
}

enum DesktopTaskReader {
    enum Failure: Error { case unavailable, invalidSnapshot, busy }

    // Orca's own executable resolves the local runtime, including headless Orca.
    // Decode only status and display metadata from the worktree projection.
    static func orca(_ executable: URL) throws -> DesktopTaskSnapshot {
        guard let data = BoundedStatusLineCommand.execute(executable.path,
            arguments: ["worktree", "ps", "--environment", "local", "--limit", "500", "--json"],
            timeoutSeconds: 3, maximumOutputBytes: 4_194_304) else { throw Failure.unavailable }
        var snapshot = try decodeOrca(data)
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/orca")
        attachOrcaExecutors(to: &snapshot.rows, database: directory.appendingPathComponent("agent-session-domain.db"))
        return snapshot
    }

    static func focusOrcaTerminal(executable: URL, session: String, handle: String) -> Bool {
        guard let snapshot = try? orca(executable),
              let currentHandle = terminalHandle(for: session, original: handle, in: snapshot) else { return false }
        struct Reply: Decodable {
            struct Result: Decodable {
                struct Focus: Decodable { let navigated: Bool }
                let focus: Focus
            }
            let ok: Bool
            let result: Result?
        }
        guard let data = BoundedStatusLineCommand.execute(executable.path,
            arguments: ["terminal", "switch", "--environment", "local", "--terminal", currentHandle, "--json"],
            timeoutSeconds: 3, maximumOutputBytes: 65_536),
            let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return false }
        return reply.ok && reply.result?.focus.navigated == true
    }

    // Orca can recreate a pane between rendering the card and opening it.
    // Follow a replacement only when a complete local snapshot proves its owner.
    static func terminalHandle(for session: String, original: String, in snapshot: DesktopTaskSnapshot) -> String? {
        let matches = snapshot.rows.filter { $0.id == "session:" + session }
        guard matches.count == 1, let handle = matches.first?.terminal, handle.hasPrefix("term_"),
              IslandConversationTarget.orcaTerminal(session: session, handle: handle).url != nil,
              snapshot.complete || handle == original,
              !snapshot.rows.contains(where: { $0.terminal == handle && $0.id != "session:" + session }) else { return nil }
        return handle
    }

    static func decodeOrca(_ data: Data) throws -> DesktopTaskSnapshot {
        struct Agent: Decodable {
            struct Main: Decodable { let state: String; let outcome: String? }
            let orcaSessionId: String?
            let address: String?
            let paneKey: String
            let state: String
            let mainAgent: Main?
            let interrupted: Bool?
            let conversationName: String?
            let displayName: String?
            let stateStartedAt: Double
            let updatedAt: Double
        }
        struct Worktree: Decodable { let hostId: String?; let isArchived: Bool?; let agents: [Agent] }
        struct Result: Decodable { let worktrees: [Worktree]; let truncated: Bool }
        struct Response: Decodable { let ok: Bool; let result: Result? }
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.ok, let result = response.result else { throw Failure.unavailable }
        var rows: [DesktopTaskObservation] = []
        for tree in result.worktrees where tree.hostId == "local" && tree.isArchived != true {
            for agent in tree.agents {
                let id = agent.orcaSessionId.flatMap { $0.isEmpty ? nil : $0 }.map { "session:" + $0 }
                    ?? "pane:" + agent.paneKey
                guard id.utf8.count <= 512, !agent.paneKey.isEmpty else { continue }
                let phase: DesktopTaskObservation.Phase
                switch agent.mainAgent?.state ?? agent.state {
                case "working": phase = .running
                case "blocked", "waiting": phase = .needsInput
                case "done":
                    switch agent.mainAgent?.outcome {
                    case "success": phase = .succeeded
                    case "failure": phase = .failed
                    case "interruption", "cancellation", "superseded": phase = .interrupted
                    default: phase = agent.interrupted == true ? .interrupted : .unknownEnd
                    }
                default: continue
                }
                let title = (agent.conversationName ?? agent.displayName).map { String($0.prefix(180)) }
                rows.append(.init(id: id, title: title, phase: phase,
                    started: Date(timeIntervalSince1970: agent.stateStartedAt / 1000),
                    updated: Date(timeIntervalSince1970: agent.updatedAt / 1000), terminal: agent.address))
            }
        }
        return DesktopTaskSnapshot(rows: rows, complete: !result.truncated)
    }

    // The latest submission in the current journal epoch must agree with the
    // provider handle proven by Orca's lease. An older accepted submission
    // must never stand in for a newer one that is still awaiting identity.
    static func attachOrcaExecutors(to rows: inout [DesktopTaskObservation], database: URL) {
        guard rows.contains(where: { $0.id.hasPrefix("session:") }) else { return }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { return }
        sqlite3_busy_timeout(db, 150)
        let options = hasPayload(in: "journal_submission_attempts", db: db)
            ? "json_extract(j.payload_json,'$.options.model'), json_extract(j.payload_json,'$.options.effort')" : "NULL,NULL"
        attachExecutors(to: &rows, db: db, sql: """
            WITH latest AS (
              SELECT j.*
              FROM journal_chat_state c JOIN journal_submission_attempts j
                ON j.session_id=c.session_id AND j.epoch=c.epoch
              WHERE c.session_id=substr(?1,9) AND substr(?1,1,8)='session:' AND j.current=1
              ORDER BY j.submitted_at DESC, j.attempt_sequence DESC, j.ordinal DESC LIMIT 1
            )
            SELECT j.codex_thread_id, j.codex_turn_id, 1, \(options) FROM latest j
            JOIN agent_session_records r ON r.session_id=j.session_id
            JOIN json_each(r.record_json,'$.providerHandleChain') h
              ON json_extract(h.value,'$.linkId')=json_extract(r.record_json,'$.lease.provenHandleLinkId')
            WHERE j.dispatch_state='accepted' AND json_extract(h.value,'$.handle.provider')='codex'
              AND json_extract(h.value,'$.handle.threadId')=j.codex_thread_id
            """)
    }

    private static func hasPayload(in table: String, db: OpaquePointer?) -> Bool {
        sqlite3_table_column_metadata(db, nil, table, "payload_json", nil, nil, nil, nil, nil) == SQLITE_OK
    }

    // Identity projections are optional, so older schemas still provide task status.
    private static func attachExecutors(to rows: inout [DesktopTaskObservation], db: OpaquePointer?, sql: String) {
        guard !rows.isEmpty else { return }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for index in rows.indices {
            sqlite3_reset(statement)
            guard sqlite3_bind_text(statement, 1, rows[index].id, -1, transient) == SQLITE_OK,
                  sqlite3_step(statement) == SQLITE_ROW,
                  let session = sqlite3_column_text(statement, 0), let turn = sqlite3_column_text(statement, 1) else { continue }
            let executor = DesktopExecutorTurn(codexThread: String(cString: session), turn: String(cString: turn))
            let running = sqlite3_column_int(statement, 2) == 1 && rows[index].phase.isActive
            let model = DesktopAgentModel(sqlite3_column_text(statement, 3).map { String(cString: $0) },
                                          sqlite3_column_text(statement, 4).map { String(cString: $0) })
            if sqlite3_step(statement) == SQLITE_DONE, let executor {
                rows[index].executor = executor
                rows[index].executorRunning = running
                rows[index].executionModel = model.fillingMissing(from: rows[index].executionModel)
            }
        }
    }

    // Closed WAL databases can require SQLite to create a shared-memory file even for
    // a read-only query. Only use the checkpointed file if it stays unchanged throughout.
    private static func checkpointedWAL(_ database: URL) -> LocalLogFileStamp? {
        guard ["-wal", "-shm", "-journal"].allSatisfy({ !FileManager.default.fileExists(atPath: database.path + $0) }),
              let stamp = LocalLogFileStamp(database, owned: true),
              let handle = try? FileHandle(forReadingFrom: database) else { return nil }
        defer { try? handle.close() }
        // SQLite header bytes 18 and 19 are the file format write/read versions.
        guard let header = try? handle.read(upToCount: 20), header.count == 20,
              header[18] == 2, header[19] == 2 else { return nil }
        return stamp
    }

    // The sparse recovery index finds live runs. Row IDs catch short runs
    // between reads, and tracked IDs let us settle the exact run we displayed.
    static func t3(database: URL, cursor: Int64?, tracking: [String]) throws -> DesktopTaskSnapshot {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let checkpoint = checkpointedWAL(database)
        let path = checkpoint == nil ? database.path : database.absoluteString + "?immutable=1"
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            throw readFailure(db, fallback: .unavailable)
        }
        sqlite3_busy_timeout(db, 150)
        guard sqlite3_exec(db, "BEGIN", nil, nil, nil) == SQLITE_OK else { throw readFailure(db, fallback: .unavailable) }
        let runs = "orchestration_v2_projection_runs"
        var high: OpaquePointer?
        defer { sqlite3_finalize(high) }
        guard sqlite3_prepare_v2(db, "SELECT coalesce(max(rowid),0) FROM " + runs, -1, &high, nil) == SQLITE_OK,
              sqlite3_step(high) == SQLITE_ROW else { throw readFailure(db, fallback: .invalidSnapshot) }
        let latest = sqlite3_column_int64(high, 0)
        let previous = cursor.flatMap { $0 <= latest ? $0 : nil } ?? latest
        let end = previous + min(512, latest - previous)
        let selection: String
        if hasPayload(in: runs, db: db) {
            selection = """
                json_extract(r.payload_json,'$.modelSelection.model'),
                coalesce(json_extract(r.payload_json,'$.modelSelection.options.reasoningEffort'),
                  (SELECT json_extract(o.value,'$.value') FROM json_each(r.payload_json,'$.modelSelection.options') o
                   WHERE CASE WHEN o.type='object' THEN json_extract(o.value,'$.id') END='reasoningEffort' LIMIT 1))
                """
        } else { selection = "NULL,NULL" }
        let sql = """
            WITH observed(id) AS (
              SELECT run_id FROM orchestration_v2_projection_runs
                WHERE status IN ('queued', 'preparing', 'starting', 'running', 'waiting') AND status <> 'queued'
              UNION SELECT run_id FROM orchestration_v2_projection_runs WHERE rowid > ?1 AND rowid <= ?2
              UNION SELECT value FROM json_each(?3)
            )
            SELECT r.run_id, r.thread_id, substr(t.title,1,180), r.status,
                   julianday(r.requested_at), julianday(r.completed_at),
                   (SELECT q.kind FROM orchestration_v2_projection_runtime_requests q
                      JOIN orchestration_v2_projection_nodes n ON n.node_id=q.node_id
                      WHERE q.thread_id=r.thread_id AND n.run_id=r.run_id AND q.status='pending'
                        AND q.kind IN ('permission','command','file-read','file-change','user_input','mcp-elicitation')
                      ORDER BY q.created_at, q.runtime_request_id LIMIT 1), \(selection)
              FROM observed o JOIN orchestration_v2_projection_runs r ON r.run_id=o.id
              JOIN orchestration_v2_projection_threads t ON r.thread_id=t.thread_id
              WHERE t.deleted_at IS NULL AND t.archived_at IS NULL
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw readFailure(db, fallback: .invalidSnapshot) }
        sqlite3_bind_int64(statement, 1, previous)
        sqlite3_bind_int64(statement, 2, end)
        let ids = String(decoding: try JSONEncoder().encode(tracking), as: UTF8.self)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(statement, 3, ids, -1, transient) == SQLITE_OK else { throw Failure.invalidSnapshot }
        func text(_ column: Int32) -> String? { sqlite3_column_text(statement, column).map { String(cString: $0) } }
        func date(_ column: Int32) -> Date? {
            guard sqlite3_column_type(statement, column) != SQLITE_NULL else { return nil }
            return Date(timeIntervalSince1970: (sqlite3_column_double(statement, column) - 2_440_587.5) * 86_400)
        }

        let identity = database.deletingLastPathComponent().appendingPathComponent("environment-id")
        let size = try? identity.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let environment = size.map { $0 <= 256 } == true
            ? try? String(contentsOf: identity, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) : nil
        var rows: [DesktopTaskObservation] = []
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            defer { step = sqlite3_step(statement) }
            guard let id = text(0), !id.isEmpty, id.utf8.count <= 256, let started = date(4) else { continue }
            let phase: DesktopTaskObservation.Phase
            switch text(3) {
            case "running", "preparing", "starting", "waiting":
                switch text(6) {
                case "user_input", "mcp-elicitation": phase = .needsInput
                case "command", "permission", "file-read", "file-change": phase = .needsApproval
                default: phase = .running
                }
            case "completed": phase = .succeeded
            case "failed": phase = .failed
            case "cancelled", "interrupted", "rolled_back": phase = .interrupted
            default: continue
            }
            rows.append(.init(id: id, title: text(2), phase: phase, started: started, updated: date(5) ?? started,
                              thread: text(1), environment: environment, executionModel: .init(text(7), text(8))))
        }
        guard step == SQLITE_DONE else { throw readFailure(db, fallback: .unavailable) }
        attachExecutors(to: &rows, db: db, sql: """
            WITH attempt AS (
              SELECT * FROM orchestration_v2_projection_run_attempts
              WHERE run_id=?1 ORDER BY attempt_ordinal DESC LIMIT 1
            ), root_turn AS (
              SELECT p.payload_json AS turn_json, t.payload_json AS thread_json, t.driver, p.status
              FROM attempt a JOIN orchestration_v2_projection_provider_turns p
                ON p.run_attempt_id=a.attempt_id AND p.node_id=a.root_node_id AND p.thread_id=a.thread_id
              JOIN orchestration_v2_projection_provider_threads t
                ON t.provider_thread_id=p.provider_thread_id AND t.thread_id=a.thread_id
              WHERE a.provider_thread_id=p.provider_thread_id
              ORDER BY p.ordinal DESC LIMIT 1
            ), refs AS (
              SELECT coalesce(json_extract(turn_json,'$.nativeThreadRef'),json_extract(thread_json,'$.nativeThreadRef')) AS thread_ref,
                     turn_json, driver, status FROM root_turn
            )
            SELECT json_extract(thread_ref,'$.nativeId'), json_extract(turn_json,'$.nativeTurnRef.nativeId'), status='running', NULL, NULL
            FROM refs WHERE driver='codex'
              AND json_extract(thread_ref,'$.driver')=driver
              AND json_extract(turn_json,'$.nativeTurnRef.driver')=driver
              AND json_extract(thread_ref,'$.strength')='strong'
              AND json_extract(turn_json,'$.nativeTurnRef.strength')='strong'
            """)
        if let checkpoint, checkpointedWAL(database) != checkpoint { throw Failure.busy }
        return DesktopTaskSnapshot(rows: rows, cursor: end)
    }

    private static func readFailure(_ db: OpaquePointer?, fallback: Failure) -> Failure {
        guard let db else { return fallback }
        switch sqlite3_errcode(db) {
        case SQLITE_BUSY, SQLITE_LOCKED: return .busy
        default: return fallback
        }
    }
}

extension DesktopTaskReader {
    // WorkBuddy AI keeps one mutable row per session. Read only the projection
    // used by the island, not prompts, workspace paths, or account data.
    static func workBuddy(database: URL, launched: Date, now: Date = Date()) throws -> DesktopTaskSnapshot {
        guard LocalLogFileStamp(database, owned: true) != nil else { throw Failure.unavailable }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let standalone = ["-wal","-shm","-journal"].allSatisfy { !FileManager.default.fileExists(atPath: database.path + $0) }
        let path = standalone ? database.absoluteString + "?immutable=1" : database.path
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            throw Failure.unavailable
        }
        sqlite3_busy_timeout(db, 120)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let query = """
            SELECT id, coalesce(nullif(custom_title,''),title), status, created_at,
                coalesce(last_activity_at,updated_at), model, thought_level
            FROM sessions WHERE deleted_at IS NULL ORDER BY coalesce(last_activity_at,updated_at) DESC LIMIT 256
            """
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { throw Failure.invalidSnapshot }
        var rows: [DesktopTaskObservation] = []
        while !Task.isCancelled {
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return .init(rows: rows)
            case SQLITE_BUSY, SQLITE_LOCKED: throw Failure.busy
            case SQLITE_ROW: break
            default: throw Failure.invalidSnapshot
            }
            func text(_ column: Int32) -> String? {
                guard sqlite3_column_bytes(statement, column) <= 4096, let p = sqlite3_column_text(statement, column) else { return nil }
                return String(String(cString: p).prefix(180))
            }
            let updated = Date(timeIntervalSince1970: Double(sqlite3_column_int64(statement, 4)) / 1000)
            guard let id = text(0), UUID(uuidString: id) != nil, updated >= launched, updated <= now.addingTimeInterval(5) else { continue }
            let phase: DesktopTaskObservation.Phase
            switch text(2) {
            case "running", "processing", "in_progress": phase = .running
            case "waiting_for_input", "waiting_input": phase = .needsInput
            case "waiting_for_approval", "pending_approval": phase = .needsApproval
            case "completed": phase = .succeeded
            case "failed", "error": phase = .failed
            case "cancelled", "canceled", "interrupted", "stopped": phase = .interrupted
            default: continue
            }
            if phase.isActive && now.timeIntervalSince(updated) > 1800 { continue }
            let created = Date(timeIntervalSince1970: Double(sqlite3_column_int64(statement, 3)) / 1000)
            let start = (launched...updated).contains(created) ? created : updated
            rows.append(.init(id: id, title: text(1), phase: phase, started: start, updated: updated,
                              executionModel: .init(text(5), text(6))))
        }
        throw CancellationError()
    }
}
