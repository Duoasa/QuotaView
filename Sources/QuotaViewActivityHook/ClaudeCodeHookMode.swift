import Darwin
import Foundation
#if SWIFT_PACKAGE
import QuotaViewActivityHookSupport
#endif

/// Claude Code entry points of the shared activity helper.
///
/// `--claude-code --configuration <route.json>` is installed as a Claude Code
/// command hook. It forwards a bounded copy of the hook input to QuotaView over
/// the private Unix socket. For PermissionRequest it can wait for a decision
/// made in the island; any failure prints nothing so Claude Code keeps its own
/// terminal dialog.
///
/// `--claude-statusline --configuration <route.json>` is installed as the
/// Claude Code status line. It records the official `rate_limits` snapshot for
/// QuotaView and then prints the user's original status line (or a compact one).
enum ClaudeCodeHookMode {
    static func handles(_ arguments: [String]) -> Bool {
        guard let mode = arguments.first,
              mode == "--claude-code" || mode == "--claude-statusline" || mode == "--agent-hook" else { return false }
        let event = arguments.count == 5 && arguments[3] == "--event" ? arguments[4] : nil
        guard (arguments.count == 3 || (mode == "--agent-hook" && event != nil)), arguments[1] == "--configuration",
              let route = ClaudeCodeRoute.read(from: arguments[2]) else {
            // A cached observer hook can outlive its route. Return a neutral
            // schema even then, so Cursor does not veto prompt submission.
            if mode == "--agent-hook" {
                let output = event == "beforeSubmitPrompt" ? "{\"continue\":true}\n" : "{}\n"
                ClaudeCodeHookIO.writeStandardOutput(Data(output.utf8))
            }
            return true
        }
        if mode == "--agent-hook" {
            NativeAgentHookForwarder.run(route: route, event: event)
        } else if mode == "--claude-code" {
            ClaudeCodeHookForwarder(route: route).run()
        } else {
            ClaudeCodeStatusLineForwarder(route: route).run()
        }
        return true
    }
}

struct ClaudeCodeRoute: Decodable {
    let version: Int
    let socketPath: String
    let authenticationToken: String
    let agentProvider: String?
    let interactiveApprovals: Bool?
    let decisionTimeoutSeconds: Double?
    let statusLineSnapshotPath: String?
    let statusLineForwardCommand: String?

    static func read(from path: String) -> ClaudeCodeRoute? {
        let descriptor = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { Darwin.close(descriptor) }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0,
              metadata.st_uid == getuid(),
              metadata.st_mode & S_IFMT == S_IFREG,
              metadata.st_mode & (S_IRWXG | S_IRWXO) == 0,
              metadata.st_size > 0, metadata.st_size <= 65_536 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        guard let data = try? handle.read(upToCount: 65_537), data.count <= 65_536,
              let route = try? JSONDecoder().decode(ClaudeCodeRoute.self, from: data),
              route.version == 1, route.socketPath.hasPrefix("/"),
              !route.authenticationToken.isEmpty else { return nil }
        return route
    }
}

enum ClaudeCodeHookIO {
    static func readStandardInput(maximumBytes: Int) -> Data? {
        var data = Data()
        while data.count <= maximumBytes {
            let chunk: Data?
            do { chunk = try FileHandle.standardInput.read(upToCount: 65_536) } catch { return nil }
            guard let chunk, !chunk.isEmpty else { return data }
            data.append(chunk)
        }
        return nil
    }

    static func writeStandardOutput(_ data: Data) {
        FileHandle.standardOutput.write(data)
    }

    /// Bounded JSON value: oversized values become a truncated string.
    static func bounded(_ value: Any?, maximumBytes: Int) -> Any? {
        guard let value, !(value is NSNull) else { return nil }
        if let text = value as? String {
            return text.utf8.count <= maximumBytes ? text : String(decoding: Array(text.utf8.prefix(maximumBytes)), as: UTF8.self)
        }
        guard JSONSerialization.isValidJSONObject(["v": value]),
              let data = try? JSONSerialization.data(withJSONObject: ["v": value], options: [.fragmentsAllowed]) else { return nil }
        if data.count <= maximumBytes { return value }
        let text = String(decoding: data.prefix(maximumBytes), as: UTF8.self)
        return ["_quotaViewTruncated": true, "preview": text]
    }
}

