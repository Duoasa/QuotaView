import Foundation
import SQLite3
import XCTest
@testable import QuotaView
@testable import QuotaViewCore

@MainActor
final class CodexFirstConnectionTests: XCTestCase {
    func testDaemonLaunchLimitationIsScopedToVerifiedDesktopBuild() {
        XCTAssertTrue(CodexAnswerLaunchState.ignoresDaemonPreference(version: "26.1117.41037", build: "29803"))
        XCTAssertFalse(CodexAnswerLaunchState.ignoresDaemonPreference(version: "26.1117.41037", build: "29804"))
        XCTAssertFalse(CodexAnswerLaunchState.ignoresDaemonPreference(version: nil, build: nil))
    }

    func testSharedLaunchWaitsForUserQuitAndConsumesOneExplicitRequest() {
        var state = CodexAnswerLaunchState.idle
        XCTAssertFalse(state.claimLaunch(eligible: true, desktopRunning: false))
        state = .requested
        XCTAssertFalse(state.claimLaunch(eligible: true, desktopRunning: true))
        XCTAssertEqual(state, .waitingForQuit)
        XCTAssertFalse(state.claimLaunch(eligible: false, desktopRunning: false))
        XCTAssertEqual(state, .idle)
        state = .requested
        XCTAssertFalse(state.claimLaunch(eligible: true, desktopRunning: true))
        XCTAssertTrue(state.claimLaunch(eligible: true, desktopRunning: false))
        XCTAssertFalse(state.claimLaunch(eligible: true, desktopRunning: false))
        state = .opened(123)
        XCTAssertFalse(state.claimLaunch(eligible: true, desktopRunning: false))
    }

