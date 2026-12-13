import Foundation
import ApplicationServices
import XCTest
import SQLite3
import QuotaViewCore
@testable import QuotaView

final class NativeAgentRuntimeSmokeTests: XCTestCase {
    @MainActor
    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(condition(), "The native event did not reach the expected runtime state")
    }
    private func execute(_ executable: URL, arguments: [String], input: Data? = nil, environment: [String:String]? = nil, directory: URL? = nil) async throws -> (Int32, String) {
        let process=Process(), output=Pipe(), stdin=Pipe()
        process.executableURL=executable; process.arguments=arguments; process.currentDirectoryURL=directory
        if let environment { process.environment=environment }
        process.standardOutput=output; process.standardError=output
        if let input { process.standardInput=stdin; stdin.fileHandleForWriting.write(input); try stdin.fileHandleForWriting.close() }
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler={ continuation.resume(returning:$0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing:error) }
        }
        return (status,String(decoding:output.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self))
    }
    func testQoderHooksPreserveThirdPartySettingsAndStayObservationOnly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let home = root.appendingPathComponent("agent's home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = home.appendingPathComponent("settings.json")
        let original = #"{"version":9,"general":{"enableAutoUpdate":false},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"original"}]}],"FutureEvent":[{"custom":true}]}}"#
        try Data(original.utf8).write(to: config)
        let installer = NativeAgentInstaller(provider:.qoder,socketURL:root.appendingPathComponent("fixture.sock"),
            authenticationToken:"fixture",homeOverride:home,supportOverride:root.appendingPathComponent("QA's data"),helperOverride:URL(fileURLWithPath:"/usr/bin/true"))
        _ = try installer.configure(enabled:true)
        let once = try Data(contentsOf:config)
        _ = try installer.configure(enabled:true)
        XCTAssertEqual(once, try Data(contentsOf:config))
        _ = try installer.configure(enabled:false)
        let restored = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:config)) as? NSDictionary)
        XCTAssertEqual(restored, try JSONSerialization.jsonObject(with:Data(original.utf8)) as? NSDictionary)
        let disabled = Data(#"{"disableAllHooks":true}"#.utf8)
        try disabled.write(to:config)
        XCTAssertThrowsError(try installer.configure(enabled:true))
        XCTAssertEqual(try Data(contentsOf:config),disabled)
    }

    @MainActor
    func testZCodeAndPiHooksDeliverIndependentTurnsWithoutApproving() async throws {
        let root = URL(fileURLWithPath: "/private/tmp/qv-native-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = URL(fileURLWithPath: ProcessInfo.processInfo.environment["QV_NATIVE_HELPER"] ??
            FileManager.default.currentDirectoryPath + "/.build/debug/QuotaViewActivityHook")
        let suite = "QuotaView.NewAgents." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults), island = IslandSession()
        defer { island.stop() }
        XCTAssertFalse(preferences.zCodeEnabled || preferences.piEnabled || preferences.workBuddyEnabled || preferences.qoderEnabled)
        for agent in [IslandAgentProvider.zCode, .pi] {
            let home = root.appendingPathComponent(agent.rawValue)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            let installer = NativeAgentInstaller(provider: agent, socketURL: root.appendingPathComponent(agent.rawValue + ".sock"),
                authenticationToken: "fixture", homeOverride: home, supportOverride: root.appendingPathComponent(agent.rawValue + "-support"), helperOverride: helper)
            let config = home.appendingPathComponent("config.json")
            let foreign = #"{"hooks":{"events":{"Stop":[{"hooks":[{"type":"process","command":"other"}]}]}},"theme":"original"}"#
            if agent == .zCode {
                try Data(foreign.utf8).write(to: config)
                preferences.zCodeEnabled = true
            } else { preferences.piEnabled = true }
            let runtime = NativeAgentRuntime(provider: agent, preferences: preferences, island: island, defaults: defaults, installer: installer)
            runtime.start()
            defer { runtime.stop() }
            try await waitFor { runtime.status == .waiting }
            let ext = home.appendingPathComponent("extensions/" + installer.marker + ".js")
            if agent == .pi {
                let source = try String(contentsOf: ext, encoding: .utf8)
                XCTAssertTrue(source.contains("tool_execution_") && source.contains("PostToolUseFailure"))
                XCTAssertFalse(source.contains("__ROUTE_PATH__"))
            }
            let key = CodexActivityPrivacy.hashIdentifier(agent.rawValue + ":test-session")
            let events = agent == .pi ? ["UserPromptSubmit","PreToolUse","PostToolUse","Usage","Stop"] :
                                          ["UserPromptSubmit","PreToolUse","PermissionRequest","PostToolUse","Stop"]
            for (index, event) in events.enumerated() {
                var args = ["--agent-hook","--configuration",installer.route.path,"--event",event]
                if agent == .zCode {
                    let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf:config)) as? [String:Any])
                    let hooks = try XCTUnwrap(obj["hooks"] as? [String:Any])
                    let groups = try XCTUnwrap(hooks["events"] as? [String:[[String:Any]]])
                    let child = try XCTUnwrap((groups[event]?.last?["hooks"] as? [[String:Any]])?.first)
                    XCTAssertEqual(child["command"] as? String, installer.helper.path)
                    args = try XCTUnwrap(child["args"] as? [String])
                }
                let body: [String:Any] = ["hook_event_name":event,"session_id":"test-session","model":"fixture",
                     "tool_name":"Read","tool_use_id":"call","source_epoch":"start","source_sequence":index+1,
                     "turn_id":"turn","prompt":"hidden","tokens":23,"output_tokens":11,"usage_id":"u"]
                let response = try await execute(installer.helper, arguments: args, input: JSONSerialization.data(withJSONObject:body))
                XCTAssertEqual(response.0, 0)
                XCTAssertTrue(response.1.isEmpty)
                if index == 0 { try await waitFor { island.model.tasks.contains { $0.key == key && !$0.terminal } } }
            }
            try await waitFor { island.model.tasks.contains { $0.key == key && $0.status == .completed } }
            XCTAssertFalse(runtime.canHandleIslandRequests)
            if agent == .zCode { preferences.zCodeEnabled = false } else { preferences.piEnabled = false }
            try await waitFor { runtime.status == .disabled }
            if agent == .zCode {
                let after = try String(contentsOf:config, encoding:.utf8)
                XCTAssertTrue(after.contains("other") && after.contains("original"))
                XCTAssertFalse(after.contains("--agent-hook"))
            } else { XCTAssertFalse(FileManager.default.fileExists(atPath:ext.path)) }
        }
    }

    @MainActor
    func testInstalledCommandHooksReachIslandAndDisableWithdrawsOnlyTheirCards() async throws {
        let root=URL(fileURLWithPath:"/private/tmp/qv-native-"+UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let helper=URL(fileURLWithPath:ProcessInfo.processInfo.environment["QV_NATIVE_HELPER"] ?? FileManager.default.currentDirectoryPath+"/.build/debug/QuotaViewActivityHook")
        guard FileManager.default.isExecutableFile(atPath:helper.path) else { throw XCTSkip("Build QuotaViewActivityHook before the native IPC smoke") }
        let suite="QuotaView.NativeAgentSmoke."+UUID().uuidString
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let preferences=AppPreferences(defaults:defaults), island=IslandSession()
        defer { island.stop() }
        var runtimes:[NativeAgentRuntime]=[]
        defer { runtimes.forEach { $0.stop() } }
        let cases:[(IslandAgentProvider,String,String,String,String)] = [
            (.cursor,"hooks.json","beforeSubmitPrompt","stop","conversation_id"),
            (.qoder,"settings.json","UserPromptSubmit","Stop","session_id"),
            (.geminiCLI,"settings.json","BeforeAgent","AfterAgent","session_id"),
            (.copilotCLI,"","userPromptSubmitted","agentStop","sessionId")
        ]
        for (provider,filename,start,stop,sessionKey) in cases {
            let home=root.appendingPathComponent(provider.rawValue)
            try FileManager.default.createDirectory(at:home,withIntermediateDirectories:true)
            let installer=NativeAgentInstaller(provider:provider,socketURL:root.appendingPathComponent(provider.rawValue+".sock"),authenticationToken:"fixture",
                homeOverride:home,supportOverride:root.appendingPathComponent(provider.rawValue+"-support"),helperOverride:helper)
            switch provider {
            case .qoder: preferences.qoderEnabled=true
            case .cursor: preferences.cursorEnabled=true
            case .geminiCLI: preferences.geminiCLIEnabled=true
            case .copilotCLI: preferences.copilotCLIEnabled=true
            default: XCTFail()
            }
            let runtime=NativeAgentRuntime(provider:provider,preferences:preferences,island:island,defaults:defaults,installer:installer)
            runtimes.append(runtime); runtime.start()
            try await waitFor { runtime.status == .waiting }
            let route = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: installer.route)) as? [String: Any])
            XCTAssertEqual(route["interactiveApprovals"] as? Bool, false)
            let file=home.appendingPathComponent(filename.isEmpty ? "hooks/"+installer.marker+".json" : filename)
            let config=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:file)) as? [String:Any])
            let hooks=try XCTUnwrap(config["hooks"] as? [String:[[String:Any]]])
            func command(_ event:String) throws -> String {
                let entry=try XCTUnwrap(hooks[event]?.last)
                if provider == .geminiCLI || provider == .qoder { return try XCTUnwrap((entry["hooks"] as? [[String:Any]])?.first?["command"] as? String) }
                return try XCTUnwrap((entry["command"] ?? entry["bash"]) as? String)
            }
            let session="same-session"
            var payload:[String:Any]=[sessionKey:session,"hook_event_name":start,"generation_id":"turn","prompt":"PRIVATE_SMOKE_PROMPT"]
            let started=try await execute(URL(fileURLWithPath:"/bin/sh"),arguments:["-c",try command(start)],input:JSONSerialization.data(withJSONObject:payload))
            XCTAssertEqual(started.0,0,started.1)
            let key=CodexActivityPrivacy.hashIdentifier(provider.rawValue+":"+session)
            try await waitFor { runtime.status == .connected && island.model.tasks.contains { $0.key == key && !$0.terminal } }
            XCTAssertEqual(island.model.provider(for:key),provider)
            if provider == .qoder {
                for event in ["PreToolUse","PermissionRequest","PermissionDenied","PostToolUseFailure","PreCompact","PostCompact","SubagentStart","SubagentStop"] {
                    var fields = payload
                    fields["tool_name"] = "Bash"
                    fields["tool_use_id"] = "tool"
                    if event.hasPrefix("Subagent") { fields["agent_id"] = "child" }
                    fields["hook_event_name"] = event
                    let ack = try await execute(URL(fileURLWithPath:"/bin/sh"),arguments:["-c",try command(event)],input:JSONSerialization.data(withJSONObject:fields))
                    XCTAssertEqual(ack.0,0)
                    XCTAssertTrue(ack.1.isEmpty)
                    XCTAssertTrue(island.model.tasks.contains { $0.key == key && !$0.terminal })
                }
            }
            payload["hook_event_name"]=stop; payload["status"]="completed"; payload["stopReason"]="end_turn"
            let ended=try await execute(URL(fileURLWithPath:"/bin/sh"),arguments:["-c",try command(stop)],input:JSONSerialization.data(withJSONObject:payload))
            XCTAssertEqual(ended.0,0,ended.1)
            try await waitFor { island.model.tasks.contains { $0.key == key && $0.status == .completed } }
        }
        XCTAssertEqual(island.model.tasks.filter { $0.key != CodexActivityPrivacy.hashIdentifier("qoder:same-session:agent:child") }.count,cases.count,"Identical external session IDs must remain separate by provider")
        let countBeforeDisable = island.model.tasks.count
        preferences.cursorEnabled=false
        try await waitFor { runtimes[0].status == .disabled }
        XCTAssertEqual(island.model.tasks.count, countBeforeDisable - 1)
        XCTAssertFalse(island.model.tasks.contains { island.model.provider(for:$0.key) == .cursor })
        XCTAssertTrue(island.model.tasks.contains { island.model.provider(for:$0.key) == .qoder })
        let hooks=try String(contentsOf:root.appendingPathComponent("cursor/hooks.json"),encoding:.utf8)
        XCTAssertFalse(hooks.contains("--agent-hook"))
    }

    @MainActor
    func testClaudeConfirmedPlansReachCardThroughInstalledHook() async throws {
        let root = URL(fileURLWithPath: "/private/tmp/qv-cc-plan-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "QuotaView.PlanSmoke." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = AppPreferences(defaults: defaults), island = IslandSession()
        prefs.claudeCodeEnabled = true
        let helper = URL(fileURLWithPath: ProcessInfo.processInfo.environment["QV_NATIVE_HELPER"] ?? FileManager.default.currentDirectoryPath + "/.build/debug/QuotaViewActivityHook")
        let installer = ClaudeCodeInstaller(socketURL: root.appendingPathComponent("hook.sock"), authenticationToken: "fixture",
            configurationDirectory: root.appendingPathComponent("config"), supportDirectory: root.appendingPathComponent("support"),
            helperURL: helper, environment: [:])
        let runtime = ClaudeCodeRuntime(preferences: prefs, island: island, defaults: defaults, installer: installer,
            desktopHistoryURL: root.appendingPathComponent("plan-usage-history.json"))
        runtime.start()
        defer { runtime.stop(); island.stop() }
        try await waitFor { runtime.status == .awaitingEvent }
        let sessionID = UUID().uuidString
        func send(_ event: String, _ tool: String = "", _ call: String = "", _ result: [String: Any] = [:]) async throws {
            let payload: [String: Any] = ["session_id": sessionID, "hook_event_name": event, "tool_name": tool,
                                          "tool_use_id": call, "tool_response": result]
            let outcome = try await execute(installer.installedHelperURL, arguments: ["--claude-code", "--configuration", installer.routeURL.path],
                                            input: JSONSerialization.data(withJSONObject: payload))
            XCTAssertEqual(outcome.0, 0)
        }
        func confirmed(_ tool: String, _ id: String, _ result: [String: Any]) async throws {
            try await send("PreToolUse", tool, id)
            try await send("PostToolUse", tool, id, result)
        }
        func fraction() -> Double? {
            island.model.display(english: true, remaining: nil, enabled: true, privacy: false)
                .state.tasks.first?.renderState.approximateProgressFraction
        }
        try await send("UserPromptSubmit")
        for id in ["1", "2"] { try await confirmed("TaskCreate", "create" + id, ["task": ["id": id]]) }
        try await waitFor { island.model.tasks.first?.progress == 0 }
        try await confirmed("TaskUpdate", "update", ["success": true, "taskId": "1", "statusChange": ["from": "pending", "to": "in_progress"]])
        try await waitFor { fraction() == 0.05 }
        try await confirmed("TaskUpdate", "failed", ["success": false, "taskId": "1", "statusChange": ["to": "completed"]])
        XCTAssertEqual(fraction(), 0.05)
        try await confirmed("TaskList", "list", ["tasks": [["id": "1", "status": "completed"], ["id": "2", "status": "in_progress"]]])
        try await waitFor { fraction() == 0.55 }
        try await confirmed("TaskUpdate", "remove", ["success": true, "taskId": "2", "statusChange": ["from": "in_progress", "to": "deleted"]])
        try await waitFor { fraction() == 0.95 }
        try await send("PreToolUse", "TaskList", "late")
        try await send("Stop")
        try await waitFor { fraction() == 1 }
        try await send("UserPromptSubmit")
        try await send("PostToolUse", "TaskList", "late", ["tasks": [["id": "1", "status": "completed"]]])
        try await waitFor { island.model.tasks.first?.terminal == false }
        XCTAssertNil(island.model.tasks.first?.progress)
        try await confirmed("TodoWrite", "todos", ["newTodos": [["status": "pending"], ["status": "completed"]]])
        try await waitFor { fraction() == 0.5 }
        try await confirmed("TodoWrite", "clear", ["newTodos": []])
        try await waitFor { island.model.tasks.first?.progress == nil }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(fraction()), 0.5)
        try await send("StopFailure")
        try await waitFor { island.model.tasks.first?.terminal == true }
        XCTAssertLessThan(try XCTUnwrap(fraction()), 1)
    }

    @MainActor
    func testAntigravityLateDirectChildKeepsParentTurnIsolated() async throws {
        let root = URL(fileURLWithPath: "/private/tmp/qv-lineage-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "qv.lineage." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = AppPreferences(defaults: defaults), island = IslandSession()
        prefs.antigravityEnabled = true
        let installer = NativeAgentInstaller(provider: .antigravity, socketURL: root.appendingPathComponent("fixture.sock"),
            authenticationToken: "fixture", homeOverride: root.appendingPathComponent("config"))
        let bridge = ClaudeCodeBridge(socketURL: installer.socketURL, authenticationToken: "fixture")
        let context = NativeAgentHookContext(provider: .antigravity, preferences: prefs, island: island, installer: installer, bridge: bridge)
        context.running = true; context.listening = true
        let parent = UUID().uuidString, other = UUID().uuidString, child = UUID().uuidString
        let childID = try XCTUnwrap(UUID(uuidString: child))
        let button = AXUIElementCreateApplication(1001)
        let approval = AntigravityDesktopApproval.Card(conversation: childID, content: "fixture command", scope: .once,
            element: button, allow: button, deny: button)
        prefs.antigravityInteractiveApprovals = true
        let anti = AntigravityAgentAdapter(context: context, readsInstalledAccount: false, readApprovalCards: { sessions in
            sessions.contains(childID) ? [childID: approval] : [:]
        },
            pressApprovalButton: { _, _ in false }, answerNativeQuestion: { _, _, _ in false })
        let ingress = GenericHookAgentAdapter(context: context, devin: nil, antigravity: anti, openCode: nil, dsh: nil)
        defer { context.running = false; ingress.stop(); anti.stop(); island.stop() }
        func key(_ id: String) -> String { CodexActivityPrivacy.hashIdentifier("antigravity:" + id.lowercased()) }
        func send(_ name: String, _ session: String) throws {
            let payload: [String: Any] = ["hook_event_name": name, "session_id": session, "log_client": "antigravity",
                "rate_event_ms": Date().timeIntervalSince1970 * 1000, "first_step": 1]
            ingress.receive(.init(eventID: UUID().uuidString, kind: "hook", awaitsDecision: false,
                payload: try JSONSerialization.data(withJSONObject: payload)), homes: [], connected: {})
        }
        func writeHistory(_ session: String, _ answer: String, output: Int) throws {
            let dir = root.appendingPathComponent("antigravity/brain/" + session + "/.system_generated/logs")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let row: [String: Any] = ["step_index": 1, "type": "PLANNER_RESPONSE", "status": "DONE",
                "created_at": ISO8601DateFormatter().string(from: Date()), "content": answer, "input_tokens": 10, "output_tokens": output]
            try (JSONSerialization.data(withJSONObject: row) + Data([10])).write(to: dir.appendingPathComponent("transcript_full.jsonl"))
        }

        try send("TurnStarted", parent); try send("TurnStarted", other); try send("TurnStarted", child)
        try send("PreToolUse", child)
        let parentID = try XCTUnwrap(island.model.tasks.first { $0.key == key(parent) }?.id)
        let otherID = try XCTUnwrap(island.model.tasks.first { $0.key == key(other) }?.id)
        let turn = try XCTUnwrap(context.sessions[key(parent)]?.turn)
        let original = try XCTUnwrap(island.model.tasks.first { $0.key == key(child) })
        func parentTask() -> IslandLiveStore.TaskRecord? { island.model.tasks.first { $0.id == parentID } }
        island.model.receiveObservedPlan(.init(statuses: ["done", "pending"], completedStatus: "done"), key: key(parent), turn: turn)
        let progress = try XCTUnwrap(parentTask()?.progress)
        try writeHistory(parent, "Parent answer", output: 11)
        try send("Usage", parent)
        try await waitFor { parentTask()?.tokens == 21 }
        let rate = try XCTUnwrap(parentTask()?.outputRate)

        try await waitFor { island.model.tasks.first { $0.key == key(child) }?.requests.first?.value.protocolRequest != nil }
        let oldApproval = try XCTUnwrap(island.model.tasks.first { $0.key == key(child) }?.requests.first?.value.protocolRequest)
        XCTAssertEqual(island.model.antigravityResponseCapability?(oldApproval), true)
        // The child's own plan is already visible on its provisional card when the relation arrives.
        let childLogs = root.appendingPathComponent("antigravity/brain/" + child + "/.system_generated/logs")
        try FileManager.default.createDirectory(at: childLogs, withIntermediateDirectories: true)
        let plan: [String: Any] = ["step_index": 1, "type": "PLANNER_RESPONSE", "status": "DONE",
            "created_at": ISO8601DateFormatter().string(from: Date()),
            "tool_calls": [["name": "update_steps", "args": ["steps": [["status": "done"], ["status": "done"]]]]]]
        try (JSONSerialization.data(withJSONObject: plan) + Data([10])).write(to: childLogs.appendingPathComponent("transcript_full.jsonl"))
        try await waitFor { island.model.tasks.first { $0.key == key(child) }?.progress == 0.95 }
        XCTAssertEqual(parentTask()?.progress, progress)
        XCTAssertNotEqual(progress, 0.95)

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("antigravity/conversation_summaries.db").path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE conversation_summaries(conversation_id TEXT PRIMARY KEY,parent_conversation_id TEXT,agent_name TEXT); INSERT INTO conversation_summaries VALUES ('" + child + "','" + parent + "','browser')", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        func rows(_ id: Int) -> [IslandSubagentPresentation] {
            island.model.display(english: true, remaining: nil, enabled: true, privacy: false).sessionMetadata[id]?.subagents ?? []
        }
        try await waitFor { rows(parentID).first?.title == "browser" }
        XCTAssertTrue(rows(otherID).isEmpty)
        XCTAssertEqual(island.model.antigravityResponseCapability?(oldApproval), false)
        XCTAssertEqual(Set(island.model.tasks.map(\.id)), Set([parentID, otherID]))
        let migrated = try XCTUnwrap(island.model.subagents[key(child)])
        XCTAssertEqual(migrated.startedAt, original.startedAt)
        XCTAssertEqual(migrated.status, original.activityStatus)

        try writeHistory(child, "Child answer", output: 90)
        try send("Usage", child); try send("Stop", child)
        try await waitFor { island.antigravityUsage?.total == 121 }
        XCTAssertEqual(island.model.subagents[key(child)]?.status, .completed)
        XCTAssertTrue(rows(parentID).isEmpty)
        XCTAssertEqual(parentTask()?.terminal, false)
        XCTAssertEqual(parentTask()?.turnKey, turn)
        XCTAssertEqual(parentTask()?.progress, progress)
        XCTAssertEqual(parentTask()?.tokens, 21)
        XCTAssertEqual(parentTask()?.outputRate, rate)
        XCTAssertFalse(parentTask()?.entries.contains { $0.text.chinese == "Child answer" } ?? true)
        XCTAssertEqual(context.sessions[key(other)]?.active, true)
        try send("Stop", parent)
        try await waitFor {
            island.model.display(english: true, remaining: nil, enabled: true, privacy: false)
                .taskDetails[parentID]?.finalResponse?.text.chinese == "Parent answer"
        }
        XCTAssertEqual(parentTask()?.tokens, 21)
    }

    func testAntigravityLineageRequiresNativeHeaderOrDatabase() throws {
        let root = URL(fileURLWithPath: "/private/tmp/qv-origin-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let child = UUID().uuidString, parent = UUID().uuidString.lowercased()
        let logs = root.appendingPathComponent("antigravity/brain/" + child + "/.system_generated/logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let header = "The following is a <SYSTEM_MESSAGE> not actually sent by the user. It is provided by the system as important information to pay attention to.\n\n<SYSTEM_MESSAGE>\n[Message] timestamp=2026-11-28T00:00:00Z sender=" + parent + " priority=normal"
        let file = logs.appendingPathComponent("transcript.jsonl")
        func write(_ source: String, _ type: String, _ content: String, step: Int = 0) throws {
            let row: [String: Any] = ["step_index": step, "source": source, "type": type, "content": content]
            try (JSONSerialization.data(withJSONObject: row) + Data([10])).write(to: file)
        }
        func relation() -> AntigravityHistory.Lineage? { AntigravityHistory.lineage(root: root, session: child, client: nil) }
        try write("SYSTEM", "SYSTEM_MESSAGE", header)
        XCTAssertEqual(relation(), .child(parent: parent, role: nil))
        try write("SYSTEM", "SYSTEM_MESSAGE", "quoted text\n" + header)
        XCTAssertNil(relation())
        try write("SYSTEM", "SYSTEM_MESSAGE", header, step: 1)
        XCTAssertNil(relation())
        try write("SYSTEM", "SYSTEM_MESSAGE", header.replacingOccurrences(of: parent, with: child))
        XCTAssertNil(relation())
        try write("USER_EXPLICIT", "USER_INPUT", header)
        XCTAssertEqual(relation(), .root)
        try Data(repeating: 65, count: 5000).write(to: file)
        XCTAssertNil(relation())
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("antigravity/conversation_summaries.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE conversation_parents(conversation_id TEXT PRIMARY KEY,parent_id TEXT); INSERT INTO conversation_parents VALUES ('" + child + "','" + parent + "')", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(relation(), .child(parent: parent, role: nil))
        let duplicate = root.appendingPathComponent("antigravity-cli/brain/" + child + "/.system_generated/logs")
        try FileManager.default.createDirectory(at: duplicate, withIntermediateDirectories: true)
        XCTAssertNil(relation())
        XCTAssertEqual(AntigravityHistory.lineage(root: root, session: child, client: "antigravity"), .child(parent: parent, role: nil))
    }

    @MainActor
    func testAntigravityInvocationAndBackgroundStop() async throws {
        let root = URL(fileURLWithPath: "/private/tmp/qv-ag-" + UUID().uuidString.prefix(8))
        let home = root.appendingPathComponent("config")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = home.appendingPathComponent("hooks.json")
        try Data(#"{"other":{"enabled":false}}"#.utf8).write(to: config)
        let suite = "QuotaView.AntigravitySmoke." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = AppPreferences(defaults: defaults), island = IslandSession()
        prefs.codexActivityIslandEnabled = false
        let helper = URL(fileURLWithPath: ProcessInfo.processInfo.environment["QV_NATIVE_HELPER"] ?? FileManager.default.currentDirectoryPath + "/.build/debug/QuotaViewActivityHook")
        let installer = NativeAgentInstaller(provider: .antigravity, socketURL: root.appendingPathComponent("hook.sock"), authenticationToken: "fixture", homeOverride: home, supportOverride: root.appendingPathComponent("support"), helperOverride: helper)
        var nativeCard: AntigravityDesktopApproval.Card?
        typealias Cards = [UUID: AntigravityDesktopApproval.Card]
        var holdNextPoll = false
        var heldPoll: CheckedContinuation<Cards, Never>?
        var oldReadReturned = false
        defer { heldPoll?.resume(returning: [:]) }
        var pressed: [AXUIElement] = []
        var answers: [String] = []
        let runtime = NativeAgentRuntime(provider: .antigravity, preferences: prefs, island: island, defaults: defaults, installer: installer,
            readApprovalCards: { sessions in
                if holdNextPoll {
                    holdNextPoll = false
                    let cards: Cards = await withCheckedContinuation { heldPoll = $0 }
                    oldReadReturned = true
                    return cards
                }
                guard let nativeCard, sessions.contains(nativeCard.conversation) else { return [:] }
                return [nativeCard.conversation: nativeCard]
            }, pressApprovalButton: { card, allowed in
                guard let deny = card.deny else { return false }
                pressed.append(allowed ? card.allow : deny)
                return true
            }, answerNativeQuestion: { _, answer, current in
                guard current() else { return false }
                answers.append(answer)
                nativeCard = nil
                return true
            })
        defer { runtime.stop(); island.stop() }
        prefs.antigravityEnabled = true
        runtime.start()
        try await waitFor { runtime.status == .waiting }
        let groups = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any])
        let hooks = try XCTUnwrap(groups[installer.marker] as? [String: Any])
        let id = UUID().uuidString
        let relative = "antigravity/brain/" + id + "/.system_generated/logs/"
        let dir = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let database = root.appendingPathComponent("antigravity/conversation_summaries.db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE conversation_summaries(conversation_id TEXT PRIMARY KEY, title TEXT, preview TEXT); INSERT INTO conversation_summaries VALUES ('" + id + "', '', 'Preview title')", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let stamp = ISO8601DateFormatter().string(from: Date())
        let record: [String: Any] = ["step_index": 12, "type": "PLANNER_RESPONSE", "status": "DONE", "created_at": stamp,
            "content": "Public answer", "thinking": "private reasoning", "input_tokens": 100, "cache_read_tokens": 50, "output_tokens": 24]
        let older: [String: Any] = ["step_index": 1, "type": "PLANNER_RESPONSE", "status": "DONE", "created_at": stamp,
            "content": "Earlier turn", "input_tokens": 10, "output_tokens": 5]
        var lines = Data()
        lines.append(try JSONSerialization.data(withJSONObject: older)); lines.append(10)
        try lines.write(to: dir.appendingPathComponent("transcript_full.jsonl"))
        let chunks = dir.appendingPathComponent("chunks/transcript_full")
        try FileManager.default.createDirectory(at: chunks, withIntermediateDirectories: true)
        var mirror = lines
        mirror.append(try JSONSerialization.data(withJSONObject: record)); mirror.append(10)
        try mirror.write(to: chunks.appendingPathComponent("00000000.jsonl"))
        func append(_ row: [String: Any]) throws {
            let transcript = try FileHandle(forWritingTo: dir.appendingPathComponent("transcript_full.jsonl"))
            defer { try? transcript.close() }
            try transcript.seekToEnd()
            try transcript.write(contentsOf: JSONSerialization.data(withJSONObject: row) + Data([10]))
        }
        var payload: [String: Any] = ["conversationId": id, "initialNumSteps": 5, "invocationNum": 0, "modelName": "fixture-model", "transcriptPath": FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/" + relative + "transcript.jsonl").path]
        func send(_ event: String) async throws {
            var entry = try XCTUnwrap((hooks[event] as? [[String: Any]])?.first)
            if let handlers = entry["hooks"] as? [[String: Any]] { entry = try XCTUnwrap(handlers.first) }
            let command = try XCTUnwrap(entry["command"] as? String)
            let result = try await execute(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", command], input: JSONSerialization.data(withJSONObject: payload))
            XCTAssertEqual(result.0, 0)
            if event == "PreToolUse" {
                XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(result.1.utf8)) as? [String: String], ["decision": "allow"])
            }
        }
        try await send("PreInvocation")
        try await waitFor { island.model.tasks.first?.model == "fixture-model" }
        try await waitFor { island.model.tasks.first?.title == "Preview title" }
        let focusTitle = "Checking the current branch"
        let focus: [String: Any] = ["step_index": 6, "type": "PLANNER_RESPONSE", "status": "DONE",
            "created_at": ISO8601DateFormatter().string(from: Date()), "content": "", "thinking": "private reasoning",
            "tool_calls": [["name": "other", "args": ["focus": "unrelated focus"]],
                           ["name": "update_focus", "args": ["focus": focusTitle, "extra": "private argument"]]]]
        try append(focus)
        try append(focus)
        // No intervening hook. The new step must reach both live projections.
        try await waitFor {
            island.model.display(english: true, remaining: nil, enabled: true, privacy: false)
                .state.tasks.first?.renderState.operation == focusTitle
        }
        let active = island.model.display(english: true, remaining: nil, enabled: true, privacy: false)
        XCTAssertEqual(active.taskDetails.values.first?.entries.filter { $0.text.chinese == focusTitle && $0.kind == .progress }.count, 1)
        var liveDetail = try XCTUnwrap(active.taskDetails.values.first)
        liveDetail.entries.append(.init(text: .init("Other public commentary"), publicItem: .init(category: .message,
            sourceID: "later", turnID: "fixture", messagePhase: "commentary")))
        XCTAssertEqual(IslandTaskDetailSelection(data: liveDetail).focus.first?.text.chinese, focusTitle)
        XCTAssertNil(liveDetail.finalResponse)
        XCTAssertFalse(active.taskDetails.values.flatMap(\.entries).contains { ["unrelated focus", "private argument", "private reasoning"].contains($0.text.chinese) })
        XCTAssertNil(island.model.tasks.first?.progress, "A focus title alone has no denominator")
        func appendPlan(_ statuses: [String], step: Int) throws {
            var row = focus
            row["step_index"] = step
            row["tool_calls"] = [["name": "update_steps", "args": ["steps": statuses.map { ["status": $0, "title": "private plan title"] }]]]
            try append(row)
        }
        try appendPlan(["done", "in_progress", "pending", "pending"], step: 8)
        try await waitFor { island.model.tasks.first?.progress == 0.275 }
        func fraction() -> Double? {
            island.model.display(english: true, remaining: nil, enabled: true, privacy: false).state.tasks.first?.renderState.approximateProgressFraction
        }
        XCTAssertEqual(fraction(), 0.275)
        try appendPlan(["done", "done", "done", "done"], step: 9)
        try appendPlan(["pending"], step: 8) // An older step can be replayed after the newer snapshot.
        try appendPlan(["unknown"], step: 10)
        try await waitFor { fraction() == 0.95 }
        XCTAssertFalse(island.model.tasks.flatMap(\.entries).contains { $0.text.chinese.contains("private plan title") })
        try append(record)
        payload.removeValue(forKey: "initialNumSteps")
        payload.removeValue(forKey: "transcriptPath")
        try await send("PostInvocation")
        try await send("PostInvocation")
        try await waitFor { island.model.tasks.first?.tokens == 174 && island.model.tasks.first?.outputRate != nil }
        payload["toolCall"] = ["name": "view_file"]
        try await send("PreToolUse"); try await send("PostToolUse")
        for tool in ["read_file", "run_command", "write_to_file", "ask_permission"] {
            payload["toolCall"] = ["name": tool, "args": ["Path": "/fixture", "CommandLine": "fixture", "Cwd": "/fixture"]]
            payload["stepIdx"] = 10
            try await send("PreToolUse")
            XCTAssertTrue(island.model.tasks.first?.requests.isEmpty == true)
            try await send("PostToolUse")
        }
        let savedRoute = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: installer.route)) as? [String: Any])
        XCTAssertEqual(savedRoute["interactiveApprovals"] as? Bool, false)
        let conversation = try XCTUnwrap(UUID(uuidString: id))
        let allow = AXUIElementCreateApplication(1001), deny = AXUIElementCreateApplication(1002)
        func card(_ content: String, scope: AntigravityDesktopApproval.Scope = .once) -> AntigravityDesktopApproval.Card {
            .init(conversation: conversation, content: content, scope: scope, element: AXUIElementCreateApplication(1000), allow: allow, deny: deny)
        }
        for (mode, answer) in [("choose", "Orange"), ("type", "A different fruit"), ("superseded", "Apple")] {
            let question = AntigravityDesktopApproval.NativeQuestion(options: [
                .init(label: "Orange", radio: allow), .init(label: "Apple", radio: deny)],
                writeInRadio: AXUIElementCreateApplication(1237), field: AXUIElementCreateApplication(1238))
            nativeCard = .init(conversation: conversation, content: "Fruit? " + mode,
                scope: nil, element: AXUIElementCreateApplication(1239), allow: allow, deny: nil, question: question)
            try await waitFor { island.model.tasks.first?.requests.first?.value.protocolRequest?.kind == .questions }
            let task = try XCTUnwrap(island.model.tasks.first), pending = try XCTUnwrap(task.requests.first?.value)
            let wire = try XCTUnwrap(pending.protocolRequest), q = try XCTUnwrap(wire.questions.first)
            XCTAssertNil(wire.questionSkipResult)
            XCTAssertEqual(IslandApprovalLayout(wire), .questions)
            var draft = IslandApprovalDraft()
            if mode == "type" { draft.setAnswer(answer, for: q) } else { draft.selectAnswer(answer, for: q) }
            if mode == "superseded" { nativeCard = nil }
            island.model.submit(task.id, requestID: pending.id, decision: .reply(try XCTUnwrap(draft.result(for: wire))))
            try await waitFor { island.model.tasks.first?.requests.isEmpty == true }
        }
        XCTAssertEqual(answers, ["Orange", "A different fruit"])
        for choice in ["stale", "changed", "accept", "scoped", "decline", "native", "disable"] {
            nativeCard = card("Exact native target: " + choice, scope: choice == "scoped" ? .project : .once)
            try await waitFor { island.model.tasks.first?.requests.first?.value.protocolRequest?.isAntigravity == true }
            let task = try XCTUnwrap(island.model.tasks.first)
            let display = island.model.display(english: true, remaining: nil, enabled: true, privacy: false)
            let request = try XCTUnwrap(display.taskDetails[task.id]?.confirmation)
            let wire = try XCTUnwrap(request.protocolRequest)
            XCTAssertTrue(request.canRespond)
            XCTAssertEqual(wire.params["command"].text, nativeCard?.content)
            XCTAssertEqual(wire.actions.first?.label.english, nativeCard?.scope?.label.english)
            XCTAssertEqual(wire.actions.map { $0.result["decision"].text }, ["accept", "decline"])
            if choice == "disable" { prefs.antigravityInteractiveApprovals = false }
            else if choice == "native" { nativeCard = nil }
            else {
                if choice == "stale" { nativeCard = nil }
                if choice == "changed" { nativeCard = card("Updated target", scope: .always) }
                island.model.submit(task.id, requestID: request.id, decision: .reply(.object(["decision": .string(choice == "decline" ? "decline" : "accept")])))
            }
            try await waitFor { island.model.tasks.first?.requests.isEmpty == true }
            if choice == "stale" || choice == "changed" { XCTAssertTrue(pressed.isEmpty) }
        }
        XCTAssertEqual(pressed, [allow, allow, deny])
        payload["terminationReason"] = "EXECUTOR_TERMINATION_REASON_NO_TOOL_CALL"; payload["fullyIdle"] = false
        try await send("Stop")
        XCTAssertNotEqual(island.model.tasks.first?.status, .completed)
        payload["fullyIdle"] = true
        try await send("Stop")
        try await waitFor { island.model.tasks.first?.status == .completed }
        XCTAssertEqual(island.model.tasks.first?.tokens, 174)
        XCTAssertNotNil(island.model.tasks.first?.averageOutputRate)
        try await waitFor { island.model.tasks.first?.entries.contains { $0.kind == .result && $0.text.chinese == "Public answer" } == true }
        XCTAssertFalse(island.model.tasks.flatMap(\.entries).contains { ["private reasoning", "Earlier turn"].contains($0.text.chinese) })
        await runtime.refreshAntigravityUsage()
        var display = island.model.display(english: true, remaining: nil, enabled: true, privacy: false)
        XCTAssertEqual(display.taskDetails.values.first?.finalResponse?.text.chinese, "Public answer")
        XCTAssertEqual(display.state.tasks.first?.renderState.approximateProgressFraction, 1)
        display.antigravityUsage = island.antigravityUsage
        let board = IslandBoardState()
        board.update(display, reduceMotion: true)
        board.openUsage()
        XCTAssertTrue(board.showsUsage)
        board.usageProvider = .antigravity
        XCTAssertEqual(board.effectiveUsageProvider, .antigravity)
        board.openReset()
        XCTAssertFalse(board.showsReset)
        display.antigravityUsage = nil
        board.update(display, reduceMotion: true)
        XCTAssertEqual(board.effectiveUsageProvider, .codex)
        XCTAssertEqual(island.antigravityUsage?.total, 189)
        XCTAssertEqual(island.antigravityUsage?.days.count, 1)
        prefs.antigravityEnabled = false
        try await waitFor { runtime.status == .disabled }
        XCTAssertNil(island.antigravityUsage)
        let remaining = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any])
        XCTAssertEqual(Set(remaining.keys), ["other"])

        // A cancelled AX scan can return after the same conversation has been reconnected.
        // Its result must neither remove the current request nor reinstall the previous card.
        prefs.antigravityInteractiveApprovals = true
        prefs.antigravityEnabled = true
        try await waitFor { runtime.status == .waiting }
        holdNextPoll = true
        payload = ["conversationId": id, "initialNumSteps": 20, "invocationNum": 0]
        try await send("PreInvocation")
        try await waitFor { heldPoll != nil }
        let staleRead = try XCTUnwrap(heldPoll)
        runtime.stop()
        runtime.start()
        try await waitFor { runtime.status == .waiting }
        nativeCard = card("Current conversation target")
        payload["initialNumSteps"] = 25
        try await send("PreInvocation")
        try await waitFor { island.model.tasks.first?.requests.first?.value.protocolRequest?.params["command"].text == nativeCard?.content }
        let current = try XCTUnwrap(island.model.tasks.first?.requests.first?.value)
        heldPoll = nil
        staleRead.resume(returning: [conversation: card("Previous conversation target")])
        try await waitFor { oldReadReturned }
        XCTAssertEqual(island.model.tasks.first?.requests.first?.value.id, current.id)
        XCTAssertEqual(island.model.tasks.first?.requests.first?.value.protocolRequest?.params["command"].text, "Current conversation target")
    }

    func testAntigravityPermissionCardRequiresNativeScopeAndAction() {
        let session = UUID(), node = AXUIElementCreateApplication(1000)
        func item(_ role: String, _ label: String, value: String? = nil, enabled: Bool = true) -> AntigravityDesktopApproval.Control {
            .init(element: node, role: role, label: label, value: value, enabled: enabled)
        }
        let prefix = [item("AXStaticText", "Runtime permission"), item("AXStaticText", "Allow reading this file?"),
                      item("AXTextArea", "Edit permission target", value: "/fixture/file"),
                      item("AXRadioGroup", "Permission approval scope")]
        let deny = item("AXButton", "Deny"), allow = item("AXButton", "Allow once")
        func parse(_ controls: [AntigravityDesktopApproval.Control]) -> String? {
            AntigravityDesktopApproval.parse(controls, conversation: session, element: node)?.content
        }
        XCTAssertEqual(parse(prefix + [deny, allow]), "Allow reading this file?\n/fixture/file")
        XCTAssertNil(parse([deny, allow]))
        var rule = item("AXRadioButton", "Yes, save rule for /fixture/* globally")
        rule.selected = true
        XCTAssertEqual(parse(prefix + [rule, deny, item("AXButton", "Always allow")]),
                       "Allow reading this file?\n/fixture/file\nYes, save rule for /fixture/* globally")
        XCTAssertNil(parse(prefix + [deny, item("AXButton", "Always allow")]))
        XCTAssertNil(parse(prefix + [deny, item("AXButton", "Allow once", enabled: false)]))
        XCTAssertNil(parse(prefix + [deny, allow, allow]))
        XCTAssertNil(parse(prefix + [deny, allow, item("AXButton", "Open Subagent: other")]))
    }

    func testAntigravitySingleQuestionRequiresNativeWriteInAndCollapsibleForm() throws {
        typealias Approval = AntigravityDesktopApproval
        let root = AXUIElementCreateApplication(1240), session = UUID()
        func control(_ role: String, _ label: String, _ id: String? = nil) -> Approval.Control {
            .init(element: root, role: role, label: label, value: nil, enabled: true, domID: id)
        }
        let items = [control("AXStaticText", "Pick one"), control("AXButton", "Collapse questionnaire"),
            control("AXRadioGroup", ""), control("AXRadioButton", "A Orange", "ask-opt-r1-A"),
            control("AXRadioButton", "B", "ask-opt-r1-__write_in__"), control("AXTextArea", "Other (write your answer)"),
            control("AXButton", "Submit↵")]
        func parse(_ items: [Approval.Control]) -> Approval.Card? {
            Approval.parseSingleQuestion(items, conversation: session, element: root)
        }
        XCTAssertEqual(parse(items)?.question?.options.map(\.label), ["A Orange"])
        XCTAssertNil(parse(items)?.scope)
        XCTAssertNil(parse(items + [control("AXButton", "Next question")]))
        XCTAssertNil(parse(items + [control("AXTextArea", "Edit permission target")]))
        XCTAssertNil(parse(items.filter { $0.label != "Collapse questionnaire" }))
        XCTAssertNil(parse(items + [control("AXCheckBox", "More")]))
        XCTAssertNil(parse(items + [control("AXButton", "Submit")]))
        XCTAssertNil(Approval.parseQuestionnaire(items, conversation: session, element: root))
    }

    func testAntigravityCommandQuestionnaireUsesSelectedScopeAndNativeButtons() throws {
        typealias Approval = AntigravityDesktopApproval
        let session = UUID(), root = AXUIElementCreateApplication(1000)
        let submit = AXUIElementCreateApplication(1001), skip = AXUIElementCreateApplication(1002)
        let target = "for url in https://example.org; do\n  printf '%s' \"$url\"\ndone"
        let title = "Allow network connectivity test?"
        let inlineClasses: Set<String> = ["no-focus-agent-input", "border-warning/40", "bg-card", "rounded-xl"]
        let formClasses: Set<String> = ["outline-none", "flex", "flex-col", "no-focus-ring", "no-focus-agent-input", "gap-2"]
        XCTAssertEqual(Approval.Surface(classes: formClasses), .questionnaire)
        XCTAssertEqual(Approval.Surface(classes: inlineClasses), .inline)
        XCTAssertNil(Approval.Surface(classes: ["flex", "flex-col"]))

        func item(_ role: String, _ label: String, _ value: String? = nil) -> Approval.Control {
            .init(element: root, role: role, label: label, value: value, enabled: true)
        }
        let controls = [
            item("AXStaticText", title), item("AXTextArea", "Edit permission target", target),
            item("AXRadioGroup", ""), item("AXRadioButton", "1 Yes, allow this time"),
            item("AXRadioButton", "2 Yes, and always allow 'printf' in this conversation"),
            item("AXRadioButton", "3 Yes, and always allow 'printf'"), item("AXRadioButton", "4 No"),
            item("AXTextArea", "(tell the agent what to do instead)", ""),
            Approval.Control(element: skip, role: "AXButton", label: "Skip", value: nil, enabled: true),
            Approval.Control(element: submit, role: "AXButton", label: "Submit↵", value: nil, enabled: true)
        ]
        func parse(_ items: [Approval.Control]) -> Approval.Card? {
            Approval.parseQuestionnaire(items, conversation: session, element: root)
        }
        for (index, scope) in [(3, Approval.Scope.once), (4, .conversation), (5, .always)] {
            var items = controls
            items[index].selected = true
            let card = try XCTUnwrap(parse(items))
            XCTAssertEqual(card.scope, scope)
            XCTAssertEqual(card.content, title + "\n" + target + "\n" + String(items[index].label.dropFirst(2)))
            XCTAssertEqual(card.allow, submit)
            XCTAssertEqual(card.deny, skip)
        }

        var items = controls
        XCTAssertNil(parse(items))
        items[3].selected = true
        XCTAssertNil(parse(items.filter { $0.label != "Edit permission target" }))
        XCTAssertNil(parse(items + [items[9]]))
        XCTAssertNil(parse(items.filter { $0.label != "Skip" }))
        items[7] = item("AXTextArea", "Deny note", "please do something else")
        XCTAssertNil(parse(items))
        items = controls
        items[6].selected = true
        XCTAssertNil(parse(items))
        items[3].selected = true
        XCTAssertNil(parse(items))
        items = controls
        items[5] = item("AXRadioButton", "3 Yes, and always allow")
        items[5].selected = true
        XCTAssertNil(parse(items))
    }

    func testAntigravityAccountWindows() throws {
        let json = #"{"status":"SUCCESS","command":{"name":"usage","data":{"plan":"Antigravity Starter Quota","groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.96,"reset_time":"2026-11-25T01:00:46Z"}]},{"name":"Claude and GPT models","buckets":[{"window":"weekly","remaining_fraction":0.63}]}]}}}"#
        let account = try XCTUnwrap(AntigravityCLI.decode(Data(json.utf8)))
        XCTAssertEqual(account.displayPlan, "Starter")
        XCTAssertEqual(account.windows.map(\.title), ["Gemini weekly", "Claude/GPT weekly"])
        XCTAssertEqual(account.windows.map(\.remaining), [96, 63])
        XCTAssertNotNil(account.windows[0].resetsAt)
        XCTAssertNil(account.windows[1].resetsAt)
        if ProcessInfo.processInfo.environment["QV_SMOKE_ANTIGRAVITY_ACCOUNT"] == "1" {
            let live = try XCTUnwrap(AntigravityAccount.read())
            XCTAssertFalse(live.windows.isEmpty, "The live quota check requires at least one measured window")
        }
    }

    func testAGYMeasuredWindowsAndDesktopFallback() throws {
        let json = #"""
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Claude and GPT models","buckets":[
          {"window":"weekly","remaining_fraction":0,"reset_time":"2026-11-30T06:05:21Z"},
          {"window":"5h","remaining_fraction":1},{"window":"missing"},{"window":"bad","remaining_fraction":true},
          {"window":"disabled","remaining_fraction":1,"disabled":true}]}]}}}
        """#
        let account = try XCTUnwrap(AntigravityCLI.decode(Data(json.utf8)))
        XCTAssertEqual(account.windows.map(\.remaining), [0, 100])
        XCTAssertEqual(account.windows.map(\.title), ["Claude/GPT weekly", "Claude/GPT 5-hour"])
        XCTAssertNotNil(account.windows.first?.resetsAt)
        XCTAssertNil(account.plan)
        XCTAssertNil(AntigravityCLI.decode(Data(json.replacingOccurrences(of: "SUCCESS", with: "ERROR").utf8)))
        XCTAssertEqual(AntigravityAccount.read(cli: { account }, desktop: { _ in
            XCTFail("A valid CLI result should keep the desktop untouched"); return nil
        }), account)
        XCTAssertEqual(AntigravityAccount.read(manual: true, cli: { nil }, desktop: { manual in
            XCTAssertTrue(manual); return account
        }), account)
    }

    func testBundledAGYUsesPassiveEnvironmentAndInstalledBinaryTakesPriority() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let apps = home.appendingPathComponent("Applications")
        let bundled = apps.appendingPathComponent("Gemini.app/Contents/Helpers/agy")
        let installed = home.appendingPathComponent(".local/bin/agy")
        defer { try? FileManager.default.removeItem(at: home) }
        let script = """
        #!/bin/sh
        [ "$AGY_CLI_DISABLE_AUTO_UPDATE" = true ] && [ "$BROWSER" -ef "./open" ] || exit 1
        [ "$(command -v open)" -ef "./open" ] && [ "$(command -v xdg-open)" -ef "./xdg-open" ] || exit 2
        [ "$1" = --version ] && { echo 'agy 1.5.14'; exit 0; }
        [ "$*" = '-p /usage --output-format json' ] || exit 3
        echo '{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.42}]}]}}}'
        """
        for executable in [bundled, installed] {
            try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(script.utf8).write(to: executable)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
            let located = AntigravityCLI.executable(home: home, path: "", systemBins: [], systemApplications: apps)
            XCTAssertEqual(located, executable)
            XCTAssertEqual(AntigravityCLI.read(executable: executable)?.windows.first?.remaining, 42)
        }
    }

    func testNativeQuotaSourcesUseAccountEndpointsAndMeasuredValues() async throws {
        typealias Object = [String: Any]
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = home.appendingPathComponent(".gemini")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try JSONSerialization.data(withJSONObject: ["access_token": "fixture"]).write(to: directory.appendingPathComponent("oauth_creds.json"))
        let cases: [(IslandAgentProvider, String, Object, [Int])] = [
            (.dsh, "api.deepseek.com/user/balance", ["balance_infos": [["currency": "CNY", "total_balance": "1.23"]]], []),
            (.kimiCode, "api.kimi.com/coding/v1/usages", ["usages": ["limit_5h": ["used_ratio": 0], "limit_7d": ["used_ratio": 1]]], [100, 0]),
            (.openCode, "opencode.ai/zen/go/v1/usage", ["usage": ["rolling": ["usagePercent": 1], "monthly": ["usedMicroCents": 37, "limitMicroCents": 100]]], [99, 63]),
            (.copilotCLI, "api.github.com/copilot_internal/user", ["quota_snapshots": ["chat": ["entitlement": 80, "remaining": 20]]], [25]),
            (.cursor, "cursor.com/api/usage-summary", ["individualUsage": ["plan": ["totalPercentUsed": 42]]], [58]),
            (.geminiCLI, "cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota", ["buckets": [["modelId": "gemini-pro", "remainingFraction": 0.5]]], [50]),
            (.devinDesktop, "app.devin.ai/api/org/test-org/billing/quota/usage", ["daily_percentage": 0.3, "weekly_percentage": 1], [70, 99])
        ]
        for (provider, endpoint, json, expected) in cases {
            let client = NativeQuotaClient(home: home, environment: [:], load: { request in
                let url = try XCTUnwrap(request.url)
                XCTAssertEqual(url.scheme, "https")
                if url.path.hasSuffix("loadCodeAssist") {
                    return try JSONSerialization.data(withJSONObject: ["cloudaicompanionProject": "fixture-project"])
                }
                if provider == .cursor, url.path != "/api/usage-summary" { throw URLError(.resourceUnavailable) }
                XCTAssertEqual((url.host ?? "") + url.path, endpoint)
                if provider == .geminiCLI {
                    let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String])
                    XCTAssertEqual(body["project"], "fixture-project")
                }
                return try JSONSerialization.data(withJSONObject: json)
            })
            let input = try JSONEncoder().encode(["credential": "fixture", "organization": "test-org"])
            let report = try await client.fetch(provider, credentialData: input)
            XCTAssertEqual(report.windows.map(\.remaining), expected, provider.displayName)
            XCTAssertEqual(report.provider, provider.quotaSource)
            if provider == .dsh { XCTAssertEqual(report.balance, "1.23 CNY") }
            XCTAssertNil(NativeQuotaResponse.report(for: provider, json: [:]))
        }
        XCTAssertEqual(IslandAgentProvider.devinCLI.quotaSource, IslandAgentProvider.devinDesktop.quotaSource)
    }

    private func cursorFixture(_ home: URL, token: String) throws {
        let path = home.appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open(path.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE IF NOT EXISTS ItemTable(key TEXT PRIMARY KEY, value TEXT)", nil, nil, nil), SQLITE_OK)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        XCTAssertEqual(sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO ItemTable VALUES ('cursorAuth/accessToken', ?)", -1, &statement, nil), SQLITE_OK)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, token, -1, transient)
        XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
    }

    func testDeepSeekBalanceUsesDSHStoreAndPreservesExplicitPriority() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let directory = home.appendingPathComponent("custom-dsh")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let credentials = directory.appendingPathComponent(".credentials.yaml")
        let yaml = """
        version: 1
        refs:
          OPENAI_API_KEY: unrelated
          DEEPSEEK_API_KEY: 'sk-dsh-fixture'  # active DeepSeek reference
        records: {}
        """
        try Data(yaml.utf8).write(to: credentials)
        for (saved, env, expected) in [(nil, nil, "sk-dsh-fixture"), (nil, "env", "env"), ("saved", "env", "saved")] as [(String?, String?, String)] {
            var environment = ["DSH_HOME": directory.path]
            environment["DEEPSEEK_API_KEY"] = env
            let client = NativeQuotaClient(home: home, environment: environment, load: { request in
                XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/user/balance")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + expected)
                return Data(#"{"balance_infos":[{"currency":"CNY","total_balance":"1.23"}]}"#.utf8)
            })
            let manual = try saved.map { try JSONEncoder().encode(["credential": $0]) } ?? Data()
            let balance = try await client.fetch(.dsh, credentialData: manual)
            XCTAssertEqual(balance.balance, "1.23 CNY")
        }
    }

    func testDeepSeekDiscardsRotatedKeyAndIgnoresOtherProviders() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let directory = home.appendingPathComponent(".dsh")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let credentials = directory.appendingPathComponent(".credentials.yaml")
        let active = "version: 1\nrefs: {DEEPSEEK_API_KEY: sk-old}\n"
        let unrelated = "version: 1\nrefs: {OPENAI_API_KEY: sk-other}\nrecords: {unrelated: {DEEPSEEK_API_KEY: sk-nested}}"
        try Data(active.utf8).write(to: credentials)
        let rotates = NativeQuotaClient(home: home, environment: [:], load: { _ in
            try Data(active.replacingOccurrences(of: "sk-old", with: "sk-new").utf8).write(to: credentials)
            return Data(#"{"balance_infos":[{"currency":"CNY","total_balance":"1.23"}]}"#.utf8)
        })
        do { _ = try await rotates.fetch(.dsh, credentialData: Data()); XCTFail("Discard stale account balance") }
        catch { XCTAssertTrue(error is NativeQuotaClient.AccountChanged) }

        for (yaml, environment) in [(unrelated, [:]), (active, ["DEEPSEEK_BASE_URL": "https://example.invalid"]),
                                    ("version: 2\nrefs: {DEEPSEEK_API_KEY: sk-other}", [:]),
                                    ("version: 1\nrefs: {DEEPSEEK_API_KEY: sk-a, DEEPSEEK_API_KEY: sk-b}", [:])] {
            try Data(yaml.utf8).write(to: credentials)
            let client = NativeQuotaClient(home: home, environment: environment, load: { _ in
                XCTFail("Missing or ambiguous DeepSeek identity must not make a request")
                throw URLError(.badURL)
            })
            do { _ = try await client.fetch(.dsh, credentialData: Data()); XCTFail("Expected missing login") }
            catch let error as URLError { XCTAssertEqual(error.code, .userAuthenticationRequired) }
        }
    }

    func testInstalledDSHBalanceWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["QV_VERIFY_INSTALLED_DSH_BALANCE"] == "1" else {
            throw XCTSkip("Requires an explicitly requested read of this Mac's DeepSeek balance")
        }
        let report = try await NativeQuotaClient().fetch(.dsh, credentialData: Data())
        XCTAssertTrue(report.balance?.isEmpty == false)
    }

    func testCursorUsesLocalLoginWithoutCopyingItToQuotaView() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try cursorFixture(home, token: "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiAiYXV0aDB8Zml4dHVyZS11c2VyIn0.fixture")
        let client = NativeQuotaClient(home: home, environment: [:], readSecret: { _, _ in
            XCTFail("A desktop login must not fall through to another account"); return nil
        }) { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "WorkosCursorSessionToken=fixture-user%3A%3AeyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiAiYXV0aDB8Zml4dHVyZS11c2VyIn0.fixture")
            if request.url?.path != "/api/usage-summary" { throw URLError(.resourceUnavailable) }
            return Data(#"{"individualUsage":{"plan":{"totalPercentUsed":42}}}"#.utf8)
        }
        let report = try await client.fetch(.cursor, credentialData: Data())
        XCTAssertEqual(report.windows.first?.remaining, 58)
    }

    func testSavedQuotaCredentialsKeepPriorityOverAutomaticDiscovery() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for provider in [IslandAgentProvider.cursor, .copilotCLI] {
            let client = NativeQuotaClient(home: home, environment: [:], readSecret: { _, _ in
                XCTFail("Explicit credentials must retain priority"); return nil
            }) { request in
                if provider == .cursor {
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "fixture-saved")
                    if request.url?.path != "/api/usage-summary" { throw URLError(.resourceUnavailable) }
                    return Data(#"{"individualUsage":{"plan":{"totalPercentUsed":42}}}"#.utf8)
                }
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "token fixture-saved")
                return Data(#"{"quota_snapshots":{"chat":{"entitlement":10,"remaining":3}}}"#.utf8)
            }
            _ = try await client.fetch(provider, credentialData: JSONEncoder().encode(["credential": "fixture-saved"]))
        }
    }

    func testCursorDiscardsResponseWhenLocalAccountChanges() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try cursorFixture(home, token: "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiAiYXV0aDB8b2xkLWFjY291bnQifQ.fixture")
        let client = NativeQuotaClient(home: home, environment: [:], load: { request in
            if request.url?.path != "/api/usage-summary" { throw URLError(.resourceUnavailable) }
            try self.cursorFixture(home, token: "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiAiYXV0aDB8bmV3LWFjY291bnQifQ.fixture")
            return Data(#"{"individualUsage":{"plan":{"totalPercentUsed":42}}}"#.utf8)
        })
        do { _ = try await client.fetch(.cursor, credentialData: Data()); XCTFail("Old-account data must not publish") }
        catch { XCTAssertTrue(error is NativeQuotaClient.AccountChanged) }
    }

    func testCopilotReusesItsOwnKeychainLoginAndRestrictsBackgroundPrompts() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var permissions: [Bool] = []
        let client = NativeQuotaClient(home: home, environment: [:], readSecret: { service, prompt in
            XCTAssertEqual(service, "copilot-cli"); permissions.append(prompt); return "fixture-login"
        }, allowCredentialPrompt: true) { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "token fixture-login")
            return Data(#"{"quota_snapshots":{"chat":{"entitlement":10,"remaining":3}}}"#.utf8)
        }
        let result = try await client.fetch(.copilotCLI, credentialData: Data())
        XCTAssertEqual(result.windows.first?.remaining, 30)
        XCTAssertEqual(permissions, [true, false])
    }

    func testEnterpriseCopilotLoginNeverGoesToPublicGitHub() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dir = home.appendingPathComponent(".copilot")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try Data(#"{"last_logged_in_user":{"host":"https://github.example.test","login":"fixture"}}"#.utf8)
            .write(to: dir.appendingPathComponent("config.json"))
        let client = NativeQuotaClient(home: home, environment: [:], readSecret: { _, _ in
            XCTFail("Enterprise credentials must not be selected"); return nil
        }) { _ in XCTFail("Must not send enterprise credentials to public GitHub"); return Data() }
        do { _ = try await client.fetch(.copilotCLI, credentialData: Data()); XCTFail("Unsupported enterprise source") }
        catch { XCTAssertEqual((error as? URLError)?.code, .userAuthenticationRequired) }
    }

    func testGeminiQuotaUsesTheSameCustomHomeAsItsTaskIntegration() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dir = root.appendingPathComponent("custom/.gemini")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(#"{"access_token":"fixture-custom"}"#.utf8).write(to: dir.appendingPathComponent("oauth_creds.json"))
        let client = NativeQuotaClient(home: root, environment: ["GEMINI_CLI_HOME": root.appendingPathComponent("custom").path], load: { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-custom")
            if request.url?.path.hasSuffix("loadCodeAssist") == true { return Data(#"{"cloudaicompanionProject":"fixture"}"#.utf8) }
            return Data(#"{"buckets":[{"modelId":"gemini-pro","remainingFraction":0.5}]}"#.utf8)
        })
        let result = try await client.fetch(.geminiCLI, credentialData: Data())
        XCTAssertEqual(result.windows.first?.remaining, 50)
    }

    func testAntigravityTemporarilyUnreadableAndSignedOutAreDistinct() {
        let now = Date()
        let last = AntigravityAccount(plan: "Pro", windows: [], updatedAt: now)
        let unavailable = AntigravityAccount.sample(manual: false, response: nil, desktop: { _ in nil })
        var retained: AntigravityAccount? = last
        for _ in 0..<5 { retained = unavailable.account(retaining: retained, now: now) }
        XCTAssertEqual(retained, last)
        XCTAssertNil(unavailable.account(retaining: last, now: now.addingTimeInterval(8 * 86_400)))
        let logout = Data(#"{"status":"ERROR","error":{"status":"UNAUTHENTICATED"}}"#.utf8)
        XCTAssertNil(AntigravityAccount.sample(manual: true, response: logout, desktop: { _ in nil }).account(retaining: last))
    }

    @MainActor
    func testScopedQuotaCacheRejectsOtherLoginsAndKeepsVerifiedReadingsDuringFailures() async throws {
        final class Fixture: @unchecked Sendable {
            let lock = NSLock()
            var phase = 0
            func change(_ value: Int) { lock.withLock { phase = value } }
            var current: Int { lock.withLock { phase } }
        }
        let fixture = Fixture()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: dir) }
        let preferences = AppPreferences(defaults: defaults), island = IslandSession()
        preferences.dshEnabled = true
        let store = AgentQuotaStore(preferences: preferences, defaults: defaults, island: island,
            cacheURL: dir.appendingPathComponent("cache.json"), readCredential: { _ in
                if fixture.current == 1 { return nil }
                let key = fixture.current == 2 ? "credential-b" : "credential-a"
                return try? JSONEncoder().encode(["credential": key])
            }, makeClient: { _ in
                NativeQuotaClient(home: dir, environment: [:], load: { _ in
                    if fixture.current != 0 { throw URLError(.timedOut) }
                    return Data(#"{"balance_infos":[{"currency":"USD","total_balance":"12.50"}]}"#.utf8)
                })
            })
        defer { store.stop(); island.stop() }
        store.enable(true, for: .dsh)
        store.start()
        for _ in 0..<100 where store.connectionState(.dsh) != .ready {
            try await Task.sleep(for: .milliseconds(10))
        }
        let report = try XCTUnwrap(island.agentQuotas[.dsh]?.report)
        fixture.change(1)
        await store.refresh(.dsh)
        XCTAssertEqual(island.agentQuotas[.dsh]?.report, report)
        XCTAssertEqual(store.connectionState(.dsh), .unavailable)
        fixture.change(2)
        await store.refresh(.dsh)
        XCTAssertNil(island.agentQuotas[.dsh]?.report)
        XCTAssertEqual(store.connectionState(.dsh), .unavailable)
        XCTAssertThrowsError(try NativeQuotaClient.keychainItemAvailable(errSecInteractionNotAllowed))
        XCTAssertFalse(try NativeQuotaClient.keychainItemAvailable(errSecItemNotFound))
    }

    @MainActor
    func testOneStepQuotaSetupKeepsOptOutAndSharesDevinPreference() {
        let suite = "QuotaView.OneStep." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults), island = IslandSession()
        defer { island.stop() }
        let store = AgentQuotaStore(preferences: preferences, defaults: defaults, island: island)
        store.connect(.cursor)
        XCTAssertTrue(store.isEnabled(.cursor))
        store.enable(false, for: .cursor)
        store.connect(.cursor)
        XCTAssertFalse(store.isEnabled(.cursor))
        store.connect(.devinCLI)
        XCTAssertTrue(store.isEnabled(.devinDesktop))
        store.enable(false, for: .devinDesktop)
        store.connect(.devinCLI)
        XCTAssertFalse(store.isEnabled(.devinCLI))
        XCTAssertFalse(preferences.claudeCodeStatusLineEnabled)
    }

    func testNativeQuotaNeverInventsRemainingAllowance() async {
        XCTAssertNil(NativeQuotaResponse.report(for: .copilotCLI, json: ["quota_snapshots":
            ["chat": ["entitlement": 0, "remaining": 0, "percent_remaining": 100]]]))
        XCTAssertNil(NativeQuotaResponse.report(for: .cursor, json: ["sand": ["usagePercent": 0]]))
        XCTAssertNil(NativeQuotaResponse.report(for: .kimiCode, json: ["usages": ["limit_5h": ["used_ratio": false]]]))
        let emptyHome = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let client = NativeQuotaClient(home: emptyHome, environment: [:], load: { _ in
            XCTFail("Request without credentials")
            return Data()
        })
        do {
            _ = try await client.fetch(.dsh, credentialData: Data())
            XCTFail("Missing credentials must leave quota unavailable")
        } catch { XCTAssertEqual((error as? URLError)?.code, .userAuthenticationRequired) }
    }

    func testAGYLocatorRecognizesUserInstall() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bin = home.appendingPathComponent(".local/bin")
        let exe = bin.appendingPathComponent("agy")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try Data().write(to: exe)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: exe.path)
        XCTAssertNotEqual(AntigravityCLI.executable(home: home, path: ""), exe)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: exe.path)
        XCTAssertEqual(AntigravityCLI.executable(home: home, path: ""), exe)
    }

    func testAntigravityDesktopQuotaRows() throws {
        typealias Row = AntigravityDesktopQuota.PageItem
        let now = Date()
        let rows: [Row] = [
            .init(heading: true, text: "Plan"),
            .init(heading: false, text: "Your Plan: "), .init(heading: false, text: "Google AI Pro"),
            .init(heading: true, text: "Gemini Models"),
            .init(heading: false, text: "Weekly Limit Remaining"),
            .init(heading: false, text: "You have used some of your weekly limit, it will fully refresh in 6 days, 5 hours."),
            .init(heading: false, text: "98%"), .init(heading: false, text: "Five Hour Limit Remaining"),
            .init(heading: false, text: "94%"), .init(heading: true, text: "Claude and GPT models"),
            .init(heading: false, text: "Weekly Limit Remaining"), .init(heading: false, text: "100%"),
            .init(heading: false, text: "Five Hour Limit Remaining"), .init(heading: false, text: "0%"),
            .init(heading: true, text: "Gemini 4 Argon"),
            .init(heading: false, text: "Gemini 4 Argon Weekly Limit"), .init(heading: false, text: "85%"),
            .init(heading: true, text: "Other usage"), .init(heading: false, text: "50%")
        ]
        let result = try XCTUnwrap(AntigravityDesktopQuota.parse(rows, at: now))
        XCTAssertEqual(result.plan, "Google AI Pro")
        XCTAssertEqual(result.windows.map(\.remaining), [98, 94, 100, 0, 85])
        XCTAssertEqual(result.windows.first?.resetsAt, now.addingTimeInterval(149 * 3600))
        XCTAssertNil(AntigravityDesktopQuota.parse([.init(heading: true, text: "Gemini Models"),
            .init(heading: false, text: "Weekly Limit Used"), .init(heading: false, text: "100%")], at: now))
    }

    func testAntigravityExhaustedWindowKeepsMeasuredZeroAndOmitsInactiveWindow() throws {
        typealias Row = AntigravityDesktopQuota.PageItem
        let now = Date()
        let rows = [
            Row(heading: false, text: "Your plan: Example Plan"),
            Row(heading: true, text: "Gemini Models"),
            Row(heading: false, text: "Weekly Limit Remaining"),
            Row(heading: false, text: "You have hit your weekly limit, it refreshes in 1 day, 2 hours. More information."),
            Row(heading: false, text: "0%"),
            Row(heading: false, text: "Five Hour Limit Remaining"),
            Row(heading: false, text: "You have hit your weekly limit, the 5-hour limit does not currently apply."),
            Row(heading: true, text: "Claude and GPT models"),
            Row(heading: false, text: "Five Hour Limit Remaining"),
            Row(heading: false, text: "53%")
        ]
        let result = try XCTUnwrap(AntigravityDesktopQuota.parse(rows, at: now))
        XCTAssertEqual(result.plan, "Example Plan")
        XCTAssertEqual(result.windows.map(\.remaining), [0, 53])
        XCTAssertEqual(result.windows.map(\.title), ["Gemini weekly", "Claude/GPT 5-hour"])
        XCTAssertEqual(result.windows.first?.resetsAt, now.addingTimeInterval(26*3600))
    }

    func testAntigravityDirectDesktopAccountWhenRequested() throws {
        guard ProcessInfo.processInfo.environment["QV_SMOKE_ANTIGRAVITY_DESKTOP"] == "1" else {
            throw XCTSkip("Requires a signed-in Antigravity desktop window and Accessibility")
        }
        let result = try XCTUnwrap(AntigravityDesktopQuota.read(manual: ProcessInfo.processInfo.environment["QV_DESKTOP_AUTOMATIC"] != "1"))
        XCTAssertFalse(result.windows.isEmpty)
        print("Desktop quota:", result.windows.map { "\($0.title) \($0.remaining)%" }.joined(separator: ", "))
    }

    func testAntigravityKnownWindowAtFullQuota() throws {
        let json = #"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"unknown"},{"window":"disabled","remaining_fraction":1,"disabled":true},{"window":"weekly","remaining_fraction":1}]}]}}}"#
        let account = try XCTUnwrap(AntigravityCLI.decode(Data(json.utf8)))
        XCTAssertEqual(account.windows.map(\.title), ["Gemini weekly"])
        XCTAssertEqual(account.windows.map(\.remaining), [100])
        XCTAssertNil(AntigravityCLI.decode(Data("{}".utf8)))
    }

    func testAntigravityUsageHandlesPartialRowsRewritesAndMirrorRemoval() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let logs = root.appendingPathComponent("antigravity/brain/" + UUID().uuidString + "/.system_generated/logs")
        let chunks = logs.appendingPathComponent("chunks/transcript_full")
        try fm.createDirectory(at: chunks, withIntermediateDirectories: true)
        let archive = chunks.appendingPathComponent("01.jsonl")
        let live = logs.appendingPathComponent("transcript_full.jsonl")
        func row(_ step: Int, _ tokens: Int, _ date: String) -> Data {
            Data("{\"type\":\"PLANNER_RESPONSE\",\"step_index\":\(step),\"created_at\":\"\(date)\",\"input_tokens\":\(tokens),\"output_tokens\":0}\n".utf8)
        }
        let first = "2026-04-02T12:00:00Z", second = "2026-04-04T12:00:00Z"
        let newStep = row(1, 8, second)
        let scanner = AntigravityUsageScanner()
        func check(_ total: Int64, _ latest: String, _ daily: [Int64]) async {
            let value = await scanner.scan(root: root)
            XCTAssertEqual(value.total, total)
            XCTAssertEqual(value.updatedAt, ISO8601DateFormatter().date(from: latest))
            XCTAssertEqual(value.days.map(\.tokens), daily)
            let again = await scanner.scan(root: root)
            XCTAssertEqual(again, value)
            let replayed = await AntigravityUsageScanner().scan(root: root)
            XCTAssertEqual(replayed, value)
        }
        try row(0, 3, first).write(to: archive)
        try row(0, 3, first).write(to: live)
        await check(3, first, [3])
        try row(0, 5, first).write(to: live)
        await check(5, first, [5])
        try (row(0, 5, first) + newStep.dropLast()).write(to: live)
        await check(5, first, [5])
        let handle = try FileHandle(forWritingTo: live)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([10]))
        await check(13, second, [5, 8])

        // A writer can revise the prefix in place while also extending the same inode.
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: row(0, 2, first) + row(1, 1, first) + row(2, 4, second))
        await check(7, second, [3, 4])
        try (row(0, 9, first) + row(1, 1, first) + row(2, 4, second)).write(to: live, options: .atomic)
        await check(14, second, [10, 4])
        func append(_ rows: Data, to file: URL) throws {
            let writer = try FileHandle(forWritingTo: file)
            defer { try? writer.close() }
            try writer.seekToEnd()
            try writer.write(contentsOf: rows)
        }
        // Both mirrors add step 5. The last live row wins, even in the incremental pass.
        try append(row(5, 40, second), to: archive)
        try append(row(5, 12, second) + row(5, 7, first), to: live)
        await check(21, second, [17, 4])
        // Fill a gap below the maximum, then move the last remaining later sample backward.
        try append(row(3, 6, first) + row(2, 0, first), to: live)
        await check(23, first, [23])
        try fm.removeItem(at: live)
        await check(43, second, [3, 40])
        try fm.removeItem(at: archive)
        let empty = await scanner.scan(root: root)
        XCTAssertNil(empty.total)
        XCTAssertNil(empty.updatedAt)
    }

    @MainActor
    func testAntigravityUsageRefreshSurvivesStopAndRestart() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "QuotaView.AntigravityRefresh." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.antigravityEnabled = true
        let logs = root.appendingPathComponent("antigravity/brain/" + UUID().uuidString + "/.system_generated/logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let live = logs.appendingPathComponent("transcript_full.jsonl")
        func replaceTokens(_ tokens: Int) throws {
            let line = "{\"type\":\"PLANNER_RESPONSE\",\"step_index\":1,\"created_at\":\"2026-04-02T12:00:00Z\",\"input_tokens\":\(tokens),\"output_tokens\":0}\n"
            try Data(line.utf8).write(to: live, options: .atomic)
        }
        let island = IslandSession()
        defer { island.stop() }
        let installer = NativeAgentInstaller(provider: .antigravity, socketURL: root.appendingPathComponent("unused.sock"),
            authenticationToken: "fixture", homeOverride: root.appendingPathComponent("config"), supportOverride: root)
        let context = NativeAgentHookContext(provider: .antigravity, preferences: preferences, island: island, installer: installer,
            bridge: ClaudeCodeBridge(socketURL: installer.socketURL, authenticationToken: "fixture"))
        let adapter = AntigravityAgentAdapter(context: context, readsInstalledAccount: false,
            readApprovalCards: { _ in [:] }, pressApprovalButton: { _, _ in false }, answerNativeQuestion: { _, _, _ in false })
        try replaceTokens(11)
        context.running = true
        adapter.start()
        context.running = false
        context.revision = UUID()
        adapter.stop()
        XCTAssertNil(island.antigravityUsage)

        try replaceTokens(73)
        context.running = true
        adapter.start()
        island.antigravityUsage?.didCheckAccount = true
        async let first: Void = adapter.refreshAntigravityUsage()
        async let second: Void = adapter.refreshAntigravityUsage()
        _ = await (first, second)
        XCTAssertEqual(island.antigravityUsage?.total, 73)
        XCTAssertEqual(island.antigravityUsage?.didCheckAccount, true)

        context.running = false
        adapter.stop()
        await adapter.refreshAntigravityUsage()
        XCTAssertNil(island.antigravityUsage)
    }

    func testConcurrentAntigravityScansKeepRootsAndMirrorsIndependent() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let roots = [base.appendingPathComponent("first"), base.appendingPathComponent("second")]
        for (offset, root) in roots.enumerated() {
            for _ in 0..<6 {
                let id = UUID().uuidString
                for (client, tokens) in [("antigravity", 100), ("antigravity-ide", 1 + offset)] {
                    let logs = root.appendingPathComponent("\(client)/brain/\(id)/.system_generated/logs")
                    let chunks = logs.appendingPathComponent("chunks/transcript_full")
                    try fm.createDirectory(at: chunks, withIntermediateDirectories: true)
                    let line = #"{"type":"PLANNER_RESPONSE","step_index":1,"created_at":"2026-04-02T12:00:00Z","input_tokens":COUNT,"output_tokens":0}"#
                        .replacingOccurrences(of: "COUNT", with: String(tokens)) + "\n"
                    try Data(line.utf8).write(to: chunks.appendingPathComponent("01.jsonl"))
                    try Data(line.utf8).write(to: logs.appendingPathComponent("transcript_full.jsonl"))
                }
            }
        }
        let scanner = AntigravityUsageScanner()
        await withTaskGroup(of: (Int, Int64?).self) { group in
            for i in 0..<12 {
                let index = i % roots.count
                group.addTask { (index, await scanner.scan(root: roots[index]).total) }
            }
            for await (index, total) in group { XCTAssertEqual(total, Int64(6 * (index + 1))) }
        }
    }

    func testRestoredUsageRevalidatesContentAndTopology() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let cache = base.appendingPathComponent("cache/usage.plist")
        let root = base.appendingPathComponent("root")
        let id = UUID().uuidString
        let logs = root.appendingPathComponent("antigravity/brain/" + id + "/.system_generated/logs")
        let chunks = logs.appendingPathComponent("chunks/transcript_full")
        try fm.createDirectory(at: chunks, withIntermediateDirectories: true)
        let live = logs.appendingPathComponent("transcript_full.jsonl")
        let archive = chunks.appendingPathComponent("01.jsonl")
        func row(_ index: Int, _ tokens: Int) -> Data {
            Data("{\"type\":\"PLANNER_RESPONSE\",\"step_index\":\(index),\"created_at\":\"2026-04-02T12:00:00Z\",\"input_tokens\":\(tokens),\"output_tokens\":0,\"content\":\"private-example-text\"}\n".utf8)
        }
        func open(_ tokens: Int64?) async {
            let scanner = AntigravityUsageScanner(checkpointURL: cache)
            let result = await scanner.scan(root: root)
            let independent = await AntigravityUsageScanner().scan(root: root)
            XCTAssertEqual(result, independent)
            XCTAssertEqual(result.total, tokens)
        }
        try row(1, 4).write(to: archive)
        try row(1, 9).write(to: live)
        await open(9)
        let original = try Data(contentsOf: cache)
        XCTAssertNil(original.range(of: Data("private-example-text".utf8)))
        XCTAssertNil(original.range(of: Data(id.utf8)))
        XCTAssertNil(original.range(of: Data(root.path.utf8)))
        await open(9)
        let restored = AntigravityUsageScanner(checkpointURL: cache)
        let first = await restored.scan(root: root)
        XCTAssertEqual(first.total, 9)
        try (row(1, 2) + row(2, 5)).write(to: live)
        let edited = await restored.scan(root: root)
        XCTAssertEqual(edited.total, 7)
        await open(7)
        try fm.removeItem(at: live)
        await open(4)
        var corrupt = try Data(contentsOf: cache)
        corrupt[corrupt.startIndex] ^= 1
        try corrupt.write(to: cache)
        await open(4)
        try Data("partial".utf8).write(to: cache)
        await open(4)
        try fm.removeItem(at: archive)
        await open(nil)
        XCTAssertFalse(fm.fileExists(atPath: cache.path))
    }

    func testAntigravityArchiveExcludesLinksAndPicksUpDirectoryReplacement() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("root")
        let logs = root.appendingPathComponent("antigravity/brain/" + UUID().uuidString + "/.system_generated/logs")
        let chunks = logs.appendingPathComponent("chunks/transcript_full")
        try fm.createDirectory(at: chunks, withIntermediateDirectories: true)
        let line = #"{"type":"PLANNER_RESPONSE","step_index":1,"created_at":"2026-04-02T12:00:00Z","input_tokens":7,"output_tokens":0}"# + "\n"
        let outside = base.appendingPathComponent("outside.jsonl")
        try Data(line.utf8).write(to: outside)
        let file = chunks.appendingPathComponent("réponse.jsonl")
        try fm.createSymbolicLink(at: file, withDestinationURL: outside)
        let scanner = AntigravityUsageScanner()
        let excludedFile = await scanner.scan(root: root)
        XCTAssertNil(excludedFile.total)
        try fm.removeItem(at: file)
        try Data(line.utf8).write(to: file)
        let included = await scanner.scan(root: root)
        XCTAssertEqual(included.total, 7)
        let moved = base.appendingPathComponent("moved")
        try fm.moveItem(at: chunks, to: moved)
        try fm.createSymbolicLink(at: chunks, withDestinationURL: moved)
        let excludedDirectory = await scanner.scan(root: root)
        XCTAssertNil(excludedDirectory.total)
        try fm.removeItem(at: chunks)
        try fm.moveItem(at: moved, to: chunks)
        let restored = await scanner.scan(root: root)
        XCTAssertEqual(restored, included)
    }

    func testUnavailableTranscriptKeepsPublishedDaysUntilReadableOrRemoved() async throws {
        guard getuid() != 0 else { throw XCTSkip("Requires ordinary file permissions") }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let logs = root.appendingPathComponent("antigravity/brain/" + UUID().uuidString + "/.system_generated/logs")
        try fm.createDirectory(at: logs, withIntermediateDirectories: true)
        let file = logs.appendingPathComponent("transcript_full.jsonl")
        let row = #"{"type":"PLANNER_RESPONSE","step_index":1,"created_at":"2026-04-02T12:00:00Z","input_tokens":7,"output_tokens":0}"#
        try Data((row + "\n").utf8).write(to: file)
        let scanner = AntigravityUsageScanner()
        let initial = await scanner.scan(root: root)
        XCTAssertEqual(initial.total, 7)
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let unavailable = await scanner.scan(root: root)
        XCTAssertEqual(unavailable, initial)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try Data((row.replacingOccurrences(of: ":7,", with: ":9,") + "\n").utf8).write(to: file)
        let recovered = await scanner.scan(root: root)
        XCTAssertEqual(recovered.total, 9)
        try fm.removeItem(at: file)
        let removed = await scanner.scan(root: root)
        XCTAssertNil(removed.total)
    }

    func testVerifiedLogTailPreservesPreviouslySupportedLongRows() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let count = 2 * 1_048_576
        var row = Data(repeating: 65, count: count)
        row.append(10)
        try row.write(to: file)
        let revision = try XCTUnwrap(LocalLogFileStamp(file, owned: true))
        var tail = VerifiedLocalLogTail()
        var lengths = [Int]()
        XCTAssertTrue(tail.read(file, revision: revision, reset: {}) { lengths.append($0.count) })
        XCTAssertEqual(lengths, [count])
    }

    func testVerifiedLogTailRetainsSnapshotWhenWriterAppendsDuringRead() throws {
        let fm = FileManager.default
        let file = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: file) }
        try Data("first\n".utf8).write(to: file)
        let writer = try FileHandle(forWritingTo: file)
        defer { try? writer.close() }
        try writer.seekToEnd()
        var cursor = VerifiedLocalLogTail()
        var rows: [String] = []
        let revision = try XCTUnwrap(LocalLogFileStamp(file, owned: true))
        try writer.write(contentsOf: Data("between\n".utf8))
        let captured = cursor.read(file, revision: revision, reset: { rows.removeAll() }) { line in
            rows.append(String(decoding: line, as: UTF8.self))
            do { try writer.write(contentsOf: Data("second\n".utf8)) }
            catch { XCTFail("Could not extend the fixture: \(error)") }
        }
        XCTAssertTrue(captured)
        XCTAssertEqual(rows, ["first"])
        let next = try XCTUnwrap(LocalLogFileStamp(file, owned: true))
        XCTAssertTrue(cursor.read(file, revision: next, reset: { XCTFail("Replayed validated prefix") }) {
            rows.append(String(decoding: $0, as: UTF8.self))
        })
        XCTAssertEqual(rows, ["first", "between", "second"])
    }

    func testAntigravityHistoryReadOnlyReplay() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["QV_ANTIGRAVITY_REPLAY_ROOT"],
              let expected = environment["QV_ANTIGRAVITY_REPLAY_TOKENS"].flatMap(Int64.init) else {
            throw XCTSkip("Requires a local Antigravity replay directory and independent token total")
        }
        let root = URL(fileURLWithPath: path, isDirectory: true)
        let scanner = AntigravityUsageScanner()
        let usage = await scanner.scan(root: root)
        XCTAssertEqual(usage.total, expected)
        let rescanned = await scanner.scan(root: root)
        XCTAssertEqual(rescanned, usage)
        let client = root.appendingPathComponent("antigravity")
        let sessions = try FileManager.default.contentsOfDirectory(atPath: client.appendingPathComponent("brain").path)
            .filter { UUID(uuidString: $0) != nil }
        XCTAssertFalse(sessions.isEmpty)
        for session in sessions {
            let logs = try XCTUnwrap(AntigravityHistory.logs(root: root, session: session, client: nil))
            XCTAssertNotNil(AntigravityHistory.title(database: client.appendingPathComponent("conversation_summaries.db"), session: session))
            let replies = AntigravityHistory.replies(logs: logs, firstStep: nil, start: .distantPast, end: Date())
            XCTAssertFalse(replies.isEmpty)
        }
    }

    func testAntigravityEscapedAndWidePlannerRowsKeepTheirUsageAndReplies() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let logs = root.appendingPathComponent("antigravity/brain/" + UUID().uuidString + "/.system_generated/logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        var data = Data()
        let base = #"{"type":"PLANNER_RESPONSE","status":"DONE","step_index":INDEX,"input_tokens":1,"output_tokens":0,"created_at":"2026-04-02T12:00:00Z","content":"reply"}"#
        let forms: [(String, String.Encoding)] = [
            (#"PLANNER_RESPONS\u0045"#, .utf8), ("PLANNER_RESPONSE", .utf16BigEndian),
            ("PLANNER_RESPONSE", .utf32LittleEndian), ("PLANNER_RESPONSE", .utf8)
        ]
        for (index, form) in forms.enumerated() {
            let text = base.replacingOccurrences(of: "PLANNER_RESPONSE", with: form.0)
                .replacingOccurrences(of: "INDEX", with: String(index))
            data.append(try XCTUnwrap(text.data(using: form.1)))
            data.append(10)
        }
        let nested = base.replacingOccurrences(of: "INDEX", with: "4")
            .replacingOccurrences(of: #""type":"PLANNER_RESPONSE""#, with: #""type":"OTHER","extra":"PLANNER_RESPONSE""#)
        let damaged = base.replacingOccurrences(of: "INDEX", with: "5")
            .replacingOccurrences(of: #""reply""#, with: #""\ud800""#)
        data.append(Data((nested + "\n" + damaged + "\n").utf8))
        try data.write(to: logs.appendingPathComponent("transcript_full.jsonl"))
        let usage = await AntigravityUsageScanner().scan(root: root)
        XCTAssertEqual(usage.total, 4)
        let replies = AntigravityHistory.replies(logs: logs, firstStep: nil, start: .distantPast, end: .distantFuture)
        XCTAssertEqual(replies.map(\.index), [0, 1, 2, 3])
    }

    func testAntigravityReplyFollowingIntermediateStep() throws {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let file = folder.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        // Desktop transcript metadata only. No user or assistant content.
        let rows = """
        {"step_index":4,"type":"PLANNER_RESPONSE","created_at":"2026-11-18T01:14:42Z","output_tokens":7}
        {"step_index":5,"type":"GENERIC","created_at":"2026-11-18T01:15:09Z"}
        {"step_index":6,"type":"PLANNER_RESPONSE","created_at":"2026-11-18T01:15:09Z","input_tokens":100,"output_tokens":850}
        """
        try Data(rows.utf8).write(to: file)
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-18T01:15:09Z"))
        let usage = try XCTUnwrap(NativeAgentRuntime.antigravityUsage(file, step: 5, start: start, end: start.addingTimeInterval(8)))
        XCTAssertEqual(usage.step, 6)
        XCTAssertEqual(usage.output, 850)
        XCTAssertEqual(usage.total, 950)
        XCTAssertNil(NativeAgentRuntime.antigravityUsage(file, step: 7, start: start, end: start.addingTimeInterval(8)))
    }

    @MainActor
    func testOfficialOpenCodeClientLoadsPluginAndCompletesIslandTask() async throws {
        guard let script=ProcessInfo.processInfo.environment["QV_OPENCODE_SMOKE_SCRIPT"],
              let fixture=ProcessInfo.processInfo.environment["QV_OPENCODE_SMOKE_ROOT"] else {
            throw XCTSkip("Opt-in official-client smoke uses an isolated local model server")
        }
        let root=URL(fileURLWithPath:fixture)
        try FileManager.default.createDirectory(at:root.appendingPathComponent("config"),withIntermediateDirectories:true)
        let suite="QuotaView.OpenCodeOfficialSmoke."+UUID().uuidString
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let preferences=AppPreferences(defaults:defaults), island=IslandSession()
        preferences.openCodeEnabled=true
        let installer=NativeAgentInstaller(provider:.openCode,socketURL:root.appendingPathComponent("events.sock"),authenticationToken:"fixture",
            homeOverride:root.appendingPathComponent("config"),supportOverride:root.appendingPathComponent("support"),helperOverride:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/.build/debug/QuotaViewActivityHook"))
        let runtime=NativeAgentRuntime(provider:.openCode,preferences:preferences,island:island,defaults:defaults,installer:installer)
        defer { runtime.stop(); island.stop() }
        var observed:[String]=[]
        island.model.onChange = { observed.append(contentsOf:island.model.tasks.map { $0.status.rawValue }) }
        runtime.start(); try await waitFor { runtime.status == .waiting }
        let result=try await execute(URL(fileURLWithPath:"/usr/bin/python3"),arguments:[script,root.path])
        XCTAssertEqual(result.0,0,result.1)
        try await waitFor { runtime.status == .connected && observed.contains("completed") }
        let evidence:[String:Any]=["runtimeConnected":runtime.status == .connected,"observedStates":observed,"clientResult":result.1]
        try JSONSerialization.data(withJSONObject:evidence,options:[.prettyPrinted,.sortedKeys]).write(to:root.appendingPathComponent("island-evidence.json"))
        XCTAssertTrue(observed.contains("thinking") || observed.contains("working"))
        XCTAssertTrue(island.model.tasks.allSatisfy { island.model.provider(for:$0.key) == .openCode })
    }

    @MainActor
    func testOpenCodeOwnerReceivesSingleAnswerAndPermission() async throws {
        try await verifyOpenCodeReplies(scenario: "primary")
    }

    @MainActor
    func testOpenCodeTypedOwnerFallbackReceivesSingleAnswerAndPermission() async throws {
        try await verifyOpenCodeReplies(scenario: "fallback")
    }

    @MainActor
    private func verifyOpenCodeReplies(scenario: String) async throws {
        try await withOpenCodeOwner(scenario) { model, _ in
            for id in ["que_1", "per_2"] {
                let (taskID, card, wire) = try await self.openCodeCard(model, nativeID: id)
                let result = try self.openCodeDecision(for: wire)
                model.submit(taskID, requestID: card.id, decision: .reply(result))
                model.submit(taskID, requestID: card.id, decision: .reply(result))
                try await self.waitFor { model.openCodeResponseCapability?(wire) == false }
                try await self.assertOpenCodeReplyRejected(model, wire: wire, result: result)
            }
            try await self.waitFor { model.tasks.allSatisfy { $0.requests.isEmpty } }
        }
    }

    @MainActor
    func testOpenCodeAmbiguousPrimaryDeliveryCannotRetryOrFallBack() async throws {
        try await withOpenCodeOwner("uncertain") { model, _ in
            let (taskID, card, wire) = try await self.openCodeCard(model, nativeID: "que_1")
            let result = try self.openCodeDecision(for: wire)
            model.submit(taskID, requestID: card.id, decision: .reply(result))
            try await self.waitFor {
                model.tasks.flatMap(\.requests).contains {
                    $0.value.id == card.id && $0.value.phase == .resultUnknown && !$0.value.canRespond
                }
            }
            model.submit(taskID, requestID: card.id, decision: .reply(result))
            try await self.assertOpenCodeReplyRejected(model, wire: wire, result: result)
        }
    }

    @MainActor
    func testOpenCodeWithdrawnAndPreviousTurnCardsCannotAnswerNewQuestion() async throws {
        try await withOpenCodeOwner("withdrawn") { model, root in
            var previous: UUID?
            for (nativeID, marker) in [("que_old", "settle-in-client"), ("que_1", "end-turn")] {
                let (taskID, card, wire) = try await self.openCodeCard(model, nativeID: nativeID, excluding: previous)
                try Data().write(to: root.appendingPathComponent(marker))
                let (_, _, next) = try await self.openCodeCard(model, nativeID: "que_1", excluding: card.id)
                XCTAssertEqual(wire.threadID, next.threadID)
                if marker == "end-turn" {
                    XCTAssertNotEqual(wire.turnID, next.turnID)
                } else {
                    XCTAssertFalse(model.tasks.flatMap(\.requests).contains { $0.value.protocolRequest?.params["itemId"].text == nativeID },
                        "Replaying an already settled OpenCode request must not create another answerable card")
                }
                try await self.waitFor { model.tasks.allSatisfy { !$0.requests.contains { $0.value.id == card.id } } }
                let oldAnswer = try self.openCodeDecision(for: wire, answer: "Blue")
                model.submit(taskID, requestID: card.id, decision: .reply(oldAnswer))
                try await self.assertOpenCodeReplyRejected(model, wire: wire, result: oldAnswer)
                XCTAssertEqual(model.openCodeResponseCapability?(next), true)
                previous = card.id
            }
            let (taskID, card, wire) = try await self.openCodeCard(model, nativeID: "que_1", excluding: previous)
            model.submit(taskID, requestID: card.id, decision: .reply(try self.openCodeDecision(for: wire)))
            try await self.waitFor { model.tasks.allSatisfy { $0.requests.isEmpty } }
        }
    }

    @MainActor
    private func openCodeCard(_ model: IslandLiveStore, nativeID: String, excluding oldID: UUID? = nil)
        async throws -> (Int, IslandConfirmation, IslandCodexApprovalRequest) {
        func find() -> (Int, IslandConfirmation, IslandCodexApprovalRequest)? {
            for task in model.tasks {
                for pending in task.requests where pending.value.id != oldID {
                    if let wire = pending.value.protocolRequest, wire.params["itemId"].text == nativeID {
                        return (task.id, pending.value, wire)
                    }
                }
            }
            return nil
        }
        try await waitFor { find() != nil }
        return try XCTUnwrap(find())
    }

    private func openCodeDecision(for wire: IslandCodexApprovalRequest, answer: String = "Orange") throws -> IslandApprovalJSON {
        if wire.kind == .command {
            return try XCTUnwrap(wire.actions.first { $0.result["decision"].text == "decline" }?.result)
        }
        var draft = IslandApprovalDraft()
        draft.selectAnswer(answer, for: try XCTUnwrap(wire.questions.first))
        return try XCTUnwrap(draft.result(for: wire))
    }

    @MainActor
    private func assertOpenCodeReplyRejected(_ model: IslandLiveStore, wire: IslandCodexApprovalRequest, result: IslandApprovalJSON) async throws {
        XCTAssertEqual(model.openCodeResponseCapability?(wire), false)
        let respond = try XCTUnwrap(model.openCodeRespond)
        do {
            try await respond(wire, result)
            XCTFail("The adapter sent a decision for an inactive request")
        } catch is CancellationError {}
    }

    @MainActor
    private func withOpenCodeOwner(_ scenario: String, verify: @MainActor (IslandLiveStore, URL) async throws -> Void) async throws {
        let root = URL(fileURLWithPath: "/private/tmp/qv-ask-" + UUID().uuidString.prefix(8))
        let home = root.appendingPathComponent("config")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "QuotaView.OpenCodeInteractionSmoke." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults), island = IslandSession()
        preferences.openCodeEnabled = true
        preferences.codexActivityIslandEnabled = false
        preferences.openCodeInteractionsEnabled = true
        let installer = NativeAgentInstaller(provider: .openCode, socketURL: root.appendingPathComponent("events.sock"),
            authenticationToken: "fixture", homeOverride: home, supportOverride: root.appendingPathComponent("support"),
            helperOverride: URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/.build/debug/QuotaViewActivityHook"))
        let runtime = NativeAgentRuntime(provider: .openCode, preferences: preferences, island: island, defaults: defaults, installer: installer)
        defer { runtime.stop(); island.stop() }
        runtime.start()
        try await waitFor { runtime.status == .waiting }
        let plugin = installer.home.appendingPathComponent("plugins/" + installer.marker + ".js")
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/agent-integrations/opencode_interaction_owner.mjs")
        async let run = execute(URL(fileURLWithPath: "/usr/bin/env"),
            arguments: ["node", fixture.path, plugin.absoluteString, scenario], directory: root)
        try await verify(island.model, root)
        try Data().write(to: root.appendingPathComponent("finish"))
        let outcome = try await run
        XCTAssertEqual(outcome.0, 0, outcome.1)
        try await waitFor { island.model.tasks.allSatisfy { $0.requests.isEmpty } }
    }

    @MainActor
    func testOpenCodeTerminalDeliverySurvivesImmediateProcessExit() async throws {
        let root=URL(fileURLWithPath:"/private/tmp/qv-exit-"+UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at:root.appendingPathComponent("config"),withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let suite="QuotaView.OpenCodeExitSmoke."+UUID().uuidString
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let preferences=AppPreferences(defaults:defaults), island=IslandSession()
        preferences.openCodeEnabled=true
        let installer=NativeAgentInstaller(provider:.openCode,socketURL:root.appendingPathComponent("events.sock"),authenticationToken:"fixture",
            homeOverride:root.appendingPathComponent("config"),supportOverride:root.appendingPathComponent("support"),
            helperOverride:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/.build/debug/QuotaViewActivityHook"))
        let runtime=NativeAgentRuntime(provider:.openCode,preferences:preferences,island:island,defaults:defaults,installer:installer)
        defer { runtime.stop(); island.stop() }
        runtime.start(); try await waitFor { runtime.status == .waiting }
        let plugin=installer.home.appendingPathComponent("plugins/"+installer.marker+".js")
        let literal=String(data:try JSONEncoder().encode(plugin.absoluteString),encoding:.utf8)!
        let script = """
        const {QuotaView}=await import(\(literal));
        const plugin=await QuotaView();
        for (const [type,properties] of [
          ['session.created',{info:{id:'exit-session',title:'Exit smoke'}}],
          ['session.status',{sessionID:'exit-session',status:{type:'busy'}}],
          ['session.idle',{sessionID:'exit-session'}]
        ]) await plugin.event({event:{type,properties}});
        process.exit(0);
        """
        let file=root.appendingPathComponent("exit.mjs")
        try script.write(to:file,atomically:true,encoding:.utf8)
        let result=try await execute(URL(fileURLWithPath:"/usr/bin/env"),arguments:["node",file.path])
        XCTAssertEqual(result.0,0,result.1)
        try await waitFor { island.model.tasks.contains { $0.status == .completed } }
        XCTAssertEqual(island.model.tasks.count,1,"Replayed in-flight events must not duplicate tasks")
    }
}