/// Small blocking Unix-socket client with explicit deadlines.
final class ClaudeCodeSocketClient {
    private var descriptor: Int32 = -1
    private var pending = Data()

    deinit { close() }

    func connect(path: String, timeout: TimeInterval) -> Bool {
        let pathBytes = Array(path.utf8CString)
        var address = sockaddr_un()
        guard pathBytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return false }
        let socketDescriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socketDescriptor >= 0 else { return false }
        descriptor = socketDescriptor
        var noSigPipe: Int32 = 1
        setsockopt(socketDescriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        let flags = fcntl(socketDescriptor, F_GETFL)
        guard fcntl(socketDescriptor, F_SETFL, flags | O_NONBLOCK) == 0 else { close(); return false }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            destination.initializeMemory(as: UInt8.self, repeating: 0)
            pathBytes.withUnsafeBytes { source in destination.copyBytes(from: source) }
        }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(socketDescriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if result != 0 {
            guard errno == EINPROGRESS, wait(for: Int16(POLLOUT), until: Date().addingTimeInterval(timeout)) else {
                close(); return false
            }
            var connectionError: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(socketDescriptor, SOL_SOCKET, SO_ERROR, &connectionError, &length) == 0,
                  connectionError == 0 else { close(); return false }
        }
        return true
    }

    func send(_ data: Data, timeout: TimeInterval) -> Bool {
        guard descriptor >= 0 else { return false }
        let deadline = Date().addingTimeInterval(timeout)
        return data.withUnsafeBytes { buffer -> Bool in
            guard var pointer = buffer.baseAddress else { return data.isEmpty }
            var remaining = buffer.count
            while remaining > 0 {
                let sent = Darwin.send(descriptor, pointer, remaining, 0)
                if sent > 0 {
                    pointer = pointer.advanced(by: sent); remaining -= sent; continue
                }
                if sent < 0, errno == EINTR { continue }
                if sent < 0, errno == EAGAIN || errno == EWOULDBLOCK,
                   wait(for: Int16(POLLOUT), until: deadline) { continue }
                return false
            }
            return true
        }
    }

    /// Reads one newline-terminated JSON object, or nil at EOF/deadline.
    func readLine(until deadline: Date, maximumBytes: Int = 1_048_576) -> [String: Any]? {
        guard descriptor >= 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: 8_192)
        while true {
            if let newline = pending.firstIndex(of: 0x0A) {
                let line = pending[pending.startIndex..<newline]
                pending.removeSubrange(pending.startIndex...newline)
                if line.isEmpty { continue }
                return (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any]
            }
            guard pending.count <= maximumBytes, wait(for: Int16(POLLIN), until: deadline) else { return nil }
            let count = Darwin.recv(descriptor, &buffer, buffer.count, 0)
            if count > 0 { pending.append(buffer, count: count); continue }
            if count < 0, errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
            // EOF: the final object may lack a trailing newline.
            if !pending.isEmpty, let object = try? JSONSerialization.jsonObject(with: pending) as? [String: Any] {
                pending.removeAll(); return object
            }
            return nil
        }
    }

    func close() {
        if descriptor >= 0 { Darwin.close(descriptor); descriptor = -1 }
    }

    private func wait(for events: Int16, until deadline: Date) -> Bool {
        var state = pollfd(fd: descriptor, events: events, revents: 0)
        while true {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { return false }
            let milliseconds = Int32(min(Double(Int32.max), max(1, ceil(remaining * 1_000))))
            let result = Darwin.poll(&state, 1, milliseconds)
            if result > 0 { return state.revents & (events | Int16(POLLHUP) | Int16(POLLERR)) != 0 }
            if result == 0 { return false }
            if errno != EINTR { return false }
        }
    }
}

struct ClaudeCodeHookForwarder {
    let route: ClaudeCodeRoute

    private static let scalarKeys = [
        "hook_event_name", "session_id", "prompt_id", "transcript_path", "cwd", "permission_mode",
        "tool_name", "tool_use_id", "notification_type", "message", "title", "agent_id", "agent_type",
        "agent_transcript_path", "source", "model", "session_title", "stop_reason", "reason", "error",
        "stop_hook_active", "is_interrupt", "requires_permission", "auto_approved", "trigger"
    ]