    func testSharedServiceUsesDesktopCLIAndSelectedHookDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cli = root.appendingPathComponent("codex-fixture")
        let fixture = """
        #!/bin/sh
        cd "$CODEX_HOME" || exit 1
        echo "$*" >> calls
        case "$*" in
          "app-server daemon start") exit 0 ;;
          "app-server daemon version") cat version ;;
          *) exit 2 ;;
        esac
        """
        try fixture.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        let inspector = CodexActivityEnvironmentInspector(executablePath: cli.path, dataDirectoryURL: root)
        let version = root.appendingPathComponent("version")
        try #"{"appServerVersion":"0.171.0"}"#.write(to: version, atomically: true, encoding: .utf8)
        try inspector.prepareSharedAnswerService()
        let calls = try String(contentsOf: root.appendingPathComponent("calls"), encoding: .utf8)
        XCTAssertEqual(calls.split(separator: "\n"), ["app-server daemon start", "app-server daemon version"])
        try "{}".write(to: version, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try inspector.prepareSharedAnswerService())
    }

    private let hookStates: [CodexActivityConnectionStatus] = [
        .notInstalled, .awaitingTrust, .installedNeedsRestart,
        .awaitingFirstEvent, .connected, .abnormal("Hook setup failed")
    ]

    func testAutomaticCopyDoesNotInheritHookInstallationOrTrustState() {
        for hook in hookStates {
            let waiting = CodexActivityConnectionPresentation(
                connection: .init(localHealth: .waitingForRecords), hookStatus: hook
            )
            XCTAssertEqual(waiting.automaticStatusTitle(.init(language: .simplifiedChinese)),
                           "等待首次任务")
            XCTAssertEqual(waiting.automaticStatusTitle(.init(language: .english)),
                           "Waiting for First Task")
            XCTAssertEqual(waiting.automaticSubtitle(.init(language: .simplifiedChinese)),
                CodexActivityConnectionPresentation(connection: .init(localHealth: .waitingForRecords), hookStatus: .notInstalled)
                    .automaticSubtitle(.init(language: .simplifiedChinese)))

            let connected = CodexActivityConnectionPresentation(
                connection: .init(localHealth: .receiving), hookStatus: hook
            )
            XCTAssertEqual(connected.automaticStatusTitle(.init(language: .simplifiedChinese)),
                           "已收到任务活动")
            XCTAssertEqual(connected.automaticStatusTitle(.init(language: .english)),
                           "Task Activity Received")
            XCTAssertEqual(connected.hookStatus, hook,
                           "Automatic connection must not manufacture Hook trust or connection")

            let disabled = CodexActivityConnectionPresentation(
                connection: .init(localHealth: .disabled), hookStatus: hook
            )
            XCTAssertEqual(disabled.automaticStatusTitle(.init(language: .simplifiedChinese)),
                           "自动读取已禁用")
            XCTAssertEqual(disabled.automaticStatusTitle(.init(language: .english)),
                           "Automatic Reading Disabled")
        }
    }

    func testSetupIslandRequiresExplicitActionAndCannotCoverAConnectedSource() {
        for native in [CodexSharedAppServerConnectionState.disabled, .discovering, .connected] {
            for hook in hookStates {
                let presentation = CodexActivityConnectionPresentation(
                    connection: .init(sharedState: native), hookStatus: hook
                )
                XCTAssertFalse(presentation.showsHookSetupIsland(explicitlyRequested: false),
                               "An unfinished old Hook setup must not request an island on launch")
                if native == .connected || hook == .connected {
                    XCTAssertFalse(presentation.showsHookSetupIsland(explicitlyRequested: true))
                } else {
                    XCTAssertTrue(presentation.showsHookSetupIsland(explicitlyRequested: true))
                }
            }
        }
    }

    func testFreshCodexDirectoryConnectsAndCompletesWithoutAnyHookSetup() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuotaViewFirstConnection-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = makeStore(root: root, localEnabled: true)
        store.startNativeActivityNotifications()
        do {
            try await waitUntil { store.nativeConnectionState == .discovering }
            // Give the live discovery loop time to inspect a missing sessions directory.
            try await Task.sleep(nanoseconds: 200_000_000)
            XCTAssertEqual(store.nativeConnectionState, .discovering)
            XCTAssertNil(store.snapshot)
            XCTAssertEqual(store.presentation, .hidden)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))

            let sessions = root.appendingPathComponent("sessions/2026/09/11")
            try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
            let rollout = sessions.appendingPathComponent("new-task.jsonl")
            let initial = """
            {"type":"session_meta","payload":{"id":"fresh-session","cwd":"/private/test-project","source":"cli"}}
            {"timestamp":"\(timestamp())","type":"event_msg","payload":{"type":"task_started","turn_id":"fresh-turn"}}

            """
            try Data(initial.utf8).write(to: rollout)
            try await waitUntil {
                store.nativeConnectionState == .connected && store.snapshot != nil
            }
            XCTAssertEqual(store.lifecycle, .active)
            XCTAssertNotEqual(store.presentation, .hidden)
            let untrustedHook = CodexActivityConnectionPresentation(
                connection: store.automaticConnection, hookStatus: .awaitingTrust
            )
            XCTAssertFalse(untrustedHook.showsHookSetupIsland(explicitlyRequested: true))

            let handle = try FileHandle(forWritingTo: rollout)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(
                "{\"type\":\"event_msg\",\"payload\":{\"type\":\"task_complete\",\"turn_id\":\"fresh-turn\"}}\n".utf8
            ))
            try handle.close()
            try await waitUntil { store.lifecycle == .completed }
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("hooks.json").path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("config.toml").path))
            await store.stop()
            XCTAssertEqual(store.nativeConnectionState, .disabled)
        } catch {
            await store.stop()
            throw error
        }
    }

    func testDisabledAutomaticClientsFinishDiscoveryWithoutInventingAConnection() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuotaViewDisabledConnection-\(UUID().uuidString)")
        let store = makeStore(root: root, localEnabled: false)
        store.startNativeActivityNotifications()
        do {
            try await waitUntil { store.nativeConnectionState == .disabled }
            XCTAssertNil(store.snapshot)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
            await store.stop()
            store.startNativeActivityNotifications()
            try await waitUntil { store.nativeConnectionState == .disabled }
            await store.stop()
        } catch {
            await store.stop()
            throw error
        }
    }

    func testReadableHistoryAndUnknownEventsAreReadyWithoutShowingActivity() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try writeRollout(root, id: "quiet", lines: [
            ["type": "event_msg", "payload": ["type": "future_optional_event"]]
        ])
        let store = makeStore(root: root, localEnabled: true)
        store.startNativeActivityNotifications()
        try await waitUntil { store.localHealth == .ready }
        XCTAssertNil(store.snapshot)
        XCTAssertEqual(store.presentation, .hidden)
        await store.recheckLocalDiscovery()
        // A recheck can join an in-flight maintenance poll; wait for its health delivery.
        try await waitUntil { store.localHealth == .ready }
        XCTAssertEqual(store.localHealth, .ready)
        XCTAssertNil(store.snapshot)
        await store.stop()
    }

    func testUnfinishedHistoryWaitsForIncrementalActivityAndRecoversTokens() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeRollout(root, id: "old", lines: [
            startRecord("old-turn", timestamp: "2020-01-01T00:00:00Z"), tokenRecord(100, last: 100)
        ])
        let store = makeStore(root: root, localEnabled: true)
        store.startNativeActivityNotifications()
        try await waitUntil { store.localHealth == .ready }
        XCTAssertNil(store.snapshot, "An absent completion is not live evidence")
        await store.recheckLocalDiscovery()
        XCTAssertNil(store.snapshot)
        try append(tokenRecord(150, last: 50), to: file)
        try await waitUntil { store.currentTurnTokenUsage == 150 }
        XCTAssertEqual(store.lifecycle, .active)
        XCTAssertNotEqual(store.presentation, .hidden)
        try append(["type": "event_msg", "payload": ["type": "task_complete", "turn_id": "old-turn"]], to: file)
        try await waitUntil { store.lifecycle == .completed }
        await store.stop()
    }

    func testLateCompletionAndInvalidTimestampsNeverWakeHistoricalTask() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeRollout(root, id: "old", lines: [startRecord("old-turn", timestamp: "not-a-date")])
        let store = makeStore(root: root, localEnabled: true)
        store.startNativeActivityNotifications()
        try await waitUntil { store.localHealth == .ready }
        XCTAssertNil(store.snapshot)
        try append(["type": "event_msg", "payload": ["type": "task_complete", "turn_id": "old-turn"]], to: file)
        try await waitUntil { store.localHealth == .receiving }
        XCTAssertNil(store.snapshot)
        XCTAssertEqual(store.presentation, .hidden)
        await store.stop()
    }

    func testNonemptyStaleDatabaseDoesNotMaskNewTaskAndRecheckDoesNotReplayIt() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let oldFile = try writeRollout(root, id: "old", lines: [])
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("state_5.sqlite").path, &database), SQLITE_OK)
        let escaped = oldFile.path.replacingOccurrences(of: "'", with: "''")
        let sql = "CREATE TABLE threads(id TEXT, rollout_path TEXT, cwd TEXT, archived INTEGER, updated_at_ms INTEGER); INSERT INTO threads VALUES('old','\(escaped)','/private/test',0,1);"
        XCTAssertEqual(sqlite3_exec(database, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(database)
        let databaseBefore = try Data(contentsOf: root.appendingPathComponent("state_5.sqlite"))
        let store = makeStore(root: root, localEnabled: true)
        store.startNativeActivityNotifications()
        try await waitUntil { store.localHealth == .ready }
        try writeRollout(root, id: "new", lines: [startRecord("new-turn", timestamp: timestamp())])
        try await waitUntil { store.snapshot?.sessionHash == CodexActivityPrivacy.hashIdentifier("new") }
        XCTAssertEqual(store.lifecycle, .active)
        let before = store.snapshot
        await store.recheckLocalDiscovery()
        XCTAssertEqual(store.snapshot, before)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("state_5.sqlite")), databaseBefore)
        await store.stop()
    }

    func testDiscoveryRetainsTieOrderAcrossRefreshRemovalAndReset() throws {
        let root = try fixtureRoot()
        let manager = FileManager.default
        defer { try? manager.removeItem(at: root) }
        let folder = root.appendingPathComponent("sessions", isDirectory: true)
        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root, maximumCandidateCount: 2, fileManager: manager)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        for name in ["c", "b", "a"] {
            let file = try writeRollout(root, id: name, lines: [])
            try manager.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        func ids(_ changed: Set<URL> = []) -> [String] {
            discovery.recentCandidates(changedDirectories: changed, days: [], scanHistory: false).map(\.threadID)
        }
        XCTAssertEqual(ids([folder]), ["a", "b"])
        let newer = try writeRollout(root, id: "new", lines: [])
        try manager.setAttributes([.modificationDate: date.addingTimeInterval(1)], ofItemAtPath: newer.path)
        XCTAssertEqual(ids([folder]), ["new", "a"])
        XCTAssertEqual(ids(), ["new", "a"])
        try manager.removeItem(at: newer)
        try manager.removeItem(at: folder.appendingPathComponent("a.jsonl"))
        XCTAssertEqual(ids([folder]), ["b", "c"])
        discovery.reset()
        XCTAssertEqual(ids(), [])
        XCTAssertEqual(ids([folder]), ["b", "c"])
    }

    func testDiscoveryPromotesAChangedFileBeyondPreviousHistoryLimit() throws {
        let root = try fixtureRoot()
        let manager = FileManager.default
        defer { try? manager.removeItem(at: root) }
        let folder = root.appendingPathComponent("sessions", isDirectory: true)
        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root, maximumCandidateCount: 1, fileManager: manager)
        let origin = Date(timeIntervalSince1970: 1_800_000_000)
        for index in 0...1024 {
            let file = try writeRollout(root, id: "rank-\(index)", lines: [])
            try manager.setAttributes([.modificationDate: origin.addingTimeInterval(Double(index))], ofItemAtPath: file.path)
        }
        func first() -> String? {
            discovery.recentCandidates(changedDirectories: [folder], days: [], scanHistory: false).first?.threadID
        }
        XCTAssertEqual(first(), "rank-1024")
        let oldest = folder.appendingPathComponent("rank-0.jsonl")
        try manager.setAttributes([.modificationDate: origin.addingTimeInterval(2000)], ofItemAtPath: oldest.path)
        XCTAssertEqual(first(), "rank-0")
        try manager.removeItem(at: oldest)
        XCTAssertEqual(first(), "rank-1024")
    }

    func testHistoryResumesWithLiveDatesAfterWritesBetweenPages() throws {
        let root = try fixtureRoot()
        let manager = FileManager.default
        defer { try? manager.removeItem(at: root) }
        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root, maximumCandidateCount: 750, fileManager: manager)
        let files = try (0..<750).map { try writeRollout(root, id: "history-\($0)", lines: []) }
        let first = discovery.recentCandidates(days: [])
        XCTAssertFalse(first.isEmpty)
        XCTAssertLessThan(first.count, files.count)

        // Reverse the relative dates of every entry, including unread names in
        // the cursor's last attribute page, and remove an existing file.
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for (index, file) in files.dropLast().enumerated() {
            try manager.setAttributes([.modificationDate: start.addingTimeInterval(-Double(index))], ofItemAtPath: file.path)
        }
        try manager.removeItem(at: files[749])
        let next = discovery.recentCandidates(days: []).map(\.threadID)
        XCTAssertEqual(next, (0..<749).map { "history-\($0)" })
    }

    func testChangedDirectoryPreservesSubsecondOrderAndSkipsNonRolloutEntries() throws {
        let root = try fixtureRoot()
        let manager = FileManager.default
        defer { try? manager.removeItem(at: root) }
        let folder = root.appendingPathComponent("sessions", isDirectory: true)
        let first = try writeRollout(root, id: "a", lines: [])
        let second = try writeRollout(root, id: "会话", lines: [])
        _ = try writeRollout(root, id: ".hidden", lines: [])
        try manager.createDirectory(at: folder.appendingPathComponent("folder.jsonl"), withIntermediateDirectories: false)
        try manager.createSymbolicLink(at: folder.appendingPathComponent("alias.jsonl"), withDestinationURL: first)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        try manager.setAttributes([.modificationDate: date.addingTimeInterval(0.125)], ofItemAtPath: first.path)
        try manager.setAttributes([.modificationDate: date.addingTimeInterval(0.875)], ofItemAtPath: second.path)

        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root, maximumCandidateCount: 24, fileManager: manager)
        func scan() -> [String] {
            discovery.recentCandidates(changedDirectories: [folder], days: [], scanHistory: false).map(\.threadID)
        }
        XCTAssertEqual(scan(), ["会话", "a"])
        try manager.removeItem(at: second)
        XCTAssertEqual(scan(), ["a"])
        XCTAssertTrue(discovery.partialHeaders.isEmpty)
        XCTAssertFalse(discovery.readFailed)
    }

    func testDiscoveryReranksExistingFilesAndDropsMovedDirectory() throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = FileManager.default
        let first = try writeRollout(root, id: "first", lines: [])
        let second = try writeRollout(root, id: "second", lines: [])
        let nested = root.appendingPathComponent("sessions/nested", isDirectory: true)
        try manager.createDirectory(at: nested, withIntermediateDirectories: true)
        let moved = nested.appendingPathComponent("second.jsonl")
        try manager.moveItem(at: second, to: moved)
        try manager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: first.path)
        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root, maximumCandidateCount: 1, fileManager: manager)
        XCTAssertEqual(discovery.recentCandidates().map(\.threadID), ["second"])
        try manager.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: first.path)
        XCTAssertEqual(discovery.recentCandidates().map(\.threadID), ["first"])
        try manager.removeItem(at: first)
        let outside = root.appendingPathComponent("archived", isDirectory: true)
        try manager.moveItem(at: nested, to: outside)
        try manager.createSymbolicLink(at: nested, withDestinationURL: outside)
        let linkedFile = root.appendingPathComponent("sessions/leaf.jsonl")
        try manager.createSymbolicLink(at: linkedFile, withDestinationURL: outside.appendingPathComponent("second.jsonl"))
        XCTAssertTrue(discovery.recentCandidates(changedDirectories: [nested, first.deletingLastPathComponent()], scanHistory: false).isEmpty)
        XCTAssertTrue(discovery.recentCandidates().isEmpty)
        XCTAssertNil(CodexLocalRolloutDiscovery.rolloutStamp(moved, sessionsURL: root.appendingPathComponent("sessions")))
    }

    func testDiscoveryMatchesDatabaseExclusionsThroughAnAlternateHomePath() throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let alias = root.appendingPathComponent("alternate-home", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        let hidden = try writeRollout(root, id: "review", lines: [])
        let visible = try writeRollout(root, id: "visible #1", lines: [])
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let path = hidden.path.replacingOccurrences(of: "'", with: "''")
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE threads(id TEXT, rollout_path TEXT, cwd TEXT, thread_source TEXT, archived INTEGER, updated_at_ms INTEGER);
            INSERT INTO threads VALUES('review','\(path)',NULL,'guardian_review',0,1);
            """, nil, nil, nil), SQLITE_OK)
        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: alias, maximumCandidateCount: 4, fileManager: .default)
        let day = alias.appendingPathComponent("sessions", isDirectory: true)
        for candidates in [discovery.recentCandidates(days: []),
                           discovery.recentCandidates(changedDirectories: [day], days: [], scanHistory: false)] {
            XCTAssertEqual(candidates.map(\.threadID), ["visible #1"])
            XCTAssertEqual(candidates.first?.fileURL.lastPathComponent, visible.lastPathComponent)
        }
    }

    func testHistorySkipsHiddenTreesAndPackagesAndFindsAUnicodeFilename() throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = FileManager.default
        let sessions = root.appendingPathComponent("sessions", isDirectory: true)
        for name in [".hidden", "Hidden.app", "历史 #1"] {
            let folder = sessions.appendingPathComponent(name, isDirectory: true)
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = try writeRollout(root, id: name, lines: [])
            try manager.moveItem(at: file, to: folder.appendingPathComponent("会话 %.jsonl"))
        }
        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root, maximumCandidateCount: 4, fileManager: manager)
        XCTAssertEqual(discovery.recentCandidates(days: []).map(\.threadID), ["历史 #1"])
        discovery.recheck()
        XCTAssertEqual(discovery.recentCandidates(days: []).map(\.threadID), ["历史 #1"])
    }

    func testArchivedRolloutDoesNotPoisonDirectoryHealthOrRecheck() throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let archived = try writeRollout(root, id: "archived", lines: [])
        let active = try writeRollout(root, id: "active", lines: [])
        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root,
            maximumCandidateCount: 24, fileManager: .default)
        XCTAssertEqual(discovery.recentCandidates().count, 2)
        XCTAssertFalse(discovery.readFailed)
        let archiveDirectory = root.appendingPathComponent("archived_sessions")
        try FileManager.default.createDirectory(at: archiveDirectory, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: archived,
            to: archiveDirectory.appendingPathComponent(archived.lastPathComponent))
        for _ in 0..<3 {
            XCTAssertEqual(discovery.recentCandidates().map(\.fileURL), [active])
            XCTAssertFalse(discovery.readFailed, "An archived record is not a directory permission error")
        }
        discovery.recheck()
        XCTAssertEqual(discovery.recentCandidates().map(\.fileURL), [active])
        XCTAssertFalse(discovery.readFailed)
        try FileManager.default.removeItem(at: active)
        XCTAssertTrue(discovery.recentCandidates().isEmpty)
        XCTAssertFalse(discovery.readFailed, "Removing the final record should leave an empty, readable directory")
    }

    func testUnreadableDirectoryAndFileRecoverAfterReadOnlyRecheck() async throws {
        let root = try fixtureRoot()
        let sessions = root.appendingPathComponent("sessions")
        let file = try writeRollout(root, id: "quiet", lines: [])
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sessions.path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: sessions.path)
        let store = makeStore(root: root, localEnabled: true)
        store.startNativeActivityNotifications()
        try await waitUntil { store.localHealth == .unreadable }
        XCTAssertNil(store.snapshot)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sessions.path)
        await store.recheckLocalDiscovery()
        try await waitUntil { store.localHealth == .ready }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        await store.recheckLocalDiscovery()
        try await waitUntil { store.localHealth == .unreadable }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        await store.recheckLocalDiscovery()
        try await waitUntil { store.localHealth == .ready }
        XCTAssertNil(store.snapshot)
        await store.stop()
    }

    func testIncompatibleMetadataIsExplicitAndPartialMetadataCanRecover() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("sessions/unknown.jsonl")
        try Data("{\"type\":\"session_meta\",\"payload\":{\"future_id\":\"unknown\"}}\n".utf8).write(to: file)
        let store = makeStore(root: root, localEnabled: true)
        store.startNativeActivityNotifications()
        try await waitUntil { store.localHealth == .unsupported }
        try Data("{\"type\":\"session_meta\"".utf8).write(to: file)
        await store.recheckLocalDiscovery()
        try await waitUntil { store.localHealth == .waitingForRecords }
        try writeRollout(root, id: "unknown", lines: [])
        await store.recheckLocalDiscovery()
        try await waitUntil { store.localHealth == .ready }
        XCTAssertNil(store.snapshot)
        await store.stop()
    }

    func testHealthCopyRemainsSeparateFromEveryHookState() {
        for hook in hookStates {
            for health in [CodexLocalActivityHealth.checking, .waitingForRecords, .ready,
                           .receiving, .unreadable, .unsupported, .disabled] {
                let model = CodexActivityConnectionPresentation(connection: .init(localHealth: health),
                    hookStatus: hook)
                for language in [AppPreferences.Language.simplifiedChinese, .english] {
                    let copy = AppCopy(language: language)
                    XCTAssertFalse(model.automaticStatusTitle(copy).isEmpty)
                    XCTAssertFalse(model.automaticSubtitle(copy).isEmpty)
                }
                XCTAssertEqual(model.hookStatus, hook)
            }
        }
    }

    func testHookInspectionIsReadOnlyAndUntrustedInstallationCanBeRemoved() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let hooks = root.appendingPathComponent("hooks.json")
        let helper = root.appendingPathComponent("QuotaViewActivityHook")
        let other = ["type": "command", "command": "/usr/bin/true"]
        let installer = CodexActivityHookInstaller(socketURL: root.appendingPathComponent("test.sock"),
            authenticationToken: "isolated-test", hooksURL: hooks, helperURL: helper,
            installedHelperURL: helper)
        let own = ["type": "command", "command": installer.hookCommand]
        try JSONSerialization.data(withJSONObject: ["hooks": ["UserPromptSubmit": [["hooks": [other, own]]]]]).write(to: hooks)
        let domain = "QuotaViewFirstConnection-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let gate = ClassificationGate(entered: expectation(description: "Hook classification in flight"))
        let store = makeStore(root: root, localEnabled: false, sessionKindResolver: { _ in await gate.wait() })
        let runtime = CodexActivityRuntime(preferences: AppPreferences(defaults: defaults),
            defaults: defaults, hookInstaller: installer,
            hookEnvironmentInspector: .init(executablePath: nil), activityStore: store, automaticHookSetupEnabled: false)
        let original = try Data(contentsOf: hooks)
        runtime.refreshConnectionStatus()
        try await waitUntil { runtime.hasCompatibilityHook && runtime.hooksFeatureStatus == .unavailable }
        XCTAssertEqual(try Data(contentsOf: hooks), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: helper.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("config.toml").path))
        let inFlight = Task { await runtime.receiveCompatibilityActivity(.init(source: .liveSocket,
            activity: .init(event: .userPromptSubmit, sessionHash: "in-flight-hook",
                turnHash: "turn", source: .hook))) }
        await fulfillment(of: [gate.entered], timeout: 2)
        runtime.disableCompatibilityHook()
        try await waitUntil { !runtime.isConfiguring && !runtime.hasCompatibilityHook }
        XCTAssertFalse(try installer.hasQuotaViewHandlers())
        await gate.release()
        let inFlightAcknowledged = await inFlight.value
        XCTAssertTrue(inFlightAcknowledged)
        XCTAssertNil(store.snapshot, "An event classified before removal cannot be admitted afterward")
        let late = CodexActivityDelivery(source: .liveSocket, activity: .init(
            event: .userPromptSubmit, sessionHash: "late-hook", turnHash: "late-turn", source: .hook
        ))
        let acknowledged = await runtime.receiveCompatibilityActivity(late)
        XCTAssertTrue(acknowledged, "Removed Hook events must not stay in the retry queue")
        XCTAssertNil(runtime.store.snapshot, "Cached handlers cannot reactivate a removed Hook")
        let remaining = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: hooks)) as? [String: Any])
        let groups = try XCTUnwrap((remaining["hooks"] as? [String: Any])?["UserPromptSubmit"] as? [[String: Any]])
        let commands = groups.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }.compactMap { $0["command"] as? String }
        XCTAssertEqual(commands, ["/usr/bin/true"])
        await runtime.stop()
    }

    func testStoppingAnUnstartedBridgeCannotRemoveAnActiveListener() throws {
        let root = URL(fileURLWithPath: "/tmp/qv-listener-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let socket = root.appendingPathComponent("active.sock")
        let active = CodexActivityUnixBridge(socketURL: socket,
            authenticationToken: "fixture", installationIdentifier: "fixture")
        defer { active.stop() }
        try active.start { _, accepted in accepted(true) }
        let unused = CodexActivityUnixBridge(socketURL: socket,
            authenticationToken: "fixture", installationIdentifier: "fixture")
        unused.stop()
        XCTAssertTrue(FileManager.default.fileExists(atPath: socket.path))
        active.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: socket.path))
    }

    func testCompactionScopeRequiresNativeTrustAndRealCompactionEvidence() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = root.appendingPathComponent("QuotaViewActivityHook")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let codex = root.appendingPathComponent("codex")
        try Data("#!/bin/sh\nif [ \"$1\" = \"--version\" ]; then echo codex-cli-test; else echo 'hooks stable true'; fi\n".utf8).write(to: codex)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: codex.path)
        let hooks = root.appendingPathComponent("hooks.json")
        let installer = CodexActivityHookInstaller(socketURL: root.appendingPathComponent("test.sock"),
            authenticationToken: "fixture-token", hooksURL: hooks, helperURL: helper)
        _ = try installer.install(scope: .compaction)
        let original = try Data(contentsOf: hooks)
        let domain = "QuotaViewCompactionScope-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        for key in ["codexActivity.setup.connectedInstallation", "codexActivity.setup.reviewConfirmedInstallation"] {
            defaults.set(installer.installationIdentifier, forKey: key)
        }
        let preferences = AppPreferences(defaults: defaults)
        preferences.codexActivityIslandEnabled = false
        let store = makeStore(root: root, localEnabled: false, sessionKindResolver: { _ in .user })
        let runtime = CodexActivityRuntime(preferences: preferences, defaults: defaults,
            hookInstaller: installer, hookEnvironmentInspector: .init(executablePath: codex.path), activityStore: store,
            automaticHookSetupEnabled: false)
        runtime.refreshConnectionStatus()
        try await waitUntil { runtime.hooksFeatureStatus == .enabled && runtime.hookOperation == .idle }
        XCTAssertEqual(runtime.compatibilityHookScope, .compaction)
        if case .abnormal = runtime.hookConnectionStatus {}
        else { XCTFail("A fake CLI without native Hooks discovery must not manufacture trust") }
        XCTAssertEqual(try Data(contentsOf: hooks), original, "Inspection must remain read-only")
        let ordinary = await runtime.receiveCompatibilityActivity(.init(source: .liveSocket,
            activity: .init(event: .userPromptSubmit, sessionHash: "fixture-session", source: .hook)))
        XCTAssertTrue(ordinary)
        XCTAssertNotEqual(runtime.hookConnectionStatus, .connected,
                          "An ordinary handler cannot verify compression delivery")
        let compact = await runtime.receiveCompatibilityActivity(.init(source: .liveSocket,
            activity: .init(event: .preCompact, sessionHash: "fixture-session", source: .hook)))
        XCTAssertTrue(compact)
        if case .abnormal = runtime.hookConnectionStatus {}
        else { XCTFail("Authenticated activity cannot replace failed native trust inspection") }
        XCTAssertEqual(store.snapshot?.state, .compactingContext)
        runtime.refreshConnectionStatus()
        try await waitUntil { runtime.hooksFeatureStatus == .enabled && runtime.hookOperation == .idle }
        if case .abnormal = runtime.hookConnectionStatus {}
        else { XCTFail("Native inspection failure must remain visible") }
        await runtime.stop()
    }

    func testCustomDirectoryValidationPersistenceAndSourceReset() async throws {
        let first = try fixtureRoot(), second = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: first); try? FileManager.default.removeItem(at: second) }
        try writeRollout(first, id: "first", lines: [startRecord("old", timestamp: "2020-01-01T00:00:00Z")])
        try writeRollout(second, id: "second", lines: [])
        let domain = "QuotaViewDirectory-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let runtime = CodexActivityRuntime(preferences: AppPreferences(defaults: defaults), defaults: defaults, defaultDataDirectory: first)
        let initial = runtime.dataDirectoryURL
        runtime.selectDataDirectory(first.appendingPathComponent("missing"))
        XCTAssertTrue(runtime.directorySelectionFailed)
        XCTAssertEqual(runtime.dataDirectoryURL, initial)
        runtime.selectDataDirectory(first)
        try await waitUntil { !runtime.isChangingDataDirectory && runtime.localHealth == .ready }
        XCTAssertNil(runtime.store.snapshot)
        runtime.selectDataDirectory(second)
        try await waitUntil { !runtime.isChangingDataDirectory && runtime.localHealth == .ready }
        XCTAssertEqual(runtime.dataDirectoryURL.path, second.path)
        XCTAssertEqual(defaults.string(forKey: "codexActivity.localDataDirectory"), second.path)
        XCTAssertNil(runtime.store.snapshot)
        await runtime.stop()
        let restored = CodexActivityRuntime(preferences: AppPreferences(defaults: defaults), defaults: defaults)
        XCTAssertEqual(restored.dataDirectoryURL.path, second.path)
        XCTAssertTrue(restored.usesCustomDataDirectory)
        await restored.stop()
        runtime.selectDataDirectory(nil)
        try await waitUntil { !runtime.isChangingDataDirectory && runtime.localHealth == .ready }
        XCTAssertEqual(runtime.dataDirectoryURL.path, first.path)
        XCTAssertFalse(runtime.usesCustomDataDirectory)
        XCTAssertNil(runtime.store.snapshot)
        await runtime.stop()
    }

    func testBoundedDiscoveryContinuesBeyondFirstPage() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        // More files than one traversal batch; ordinary unknown files must not starve tasks.
        for index in 0..<1100 {
            try Data("{}\n".utf8).write(to: root.appendingPathComponent("sessions/ignored-\(index).jsonl"))
        }
        let file = try writeRollout(root, id: "user", lines: [startRecord("turn", timestamp: "2020-01-01T00:00:00Z")])
        let store = makeStore(root: root, localEnabled: true)
        store.startNativeActivityNotifications()
        try await waitUntil { store.localHealth == .ready }
        XCTAssertNil(store.snapshot)
        try append(tokenRecord(20, last: 20), to: file)
        try await waitUntil { store.currentTurnTokenUsage == 20 }
        await store.recheckLocalDiscovery()
        XCTAssertEqual(store.currentTurnTokenUsage, 20)
        await store.stop()
    }

    func testAgentCreatedChatDeliversThroughLocalDiscoveryToIsland() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("sessions/chat.jsonl")
        let meta: [String: Any] = ["type": "session_meta", "payload": ["id": "chat", "source": "vscode", "thread_source": "agent_created_thread"]]
        var data = try JSONSerialization.data(withJSONObject: meta); data.append(10); try data.write(to: file)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
        let path = file.path.replacingOccurrences(of: "'", with: "''")
        let sql = "CREATE TABLE threads(id TEXT,rollout_path TEXT,cwd TEXT,source TEXT,thread_source TEXT,archived INTEGER,updated_at_ms INTEGER); INSERT INTO threads VALUES('chat','\(path)',NULL,'vscode','agent_created_thread',0,1);"
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK); sqlite3_close(db)
        let store = makeStore(root: root, localEnabled: true); let island = IslandLiveStore()
        store.admittedActivityDidReceive = { island.receiveLegacy($0) }
        store.startNativeActivityNotifications()
        try await waitUntil { store.localHealth == .ready }
        try append(startRecord("turn", timestamp: timestamp()), to: file)
        try await waitUntil { !island.tasks.isEmpty }
        XCTAssertEqual(island.display(english: false, remaining: nil, enabled: true, privacy: false).state.tasks.count, 1)
        XCTAssertEqual(store.lifecycle, .active)
        await store.stop()
    }

    func testMergedDirectoryDiscoveryDoesNotBypassDatabaseInternalTaskClassification() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("sessions/internal.jsonl")
        try Data("{\"type\":\"session_meta\",\"payload\":{\"id\":\"internal\"}}\n".utf8).write(to: file)
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("state_5.sqlite").path, &database), SQLITE_OK)
        let path = file.path.replacingOccurrences(of: "'", with: "''")
        let sql = "CREATE TABLE threads(id TEXT,rollout_path TEXT,cwd TEXT,source TEXT,thread_source TEXT,archived INTEGER,updated_at_ms INTEGER); INSERT INTO threads VALUES('internal','\(path)',NULL,'vscode','guardian_review',0,1);"
        XCTAssertEqual(sqlite3_exec(database, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(database)
        let store = makeStore(root: root, localEnabled: true)
        store.startNativeActivityNotifications()
        try await waitUntil { store.localHealth == .waitingForRecords }
        try append(startRecord("internal-turn", timestamp: timestamp()), to: file)
        try append(tokenRecord(100, last: 100), to: file)
        await store.recheckLocalDiscovery()
        try await waitUntil { store.localHealth == .waitingForRecords }
        XCTAssertEqual(store.localHealth, .waitingForRecords)
        XCTAssertNil(store.snapshot)
        await store.stop()
    }

    func testDatabaseInternalClassificationSurvivesAFullCandidatePage() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let internalFile = try writeRollout(root, id: "internal", lines: [])
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE threads(id TEXT,rollout_path TEXT,cwd TEXT,source TEXT,thread_source TEXT,archived INTEGER,updated_at_ms INTEGER)", nil, nil, nil), SQLITE_OK)
        for index in 0..<30 {
            let id = "user-\(index)"
            let file = try writeRollout(root, id: id, lines: [])
            let path = file.path.replacingOccurrences(of: "'", with: "''")
            XCTAssertEqual(sqlite3_exec(db, "INSERT INTO threads VALUES('\(id)','\(path)',NULL,'cli','user',0,2)", nil, nil, nil), SQLITE_OK)
        }
        let path = internalFile.path.replacingOccurrences(of: "'", with: "''")
        XCTAssertEqual(sqlite3_exec(db, "INSERT INTO threads VALUES('internal','\(path)',NULL,'cli','guardian_review',0,1)", nil, nil, nil), SQLITE_OK)
        try append(startRecord("internal-turn", timestamp: timestamp()), to: internalFile)
        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root, maximumCandidateCount: 24, fileManager: .default)
        let candidates = discovery.recentCandidates()
        XCTAssertFalse(candidates.contains { $0.sessionHash == CodexActivityPrivacy.hashIdentifier("internal") },
            "Directory merging must keep internal exclusions beyond the first candidate page")
        let newFile = try writeRollout(root, id: "new-visible", lines: [])
        let updated = discovery.recentCandidates(changedDirectories: [newFile.deletingLastPathComponent()], scanHistory: false)
        XCTAssertTrue(updated.contains { $0.threadID == "new-visible" })
        XCTAssertFalse(updated.contains { $0.threadID == "internal" })
    }

    func testRolloutStampFollowsTheSelectedPathForHardLinksAndAliases() throws {
        let manager = FileManager.default
        let root = try fixtureRoot()
        defer { try? manager.removeItem(at: root) }
        let sessions = root.appendingPathComponent("sessions", isDirectory: true)
        let file = try writeRollout(root, id: "路径", lines: [])
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try manager.createDirectory(at: outside, withIntermediateDirectories: true)
        let externalFile = outside.appendingPathComponent(file.lastPathComponent)
        try manager.linkItem(at: file, to: externalFile)
        let alias = root.appendingPathComponent("alias")
        try manager.createSymbolicLink(at: alias, withDestinationURL: sessions)
        func stamp(_ file: URL) -> LocalLogFileStamp? {
            CodexLocalRolloutDiscovery.rolloutStamp(file, sessionsURL: sessions)
        }
        XCTAssertNotNil(stamp(file))
        XCTAssertNil(stamp(externalFile))
        XCTAssertEqual(stamp(alias.appendingPathComponent(file.lastPathComponent)), stamp(file))
        try manager.removeItem(at: alias)
        try manager.createSymbolicLink(at: alias, withDestinationURL: outside)
        XCTAssertNil(stamp(alias.appendingPathComponent(file.lastPathComponent)))
        let leaf = sessions.appendingPathComponent("leaf.jsonl")
        try manager.createSymbolicLink(at: leaf, withDestinationURL: externalFile)
        XCTAssertNil(stamp(leaf))
    }

    func testThreadIndexRechecksRolloutsAndReadsOnlyCommittedChanges() throws {
        for journal in ["WAL", "DELETE"] {
            let root = try fixtureRoot()
            defer { try? FileManager.default.removeItem(at: root) }
            let dbURL = root.appendingPathComponent("state_5.sqlite")
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
            defer { sqlite3_close(db) }
            func sql(_ query: String) {
                XCTAssertEqual(sqlite3_exec(db, query, nil, nil, nil), SQLITE_OK)
            }
            sql("PRAGMA journal_mode=\(journal)")
            sql("CREATE TABLE threads(id TEXT, rollout_path TEXT, cwd TEXT, thread_source TEXT, archived INTEGER, updated_at_ms INTEGER, title TEXT)")
            for (priority, id) in ["third", "second", "first"].enumerated() {
                let path = root.appendingPathComponent("sessions/\(id).jsonl").path.replacingOccurrences(of: "'", with: "''")
                sql("INSERT INTO threads VALUES('\(id)','\(path)',NULL,'user',0,\(priority),'old title')")
            }
            let second = try writeRollout(root, id: "second", lines: [])
            _ = try writeRollout(root, id: "third", lines: [])
            let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root, maximumCandidateCount: 1, fileManager: .default)
            func current() -> CodexLocalRolloutDiscovery.Candidate? {
                discovery.recentCandidates(days: [], scanHistory: false).first
            }
            XCTAssertEqual(current()?.threadID, "second")
            let first = try writeRollout(root, id: "first", lines: [])
            XCTAssertEqual(current()?.threadID, "first")
            try FileManager.default.removeItem(at: first)
            try FileManager.default.removeItem(at: second)
            XCTAssertEqual(current()?.threadID, "third")
            sql("BEGIN; UPDATE threads SET title='new title' WHERE id='third'")
            XCTAssertEqual(current()?.threadMetadata?.title, "old title")
            sql("COMMIT")
            XCTAssertEqual(current()?.threadMetadata?.title, "new title")
            sql("UPDATE threads SET thread_source='guardian_review' WHERE id='third'")
            XCTAssertNil(current())
        }
    }

    func testOnlyPreviouslyObservedInternalFilesNeedIdentityProof() throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root, maximumCandidateCount: 1, fileManager: .default)
        let file = try writeRollout(root, id: "live", lines: [])
        let previous = try XCTUnwrap(discovery.recentCandidates().first)
        let newer = try writeRollout(root, id: "newer", lines: [])
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let livePath = file.path.replacingOccurrences(of: "'", with: "''")
        let newerPath = newer.path.replacingOccurrences(of: "'", with: "''")
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE threads(id TEXT,rollout_path TEXT,cwd TEXT,thread_source TEXT,archived INTEGER,updated_at_ms INTEGER);
            INSERT INTO threads VALUES('newer','\(newerPath)',NULL,'user',0,2);
            INSERT INTO threads VALUES('live','\(livePath)',NULL,'guardian_review',0,1);
            """, nil, nil, nil), SQLITE_OK)
        try append(startRecord("late", timestamp: timestamp()), to: file)
        let reads = discovery.metadataReadCount
        XCTAssertEqual(discovery.recentCandidates().map(\.threadID), ["newer"])
        XCTAssertEqual(discovery.metadataReadCount, reads + 1, "The new visible file is the only header needed")
        XCTAssertTrue(discovery.excludedIdentities.isEmpty)
        XCTAssertEqual(discovery.recentCandidates(observedFiles: [previous.fileURL]).map(\.threadID), ["newer"])
        XCTAssertEqual(discovery.excludedIdentities[previous.fileURL]?.sessionHash, previous.sessionHash)
        XCTAssertEqual(discovery.metadataReadCount, reads + 2)
        XCTAssertEqual(sqlite3_exec(db, "UPDATE threads SET id='different' WHERE id='live'", nil, nil, nil), SQLITE_OK)
        _ = discovery.recentCandidates(observedFiles: [previous.fileURL])
        XCTAssertNil(discovery.excludedIdentities[previous.fileURL], "A reused path alone cannot retract a task")
    }

    func testInternalExclusionsFollowParentAliasesAndKeepOtherFilesWithTheSameName() throws {
        let root = try fixtureRoot()
        let manager = FileManager.default
        defer { try? manager.removeItem(at: root) }
        let sessions = root.appendingPathComponent("sessions", isDirectory: true)
        let first = sessions.appendingPathComponent("first", isDirectory: true)
        let second = sessions.appendingPathComponent("second", isDirectory: true)
        for folder in [first, second] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        for (id, folder) in [("one", first), ("two", second)] {
            let source = try writeRollout(root, id: id, lines: [])
            try manager.moveItem(at: source, to: folder.appendingPathComponent("Case.jsonl"))
        }
        let unicode = try writeRollout(root, id: "unicode", lines: [])
        try manager.moveItem(at: unicode, to: first.appendingPathComponent("Kilo.jsonl"))
        let alias = root.appendingPathComponent("alias")
        try manager.createSymbolicLink(at: alias, withDestinationURL: first)
        let leafLink = first.appendingPathComponent("leaf.jsonl")
        try manager.createSymbolicLink(at: leafLink, withDestinationURL: second.appendingPathComponent("Case.jsonl"))
        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root, maximumCandidateCount: 8, fileManager: manager)
        let observed = Set(discovery.recentCandidates(days: []).map(\.fileURL))
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE threads(id TEXT, rollout_path TEXT, cwd TEXT, thread_source TEXT, archived INTEGER, updated_at_ms INTEGER)
            """, nil, nil, nil), SQLITE_OK)
        for (id, alternate, original) in [("one", "case.jsonl", "Case.jsonl"), ("unicode", "Kilo.jsonl", "Kilo.jsonl"), ("two", "leaf.jsonl", "leaf.jsonl")] {
            let spelling = manager.fileExists(atPath: alias.appendingPathComponent(alternate).path) ? alternate : original
            let path = alias.appendingPathComponent(spelling).path.replacingOccurrences(of: "'", with: "''")
            XCTAssertEqual(sqlite3_exec(db, "INSERT INTO threads VALUES('\(id)','\(path)',NULL,'guardian_review',0,1)", nil, nil, nil), SQLITE_OK)
        }
        XCTAssertEqual(discovery.recentCandidates(days: [], observedFiles: observed).map(\.threadID), ["two"])
        XCTAssertEqual(Set(discovery.excludedIdentities.values.map(\.threadID)), ["one", "unicode"])
        try manager.removeItem(at: alias)
        try manager.createSymbolicLink(at: alias, withDestinationURL: second)
        XCTAssertEqual(Set(discovery.recentCandidates(days: [], observedFiles: observed).map(\.threadID)), ["one", "unicode"])
        XCTAssertTrue(discovery.excludedIdentities.isEmpty, "Changing an alias cannot retract a different identity")
    }

    func testAuditAtomicReplacementCannotReuseThePreviousTurnDecoder() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeRollout(root, id: "user", lines: [startRecord("old-turn", timestamp: "2020-01-01T00:00:00Z")])
        let store = makeStore(root: root, localEnabled: true)
        store.startNativeActivityNotifications()
        try await waitUntil { store.localHealth == .ready }
        let replacement = try writeRollout(root, id: "replacement", lines: [
            startRecord("new-turn", timestamp: "2021-01-01T00:00:00Z"),
            ["type": "optional", "payload": ["padding": String(repeating: "x", count: 4096)]],
            tokenRecord(200, last: 200)
        ])
        // Preserve the same session identity while atomically replacing its inode.
        let text = String(decoding: try Data(contentsOf: replacement), as: UTF8.self)
            .replacingOccurrences(of: "replacement", with: "user")
        try FileManager.default.removeItem(at: replacement)
        try Data(text.utf8).write(to: file, options: .atomic)
        await store.recheckLocalDiscovery()
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertNil(store.snapshot, "A replacement's historical bytes are not fresh activity")
        try append(tokenRecord(250, last: 50), to: file)
        try await waitUntil { store.currentTurnTokenUsage == 250 }
        XCTAssertEqual(store.snapshot?.taskIdentity?.turnHash, CodexActivityPrivacy.hashIdentifier("new-turn"))
        await store.stop()
    }

    func testAuditReplacingHealthSubscriberPublishesCurrentHealth() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try writeRollout(root, id: "quiet", lines: [])
        let client = CodexLocalRolloutActivityClient(configuration: .init(isEnabled: true, codexHomeURL: root))
        let first = expectation(description: "initial ready")
        await client.start(handler: { _, _ in }, connectionStateHandler: { _ in },
            healthHandler: { if $0 == .ready { first.fulfill() } })
        await fulfillment(of: [first], timeout: 2)
        let second = expectation(description: "new subscriber receives current ready")
        await client.start(handler: { _, _ in }, connectionStateHandler: { _ in },
            healthHandler: { if $0 == .ready { second.fulfill() } })
        await fulfillment(of: [second], timeout: 1)
        await client.stop()
    }

    func testAuditFreshTokenConfirmationCanSelectARecoveredTask() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeRollout(root, id: "old", lines: [startRecord("turn", timestamp: "2020-01-01T00:00:00Z")])
        let store = makeStore(root: root, localEnabled: true)
        store.startNativeActivityNotifications()
        try await waitUntil { store.localHealth == .ready }
        store.receive(.init(event: .userPromptSubmit, sessionHash: "recent", turnHash: "recent-turn", sessionKind: .user, source: .appServer))
        store.receive(.init(event: .stop, sessionHash: "recent", turnHash: "recent-turn", sessionKind: .user, source: .appServer, turnCompletionStatus: .completed))
        try append(tokenRecord(30, last: 30), to: file)
        try await waitUntil { store.localHealth == .receiving }
        XCTAssertEqual(store.snapshot?.sessionHash, CodexActivityPrivacy.hashIdentifier("old"))
        XCTAssertEqual(store.currentTurnTokenUsage, 30)
        XCTAssertEqual(store.lifecycle, .active)
        await store.stop()
    }

    func testRecoveredTaskKnownToSharedServiceKeepsItsTurnTokens() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeRollout(root, id: "old", lines: [startRecord("turn", timestamp: "2020-01-01T00:00:00Z")])
        let store = makeStore(root: root, localEnabled: true)
        store.startNativeActivityNotifications()
        try await waitUntil { store.localHealth == .ready }
        let session = CodexActivityPrivacy.hashIdentifier("old"), turn = CodexActivityPrivacy.hashIdentifier("turn")
        store.receive(.init(event: .userPromptSubmit, sessionHash: session, turnHash: turn, sessionKind: .user, source: .appServer))
        store.receive(CodexActivityTokenUsageUpdate(sessionHash: session, turnHash: turn,
            cumulativeTotalTokens: 100, lastReportedTotalTokens: 100, directTurnTotalTokens: 100))
        store.receive(.init(event: .userPromptSubmit, sessionHash: "recent", turnHash: "other", sessionKind: .user, source: .appServer))
        store.receive(.init(event: .stop, sessionHash: "recent", turnHash: "other", sessionKind: .user, source: .appServer, turnCompletionStatus: .completed))
        try append(tokenRecord(120, last: 20), to: file)
        try await waitUntil { store.localHealth == .receiving }
        XCTAssertEqual(store.snapshot?.sessionHash, session)
        XCTAssertEqual(store.currentTurnTokenUsage, 100, "Legacy confirmation must preserve direct turn usage")
        XCTAssertEqual(store.lifecycle, .active)
        await store.stop()
    }

    func testSharedServiceAvailabilitySurvivesMissingOrUnreadableLocalRecords() {
        let copy = AppCopy(language: .simplifiedChinese)
        for health in [CodexLocalActivityHealth.waitingForRecords, .unreadable, .unsupported, .disabled] {
            let connection = CodexAutomaticActivityConnection(localHealth: health, sharedState: .connected)
            let presentation = CodexActivityConnectionPresentation(connection: connection, hookStatus: .awaitingTrust)
            XCTAssertEqual(connection.nativeState, .connected)
            XCTAssertEqual(presentation.automaticStatusTitle(copy), "服务已连接")
            XCTAssertFalse(presentation.automaticSubtitle(copy).contains("请在 Codex 中运行一条任务"))
            if health == .unreadable { XCTAssertTrue(presentation.automaticSubtitle(copy).contains("读取权限")) }
            XCTAssertFalse(presentation.showsHookSetupIsland(explicitlyRequested: true))
        }
    }

    func testStopRejectsClassificationAlreadyInFlight() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = ClassificationGate(entered: expectation(description: "classification in flight"))
        let store = makeStore(root: root, localEnabled: false, sessionKindResolver: { _ in await gate.wait() })
        let delivery = Task { await store.receiveClassified(.init(source: .liveSocket,
            activity: .init(event: .userPromptSubmit, sessionHash: "old", turnHash: "turn", source: .appServer))) }
        await fulfillment(of: [gate.entered], timeout: 2)
        await store.stop()
        await gate.release()
        await delivery.value
        XCTAssertNil(store.snapshot)
        XCTAssertEqual(store.presentation, .hidden)
        XCTAssertEqual(store.nativeConnectionState, .disabled)
    }

    func testDirectoryChangeRejectsPreviousDirectoryClassification() async throws {
        let first = try fixtureRoot(), second = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: first); try? FileManager.default.removeItem(at: second) }
        try writeRollout(second, id: "quiet", lines: [])
        let gate = ClassificationGate(entered: expectation(description: "old directory classification"))
        let store = makeStore(root: first, localEnabled: true, sessionKindResolver: { _ in await gate.wait() })
        let delivery = Task { await store.receiveClassified(.init(source: .liveSocket,
            activity: .init(event: .userPromptSubmit, sessionHash: "old-root", turnHash: "turn", source: .localRollout))) }
        await fulfillment(of: [gate.entered], timeout: 2)
        let changed = await store.changeDataDirectory(second)
        XCTAssertTrue(changed)
        try await waitUntil { store.localHealth == .ready }
        await gate.release()
        await delivery.value
        XCTAssertNil(store.snapshot)
        XCTAssertEqual(store.presentation, .hidden)
        await store.stop()
    }

    func testRecoveryCannotCrossTurnsAndOnlyEvictsTheOldestPendingSession() {
        var recovery = CodexLocalActivityRecovery(capacity: 2)
        func context(_ session: String, _ turn: String) -> CodexLocalRolloutDecodedRecord {
            .init(eventID: nil, update: .activity(.init(event: .userPromptSubmit,
                sessionHash: session, turnHash: turn, source: .localRollout)), requiresLiveConfirmation: true)
        }
        func token(_ session: String, _ turn: String) -> CodexLocalRolloutDecodedRecord {
            .init(eventID: nil, update: .tokenUsage(.init(sessionHash: session, turnHash: turn,
                cumulativeTotalTokens: 20, lastReportedTotalTokens: 20)))
        }
        XCTAssertNil(recovery.project(context("a", "one")))
        XCTAssertTrue(recovery.project(token("a", "two"))!.context.isEmpty)
        for session in ["a", "b", "c"] { XCTAssertNil(recovery.project(context(session, "one"))) }
        XCTAssertTrue(recovery.project(token("a", "one"))!.context.isEmpty)
        XCTAssertEqual(recovery.project(token("b", "one"))!.context.count, 1)
        XCTAssertEqual(recovery.project(token("c", "one"))!.context.count, 1)
    }

    private func fixtureRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("QuotaViewOnboarding-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        return root
    }

    private func timestamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }

    private func startRecord(_ turn: String, timestamp: String) -> [String: Any] {
        ["timestamp": timestamp, "type": "event_msg", "payload": ["type": "task_started", "turn_id": turn]]
    }

    private func tokenRecord(_ total: Int, last: Int) -> [String: Any] {
        ["type": "event_msg", "payload": ["type": "token_count", "info": ["total_token_usage": ["total_tokens": total], "last_token_usage": ["total_tokens": last]]]]
    }

    @discardableResult
    private func writeRollout(_ root: URL, id: String, lines: [[String: Any]]) throws -> URL {
        let file = root.appendingPathComponent("sessions/\(id).jsonl")
        var data = Data()
        for record in [["type": "session_meta", "payload": ["id": id, "source": "cli"]]] + lines {
            data.append(try JSONSerialization.data(withJSONObject: record)); data.append(10)
        }
        try data.write(to: file)
        return file
    }

    private func append(_ record: [String: Any], to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        var data = try JSONSerialization.data(withJSONObject: record); data.append(10)
        try handle.write(contentsOf: data)
    }

    private func makeStore(root: URL, localEnabled: Bool,
                           sessionKindResolver: (@Sendable (CodexActivityEvent) async -> CodexActivitySessionKind)? = nil) -> CodexActivityStore {
        CodexActivityStore(
            titleClient: CodexAppServerClient(executablePath: nil),
            sharedActivityClient: CodexSharedAppServerActivityClient(configuration: .init(
                isEnabled: false, socketURL: root.appendingPathComponent("unused.sock"),
                executablePath: nil
            )),
            localRolloutActivityClient: CodexLocalRolloutActivityClient(configuration: .init(
                isEnabled: localEnabled, codexHomeURL: root,
                pollIntervalSeconds: 0.1, candidateRefreshSeconds: 0.1
            )),
            sessionDirectory: root, sessionKindResolver: sessionKindResolver
        )
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(condition(), "Timed out waiting for automatic task discovery")
    }
}

private actor ClassificationGate {
    nonisolated let entered: XCTestExpectation
    private var continuation: CheckedContinuation<CodexActivitySessionKind, Never>?
    init(entered: XCTestExpectation) { self.entered = entered }
    func wait() async -> CodexActivitySessionKind {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            entered.fulfill()
        }
    }
    func release() { continuation?.resume(returning: .user); continuation = nil }
}
