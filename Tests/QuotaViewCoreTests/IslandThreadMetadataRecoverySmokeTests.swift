import Foundation
import XCTest
import SQLite3
@testable import QuotaView
@testable import QuotaViewCore
#if SWIFT_PACKAGE
@testable import QuotaViewActivityHookSupport
#endif

@MainActor
final class IslandThreadMetadataRecoverySmokeTests: XCTestCase {
    private func hash(_ value: String) -> String { CodexActivityPrivacy.hashIdentifier(value) }
    private func store() -> CodexActivityStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return .init(titleClient: .init(executablePath: nil),
            sharedActivityClient: .init(configuration: .init(isEnabled: false,
                socketURL: root.appendingPathComponent("unused.sock"), executablePath: nil)),
            localRolloutActivityClient: .init(configuration: .init(isEnabled: false, codexHomeURL: root)),
            sessionDirectory: root, sessionKindResolver: { $0.sessionKind ?? .unknown })
    }
    private func event(_ kind: CodexActivityHookEvent = .userPromptSubmit, turn: String = "one", at date: Date = Date()) -> CodexActivityEvent {
        .init(event: kind, sessionHash: hash("chat"), turnHash: hash(turn), workspaceName: "widget", sessionKind: .user,
            source: .hook, occurredAt: date)
    }
    private func metadata(_ value: CodexLocalRolloutThreadMetadata, id: String = "chat") -> CodexLocalRolloutDecodedRecord {
        .init(eventID: nil, update: .sessionMetadata, threadIdentity: .init(threadID: id,
            sessionHash: hash(id), sessionKind: .user, threadMetadata: value))
    }
    private func content(_ fields: [String: Any], turn: String = "one") throws -> CodexLocalPublicContent {
        .init(sessionHash: hash("chat"), turnHash: hash(turn),
            data: try JSONSerialization.data(withJSONObject: fields), occurredAt: Date())
    }
    private func connect(_ store: CodexActivityStore, _ model: IslandLiveStore) {
        store.admittedActivityDidReceive = { model.receiveLegacy($0) }
        store.threadMetadataDidReceive = { identity, value in model.receiveThreadMetadata(value, identity: identity) }
        store.cumulativeTokensDidReceive = { model.receiveToken($0) }
        store.localPublicContentDidReceive = { model.receiveLocalContent($0) }
    }

    func testConversationUsesExactDesktopIDForSameNamedCards() async throws {
        let store = store(), model = IslandLiveStore()
        connect(store, model)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for origin in ["Codex Desktop", "Codex Desktop", "codex_cli_rs"] {
            let id = UUID().uuidString.lowercased()
            let file = directory.appendingPathComponent(id)
            let header = ["type": "session_meta", "payload": ["id": id, "originator": origin, "source": "vscode"]] as [String: Any]
            var bytes = try JSONSerialization.data(withJSONObject: header)
            bytes.append(0x0a)
            try bytes.write(to: file)
            let parsed = try XCTUnwrap(CodexLocalRolloutDiscovery.readSessionMetadata(from: file))
            let fields = CodexLocalRolloutThreadMetadata(title: "Same title", desktopThreadID: parsed.desktopThreadID)
            await store.receiveLocalRecord(metadata(fields, id: id), replay: true)
            func send(_ event: CodexActivityHookEvent) {
                store.receive(.init(event: event, sessionHash: hash(id), turnHash: hash("turn"),
                    sessionKind: .user, source: .hook))
            }
            send(.userPromptSubmit)
            let card = try XCTUnwrap(model.tasks.first { $0.key == hash(id) })
            func detail(privacy: Bool = false) -> IslandTaskDetailData? {
                model.display(english: true, remaining: nil, enabled: true, privacy: privacy).taskDetails[card.id]
            }
            XCTAssertEqual(card.title, "Same title")
            let expected = origin == "Codex Desktop" ? "codex://threads/\(id)" : nil
            XCTAssertEqual(detail()?.conversationURL?.absoluteString, expected)
            send(.stop)
            let completed = try XCTUnwrap(detail())
            XCTAssertEqual(completed.status, .completed)
            XCTAssertEqual(completed.conversationURL?.absoluteString, expected)
            XCTAssertNil(detail(privacy: true)?.conversationURL)
        }
        let targets = model.display(english: true, remaining: nil, enabled: true, privacy: false)
            .taskDetails.values.compactMap(\.conversationURL)
        XCTAssertEqual(Set(targets).count, 2)
        _ = await store.stop()
    }

    func testOpenDetailRechecksLiveDestinationAfterBothMissAndMatch() {
        let id = UUID()
        for target in [IslandConversationTarget.dsh("dsh-session"), .antigravity(id), .antigravityHook(id)] {
            XCTAssertTrue(target.needsRecheck(after: nil))
            XCTAssertTrue(target.needsRecheck(after: target == .antigravityHook(id) ? .antigravity(id) : target))
        }
        let terminal = IslandConversationTarget.claudeHook(id, terminal: true)
        XCTAssertTrue(terminal.needsRecheck(after: nil))
        XCTAssertTrue(terminal.needsRecheck(after: .claudeTerminal(id)))
        XCTAssertFalse(terminal.needsRecheck(after: .claude(id)))
        XCTAssertFalse(IslandConversationTarget.cursor(id).needsRecheck(after: nil))
    }

    func testNativeTargetsRemainProviderScopedAcrossAllDetailStates() throws {
        let id = UUID(), text = id.uuidString.lowercased()
        let rows: [(IslandConversationTarget, IslandAgentProvider, String, String)] = [
            (.claude(id), .claudeCode, "claude://claude.ai/epitaxy/local_" + text, "com.anthropic.claudefordesktop"),
            (.cursor(id), .cursor, "cursor.composer:" + text, "com.todesktop.230313mzl4w4u92"),
            (.devin(text), .devinDesktop, "vscode-cascade-editor:/cascade-devin-acp/devin-cli/" + text, "com.exafunction.windsurf"),
            (.dsh(text), .dsh, "quotaview-dsh-row://session/" + text, "com.deepseek.dsh"),
            (.antigravity(id), .antigravity, "quotaview-antigravity-row://session/" + text, "com.google.antigravity")
        ]
        for (target, provider, expected, bundle) in rows {
            for status in IslandTaskStatus.allCases {
                var data = IslandTaskDetailData(entries: [], confirmation: nil, status: status, provider: provider, nativeConversation: target)
                let url = try XCTUnwrap(data.conversationURL)
                XCTAssertEqual(url.absoluteString, expected)
                XCTAssertEqual(IslandConversationNavigation.bundleID(for: url), bundle)
                data.provider = .devinCLI
                XCTAssertNil(data.conversationURL)
            }
            let model = IslandLiveStore(), key = hash(expected)
            model.setProvider(provider, for: key)
            model.receiveLegacy(.init(event: .userPromptSubmit, sessionHash: key, turnHash: hash("turn"), source: .hook))
            model.setConversation(target, for: key, provider: provider)
            let card = try XCTUnwrap(model.tasks.first)
            XCTAssertEqual(model.display(english: true, remaining: nil, enabled: true, privacy: false).taskDetails[card.id]?.nativeConversation, target)
            XCTAssertNil(model.display(english: true, remaining: nil, enabled: true, privacy: true).taskDetails[card.id]?.nativeConversation)
        }
        XCTAssertNil(IslandConversationTarget.claudeHook(id).url)
        XCTAssertNil(IslandConversationTarget.dsh("../elsewhere").url)
        XCTAssertNil(IslandConversationTarget.devin("id?query").url)
        XCTAssertNil(IslandConversationNavigation.bundleID(for: URL(string: "https://example.org")!))
    }

    func testClaudeMappingRequiresUniqueUnarchivedDesktopMetadata() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = root.appendingPathComponent("account/org")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let hook = UUID(), a = UUID(), b = UUID()
        func write(_ local: UUID, cli: UUID, archived: Bool) throws {
            let name = "local_" + local.uuidString.lowercased()
            let bytes = try JSONSerialization.data(withJSONObject: ["sessionId": name, "cliSessionId": cli.uuidString,
                "title": "Same title", "isArchived": archived])
            try bytes.write(to: directory.appendingPathComponent(name + ".json"))
        }
        try write(a, cli: hook, archived: false)
        try write(b, cli: UUID(), archived: false)
        XCTAssertEqual(IslandConversationTarget.claudeSession(for: hook, roots: [root]), a)
        try write(b, cli: hook, archived: false)
        XCTAssertNil(IslandConversationTarget.claudeSession(for: hook, roots: [root]))
        try write(a, cli: hook, archived: true)
        XCTAssertEqual(IslandConversationTarget.claudeSession(for: hook, roots: [root]), b)
        XCTAssertNil(IslandConversationTarget.claudeSession(for: UUID(), roots: [root]))
    }

    func testClaudeThirdPartyProfileAndNestedSessionDisambiguation() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let roots = ["Claude", "Claude-3p"].map { base.appendingPathComponent($0 + "/claude-code-sessions") }
        let cli = UUID(), desktop = UUID(), other = UUID()
        func write(_ local: UUID, at root: URL) throws {
            let dir = root.appendingPathComponent("account/org")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let name = "local_" + local.uuidString.lowercased()
            let row = ["sessionId": name, "lastAssistantCliSessionId": cli.uuidString]
            try JSONEncoder().encode(row).write(to: dir.appendingPathComponent(name + ".json"))
        }
        try write(desktop, at: roots[1])
        XCTAssertEqual(IslandConversationTarget.claudeSession(for: cli, roots: roots), desktop)
        XCTAssertNil(IslandConversationTarget.claudeSession(for: UUID(), roots: roots, desktop: desktop))
        try write(other, at: roots[0])
        XCTAssertNil(IslandConversationTarget.claudeSession(for: cli, roots: roots))
        XCTAssertEqual(IslandConversationTarget.claudeSession(for: cli, roots: roots, desktop: desktop), desktop)
    }

    func testClaudeTerminalStampAndSessionOwnership() throws {
        typealias Terminal = ClaudeConversationHost.Terminal
        let fixture = #"{"application":"com.apple.Terminal","appPID":72,"pid":321,"started":123,"tty":"ttys003"}"#
        let target = try JSONDecoder().decode(Terminal.self, from: Data(fixture.utf8))
        XCTAssertTrue(target.valid)
        let nativePath = "/Users/test/.local/share/claude/versions/2.1.292"
        func matches(pid: Int32 = 321, started: Int64 = 123, tty: String = "ttys003",
                     path: String? = nil, foreground: Bool = true) -> Bool {
            target.matches(.init(pid: pid, parent: 3, started: started, tty: tty, path: path ?? nativePath, foreground: foreground))
        }
        XCTAssertTrue(matches())
        var native = target
        for (provider, binary) in [("kimiCode", "kimi"), ("geminiCLI", "gemini"), ("copilotCLI", "copilot"), ("devinCLI", "devin")] {
            native.agentProvider = provider
            XCTAssertTrue(native.matches(.init(pid: 321, parent: 3, started: 123, tty: "ttys003", path: "/fixture/" + binary, foreground: true)))
            XCTAssertFalse(native.matches(.init(pid: 321, parent: 3, started: 123, tty: "ttys003", path: "/bin/zsh", foreground: true)))
            XCTAssertFalse(native.matches(.init(pid: 321, parent: 3, started: 123, tty: "ttys003", path: "/fixture/" + binary, foreground: false)))
        }
        XCTAssertTrue(ClaudeConversationHost.ProcessInfoRow.isAgentScript("/fixture/node_modules/@google/gemini-cli/dist/index.js", provider: "geminiCLI"))
        XCTAssertFalse(ClaudeConversationHost.ProcessInfoRow.isAgentScript("/fixture/node_modules/@google/gemini-cli/dist/index.js", provider: "copilotCLI"))
        let bound = UUID()
        let sibling = UUID()
        ClaudeTerminalNavigation.bind(native, to: bound)
        ClaudeTerminalNavigation.bind(native, to: sibling)
        XCTAssertNil(ClaudeTerminalNavigation.binding(for: bound))
        XCTAssertNil(ClaudeTerminalNavigation.binding(for: sibling))
        ClaudeTerminalNavigation.bind(nil, to: sibling)
        XCTAssertEqual(ClaudeTerminalNavigation.binding(for: bound), native)
        ClaudeTerminalNavigation.bind(nil, to: bound)
        let candidate = IslandConversationTarget.agentTerminal(.devinCLI, bound)
        XCTAssertEqual(candidate.provider, .devinCLI)
        XCTAssertTrue(candidate.needsRecheck(after: candidate))
        XCTAssertEqual(ClaudeTerminalNavigation.session(in: try XCTUnwrap(candidate.url)), bound)
        XCTAssertFalse(matches(started: 456))
        XCTAssertFalse(matches(pid: 322))
        XCTAssertFalse(matches(tty: "ttys004"))
        XCTAssertFalse(matches(path: "/bin/zsh"))
        XCTAssertFalse(matches(foreground: false))
        let old = UUID(), current = UUID()
        defer { ClaudeTerminalNavigation.bind(nil, to: current) }
        ClaudeTerminalNavigation.bind(target, to: old)
        ClaudeTerminalNavigation.bind(target, to: current)
        XCTAssertNil(ClaudeTerminalNavigation.binding(for: old))
        XCTAssertEqual(ClaudeTerminalNavigation.binding(for: current), target)
        let url = ClaudeTerminalNavigation.link(for: current)
        XCTAssertEqual(ClaudeTerminalNavigation.session(in: url), current)
        XCTAssertNil(ClaudeTerminalNavigation.session(in: url.appending(queryItems: [.init(name: "tty", value: "ttys001")])))
        let malformed = fixture.replacingOccurrences(of: "ttys003", with: "ttys/100")
        XCTAssertFalse(try JSONDecoder().decode(Terminal.self, from: Data(malformed.utf8)).valid)
    }

    func testSettingsRequestsTerminalAutomationWithoutAChat() async {
        let running = await ClaudeTerminalNavigation.requestPermission(.terminal, startIfNeeded: false,
            launch: { _ in XCTFail("Already running") },
            authorize: { app, prompt in
                XCTAssertEqual(app, .terminal)
                XCTAssertTrue(prompt)
                return .granted
            })
        XCTAssertEqual(running, .granted)

        var launches = 0
        let stopped = await ClaudeTerminalNavigation.requestPermission(.iTerm, startIfNeeded: true,
            launch: { app in XCTAssertEqual(app, .iTerm); launches += 1 },
            authorize: { app, prompt in
                XCTAssertEqual(app, .iTerm)
                XCTAssertTrue(prompt)
                return .denied
            })
        XCTAssertEqual(launches, 1)
        XCTAssertEqual(stopped, .denied)

        let missing = await ClaudeTerminalNavigation.requestPermission(.terminal, startIfNeeded: true,
            launch: { _ in throw CocoaError(.fileNoSuchFile) },
            authorize: { _, _ in XCTFail("Launch failed"); return .granted })
        XCTAssertEqual(missing, .unavailable)
    }

    func testTerminalPermissionIsPromptedOnlyOnClickAndDenialStopsSelection() async throws {
        let id = UUID()
        let row = #"{"application":"com.googlecode.iterm2","pid":41,"started":12,"tty":"ttys041","pane":"00000000-0011-0022-0033-000000000044"}"#
        let target = try JSONDecoder().decode(ClaudeConversationHost.Terminal.self, from: Data(row.utf8))
        XCTAssertTrue(target.valid)
        ClaudeTerminalNavigation.bind(target, to: id)
        defer { ClaudeTerminalNavigation.bind(nil, to: id) }
        for (select, permission, expected): (Bool, ClaudeTerminalNavigation.Permission, Bool) in [
            (false, .firstUse, true), (true, .denied, false), (false, .denied, false),
            (false, .granted, true), (true, .granted, true)
        ] {
            let result = await ClaudeTerminalNavigation.perform(id, select: select, inspect: { $0 == target },
                authorize: { app, prompt in
                    XCTAssertEqual(app, .iTerm)
                    XCTAssertEqual(prompt, select)
                    return permission
                }, runScript: { _, focus in
                    XCTAssertEqual(permission, .granted)
                    XCTAssertEqual(focus, select)
                    return true
                })
            XCTAssertEqual(result, expected)
        }
        let expired = await ClaudeTerminalNavigation.perform(id, select: true, inspect: { _ in false },
            authorize: { _, _ in XCTFail("Expired session requested permission"); return .granted },
            runScript: { _, _ in XCTFail("Expired session attempted selection"); return true })
        XCTAssertFalse(expired)
    }

    func testCursorLocalComposerIndex() throws {
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let id = UUID(), text = id.uuidString.lowercased()
        XCTAssertFalse(IslandConversationTarget.cursorHasComposer(id, database: dbURL))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dbURL.path))
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db); try? FileManager.default.removeItem(at: dbURL) }
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE cursorDiskKV (key TEXT PRIMARY KEY); INSERT INTO cursorDiskKV VALUES ('composerData:" + text + "')", nil, nil, nil), SQLITE_OK)
        XCTAssertTrue(IslandConversationTarget.cursorHasComposer(id, database: dbURL))
        XCTAssertFalse(IslandConversationTarget.cursorHasComposer(UUID(), database: dbURL))
    }

    func testAntigravitySidebarRequiresSameLoopbackOriginAndExactSession() throws {
        let session = UUID().uuidString.lowercased()
        for scheme in ["http", "https"] {
            let origin = scheme + "://127.0.0.1:43210"
            let page = try XCTUnwrap(URL(string: origin + "/c/" + UUID().uuidString))
            let link = try XCTUnwrap(URL(string: origin + "/c/" + session))
            XCTAssertTrue(IslandConversationSidebar.matchesAntigravity(link, session: session, on: page))
            XCTAssertTrue(IslandConversationSidebar.matchesAntigravity(link, session: session))
            XCTAssertFalse(IslandConversationSidebar.matchesAntigravity(link, session: UUID().uuidString, on: page))
            XCTAssertFalse(IslandConversationSidebar.matchesAntigravity(nil, session: session, on: page))
            for path in ["/other/" + session, "/c/" + session + "/extra"] {
                XCTAssertFalse(IslandConversationSidebar.matchesAntigravity(URL(string: origin + path), session: session, on: page))
            }
            let otherScheme = scheme == "http" ? "https" : "http"
            for other in [otherScheme + "://127.0.0.1:43210", scheme + "://127.0.0.1:43211",
                          scheme + "://user@127.0.0.1:43210", scheme + "://example.org:43210"] {
                let otherLink = try XCTUnwrap(URL(string: other + "/c/" + session))
                XCTAssertFalse(IslandConversationSidebar.matchesAntigravity(otherLink, session: session, on: page), other)
                XCTAssertFalse(IslandConversationSidebar.matchesAntigravity(link, session: session, on: otherLink), other)
            }
        }
    }

    func testAntigravityRejectsUntrustedPagesEvenWithMatchingLinks() throws {
        let session = UUID().uuidString.lowercased()
        for origin in ["http://example.org:43210", "https://user@127.0.0.1:43210", "http://127.0.0.1",
                       "https://127.0.0.1:0", "http://127.0.0.1:65536", "ftp://127.0.0.1:43210"] {
            let page = try XCTUnwrap(URL(string: origin + "/"))
            let link = try XCTUnwrap(URL(string: origin + "/c/" + session))
            XCTAssertFalse(IslandConversationSidebar.matchesAntigravity(link, session: session), origin)
            XCTAssertFalse(IslandConversationSidebar.matchesAntigravity(link, session: session, on: page), origin)
        }
    }

    func testEditorPackageContainsChannelScopedHandlerAndManifest() throws {
        for provider in [IslandAgentProvider.cursor, .devinDesktop] {
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: temp) }
            let client = try XCTUnwrap(IslandConversationEditor.client(provider))
            let archive = try IslandConversationEditor.package(for: client, in: temp)
            XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))
            let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: temp.appendingPathComponent("extension/package.json"))) as? [String: Any]
            XCTAssertEqual(manifest?["activationEvents"] as? [String], ["onUri"])
            XCTAssertEqual(manifest?["extensionKind"] as? [String], ["ui"])
            let config = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: temp.appendingPathComponent("extension/navigation.json")))
            XCTAssertEqual(config["scheme"], client.scheme)
            XCTAssertEqual(config["support"], client.support.path)
            let actual = try String(contentsOf: temp.appendingPathComponent("extension/extension.js"), encoding: .utf8)
            XCTAssertEqual(actual, IslandConversationEditor.handler)
        }
        XCTAssertNil(IslandConversationEditor.client(.devinCLI))
    }

    func testConversationNavigationAcrossTaskStatesAndProviders() {
        let id = UUID()
        for status in IslandTaskStatus.allCases {
            var data = IslandTaskDetailData(entries: [], confirmation: nil, status: status, desktopThreadID: id)
            XCTAssertEqual(data.conversationURL?.lastPathComponent, id.uuidString.lowercased())
            data.confirmation = .init(question: .init("Q"), impact: .init(""))
            XCTAssertEqual(data.conversationURL?.lastPathComponent, id.uuidString.lowercased())
            data.provider = .claudeCode
            XCTAssertNil(data.conversationURL)
        }
    }

    func testThreadMetadataEnrichesHookTaskWithoutCreatingExecutionOrTurnUsage() async throws {
        let store = store(), model = IslandLiveStore(); connect(store, model)
        let fields = CodexLocalRolloutThreadMetadata(title: "QuotaView development", titleIsExplicitName: true,
            model: "gpt-6.1-sol", reasoningEffort: "ultra", cumulativeTotalTokens: 286_605_242)
        await store.receiveLocalRecord(metadata(fields), replay: true)
        XCTAssertNil(store.snapshot); XCTAssertTrue(model.tasks.isEmpty)
        XCTAssertNil(store.title(for: hash("chat")), "Metadata alone does not admit a task")
        store.receive(event())
        let task = try XCTUnwrap(model.tasks.first)
        XCTAssertEqual(task.title, "QuotaView development"); XCTAssertEqual(task.model, "gpt-6.1-sol")
        XCTAssertEqual(task.effort, "ultra"); XCTAssertEqual(task.tokens, 286_605_242)
        XCTAssertEqual(task.turnKey, hash("one")); XCTAssertEqual(task.status, .thinking)
        XCTAssertTrue(task.requests.isEmpty); XCTAssertTrue(task.entries.isEmpty)
        XCTAssertNil(store.currentTurnTokenUsage, "Thread cumulative totals never become consumed turn usage")
        XCTAssertEqual(store.titleSource(for: hash("chat")), .explicitName)
        await store.receiveLocalRecord(metadata(.init(title: "Old first prompt", model: "", reasoningEffort: "",
            cumulativeTotalTokens: 10)), replay: true)
        model.setTitle("widget", for: hash("chat"), source: .fallback)
        XCTAssertEqual(model.tasks[0].title, "QuotaView development")
        XCTAssertEqual(model.tasks[0].model, "gpt-6.1-sol"); XCTAssertEqual(model.tasks[0].tokens, 286_605_242)
        await store.receiveLocalRecord(metadata(.init(title: "Wrong root", titleIsExplicitName: true)), replay: true, generation: 99)
        XCTAssertEqual(model.tasks[0].title, "QuotaView development")
        _ = await store.stop()
    }

    func testStartlessExactTurnTokenReplayUsesActiveHookProofAndKeepsState() async throws {
        let store = store(), model = IslandLiveStore(); connect(store, model)
        var follows: [CodexLocalRolloutThreadIdentity] = []
        store.localThreadActivityDidReceive = { identity, active in if active { follows.append(identity) } }
        let now = Date(); store.receive(event(at: now))
        let update = CodexActivityTokenUsageUpdate(sessionHash: hash("chat"), turnHash: hash("one"),
            cumulativeTotalTokens: 295_897_857, lastReportedTotalTokens: 100,
            directTurnTotalTokens: 17_441_511, occurredAt: now.addingTimeInterval(1))
        let replay = CodexLocalRolloutDecodedRecord(eventID: nil, update: .tokenUsageReplay([update]),
            requiresLiveConfirmation: true, threadIdentity: .init(threadID: "chat", sessionHash: hash("chat"), sessionKind: .user))
        await store.receiveLocalRecord(replay, replay: true)
        XCTAssertEqual(store.currentTurnTokenUsage, 17_441_511)
        XCTAssertEqual(follows.map(\.threadID), ["chat"], "Exact active proof also restores read-only owner discovery")
        XCTAssertEqual(model.tasks[0].tokens, 295_897_857)
        XCTAssertEqual(model.tasks[0].turnKey, hash("one")); XCTAssertEqual(model.tasks[0].status, .thinking)
        XCTAssertEqual(model.tasks.count, 1); XCTAssertTrue(model.tasks[0].requests.isEmpty)
        let progress = try content(["type": "message", "id": "public", "text": "Checking bounded current data", "presentationRecovery": true])
        store.receiveLocalPublicContent(progress)
        XCTAssertEqual(model.tasks[0].publicProgress, "Checking bounded current data")
        store.receive(event(.stop, at: now.addingTimeInterval(2)))
        let oldCount = model.tasks[0].entries.count
        store.receiveLocalPublicContent(try content(["type": "message", "id": "late", "text": "Late replay", "presentationRecovery": true]))
        XCTAssertEqual(model.tasks[0].entries.count, oldCount, "A finished execution no longer authorizes recovery")
        _ = await store.stop()
    }

    func testLateHookFirstObservationAcceptsEarlierExactTurnCumulativeDisplayWithoutRegression() async throws {
        let store = store(), model = IslandLiveStore(); connect(store, model)
        let observedAt = Date(); store.receive(event(.preToolUse, at: observedAt))
        XCTAssertEqual(model.tasks[0].startedAt, observedAt)
        let earlier = CodexActivityTokenUsageUpdate(sessionHash: hash("chat"), turnHash: hash("one"),
            cumulativeTotalTokens: 295_897_857, lastReportedTotalTokens: 100,
            directTurnTotalTokens: 17_441_511, occurredAt: observedAt.addingTimeInterval(-60))
        await store.receiveLocalRecord(.init(eventID: nil, update: .tokenUsageReplay([earlier]), requiresLiveConfirmation: true,
            threadIdentity: .init(threadID: "chat", sessionHash: hash("chat"), sessionKind: .user)), replay: true)
        XCTAssertEqual(model.tasks[0].tokens, 295_897_857)
        XCTAssertEqual(model.tasks[0].turnKey, hash("one")); XCTAssertEqual(model.tasks[0].activityStatus, .working)
        XCTAssertEqual(store.currentTurnTokenUsage, 17_441_511)
        model.receiveToken(.init(sessionHash: hash("chat"), turnHash: hash("one"),
            cumulativeTotalTokens: 286_605_242, lastReportedTotalTokens: 10, occurredAt: observedAt.addingTimeInterval(-120)))
        XCTAssertEqual(model.tasks[0].tokens, 295_897_857, "Older cumulative snapshots never reduce the display")
        model.receiveToken(.init(sessionHash: hash("chat"), turnHash: hash("another-turn"),
            cumulativeTotalTokens: 400_000_000, lastReportedTotalTokens: 10, occurredAt: observedAt))
        XCTAssertEqual(model.tasks[0].tokens, 295_897_857, "A different turn cannot attach through an earlier timestamp exception")
        _ = await store.stop()
    }

    func testOldTurnReplayCannotRestoreTokensOrPublicProgressIntoNewTurn() async throws {
        let store = store(), model = IslandLiveStore(); connect(store, model)
        let now = Date(); store.receive(event(at: now))
        store.receive(event(.stop, at: now.addingTimeInterval(1)))
        store.receive(event(turn: "two", at: now.addingTimeInterval(2)))
        let old = CodexActivityTokenUsageUpdate(sessionHash: hash("chat"), turnHash: hash("one"),
            cumulativeTotalTokens: 300, lastReportedTotalTokens: 10, directTurnTotalTokens: 20,
            occurredAt: now.addingTimeInterval(3))
        await store.receiveLocalRecord(.init(eventID: nil, update: .tokenUsageReplay([old]), requiresLiveConfirmation: true,
            threadIdentity: .init(threadID: "chat", sessionHash: hash("chat"), sessionKind: .user)), replay: true)
        store.receiveLocalPublicContent(try content(["type": "message", "id": "old", "text": "Old turn", "presentationRecovery": true]))
        model.receiveThreadMetadata(.init(title: "Stale title", titleIsExplicitName: true, model: "old", cumulativeTotalTokens: 300),
            identity: .init(sessionHash: hash("chat"), turnHash: hash("one")))
        XCTAssertEqual(model.tasks[0].turnKey, hash("two")); XCTAssertEqual(model.tasks[0].title, "widget")
        XCTAssertTrue(model.tasks[0].publicProgress.isEmpty); XCTAssertTrue(model.tasks[0].model.isEmpty)
        XCTAssertNil(store.currentTurnTokenUsage); XCTAssertNil(model.tasks[0].tokens)
        _ = await store.stop()
    }

    func testSparseNativeAndLocalMetadataPreserveExactTurnLabelsAndRankedTitle() throws {
        let model = IslandLiveStore(), session = hash("chat"), turn = hash("one")
        model.receiveLegacy(event())
        model.receiveLocalContent(try content(["type": "metadata", "title": "Actual task", "model": "gpt-6.1-sol", "effort": "ultra"]))
        model.setTitle("widget", for: session, source: .fallback)
        XCTAssertEqual(model.tasks[0].title, "Actual task")
        func wire(_ method: String, _ params: [String: Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["method": method, "params": params])
        }
        model.receive(try wire("thread/snapshot", ["thread": ["id": "chat", "source": "cli", "name": "Explicit name",
            "model": "old-thread-model", "reasoningEffort": "low", "status": ["type": "active"]]]))
        XCTAssertEqual(model.tasks[0].title, "Explicit name")
        XCTAssertEqual(model.tasks[0].model, "gpt-6.1-sol"); XCTAssertEqual(model.tasks[0].effort, "ultra")
        model.receive(try wire("turn/started", ["threadId": "chat", "turn": ["id": "one"], "model": "", "reasoningEffort": " "]))
        model.receive(try wire("thread/snapshot", ["thread": ["id": "chat", "source": "cli", "name": "", "title": "Old first prompt",
            "model": " ", "reasoningEffort": "", "status": ["type": "active"]]]))
        model.receiveLocalContent(try content(["type": "metadata", "title": " ", "model": "", "effort": " "]))
        model.receiveThreadMetadata(.init(title: "Old first prompt", model: "old", reasoningEffort: "low"),
            identity: .init(sessionHash: session, turnHash: turn))
        XCTAssertEqual(model.tasks[0].title, "Explicit name")
        XCTAssertEqual(model.tasks[0].model, "gpt-6.1-sol"); XCTAssertEqual(model.tasks[0].effort, "ultra")
    }

    func testPresentationRecoveryToolsAndOutputsDoNotChangeLiveWorkOrSettleRequests() throws {
        let model = IslandLiveStore(); model.receiveLegacy(event())
        model.receiveLocalContent(try content(["type": "tool", "id": "current", "name": "exec_command", "text": "{\"cmd\":\"current work\"}"]))
        let currentOperation = model.tasks[0].operation
        model.receiveLegacy(.init(event: .permissionRequest, sessionHash: hash("chat"), turnHash: hash("one"),
            sessionKind: .user, source: .hook, toolCallHash: hash("current"), occurredAt: Date()))
        let requests = model.tasks[0].requests.count
        model.receiveLocalContent(try content(["type": "tool", "id": "historic", "name": "exec_command", "text": "{\"cmd\":\"old work\"}", "presentationRecovery": true]))
        model.receiveLocalContent(try content(["type": "output", "id": "current", "text": "old result", "presentationRecovery": true]))
        XCTAssertEqual(model.tasks[0].activeItems.count, 1)
        XCTAssertEqual(model.tasks[0].activeItems["current"], currentOperation)
        XCTAssertEqual(model.tasks[0].activityStatus, .working)
        XCTAssertEqual(model.tasks[0].requests.count, requests)
        XCTAssertFalse(model.tasks[0].resolvedCallHashes.contains(hash("current")))
        XCTAssertEqual(model.tasks[0].entries.first(where: { $0.publicItem?.sourceID == "historic" })?.publicItem?.status, "completed")
    }
}