    /// Only status and bounded task identifiers cross the socket for plan results.
    private static func planResult(tool: String, response: [String: Any]) -> [String: Any]? {
        func identifier(_ value: Any?) -> String? {
            guard let id = value as? String, (1...128).contains(id.utf8.count) else { return nil }
            return id
        }
        switch tool {
        case "TaskCreate":
            guard let task = response["task"] as? [String: Any], let id = identifier(task["id"]) else { return nil }
            return ["id": id]
        case "TaskUpdate":
            guard response["success"] as? Bool == true, let id = identifier(response["taskId"]),
                  let change = response["statusChange"] as? [String: String],
                  let status = change["to"], ["pending", "in_progress", "completed", "deleted"].contains(status) else { return nil }
            return ["id": id, "status": status]
        case "TaskList", "TodoWrite":
            guard let rows = response[tool == "TaskList" ? "tasks" : "newTodos"] as? [[String: Any]] else { return nil }
            guard rows.count <= 100 else { return ["oversized": true] }
            var steps: [[String: String]] = []
            for row in rows {
                guard let status = row["status"] as? String, ["pending", "in_progress", "completed"].contains(status) else { return nil }
                var step = ["status": status]
                if tool == "TaskList" {
                    guard let id = identifier(row["id"]) else { return nil }
                    step["id"] = id
                }
                steps.append(step)
            }
            return ["steps": steps]
        default: return nil
        }
    }

    func run() {
        signal(SIGPIPE, SIG_IGN)
        guard let input = ClaudeCodeHookIO.readStandardInput(maximumBytes: 8_388_608),
              let object = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any],
              let event = object["hook_event_name"] as? String, !event.isEmpty,
              let session = object["session_id"] as? String, !session.isEmpty else { return }
        guard !DevinHookSource.isInheritedClaudeHook(object, environment: ProcessInfo.processInfo.environment) else { return }
        var payload: [String: Any] = [:]
        for key in Self.scalarKeys {
            if let value = ClaudeCodeHookIO.bounded(object[key], maximumBytes: 16_384) { payload[key] = value }
        }
        if let value = ClaudeCodeHookIO.bounded(object["tool_input"], maximumBytes: 262_144) { payload["tool_input"] = value }
        if event == "PostToolUse", let tool = payload["tool_name"] as? String,
           let response = object["tool_response"] as? [String: Any] {
            payload["plan_result"] = Self.planResult(tool: tool, response: response)
        }
        if let value = ClaudeCodeHookIO.bounded(object["permission_suggestions"], maximumBytes: 65_536) {
            payload["permission_suggestions"] = value
        }
        if let value = ClaudeCodeHookIO.bounded(object["last_assistant_message"], maximumBytes: 131_072) {
            payload["last_assistant_message"] = value
        }
        if let effort = object["effort"] as? [String: Any], let level = effort["level"] as? String {
            payload["effort"] = String(level.prefix(64))
        } else if let effort = object["effort"] as? String {
            payload["effort"] = String(effort.prefix(64))
        }
        payload["hook_process_id"] = Int(getppid())

        let host = ClaudeConversationHost.current()
        if host.desktop != nil || host.terminal != nil,
           let data = try? JSONEncoder().encode(host), let fields = try? JSONSerialization.jsonObject(with: data) {
            payload["claude_host"] = fields
        }

        let awaitsDecision = event == "PermissionRequest" && route.interactiveApprovals != false
            && (payload["tool_name"] as? String != "AskUserQuestion"
                || !ClaudeQuestionPolicy.requiresOriginalQuestion(environment: ProcessInfo.processInfo.environment))
        let eventID = UUID().uuidString.lowercased()
        let envelope: [String: Any] = [
            "authenticationToken": route.authenticationToken,
            "eventID": eventID,
            "kind": "hook",
            "awaitDecision": awaitsDecision,
            "payload": payload
        ]
        guard JSONSerialization.isValidJSONObject(envelope),
              var data = try? JSONSerialization.data(withJSONObject: envelope) else { return }
        data.append(0x0A)
        let client = ClaudeCodeSocketClient()
        guard client.connect(path: route.socketPath, timeout: 0.5),
              client.send(data, timeout: 1) else { return }
        guard let acknowledgement = client.readLine(until: Date().addingTimeInterval(awaitsDecision ? 2 : 0.75)),
              acknowledgement["eventID"] as? String == eventID,
              acknowledgement["accepted"] as? Bool == true else { return }
        guard awaitsDecision, acknowledgement["pending"] as? Bool == true else { return }

