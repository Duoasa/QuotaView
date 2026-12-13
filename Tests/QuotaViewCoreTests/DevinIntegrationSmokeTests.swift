import Darwin
import Foundation
import XCTest
import QuotaViewCore
import QuotaViewActivityHookSupport
@testable import QuotaView

final class DevinIntegrationSmokeTests: XCTestCase {
    private func directory() throws -> URL {
        let root = URL(fileURLWithPath: "/private/tmp/qv-devin-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
    private func installer(_ provider: IslandAgentProvider, _ root: URL, helper: URL = URL(fileURLWithPath: "/usr/bin/true")) -> NativeAgentInstaller {
        NativeAgentInstaller(provider: provider, socketURL: root.appendingPathComponent(provider.rawValue + ".sock"), authenticationToken: "fixture",
            homeOverride: root, supportOverride: root.appendingPathComponent(provider.rawValue), helperOverride: helper)
    }
    func testDocumentedEventsFilterPrivatePayloadAndKeepPromptIdentity() throws {
        for provider in ["devinDesktop", "devinCLI"] {
            for (event, expected) in [("UserPromptSubmit", "UserPromptSubmit"), ("PreToolUse", "PreToolUse"), ("PostToolUse", "PostToolUseFailure"),
                                      ("PermissionRequest", "PermissionRequest"), ("Stop", "Stop"), ("PostCompaction", "PostCompact"), ("SessionEnd", "SessionEnd")] {
                let payload: [String: Any] = ["session_id": "shared", "prompt_id": "turn", "tool_name": "exec", "prompt": "PRIVATE",
                    "tool_input": ["command": "PRIVATE"], "tool_response": ["success": false, "output": "PRIVATE"], "summary": "PRIVATE", "cwd": "PRIVATE"]
                let normalized = try XCTUnwrap(NativeAgentHookNormalizer.normalize(payload, provider: provider, event: event))
                XCTAssertEqual(normalized["hook_event_name"] as? String, expected)
                XCTAssertEqual(normalized["turn_id"] as? String, "turn")
                XCTAssertFalse(String(decoding: try JSONSerialization.data(withJSONObject: normalized), as: UTF8.self).contains("PRIVATE"))
                XCTAssertNil(NativeAgentHookNormalizer.neutralOutput(provider: provider, event: event))
            }
            XCTAssertNil(NativeAgentHookNormalizer.normalize(["session_id": "shared"], provider: provider, event: "SubagentStop"))
        }
    }
    func testSourceSelectionAndInheritedClaudeHook() {
        XCTAssertEqual(DevinHookSource.provider(ancestorPaths: ["/bin/sh", "/usr/local/bin/devin", "/bin/zsh", "/Applications/Terminal.app/Contents/MacOS/Terminal"], complete: true), "devinCLI")
        XCTAssertEqual(DevinHookSource.provider(ancestorPaths: ["/bin/sh", "/Applications/Devin.app/Contents/Resources/app/bin/devin", "/Applications/Devin.app/Contents/Frameworks/Devin Helper.app/Contents/MacOS/Devin Helper"], complete: true), "devinDesktop")
        XCTAssertEqual(DevinHookSource.provider(ancestorPaths: ["/bin/sh", "/usr/local/bin/devin", "/bin/zsh", "/Applications/Devin.app/Contents/MacOS/Devin"], complete: true), "devinCLI")
        XCTAssertNil(DevinHookSource.provider(ancestorPaths: ["/bin/sh"], complete: false))
        XCTAssertTrue(DevinHookSource.isInheritedClaudeHook(["session_id": "s"], environment: ["DEVIN_PROJECT_DIR": "/fixture"]))
        XCTAssertFalse(DevinHookSource.isInheritedClaudeHook(["transcript_path": "/fixture/claude"], environment: ["DEVIN_PROJECT_DIR": "/fixture"]))
        XCTAssertFalse(DevinHookSource.isInheritedClaudeHook([:], environment: [:]))
    }
    func testSharedJSONCPreservesCommentsForeignHooksAndIndependentDisable() throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("config.json")
        let foreign = #"{"matcher":"exec", /* foreign hook */ "hooks":[{"type":"command","command":"echo https://example.test/a//b"}]}"#
        let original = "{\n// user settings\n\"version\": 42, \"theme\": \"深色\",\n\"hooks\": {\"PreToolUse\": [" + foreign + "]} /* keep me */\n}"
        try Data(original.utf8).write(to: file)
        let desktop = installer(.devinDesktop, root), cli = installer(.devinCLI, root)
        _ = try desktop.configure(enabled: true); _ = try cli.configure(enabled: true)
        let both = try Data(contentsOf: file)
        _ = try desktop.configure(enabled: true); _ = try cli.configure(enabled: true)
        XCTAssertEqual(try Data(contentsOf: file), both)
        _ = try desktop.configure(enabled: false)
        var text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.contains(desktop.route.path)); XCTAssertTrue(text.contains(cli.route.path))
        _ = try cli.configure(enabled: false)
        text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.contains(foreign)); XCTAssertTrue(text.contains("// user settings")); XCTAssertTrue(text.contains("/* keep me */"))
        XCTAssertTrue(text.contains("\"version\": 42")); XCTAssertTrue(text.contains("深色")); XCTAssertFalse(text.contains("--agent-hook"))
        let disabled = try Data(contentsOf: file)
        _ = try desktop.configure(enabled: false); XCTAssertEqual(try Data(contentsOf: file), disabled)
    }
    func testDisableRemovesOnlyOwnedChildrenInsideMixedHookArrays() throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("config.json"), item = installer(.devinCLI, root)
        _ = try item.configure(enabled: true)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let hooks = try XCTUnwrap(config["hooks"] as? [String: [[String: Any]]])
        let child = try XCTUnwrap((hooks["Stop"]?.first?["hooks"] as? [[String: Any]])?.first)
        let own = String(decoding: try JSONSerialization.data(withJSONObject: child, options: .withoutEscapingSlashes), as: UTF8.self)
        let foreign = #"{"type":"command", /* keep child */ "command":"echo foreign"}"#
        for items in [[own, foreign], [foreign, own], [foreign, own, foreign]] {
            let original = "{\"hooks\":{\"Stop\":[{\"hooks\":[" + items.joined(separator: ", /* between */ ") + "]}]}}"
            try Data(original.utf8).write(to: file)
            _ = try item.configure(enabled: false)
            let result = try String(contentsOf: file, encoding: .utf8)
            XCTAssertEqual(result.components(separatedBy: foreign).count, original.components(separatedBy: foreign).count)
            XCTAssertTrue(result.contains("/* between */")); XCTAssertFalse(result.contains(item.route.path))
            _ = try item.configure(enabled: true) // The preserved JSONC remains installable.
        }
    }
    func testMalformedAndDuplicateJSONCKeysAreNotOverwritten() throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("config.json"), item = installer(.devinCLI, root)
        for value in ["{/* incomplete", "{\"hooks\":42}", "{\"hooks\":{},\"hooks\":{}}", "{\"hooks\":{\"Stop\":[{\"hooks\":false}]}}"] {
            let bytes = Data(value.utf8); try bytes.write(to: file)
            XCTAssertThrowsError(try item.configure(enabled: true)); XCTAssertEqual(try Data(contentsOf: file), bytes)
            XCTAssertFalse(FileManager.default.fileExists(atPath: item.route.path))
        }
    }
    func testConcurrentInstallationRetainsBothSurfaces() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let desktop = installer(.devinDesktop, root), cli = installer(.devinCLI, root)
        async let first = Task.detached { try desktop.configure(enabled: true) }.value
        async let second = Task.detached { try cli.configure(enabled: true) }.value
        _ = try await (first, second)
        let text = try String(contentsOf: root.appendingPathComponent("config.json"), encoding: .utf8)
        XCTAssertTrue(text.contains(desktop.route.path)); XCTAssertTrue(text.contains(cli.route.path))
    }
    private static func send(_ payload: [String: Any], socket path: String) throws {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0); guard fd >= 0 else { return }
        defer { Darwin.close(fd) }
        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_un(); address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { target in
            target.copyBytes(from: Array(path.utf8CString).map { UInt8(bitPattern: $0) })
        }
        let connected = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        XCTAssertEqual(connected, 0); guard connected == 0 else { return }
        let eventID = UUID().uuidString
        var line = try JSONSerialization.data(withJSONObject: ["authenticationToken": "fixture", "eventID": eventID, "kind": "hook", "awaitDecision": false, "payload": payload])
        line.append(10)
        let count = line.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
        XCTAssertEqual(count, line.count)
        var buffer = [UInt8](repeating: 0, count: 4096)
        let received = Darwin.recv(fd, &buffer, buffer.count, 0)
        XCTAssertGreaterThan(received, 0); guard received > 0 else { return }
        let ack = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(buffer.prefix(received))) as? [String: Any])
        XCTAssertEqual(ack["eventID"] as? String, eventID); XCTAssertEqual(ack["accepted"] as? Bool, true)
    }
    @MainActor
    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<200 { if condition() { return }; try await Task.sleep(nanoseconds: 20_000_000) }
        guard condition() else {
            XCTFail("Timed out waiting for the expected Devin observation")
            throw NSError(domain: "DevinSmokeTimeout", code: 1)
        }
    }
    @MainActor
    func testPermissionRepliesStayWithOriginalSurfaceAndExpireWithTurn() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "QuotaView.DevinDecisions." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults), island = IslandSession()
        preferences.codexActivityIslandEnabled = false
        preferences.devinCLIEnabled = true
        preferences.devinDesktopEnabled = true
        preferences.devinCLIApprovals = true
        preferences.devinDesktopApprovals = true
        let helper = URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/.build/debug/QuotaViewActivityHook")
        let cli = installer(.devinCLI, root, helper: helper), desktop = installer(.devinDesktop, root, helper: helper)
        let runtimes = [cli, desktop].map { NativeAgentRuntime(provider: $0.provider, preferences: preferences,
            island: island, defaults: defaults, installer: $0) }
        defer { runtimes.forEach { $0.stop() }; island.stop() }
        runtimes.forEach { $0.start() }
        try await waitFor { runtimes.allSatisfy { $0.status == .waiting } }
        let start = ["session_id": "shared", "hook_event_name": "UserPromptSubmit", "turn_id": "turn"]
        for item in [cli, desktop] { try Self.send(start, socket: item.socketURL.path) }
        try await waitFor { island.model.tasks.count == 2 }

        // The CLI uses the installed production helper. The desktop fixture exercises
        // its separate authenticated socket without impersonating a desktop process.
        func invoke(_ item: NativeAgentInstaller, turn: String) throws -> (Process, Pipe) {
            let process = Process(), input = Pipe(), output = Pipe()
            let payload: [String: Any] = ["hook_event_name": "PermissionRequest", "tool_name": "exec",
                "session_id": "shared", "turn_id": turn, "prompt_id": turn, "cwd": "/fixture",
                "tool_input": ["command": "echo fixture", "timeout": 15]]
            if item.provider == .devinCLI {
                process.executableURL = helper
                process.arguments = ["--agent-hook", "--configuration", item.route.path, "--event", "PermissionRequest"]
                input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: payload))
            } else {
                process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                process.arguments = ["node", "-e", #"""
                const {connect}=require('node:net'), {readFileSync}=require('node:fs');
                const body=readFileSync(0,'utf8'), sock=connect(process.argv[1],()=>sock.write(body+'\n'));
                sock.setEncoding('utf8'); let input='';
                sock.on('data',chunk=>{input+=chunk;let i;while((i=input.indexOf('\n'))>=0) {
                  const m=JSON.parse(input.slice(0,i));input=input.slice(i+1);
                  if(m.decision)process.stdout.write(JSON.stringify(m.decision));
                }});
                sock.setTimeout(6000,()=>sock.destroy());
                """#, item.socketURL.path]
                input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: ["eventID": UUID().uuidString,
                    "authenticationToken": "fixture", "awaitDecision": true, "kind": "hook", "payload": payload]))
            }
            try input.fileHandleForWriting.close()
            process.standardInput = input; process.standardOutput = output
            try process.run()
            return (process, output)
        }
        func decide(_ provider: IslandAgentProvider, _ choice: String) throws {
            let task = try XCTUnwrap(island.model.tasks.first { island.model.provider(for: $0.key) == provider })
            let card = try XCTUnwrap(task.requests.first?.value), wire = try XCTUnwrap(card.protocolRequest)
            XCTAssertTrue(card.canRespond)
            XCTAssertEqual(wire.devinProvider, provider); XCTAssertEqual(IslandApprovalLayout(wire), .dshTool)
            XCTAssertTrue(wire.detail.contains("timeout")); XCTAssertEqual(wire.params["cwd"].text, "/fixture")
            let other: IslandAgentProvider = provider == .devinDesktop ? .devinCLI : .devinDesktop
            XCTAssertEqual(island.model.devinCapabilities[other]?(wire), false)
            let decision = IslandConfirmationDecision.reply(.object(["decision": .string(choice)]))
            island.model.submit(task.id, requestID: card.id, decision: decision)
            island.model.submit(task.id, requestID: card.id, decision: decision)
        }
        let a = try invoke(cli, turn: "turn"), b = try invoke(desktop, turn: "turn")
        defer { for p in [a.0, b.0] where p.isRunning { p.terminate() } }
        try await waitFor { island.model.tasks.flatMap(\.requests).filter { $0.value.canRespond }.count == 2 }
        try decide(.devinDesktop, "decline"); try decide(.devinCLI, "accept")
        try await waitFor { !a.0.isRunning && !b.0.isRunning }
        for (output, expected) in [(a.1, "approve"), (b.1, "block")] {
            let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: output.fileHandleForReading.readDataToEndOfFile()) as? [String: String])
            XCTAssertEqual(reply, ["decision": expected])
        }
        var next = start; next["turn_id"] = "next"
        try Self.send(next, socket: cli.socketURL.path)
        try await waitFor { island.model.tasks.flatMap(\.requests).allSatisfy { $0.value.protocolRequest?.devinProvider != .devinCLI } }
        let stale = try invoke(cli, turn: "turn"), current = try invoke(cli, turn: "next")
        defer { for p in [stale.0, current.0] where p.isRunning { p.terminate() } }
        try await waitFor { !stale.0.isRunning && island.model.tasks.flatMap(\.requests).contains { $0.value.protocolRequest?.devinProvider == .devinCLI } }
        preferences.codexIslandPrivacy = true
        try await waitFor { !current.0.isRunning }
        XCTAssertTrue(stale.1.fileHandleForReading.readDataToEndOfFile().isEmpty)
        XCTAssertTrue(current.1.fileHandleForReading.readDataToEndOfFile().isEmpty)
    }

    @MainActor
    func testSessionModelAndUsageReachBothCardsIncludingDelayedFinalCommit() async throws {
        for provider in [IslandAgentProvider.devinDesktop, .devinCLI] {
            let fixture = try DevinUsageFixture()
            // The helper and the island poll this database while the fixture appends messages.
            try fixture.execute("PRAGMA journal_mode=WAL")
            try fixture.message(1, input: 99999) // Resumed history must not be charged to the new turn.
            let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
            let suite = "QuotaView.DevinUsage." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { defaults.removePersistentDomain(forName: suite) }
            let preferences = AppPreferences(defaults: defaults), island = IslandSession(); defer { island.stop() }
            preferences.devinDesktopEnabled = provider == .devinDesktop; preferences.devinCLIEnabled = provider == .devinCLI
            let helper = URL(fileURLWithPath: ProcessInfo.processInfo.environment["QV_NATIVE_HELPER"] ?? FileManager.default.currentDirectoryPath + "/.build/debug/QuotaViewActivityHook")
            let item = installer(provider, root, helper: helper)
            let runtime = NativeAgentRuntime(provider: provider, preferences: preferences, island: island, defaults: defaults, installer: item)
            defer { runtime.stop() }
            runtime.start(); try await waitFor { runtime.status == .waiting }
            let config = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("config.json"))) as? [String: Any])
            let hooks = try XCTUnwrap(config["hooks"] as? [String: [[String: Any]]])
            func fire(_ event: String, turn: String = "first") async throws {
                let object: [String: Any] = ["hook_event_name": event, "session_id": "shared", "prompt_id": turn, "tool_name": "exec", "prompt": "PRIVATE"]
                if provider == .devinDesktop {
                    // Exercise the desktop listener/runtime; ancestor classification
                    // stays in the pure source test, without making a fake .app.
                    var payload = try XCTUnwrap(NativeAgentHookNormalizer.normalize(object, provider: provider.rawValue))
                    payload["devin_storage_directory"] = fixture.store.directory.path; payload["devin_storage_files"] = false
                    if event == "UserPromptSubmit" {
                        payload["devin_start_position"] = DevinSessionUsage.read(session: "shared", store: fixture.store)?.position
                    }
                    try await Task.detached { [payload] in try Self.send(payload, socket: item.socketURL.path) }.value
                } else {
                    let entry = try XCTUnwrap(hooks[event]?.first)
                    let command = try XCTUnwrap((entry["hooks"] as? [[String: Any]])?.first?["command"] as? String)
                    let process = Process(), input = Pipe(), output = Pipe()
                    process.executableURL = URL(fileURLWithPath: "/bin/sh"); process.arguments = ["-c", command + "; :"]
                    process.environment = ProcessInfo.processInfo.environment.merging(["DEVIN_SESSIONS_DIR": fixture.root.path, "DEVIN_SESSION_STORE": "sqlite"], uniquingKeysWith: { _, new in new })
                    process.standardInput = input; process.standardOutput = output; process.standardError = output
                    input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: object)); try input.fileHandleForWriting.close()
                    let status: Int32 = try await withCheckedThrowingContinuation { continuation in
                        process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                        do { try process.run() } catch { continuation.resume(throwing: error) }
                    }
                    XCTAssertEqual(status, 0); XCTAssertTrue(output.fileHandleForReading.readDataToEndOfFile().isEmpty)
                }
            }
            try await fire("UserPromptSubmit")
            try await waitFor { island.model.tasks.first?.model == "swe-2-max" }
            XCTAssertNil(island.model.tasks.first?.tokens)
            try fixture.message(2, request: "deduplicated")
            try fixture.message(3, request: "deduplicated")
            try await fire("PreToolUse")
            try await waitFor { island.model.tasks.first?.tokens == 110 }
            try await fire("UserPromptSubmit") // A duplicate does not move the baseline.
            try await fire("Stop")
            try await waitFor { island.model.tasks.first?.terminal == true }
            try fixture.message(4, input: 20, output: 10) // Stop fired before the final DB commit.
            try await waitFor { island.model.tasks.first?.tokens == 140 }
            try fixture.execute("UPDATE sessions SET model='other-model'")
            try await fire("UserPromptSubmit", turn: "second")
            try await fire("Stop") // Old turn cannot complete or rename the current task.
            try await waitFor { island.model.tasks.first?.model == "other-model" && island.model.tasks.first?.terminal == false }
            XCTAssertNil(island.model.tasks.first?.tokens)
            try fixture.message(5, input: 7, output: 3)
            try await waitFor { island.model.tasks.first?.tokens == 10 }
            preferences.devinDesktopEnabled = false; preferences.devinCLIEnabled = false
            try await waitFor { runtime.status == .disabled }
            try fixture.message(6, input: 777)
            try await Task.sleep(nanoseconds: 1_100_000_000)
            XCTAssertTrue(island.model.tasks.isEmpty)
        }
    }
    @MainActor
    func testCLIHookAndDesktopIPCStaySeparateAndDisableIndependently() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let helper = URL(fileURLWithPath: ProcessInfo.processInfo.environment["QV_NATIVE_HELPER"] ?? FileManager.default.currentDirectoryPath + "/.build/debug/QuotaViewActivityHook")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: helper.path))
        let suite = "QuotaView.DevinSmoke." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults), island = IslandSession(); defer { island.stop() }
        XCTAssertFalse(preferences.devinDesktopEnabled); XCTAssertFalse(preferences.devinCLIEnabled)
        preferences.devinDesktopEnabled = true; preferences.devinCLIEnabled = true
        let desktop = NativeAgentRuntime(provider: .devinDesktop, preferences: preferences, island: island, defaults: defaults, installer: installer(.devinDesktop, root, helper: helper))
        let cli = NativeAgentRuntime(provider: .devinCLI, preferences: preferences, island: island, defaults: defaults, installer: installer(.devinCLI, root, helper: helper))
        defer { desktop.stop(); cli.stop() }
        desktop.start(); cli.start(); try await waitFor { desktop.status == .waiting && cli.status == .waiting }
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("config.json"))) as? [String: Any])
        let hooks = try XCTUnwrap(config["hooks"] as? [String: [[String: Any]]])
        func fire(_ event: String, desktop: Bool, turn: String = "turn") async throws {
            let payload: [String: Any] = ["hook_event_name": event, "session_id": "same-session", "prompt_id": turn, "tool_name": "exec", "tool_response": ["success": true]]
            if desktop {
                let normalized = try XCTUnwrap(NativeAgentHookNormalizer.normalize(payload, provider: "devinDesktop", event: event))
                let socket = root.appendingPathComponent("devinDesktop.sock").path
                try await Task.detached { try Self.send(normalized, socket: socket) }.value
                return
            }
            // Run both installed commands from the CLI. Only CLI may forward.
            for entry in try XCTUnwrap(hooks[event]) {
                let command = try XCTUnwrap((entry["hooks"] as? [[String: Any]])?.first?["command"] as? String)
                let process = Process(), input = Pipe(), output = Pipe()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = ["-c", command + "; :"]
                process.standardInput = input; process.standardOutput = output; process.standardError = output
                input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: payload)); try input.fileHandleForWriting.close()
                let status: Int32 = try await withCheckedThrowingContinuation { continuation in
                    process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                    do { try process.run() } catch { continuation.resume(throwing: error) }
                }
                XCTAssertEqual(status, 0); XCTAssertTrue(output.fileHandleForReading.readDataToEndOfFile().isEmpty)
            }
        }
        for provider in [IslandAgentProvider.devinDesktop, .devinCLI] {
            let isDesktop = provider == .devinDesktop, key = CodexActivityPrivacy.hashIdentifier(provider.rawValue + ":same-session")
            try await fire("UserPromptSubmit", desktop: isDesktop)
            try await waitFor { island.model.tasks.contains { $0.key == key && !$0.terminal } }
            XCTAssertEqual(island.model.provider(for: key), provider)
            try await fire("PermissionRequest", desktop: isDesktop)
            try await waitFor { island.model.tasks.contains { $0.key == key && $0.status == .waiting } }
            try await fire("PostToolUse", desktop: isDesktop)
            try await waitFor { island.model.tasks.contains { $0.key == key && $0.status != .waiting } }
            try await fire("Stop", desktop: isDesktop)
            try await waitFor { island.model.tasks.contains { $0.key == key && $0.status == .completed } }
            try await fire("UserPromptSubmit", desktop: isDesktop, turn: "next")
            try await fire("Stop", desktop: isDesktop) // Previous turn cannot finish the next one.
            XCTAssertTrue(island.model.tasks.contains { $0.key == key && !$0.terminal })
        }
        XCTAssertEqual(island.model.tasks.count, 2)
        preferences.devinDesktopEnabled = false
        try await waitFor { desktop.status == .disabled }
        XCTAssertEqual(island.model.tasks.count, 1); XCTAssertEqual(cli.status, .connected)
        XCTAssertEqual(island.model.provider(for: try XCTUnwrap(island.model.tasks.first).key), .devinCLI)
    }
}
