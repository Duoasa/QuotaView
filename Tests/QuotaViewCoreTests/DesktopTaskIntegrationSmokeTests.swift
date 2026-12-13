import Foundation
import SQLite3
import XCTest
import os
@testable import QuotaView
import QuotaViewCore

final class DesktopTaskIntegrationSmokeTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("qv-desktop-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func orcaJSON(state: String, outcome: String? = nil, timestamp: Double, truncated: Bool = false) throws -> Data {
        var main = ["state": state]
        main["outcome"] = outcome
        let agent: [String: Any] = ["orcaSessionId": "same", "paneKey": "pane", "address": "term_fixture",
            "state": state, "mainAgent": main, "stateStartedAt": timestamp, "updatedAt": timestamp,
            "conversationName": "Build tests", "prompt": "private fixture", "toolInput": "private fixture"]
        let trees: [[String: Any]] = [["hostId": "local", "agents": [agent]], ["hostId": "ssh", "agents": [agent]]]
        return try JSONSerialization.data(withJSONObject: ["ok": true, "result": ["worktrees": trees, "truncated": truncated]])
    }

    @MainActor private func eventually(timeout: TimeInterval = 2, _ check: () -> Bool) async -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while ProcessInfo.processInfo.systemUptime < deadline {
            if check() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    func testOrcaLocalStatesAndUnconfirmedOutcome() throws {
        for (state, outcome, phase): (String, String?, DesktopTaskObservation.Phase) in [
            ("working", nil, .running), ("blocked", nil, .needsInput), ("waiting", nil, .needsInput),
            ("done", "failure", .failed), ("done", "success", .succeeded), ("done", "cancellation", .interrupted),
            ("done", "unconfirmed", .unknownEnd), ("done", nil, .unknownEnd)] {
            let snapshot = try DesktopTaskReader.decodeOrca(orcaJSON(state: state, outcome: outcome, timestamp: 123_000, truncated: true))
            XCTAssertFalse(snapshot.complete)
            XCTAssertEqual(snapshot.rows, [.init(id: "session:same", title: "Build tests", phase: phase,
                started: Date(timeIntervalSince1970: 123), updated: Date(timeIntervalSince1970: 123), terminal: "term_fixture")])
        }
        XCTAssertThrowsError(try DesktopTaskReader.decodeOrca(Data("{}".utf8)))
    }

    @MainActor func testOrcaToIslandWaitResumeFailAndDisable() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("status.json")
        let model = IslandLiveStore()
        let runtime = DesktopTaskRuntime(provider: .orca, model: model) { _, _ in
            try DesktopTaskReader.decodeOrca(Data(contentsOf: file))
        }
        defer { runtime.setEnabled(false) }
        // An old terminal record remains listed in Orca after a restart.
        try orcaJSON(state: "done", outcome: "success", timestamp: 1000).write(to: file)
        runtime.setEnabled(true)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.tasks.isEmpty)
        let base = Date().timeIntervalSince1970 * 1000
        for (i, state) in ["working", "blocked", "working", "done"].enumerated() {
            try orcaJSON(state: state, outcome: state == "done" ? "failure" : nil, timestamp: base + Double(i)).write(to: file, options: .atomic)
            runtime.retry()
            let expected: IslandTaskStatus = state == "done" ? .failed : state == "blocked" ? .waiting : .thinking
            let changed = await eventually { model.tasks.count == 1 && model.tasks[0].status == expected }
            XCTAssertTrue(changed, state)
            let card = try XCTUnwrap(model.tasks.first)
            XCTAssertEqual(model.provider(for: card.key), .orca)
            XCTAssertEqual(card.title, "Build tests")
            XCTAssertEqual(card.nativeConversation?.url?.absoluteString, "quotaview-orca://terminal/same/term_fixture")
        }
        runtime.setEnabled(false)
        XCTAssertTrue(model.tasks.isEmpty)
        XCTAssertNil(IslandConversationTarget.orcaTerminal(session: "../wrong", handle: "term_fixture").url)
    }

    private func execute(_ db: OpaquePointer?, _ sql: String) throws {
        if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
            throw NSError(domain: "SQLiteFixture", code: Int(sqlite3_errcode(db)),
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    @MainActor func testT3WALToIslandIncludesShortRunsAndRunScopedRequests() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("statev2.sqlite")
        try "env-1".write(to: root.appendingPathComponent("environment-id"), atomically: true, encoding: .utf8)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        try execute(db, """
            PRAGMA journal_mode=WAL;
            CREATE TABLE orchestration_v2_projection_threads(thread_id TEXT PRIMARY KEY,title TEXT,deleted_at TEXT,archived_at TEXT);
            CREATE TABLE orchestration_v2_projection_runs(run_id TEXT PRIMARY KEY,thread_id TEXT,status TEXT,requested_at TEXT,completed_at TEXT);
            CREATE TABLE orchestration_v2_projection_runtime_requests(runtime_request_id TEXT,thread_id TEXT,node_id TEXT,status TEXT,kind TEXT,created_at TEXT);
            CREATE TABLE orchestration_v2_projection_nodes(node_id TEXT PRIMARY KEY,run_id TEXT);
            INSERT INTO orchestration_v2_projection_threads VALUES('thread-1','Release tests',NULL,NULL);
            INSERT INTO orchestration_v2_projection_runs VALUES('history','thread-1','completed','2001-01-01','2001-01-02');
            INSERT INTO orchestration_v2_projection_runs VALUES('same','thread-1','running','2026-11-30',NULL);
            INSERT INTO orchestration_v2_projection_nodes VALUES('old-node','history'),('node','same');
            INSERT INTO orchestration_v2_projection_runtime_requests VALUES('foreign','thread-1','old-node','pending','command','2001-01-01');
            """)
        let model = IslandLiveStore()
        let unavailable = root.appendingPathComponent("offline")
        let runtime = DesktopTaskRuntime(provider: .t3Code, model: model, t3Database: file) { cursor, tracking in
            if FileManager.default.fileExists(atPath: unavailable.path) { throw DesktopTaskReader.Failure.unavailable }
            return try DesktopTaskReader.t3(database: file, cursor: cursor, tracking: tracking)
        }
        defer { runtime.setEnabled(false) }
        runtime.setEnabled(true)
        let started = await eventually { model.tasks.count == 1 && model.tasks[0].status == .thinking }
        XCTAssertTrue(started)
        let card = try XCTUnwrap(model.tasks.first)
        XCTAssertEqual(model.provider(for: card.key), .t3Code)
        XCTAssertEqual(card.nativeConversation?.url?.absoluteString, "t3code://threads/env-1/thread-1")
        let thread = UUID().uuidString, turn = UUID().uuidString
        try execute(db, """
            CREATE TABLE orchestration_v2_projection_run_attempts(run_id TEXT,attempt_id TEXT,root_node_id TEXT,thread_id TEXT,provider_thread_id TEXT,attempt_ordinal INTEGER);
            CREATE TABLE orchestration_v2_projection_provider_turns(run_attempt_id TEXT,node_id TEXT,thread_id TEXT,provider_thread_id TEXT,ordinal INTEGER,status TEXT,payload_json TEXT);
            CREATE TABLE orchestration_v2_projection_provider_threads(provider_thread_id TEXT,thread_id TEXT,driver TEXT,payload_json TEXT);
            INSERT INTO orchestration_v2_projection_run_attempts VALUES('same','attempt','node','thread-1','provider-thread',1);
            INSERT INTO orchestration_v2_projection_provider_threads VALUES('provider-thread','thread-1','codex','{"nativeThreadRef":{"driver":"codex","strength":"strong","nativeId":"\(thread)"}}');
            INSERT INTO orchestration_v2_projection_provider_turns VALUES('attempt','node','thread-1','provider-thread',1,'running','{"nativeTurnRef":{"driver":"codex","strength":"strong","nativeId":"\(turn)"}}');
            """)
        try execute(db, """
            ALTER TABLE orchestration_v2_projection_runs ADD COLUMN payload_json TEXT;
            UPDATE orchestration_v2_projection_runs SET payload_json='{"modelSelection":{"model":"host-model","options":{"reasoningEffort":"low"}}}' WHERE run_id='same';
            """)
        XCTAssertEqual(try DesktopTaskReader.t3(database: file, cursor: nil, tracking: []).rows.first?.executionModel, .init("host-model", "low"))
        try execute(db, """
            UPDATE orchestration_v2_projection_runs SET payload_json='{"modelSelection":{"model":"host-model","options":[{"id":"reasoningEffort","value":"medium"}]}}' WHERE run_id='same';
            """)
        let projected = try DesktopTaskReader.t3(database: file, cursor: nil, tracking: [])
        XCTAssertEqual(projected.rows.first?.executor, DesktopExecutorTurn(codexThread: thread, turn: turn))
        XCTAssertEqual(projected.rows.first?.executorRunning, true)
        XCTAssertEqual(projected.rows.first?.executionModel, .init("host-model", "medium"))
        try execute(db, "UPDATE orchestration_v2_projection_provider_turns SET payload_json=json_set(payload_json,'$.nativeTurnRef.strength','weak')")
        XCTAssertNil(try DesktopTaskReader.t3(database: file, cursor: nil, tracking: []).rows.first?.executor)
        try execute(db, "INSERT INTO orchestration_v2_projection_runtime_requests VALUES('own','thread-1','node','pending','user_input','2026-11-30')")
        let waiting = await eventually { model.tasks.first?.status == .waiting }
        XCTAssertTrue(waiting)
        try Data().write(to: unavailable)
        runtime.retry()
        let disconnected = await eventually { runtime.status == .unavailable && model.tasks.isEmpty }
        XCTAssertTrue(disconnected)
        try execute(db, """
            UPDATE orchestration_v2_projection_runs SET status='interrupted', completed_at=strftime('%Y-%m-%dT%H:%M:%fZ','now') WHERE run_id='same';
            INSERT INTO orchestration_v2_projection_runs(run_id,thread_id,status,requested_at,completed_at) VALUES('short','thread-1','completed','2026-11-30',strftime('%Y-%m-%dT%H:%M:%fZ','now'));
            """)
        try FileManager.default.removeItem(at: unavailable)
        runtime.retry()
        let ended = await eventually { Set(model.tasks.map(\.status)) == [.cancelled, .completed] }
        XCTAssertTrue(ended)
        runtime.setEnabled(false)
        XCTAssertTrue(model.tasks.isEmpty)
        XCTAssertNil(IslandConversationTarget.t3Code(environment: "../other", thread: "thread-1").url)
    }

    func testT3ReadsCheckpointedWALWithoutCreatingSidecars() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("statev2.sqlite")
        // macOS can retain empty sidecars after closing. Isolate the checkpointed main file.
        let original = root.appendingPathComponent("writer.sqlite")
        do {
            var writer: OpaquePointer?
            XCTAssertEqual(sqlite3_open(original.path, &writer), SQLITE_OK)
            defer { XCTAssertEqual(sqlite3_close(writer), SQLITE_OK) }
            try execute(writer, """
                PRAGMA journal_mode=WAL;
                CREATE TABLE orchestration_v2_projection_threads(thread_id TEXT PRIMARY KEY,title TEXT,deleted_at TEXT,archived_at TEXT);
                CREATE TABLE orchestration_v2_projection_runs(run_id TEXT PRIMARY KEY,thread_id TEXT,status TEXT,requested_at TEXT,completed_at TEXT);
                CREATE TABLE orchestration_v2_projection_runtime_requests(runtime_request_id TEXT,thread_id TEXT,node_id TEXT,status TEXT,kind TEXT,created_at TEXT);
                CREATE TABLE orchestration_v2_projection_nodes(node_id TEXT PRIMARY KEY,run_id TEXT);
                INSERT INTO orchestration_v2_projection_threads VALUES('thread','Closed',NULL,NULL);
                INSERT INTO orchestration_v2_projection_runs VALUES('run','thread','completed','2026-11-30','2026-11-30');
                PRAGMA wal_checkpoint(TRUNCATE);
                """)
        }
        try FileManager.default.copyItem(at: original, to: file)
        let sidecars = ["-wal", "-shm", "-journal"].map { file.path + $0 }
        XCTAssertFalse(sidecars.contains(where: FileManager.default.fileExists(atPath:)))
        let snapshot = try DesktopTaskReader.t3(database: file, cursor: nil, tracking: ["run"])
        XCTAssertEqual(snapshot.rows.first?.phase, .succeeded)
        XCTAssertFalse(sidecars.contains(where: FileManager.default.fileExists(atPath:)))
    }

    @MainActor func testT3RetainsCommittedStatusDuringWriterLockAndReopensReplacement() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("statev2.sqlite")
        let replacement = root.appendingPathComponent("replacement.sqlite")
        func populate(_ db: OpaquePointer?, title: String) throws {
            try execute(db, """
                CREATE TABLE orchestration_v2_projection_threads(thread_id TEXT PRIMARY KEY,title TEXT,deleted_at TEXT,archived_at TEXT);
                CREATE TABLE orchestration_v2_projection_runs(run_id TEXT PRIMARY KEY,thread_id TEXT,status TEXT,requested_at TEXT,completed_at TEXT);
                CREATE TABLE orchestration_v2_projection_runtime_requests(runtime_request_id TEXT,thread_id TEXT,node_id TEXT,status TEXT,kind TEXT,created_at TEXT);
                CREATE TABLE orchestration_v2_projection_nodes(node_id TEXT PRIMARY KEY,run_id TEXT);
                INSERT INTO orchestration_v2_projection_threads VALUES('thread','\(title)',NULL,NULL);
                INSERT INTO orchestration_v2_projection_runs VALUES('\(title)','thread','running','2026-11-30',NULL);
                """)
        }
        let model = IslandLiveStore()
        let runtime = DesktopTaskRuntime(provider: .t3Code, model: model, t3Database: file)
        runtime.setEnabled(true)
        defer { runtime.setEnabled(false) }
        let missing = await eventually { runtime.status == .unavailable }
        XCTAssertTrue(missing)
        var writer: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &writer), SQLITE_OK)
        defer { if let writer { sqlite3_close(writer) } }
        try execute(writer, "PRAGMA journal_mode=PERSIST")
        try populate(writer, title: "Original")
        let visible = await eventually { model.tasks.first?.title == "Original" }
        XCTAssertTrue(visible)
        try execute(writer, "BEGIN EXCLUSIVE; UPDATE orchestration_v2_projection_runs SET status='failed'")
        runtime.retry()
        try await Task.sleep(for: .milliseconds(430))
        XCTAssertEqual(runtime.status, .connected)
        XCTAssertEqual(model.tasks.first?.status, .thinking)
        try execute(writer, "ROLLBACK")
        try execute(writer, "PRAGMA journal_mode=WAL; UPDATE orchestration_v2_projection_runs SET status='completed', completed_at=strftime('%Y-%m-%dT%H:%M:%fZ','now')")
        let ended = await eventually { model.tasks.first?.status == .completed }
        XCTAssertTrue(ended)
        XCTAssertEqual(sqlite3_close(writer), SQLITE_OK)
        writer = nil
        var other: OpaquePointer?
        XCTAssertEqual(sqlite3_open(replacement.path, &other), SQLITE_OK)
        try populate(other, title: "Replacement")
        XCTAssertEqual(sqlite3_close(other), SQLITE_OK)
        XCTAssertEqual(rename(replacement.path, file.path), 0)
        let reopened = await eventually { model.tasks.contains { $0.title == "Replacement" && $0.status == .thinking } }
        XCTAssertTrue(reopened)

        var lockOwner: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &lockOwner), SQLITE_OK)
        defer { sqlite3_close(lockOwner) }
        try execute(lockOwner, "BEGIN EXCLUSIVE")
        runtime.retry()
        let expired = await eventually(timeout: 23) { runtime.status == .unavailable }
        XCTAssertTrue(expired)
        try execute(lockOwner, "ROLLBACK")
        let recovered = await eventually(timeout: 7) { runtime.status == .connected }
        XCTAssertTrue(recovered)
    }

    @MainActor func testT3CoalescesBurstWritesAndStopsObservingWhenDisabled() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("statev2.sqlite")
        var writer: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &writer), SQLITE_OK)
        defer { sqlite3_close(writer) }
        try execute(writer, "PRAGMA journal_mode=WAL; CREATE TABLE seq(n); INSERT INTO seq VALUES(0)")
        let wal = URL(fileURLWithPath: file.path + "-wal")
        let reads = OSAllocatedUnfairLock(initialState: (count: 0, stamp: LocalLogFileStamp?.none))
        let runtime = DesktopTaskRuntime(provider: .t3Code, model: IslandLiveStore(), t3Database: file) { _, _ in
            let stamp = LocalLogFileStamp(wal)
            reads.withLock { $0.count += 1; $0.stamp = stamp }
            return .init(rows: [])
        }
        // File notifications can arrive after a fixed sleep on a busy runner.
        // Wait for a snapshot of the final WAL write before testing unrelated events.
        func waitForWrite() async throws {
            let expected = try XCTUnwrap(LocalLogFileStamp(wal))
            let observed = await eventually { reads.withLock { $0.stamp == expected } }
            XCTAssertTrue(observed, "The reader did not observe the committed WAL state")
        }
        runtime.setEnabled(true)
        defer { runtime.setEnabled(false) }
        let initial = await eventually { reads.withLock { $0.count } > 0 }
        XCTAssertTrue(initial)
        try await Task.sleep(for: .milliseconds(150))
        let beforeSingle = reads.withLock { $0.count }
        for count in 1...5 {
            try execute(writer, "UPDATE seq SET n=n+1")
            try await waitForWrite()
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(reads.withLock { $0.count }, beforeSingle + count)
        }
        let beforeBurst = reads.withLock { $0.count }
        let started = ProcessInfo.processInfo.systemUptime
        for _ in 0..<40 {
            try execute(writer, "UPDATE seq SET n=n+1")
            try await Task.sleep(for: .milliseconds(3))
        }
        let burstDuration = ProcessInfo.processInfo.systemUptime - started
        try await waitForWrite()
        try await Task.sleep(for: .milliseconds(200))
        let total = reads.withLock { $0.count }
        XCTAssertGreaterThan(total, beforeBurst)
        XCTAssertLessThanOrEqual(total - beforeBurst, Int(burstDuration / 0.75) + 4)
        try Data().write(to: root.appendingPathComponent("unrelated"), options: .atomic)
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertEqual(reads.withLock { $0.count }, total)
        runtime.setEnabled(false)
        try execute(writer, "UPDATE seq SET n=n+1")
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertEqual(reads.withLock { $0.count }, total)
    }

    @MainActor func testDisablingOneSourceRejectsItsInFlightResult() async throws {
        let model = IslandLiveStore()
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let returned = DispatchSemaphore(value: 0)
        let now = Date()
        let row = DesktopTaskObservation(id: "same", title: "Fixture", phase: .running, started: now, updated: now)
        let t3 = DesktopTaskRuntime(provider: .t3Code, model: model) { _, _ in .init(rows: [row]) }
        let orca = DesktopTaskRuntime(provider: .orca, model: model) { _, _ in
            entered.signal()
            _ = release.wait(timeout: .now() + 3)
            returned.signal()
            return .init(rows: [row])
        }
        defer { release.signal(); orca.setEnabled(false); t3.setEnabled(false) }
        t3.setEnabled(true)
        orca.setEnabled(true)
        let inFlight = await eventually { entered.wait(timeout: .now()) == .success }
        XCTAssertTrue(inFlight)
        orca.setEnabled(false)
        release.signal()
        let finished = await eventually { returned.wait(timeout: .now()) == .success }
        XCTAssertTrue(finished)
        let admitted = await eventually { model.tasks.count == 1 && model.provider(for: model.tasks[0].key) == .t3Code }
        XCTAssertTrue(admitted)
        XCTAssertEqual(orca.status, .waiting)
    }

    @MainActor func testSingleHostCardInBothArrivalOrdersAndAfterCompletion() throws {
        for provider: IslandAgentProvider in [.orca, .t3Code] {
            for nativeFirst in [true, false] {
                let model = IslandLiveStore()
                let executor = try XCTUnwrap(DesktopExecutorTurn(codexThread: UUID().uuidString, turn: UUID().uuidString))
                let row = DesktopTaskObservation(id: "host", title: "Hello", phase: .running, started: Date(),
                    updated: Date(), executor: executor, executorRunning: true)
                func nativeStart(_ turn: String) {
                    model.receiveLegacy(.init(event: .userPromptSubmit, sessionHash: executor.sessionHash, turnHash: turn, source: .hook))
                    model.setTitle("Hello", for: executor.sessionHash, source: .threadTitle)
                }
                func display(_ privacy: Bool = false) -> CodexMultitaskDisplay {
                    model.display(english: true, remaining: nil, enabled: true, privacy: privacy)
                }
                if nativeFirst { nativeStart(executor.turnHash) }
                var peakCount = 0
                model.onChange = { peakCount = max(peakCount, display().state.tasks.count) }
                model.startDesktopTask(row, provider: provider, key: "host", turn: "run")
                let host = try XCTUnwrap(model.tasks.first { $0.key == "host" })
                XCTAssertEqual(display().sessionMetadata[host.id]?.subagents.map(\.title), ["Codex"])
                if !nativeFirst { nativeStart(executor.turnHash) }
                XCTAssertEqual(peakCount, 1)
                model.onChange = nil
                XCTAssertEqual(display().state.tasks.map(\.provider), [provider])
                XCTAssertEqual(display().state.selectedID, host.id)
                XCTAssertEqual(display(true).sessionMetadata[host.id]?.subagents.count, 0)
                model.receiveLegacy(.init(event: .permissionRequest, sessionHash: executor.sessionHash, turnHash: executor.turnHash,
                    source: .hook, waitReason: .approval, toolCallHash: "call"))
                let request = try XCTUnwrap(display().taskDetails[host.id]?.confirmation)
                XCTAssertEqual(request.sourceTaskID, model.tasks.first { $0.key == executor.sessionHash }?.id)
                XCTAssertEqual(request.provider, .codex)
                XCTAssertTrue(display().activeRequestIDs.contains(request.id))
                model.receiveLegacy(.init(event: .stop, sessionHash: "host", turnHash: "run", source: .hook))
                XCTAssertNil(display().taskDetails[host.id]?.confirmation)
                XCTAssertFalse(display().activeRequestIDs.contains(request.id))
                XCTAssertEqual(display().state.tasks.first?.renderState.visualState, .completed)
                model.receiveLegacy(.init(event: .stop, sessionHash: executor.sessionHash, turnHash: executor.turnHash, source: .hook))
                XCTAssertEqual(display().state.tasks.map(\.provider), [provider])
                XCTAssertEqual(display().sessionMetadata[host.id]?.subagents.count, 0)
                model.archiveFromIsland(host.id)
                XCTAssertTrue(display().state.tasks.isEmpty)
                nativeStart("next-standalone-turn")
                XCTAssertEqual(display().state.tasks.map(\.provider), [.codex])
            }
        }
    }

    @MainActor func testSameTitleAmbiguousClaimsAndDisabledHost() throws {
        let model = IslandLiveStore()
        let executor = try XCTUnwrap(DesktopExecutorTurn(codexThread: UUID().uuidString, turn: UUID().uuidString))
        let row = DesktopTaskObservation(id: "host", title: "Hello", phase: .running, started: Date(), updated: Date(),
                                         executor: executor, executorRunning: true)
        func providers() -> [IslandAgentProvider] {
            model.display(english: true, remaining: nil, enabled: true, privacy: false).state.tasks.map(\.provider)
        }
        model.startDesktopTask(row, provider: .orca, key: "orca", turn: "run-a")
        model.startDesktopTask(row, provider: .t3Code, key: "t3", turn: "run-b")
        model.receiveLegacy(.init(event: .userPromptSubmit, sessionHash: executor.sessionHash, turnHash: executor.turnHash, source: .hook))
        XCTAssertEqual(providers(), [.orca, .t3Code, .codex])
        model.setProviderEnabled(.orca, enabled: false)
        XCTAssertEqual(providers(), [.t3Code])
        model.receiveLegacy(.init(event: .userPromptSubmit, sessionHash: "another-session", turnHash: executor.turnHash, source: .hook))
        model.setTitle("Hello", for: "another-session", source: .threadTitle)
        XCTAssertEqual(providers(), [.t3Code, .codex])
        model.setProviderEnabled(.t3Code, enabled: false)
        XCTAssertEqual(providers(), [.codex, .codex])
    }

    func testOrcaJournalRequiresCurrentEpochAcceptedHeadAndProvenThread() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("journal.db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let thread = UUID().uuidString, turn = UUID().uuidString
        try execute(db, """
            CREATE TABLE journal_chat_state(session_id TEXT,epoch TEXT);
            CREATE TABLE agent_session_records(session_id TEXT,record_json TEXT);
            CREATE TABLE journal_submission_attempts(session_id TEXT,epoch TEXT,current INTEGER,submitted_at INTEGER,
              attempt_sequence INTEGER,ordinal INTEGER,dispatch_state TEXT,codex_thread_id TEXT,codex_turn_id TEXT);
            INSERT INTO journal_chat_state VALUES('same','current');
            INSERT INTO agent_session_records VALUES('same','{"lease":{"provenHandleLinkId":"proven"},"providerHandleChain":[{"linkId":"proven","handle":{"provider":"codex","threadId":"\(thread)"}}]}');
            INSERT INTO journal_submission_attempts VALUES('same','current',1,10,2,1,'accepted','\(thread)','\(turn)');
            INSERT INTO journal_submission_attempts VALUES('same','prior',1,99,3,2,'accepted','other','other');
            """)
        func read() throws -> DesktopTaskObservation {
            var rows = try DesktopTaskReader.decodeOrca(orcaJSON(state: "working", timestamp: 123)).rows
            DesktopTaskReader.attachOrcaExecutors(to: &rows, database: file)
            return try XCTUnwrap(rows.first)
        }
        XCTAssertEqual(try read().executor, DesktopExecutorTurn(codexThread: thread, turn: turn))
        XCTAssertTrue(try read().executorRunning)
        try execute(db, """
            ALTER TABLE journal_submission_attempts ADD COLUMN payload_json TEXT;
            UPDATE journal_submission_attempts SET payload_json='{"options":{"model":"orca-model","effort":"high"}}' WHERE epoch='current';
            """)
        XCTAssertEqual(try read().executionModel, .init("orca-model", "high"))
        try execute(db, "INSERT INTO journal_submission_attempts VALUES('same','current',1,11,3,2,'pending',NULL,NULL,NULL)")
        XCTAssertNil(try read().executor)
        try execute(db, "UPDATE journal_submission_attempts SET dispatch_state='accepted',codex_thread_id='\(UUID().uuidString)',codex_turn_id='\(turn)' WHERE submitted_at=11")
        XCTAssertNil(try read().executor)
    }

    @MainActor func testHostShowsLatestActiveChildModelAndRetainsCompletedTurn() throws {
        for provider: IslandAgentProvider in [.orca, .t3Code] {
            let store = IslandLiveStore()
            let thread = UUID().uuidString
            let executor = try XCTUnwrap(DesktopExecutorTurn(codexThread: thread, turn: UUID().uuidString))
            let start = Date(timeIntervalSince1970: 100)
            let host = DesktopTaskObservation(id: "host", title: "Hello", phase: .running, started: start, updated: start,
                executor: executor, executorRunning: true, executionModel: .init("host-selected"))
            store.startDesktopTask(host, provider: provider, key: "host", turn: "host-turn")
            let hostID = try XCTUnwrap(store.tasks.first?.id)
            func metadata(privacy: Bool = false, options: IslandTaskCardOptions = .init()) -> IslandSessionMetadata? {
                store.display(english: true, remaining: nil, enabled: true, privacy: privacy, cardOptions: options).sessionMetadata[hostID]
            }
            func report(_ key: String, _ turn: String, _ model: String, _ effort: String) throws {
                let data = try JSONSerialization.data(withJSONObject: ["type": "metadata", "model": model, "effort": effort])
                store.receiveLocalContent(.init(publicSessionHash: key, turnHash: turn, data: data, occurredAt: start))
            }
            func child(_ id: String, _ delay: Double, _ name: String, _ effort: String) throws -> String {
                let identity = try XCTUnwrap(CodexActivitySubagentIdentity(threadID: id, parentThreadID: thread))
                store.receiveSubagentIdentity(identity)
                store.receiveSubagentActivity(.init(event: .userPromptSubmit, sessionHash: identity.sessionHash, turnHash: id,
                    source: .localRollout, occurredAt: start.addingTimeInterval(delay)))
                try report(identity.sessionHash, id, name, effort)
                return identity.sessionHash
            }
            XCTAssertEqual(metadata()?.modelTitle, "host-selected")
            store.receiveLegacy(.init(event: .userPromptSubmit, sessionHash: executor.sessionHash, turnHash: executor.turnHash, source: .hook, occurredAt: start))
            try report(executor.sessionHash, executor.turnHash, "gpt-6.2-astra", "high")
            XCTAssertEqual(metadata()?.modelTitle, "6.2 Astra · High")
            XCTAssertEqual(metadata()?.subagents.first?.model, "6.2 Astra · High")
            let older = try child("first", 1, "first-model", "low")
            let newer = try child("second", 2, "second-model", "medium")
            try report(older, "first", "first-model", "high")
            XCTAssertEqual(metadata()?.modelTitle, "second-model · Medium")
            XCTAssertEqual(metadata()?.subagents.count, 3)
            XCTAssertEqual(metadata(privacy: true)?.reasoningEffort, "")
            var options = IslandTaskCardOptions(); options.model = false
            XCTAssertEqual(metadata(options: options)?.modelTitle, "")
            store.receiveSubagentActivity(.init(event: .stop, sessionHash: newer, turnHash: "second", source: .localRollout, occurredAt: start.addingTimeInterval(3)))
            XCTAssertEqual(metadata()?.modelTitle, "first-model · High")
            store.receiveSubagentActivity(.init(event: .stop, sessionHash: older, turnHash: "first", source: .localRollout, occurredAt: start.addingTimeInterval(4)))
            XCTAssertEqual(metadata()?.modelTitle, "6.2 Astra · High")
            store.receiveLegacy(.init(event: .stop, sessionHash: "host", turnHash: "host-turn", source: .hook, occurredAt: start.addingTimeInterval(5)))
            store.receiveLegacy(.init(event: .userPromptSubmit, sessionHash: executor.sessionHash, turnHash: "another-turn", source: .hook))
            try report(executor.sessionHash, "another-turn", "unrelated", "low")
            XCTAssertEqual(metadata()?.modelTitle, "second-model · Medium")
            XCTAssertEqual(metadata()?.subagents.count, 0)
        }
    }

    func testOrcaJumpResolvesRecreatedPaneOnlyForSameSession() throws {
        var snapshot = try DesktopTaskReader.decodeOrca(orcaJSON(state: "working", timestamp: 123))
        XCTAssertEqual(DesktopTaskReader.terminalHandle(for: "same", original: "term_old", in: snapshot), "term_fixture")
        XCTAssertNil(DesktopTaskReader.terminalHandle(for: "another-session", original: "term_fixture", in: snapshot))
        snapshot.complete = false
        XCTAssertNil(DesktopTaskReader.terminalHandle(for: "same", original: "term_old", in: snapshot))
        XCTAssertEqual(DesktopTaskReader.terminalHandle(for: "same", original: "term_fixture", in: snapshot), "term_fixture")
        snapshot.complete = true
        snapshot.rows.append(.init(id: "session:other", title: nil, phase: .running, started: Date(),
                                   updated: Date(), terminal: "term_fixture"))
        XCTAssertNil(DesktopTaskReader.terminalHandle(for: "same", original: "term_fixture", in: snapshot))
    }

    // Opt-in, read-only contract check on the installed clients. Never emits titles or identifiers.
    func testInstalledDesktopSourcesWhenRequested() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["QV_VERIFY_DESKTOP_TASK_SOURCES"] == "1")
        _ = try DesktopTaskReader.orca(URL(fileURLWithPath: "/Applications/Orca.app/Contents/Resources/bin/orca"))
        let db = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3/userdata/statev2.sqlite")
        let snapshot = try DesktopTaskReader.t3(database: db, cursor: nil, tracking: [])
        XCTAssertNotNil(snapshot.cursor)
    }
}