        let timeout = min(max(route.decisionTimeoutSeconds ?? 3_540, 5), 86_400)
        guard let reply = client.readLine(until: Date().addingTimeInterval(timeout)),
              reply["eventID"] as? String == eventID,
              let decision = reply["decision"] as? [String: Any],
              let behavior = decision["behavior"] as? String else { return }
        var output: [String: Any] = [:]
        switch behavior {
        case "allow":
            output["behavior"] = "allow"
            if let updatedInput = decision["updatedInput"] as? [String: Any] { output["updatedInput"] = updatedInput }
            if let permissions = decision["updatedPermissions"] as? [Any], !permissions.isEmpty {
                output["updatedPermissions"] = permissions
            }
        case "deny":
            output["behavior"] = "deny"
            if let message = decision["message"] as? String, !message.isEmpty { output["message"] = message }
            if decision["interrupt"] as? Bool == true { output["interrupt"] = true }
        default:
            // "passthrough": let Claude Code's own dialog decide.
            return
        }
        let hookOutput: [String: Any] = [
            "hookSpecificOutput": [
                "hookEventName": "PermissionRequest",
                "decision": output
            ]
        ]
        guard JSONSerialization.isValidJSONObject(hookOutput),
              let encoded = try? JSONSerialization.data(withJSONObject: hookOutput) else { return }
        ClaudeCodeHookIO.writeStandardOutput(encoded)
    }
}

struct ClaudeCodeStatusLineForwarder {
    let route: ClaudeCodeRoute

    func run() {
        signal(SIGPIPE, SIG_IGN)
        let input = ClaudeCodeHookIO.readStandardInput(maximumBytes: 2_097_152) ?? Data()
        let object = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] ?? [:]
        if !object.isEmpty { record(object) }
        if let command = route.statusLineForwardCommand?.trimmingCharacters(in: .whitespacesAndNewlines),
           !command.isEmpty, let output = forward(command: command, input: input) {
            ClaudeCodeHookIO.writeStandardOutput(output)
            return
        }
        ClaudeCodeHookIO.writeStandardOutput(Data(compactLine(object).utf8))
    }

    private func record(_ object: [String: Any]) {
        var snapshot: [String: Any] = ["capturedAt": Date().timeIntervalSince1970]
        for key in ["session_id", "version", "rate_limits", "cost", "model", "context_window", "exceeds_200k_tokens"] {
            if let value = ClaudeCodeHookIO.bounded(object[key], maximumBytes: 16_384) { snapshot[key] = value }
        }
        if let workspace = object["workspace"] as? [String: Any], let directory = workspace["current_dir"] as? String {
            snapshot["cwd"] = String(directory.prefix(4_096))
        } else if let directory = object["cwd"] as? String {
            snapshot["cwd"] = String(directory.prefix(4_096))
        }
        guard JSONSerialization.isValidJSONObject(snapshot),
              let data = try? JSONSerialization.data(withJSONObject: snapshot, options: [.sortedKeys]) else { return }
        if let path = route.statusLineSnapshotPath, path.hasPrefix("/") {
            writePrivate(data, to: path)
        }
        // Best effort live notification; the file remains the durable source.
        let envelope: [String: Any] = [
            "authenticationToken": route.authenticationToken,
            "eventID": UUID().uuidString.lowercased(),
            "kind": "statusLine",
            "awaitDecision": false,
            "payload": snapshot
        ]
        guard JSONSerialization.isValidJSONObject(envelope),
              var message = try? JSONSerialization.data(withJSONObject: envelope) else { return }
        message.append(0x0A)
        let client = ClaudeCodeSocketClient()
        if client.connect(path: route.socketPath, timeout: 0.15) {
            _ = client.send(message, timeout: 0.25)
            _ = client.readLine(until: Date().addingTimeInterval(0.25))
        }
    }

    private func writePrivate(_ data: Data, to path: String) {
        let directory = (path as NSString).deletingLastPathComponent
        var metadata = stat()
        guard lstat(directory, &metadata) == 0, metadata.st_uid == getuid(),
              metadata.st_mode & S_IFMT == S_IFDIR else { return }
        let temporary = directory + "/.claude-statusline-\(getpid()).tmp"
        let descriptor = Darwin.open(temporary, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { return }
        let written = data.withUnsafeBytes { buffer -> Bool in
            guard var pointer = buffer.baseAddress else { return false }
            var remaining = buffer.count
            while remaining > 0 {
                let count = Darwin.write(descriptor, pointer, remaining)
                guard count > 0 else { return false }
                pointer = pointer.advanced(by: count); remaining -= count
            }
            return true
        }
        Darwin.close(descriptor)
        if !written || rename(temporary, path) != 0 { unlink(temporary) }
    }

    private func forward(command: String, input: Data) -> Data? {
        BoundedStatusLineCommand.run(command: command, input: input)
    }

    private func compactLine(_ object: [String: Any]) -> String {
        var parts: [String] = []
        if let model = object["model"] as? [String: Any], let name = model["display_name"] as? String, !name.isEmpty {
            parts.append(name)
        }
        if let workspace = object["workspace"] as? [String: Any], let directory = workspace["current_dir"] as? String {
            let name = (directory as NSString).lastPathComponent
            if !name.isEmpty { parts.append(name) }
        }
        if let context = object["context_window"] as? [String: Any],
           let used = context["used_percentage"] as? NSNumber {
            parts.append("ctx \(Int(used.doubleValue.rounded()))%")
        }
        if let limits = object["rate_limits"] as? [String: Any] {
            if let window = limits["five_hour"] as? [String: Any], let used = window["used_percentage"] as? NSNumber {
                parts.append("5h \(Int(used.doubleValue.rounded()))%")
            }
            if let window = limits["seven_day"] as? [String: Any], let used = window["used_percentage"] as? NSNumber {
                parts.append("7d \(Int(used.doubleValue.rounded()))%")
            }
        }
        return parts.joined(separator: " · ")
    }
}

/// Kimi's hooks are observation-only here: never print a permission decision.
enum NativeAgentHookForwarder {
    static func run(route: ClaudeCodeRoute, event: String?) {
        let provider = route.agentProvider ?? "kimiCode"
        if provider == "devinDesktop" || provider == "devinCLI" {
            guard DevinHookSource.currentProvider() == provider else { return }
        }
        let response = NativeAgentHookNormalizer.neutralOutput(provider: provider, event: event)
        defer {
            if let output = response {
                ClaudeCodeHookIO.writeStandardOutput(output)
            }
        }
        guard let data = ClaudeCodeHookIO.readStandardInput(maximumBytes: 1_048_576),
              let decoded = try? JSONSerialization.jsonObject(with: data) else { return }
        if provider == "openCode", event == "Flush" {
            // The client exits immediately after its terminal event. Drain a
            // bounded queue in this helper while the plugin waits for an ACK.
            guard let objects = decoded as? [[String: Any]], objects.count <= 257 else { return }
            var delivered = 0
            for object in objects {
                guard let payload = NativeAgentHookNormalizer.normalize(object, provider: provider),
                      forward(payload, route: route) else { break }
                delivered += 1
            }
            if let result = try? JSONSerialization.data(withJSONObject: ["forwarded": delivered]) {
                ClaudeCodeHookIO.writeStandardOutput(result)
            }
            return
        }
        guard let object = decoded as? [String: Any],
              var payload = NativeAgentHookNormalizer.normalize(object, provider: provider, event: event) else { return }
        let grokTerminal = provider == "cursor" && (payload["session_id"] as? String)?.hasPrefix("tui:") == true
        if grokTerminal || ["kimiCode", "geminiCLI", "copilotCLI", "devinCLI", "pi", "zCode", "qoder"].contains(provider),
           let terminal = ClaudeConversationHost.current(provider: provider).terminal,
           let data = try? JSONEncoder().encode(terminal) {
            payload["terminal_host"] = try? JSONSerialization.jsonObject(with: data)
        }
        if provider == "devinDesktop" || provider == "devinCLI",
           let session = payload["session_id"] as? String,
           let store = DevinSessionUsage.Store.current(session: session) {
            // This locator is derived from the client's environment, never from
            // hook-supplied paths. It stays on the authenticated local connection.
            payload["devin_storage_directory"] = store.directory.path
            payload["devin_storage_files"] = store.files
            if let snapshot = DevinSessionUsage.read(session: session, store: store) {
                if let model = snapshot.model, payload["model"] == nil { payload["model"] = model }
                if payload["hook_event_name"] as? String == "UserPromptSubmit", let position = snapshot.position {
                    payload["devin_start_position"] = position
                }
            }
        }
        if ["kimiCode", "copilotCLI"].contains(provider),
           let session = payload["session_id"] as? String,
           let log = AgentRateLog.locate(provider: provider, session: session, agent: payload["agent_id"] as? String ?? "main") {
            payload["rate_log_path"] = log.path
            if ["UserPromptSubmit", "TurnStarted"].contains(payload["hook_event_name"] as? String ?? ""),
               let position = AgentRateLog.position(log) { payload["rate_log_position"] = position }
        }
        if route.interactiveApprovals == true, ["devinDesktop", "devinCLI"].contains(provider),
           event == "PermissionRequest", (object["hook_event_name"] as? String ?? event) == event,
           object["parent_session_id"] == nil, object["agent_id"] == nil,
           object["agent_type"] == nil, let sessionID = object["session_id"] as? String, !sessionID.isEmpty,
           sessionID.utf8.count <= 256, payload["tool_name"] as? String == "exec",
           let turn = object["prompt_id"] as? String, !turn.isEmpty, turn.utf8.count <= 256,
           let input = object["tool_input"] as? [String: Any],
           let command = input["command"] as? String, !command.isEmpty,
           let bytes = try? JSONSerialization.data(withJSONObject: input), bytes.count <= 24_000,
           let cwd = object["cwd"] as? String, !cwd.isEmpty, cwd.utf8.count <= 4096 {
            payload["tool_input"] = input
            payload["cwd"] = cwd
            let requestID = UUID().uuidString
            if let choice = devinDecision(payload, id: requestID, route: route),
               (try? FileHandle.standardOutput.write(contentsOf: choice)) != nil {
                _ = forward(["hook_event_name": "DevinDecisionReturned", "request_id": requestID], route: route)
            }
            return
        }
        _ = forward(payload, route: route)
    }
    private static func devinDecision(_ payload: [String: Any], id: String, route: ClaudeCodeRoute) -> Data? {
        let envelope: [String: Any] = ["authenticationToken": route.authenticationToken, "eventID": id,
            "kind": "hook", "awaitDecision": true, "payload": payload]
        guard var line = try? JSONSerialization.data(withJSONObject: envelope) else { return nil }
        line.append(0x0A)
        let client = ClaudeCodeSocketClient()
        guard client.connect(path: route.socketPath, timeout: 0.5), client.send(line, timeout: 1),
              let ack = client.readLine(until: Date().addingTimeInterval(2)), ack["eventID"] as? String == id,
              ack["pending"] as? Bool == true,
              let response = client.readLine(until: Date().addingTimeInterval(110)), response["eventID"] as? String == id,
              let result = response["decision"] as? [String: String], let choice = result["decision"],
              ["approve", "block"].contains(choice) else { return nil }
        return try? JSONSerialization.data(withJSONObject: ["decision": choice])
    }

    private static func forward(_ payload: [String: Any], route: ClaudeCodeRoute) -> Bool {
        let eventID = UUID().uuidString
        let envelope: [String: Any] = ["authenticationToken": route.authenticationToken, "eventID": eventID,
            "kind": "hook", "awaitDecision": false, "payload": payload]
        guard var line = try? JSONSerialization.data(withJSONObject: envelope) else { return false }
        line.append(0x0A)
        let client = ClaudeCodeSocketClient()
        guard client.connect(path: route.socketPath, timeout: 0.25), client.send(line, timeout: 0.25),
              let ack = client.readLine(until: Date().addingTimeInterval(0.25)) else { return false }
        return ack["accepted"] as? Bool == true && ack["eventID"] as? String == eventID
    }
}
