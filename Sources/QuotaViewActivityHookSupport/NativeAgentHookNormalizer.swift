import Darwin
import Foundation

/// Maps documented hook payloads to a small, observation-only event envelope.
/// Prompts, tool arguments/results, transcripts and credentials never cross IPC.
public enum NativeAgentHookNormalizer {
    public static func normalize(_ object: [String: Any], provider: String, event override: String? = nil) -> [String: Any]? {
        if provider == "cursor", object["conversation_id"] == nil, let session = object["sessionId"] as? String {
            return grokTerminal(object, session: session, event: override)
        }
        let sourceEvent = override ?? object["hook_event_name"] as? String ?? ""
        let sessionKey = provider == "antigravity" ? "conversationId" : provider == "cursor" ? "conversation_id" : provider == "copilotCLI" ? "sessionId" : "session_id"
        guard let session = object[sessionKey] as? String, !session.isEmpty, session.utf8.count <= 256 else { return nil }
        var name: String?
        switch provider {
        case "antigravity":
            guard UUID(uuidString: session) != nil else { return nil }
            switch sourceEvent {
            case "SessionStart": name = sourceEvent
            case "PreToolUse": name = "PreToolUse"
            case "PostToolUse": name = (object["error"] as? String ?? "").isEmpty ? "PostToolUse" : "PostToolUseFailure"
            case "PreInvocation": name = "TurnStarted"
            case "PostInvocation": name = "Usage"
            case "Stop":
                guard object["fullyIdle"] as? Bool == true else { return nil }
                let reason = (object["terminationReason"] as? String ?? "").lowercased()
                    .replacingOccurrences(of: "executor_termination_reason_", with: "")
                if !(object["error"] as? String ?? "").isEmpty { name = "StopFailure" }
                else {
                    switch reason {
                    case "model_stop", "no_tool_call", "terminal_step_type": name = "Stop"
                    case "error", "max_steps_exceeded", "max_invocations", "max_forced_invocations", "max_token_budget_exceeded": name = "StopFailure"
                    case "user_canceled", "user_cancelled", "cancelled", "canceled": name = "Interrupt"
                    default: return nil
                    }
                }
            default: return nil
            }
        case "cursor":
            switch sourceEvent {
            case "sessionStart": name = "SessionStart"
            case "sessionEnd": name = "SessionEnd"
            case "beforeSubmitPrompt": name = "UserPromptSubmit"
            case "postToolUse": name = "PostToolUse"
            case "postToolUseFailure": name = "PostToolUseFailure"
            case "preCompact": name = "PreCompact"
            case "stop":
                switch object["status"] as? String {
                case "completed": name = "Stop"
                case "error": name = "StopFailure"
                case "aborted": name = "Interrupt"
                default: return nil
                }
            default: return nil
            }
        case "geminiCLI":
            switch sourceEvent {
            case "SessionStart", "SessionEnd": name = sourceEvent
            case "BeforeAgent": name = "UserPromptSubmit"
            case "AfterAgent": name = "Stop"
            case "BeforeModel": name = "ModelRequest"
            case "AfterModel": name = "Usage"
            case "BeforeTool": name = "PreToolUse"
            case "AfterTool": name = "PostToolUse"
            case "PreCompress": name = "PreCompact"
            case "Notification":
                guard object["notification_type"] as? String == "ToolPermission" else { return nil }
                name = "PermissionRequest"
            default: return nil
            }
        case "copilotCLI":
            switch sourceEvent {
            case "sessionStart": name = "SessionStart"
            case "sessionEnd": name = "SessionEnd"
            case "userPromptSubmitted": name = "UserPromptSubmit"
            case "preToolUse": name = "PreToolUse"
            case "postToolUse": name = "PostToolUse"
            case "postToolUseFailure": name = "PostToolUseFailure"
            case "agentStop":
                guard object["stopReason"] as? String == "end_turn" else { return nil }
                name = "Stop"
            case "errorOccurred":
                guard object["recoverable"] as? Bool == false else { return nil }
                name = "StopFailure"
            case "preCompact": name = "PreCompact"
            case "notification":
                guard object["notification_type"] as? String == "permission_prompt" else { return nil }
                name = "PermissionRequest"
            default: return nil // A subagent stop must never finish the parent.
            }
        case "devinDesktop", "devinCLI":
            switch sourceEvent {
            case "SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PermissionRequest", "Stop": name = sourceEvent
            case "PostToolUse":
                name = (object["tool_response"] as? [String: Any])?["success"] as? Bool == false ? "PostToolUseFailure" : "PostToolUse"
            case "PostCompaction": name = "PostCompact"
            default: return nil
            }
        case "qoder":
            switch sourceEvent {
            case "SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest", "PostToolUse",
                 "PreCompact", "PostCompact", "Stop", "StopFailure", "SessionEnd": name = sourceEvent
            case "PostToolUseFailure": name = object["is_interrupt"] as? Bool == true ? "Interrupt" : sourceEvent
            case "PermissionDenied": name = "PermissionResult"
            case "SubagentStart", "SubagentStop":
                guard let child = object["agent_id"] as? String, !child.isEmpty, child != "main", child.utf8.count <= 256 else { return nil }
                name = sourceEvent == "SubagentStart" ? "TurnStarted" : "Stop"
            default: return nil
            }
        case "zCode":
            switch sourceEvent {
            case "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Stop": name = sourceEvent
            case "PostToolUseFailure": name = object["is_interrupt"] as? Bool == true ? "Interrupt" : sourceEvent
            default: return nil
            }
        case "kimiCode", "openCode", "pi":
            let allowed = ["SessionStart", "SessionEnd", "UserPromptSubmit", "TurnStarted", "PreToolUse", "PostToolUse", "PostToolUseFailure",
                           "PermissionRequest", "PermissionResult", "PreCompact", "PostCompact", "Stop", "StopFailure", "Interrupt", "Metadata", "Usage"]
            guard allowed.contains(sourceEvent) else { return nil }
            name = sourceEvent
        default: return nil
        }
        guard let name else { return nil }
        var payload: [String: Any] = ["session_id": session, "hook_event_name": name, "rate_event_ms": Date().timeIntervalSince1970 * 1000]
        func put(_ key: String, _ value: Any?) {
            if let value = value as? String, !value.isEmpty { payload[key] = String(value.prefix(256)) }
        }
        put("tool_name", object[provider == "copilotCLI" ? "toolName" : "tool_name"])
        for key in ["tool_use_id", "tool_call_id", "model"] { put(key, object[key]) }
        if provider == "devinDesktop" || provider == "devinCLI" { put("turn_id", object["prompt_id"]) }
        if provider == "qoder" {
            put("agent_id", object["agent_id"])
            if sourceEvent == "SubagentStart" { put("session_title", object["agent_type"]) }
        }
        if provider == "cursor" { put("turn_id", object["generation_id"]); put("model", object["model_id"] ?? object["model"]) }
        if provider == "geminiCLI" { put("model", (object["llm_request"] as? [String: Any])?["model"]) }
        if provider == "antigravity" {
            put("model", object["modelName"])
            put("tool_name", (object["toolCall"] as? [String: Any])?["name"])
            if let step = object["stepIdx"] as? Int { put("tool_call_id", String(step)) }
            if let invocation = object["invocationNum"] as? Int, let step = object["initialNumSteps"] as? Int, step >= 0 {
                payload["usage_id"] = "\(step):\(invocation)"
                payload["first_step"] = step
            }
            if let path = object["transcriptPath"] as? String {
                let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini")
                for client in ["antigravity", "antigravity-cli", "antigravity-ide"] {
                    let file = root.appendingPathComponent(client + "/brain/" + session + "/.system_generated/logs/transcript.jsonl")
                    if file.path == (path as NSString).expandingTildeInPath { payload["log_client"] = client }
                }
            }
        }
        if provider == "kimiCode" {
            for key in ["turn_id", "prompt_id", "agent_id", "session_title", "source", "reason"] { put(key, object[key]) }
        }
        if provider == "openCode" {
            for key in ["turn_id", "session_title", "parent_session_id", "source_epoch"] { put(key, object[key]) }
            if let sequence = object["source_sequence"] as? Int, sequence >= 0 { payload["source_sequence"] = sequence }
        }
        if provider == "geminiCLI" {
            payload["rate_event_ms"] = Date().timeIntervalSince1970 * 1000
            if sourceEvent == "AfterModel", let response = object["llm_response"] as? [String: Any],
               let usage = response["usageMetadata"] as? [String: Any],
               let output = AgentRateObservation.integer(usage["candidatesTokenCount"]), output > 0 {
                payload["output_tokens"] = output
                put("usage_id", response["responseId"])
            }
        }
        if provider == "pi" {
            put("turn_id", object["turn_id"])
            put("source_epoch", object["source_epoch"])
            if let sequence = object["source_sequence"] as? Int, sequence > 0 { payload["source_sequence"] = sequence }
            if name == "Usage", let total = AgentRateObservation.integer(object["tokens"]), total > 0 {
                payload["tokens"] = total
            }
        }
        if ["openCode", "pi"].contains(provider), name == "Usage" {
            put("usage_id", object["usage_id"])
            for field in ["output_tokens", "rate_start_ms", "rate_end_ms"] {
                if let value = object[field] as? NSNumber { payload[field] = value }
            }
        }
        return payload
    }

    // Grok Build TUI also loads desktop hooks. Its wire format is camelCase and
    // the actual event may be StopFailure even when the desktop hook is "stop".
    private static func grokTerminal(_ object: [String: Any], session: String, event: String?) -> [String: Any]? {
        guard !session.isEmpty, session.utf8.count <= 240 else { return nil }
        let name: String
        switch object["hookEventName"] as? String ?? event {
        case "sessionStart", "SessionStart": name = "SessionStart"
        case "sessionEnd", "SessionEnd": name = "SessionEnd"
        case "beforeSubmitPrompt", "UserPromptSubmit": name = "UserPromptSubmit"
        case "PreToolUse": name = "PreToolUse"
        case "postToolUse", "PostToolUse": name = "PostToolUse"
        case "postToolUseFailure", "PostToolUseFailure": name = "PostToolUseFailure"
        case "preCompact", "PreCompact": name = "PreCompact"
        case "PostCompact": name = "PostCompact"
        case "StopFailure": name = "StopFailure"
        case "Stop", "stop":
            switch object["status"] as? String {
            case "aborted", "cancelled": name = "Interrupt"
            case "error", "failed": name = "StopFailure"
            case nil, "completed": name = "Stop"
            default: return nil
            }
        default: return nil
        }
        // Keep terminal sessions separate even if an editor uses the same UUID.
        var result: [String: Any] = ["session_id": "tui:" + session, "hook_event_name": name,
                                    "rate_event_ms": Date().timeIntervalSince1970 * 1000]
        for (key, target) in [("toolName", "tool_name"), ("toolUseId", "tool_use_id"), ("toolCallId", "tool_call_id"),
                              ("model", "model"), ("turnId", "turn_id")] {
            if let value = object[key] as? String, !value.isEmpty { result[target] = String(value.prefix(256)) }
        }
        return result
    }

    /// No tool or permission decision. Cursor's prompt hook requires `continue`;
    /// this only declines to veto sending the prompt, never grants tool access.
    public static func neutralOutput(provider: String, event: String?) -> Data? {
        // Antigravity delegates "allow" to subsequent hooks and the normal approval policy.
        if provider == "antigravity", event == "PreToolUse" { return Data(#"{"decision":"allow"}"#.utf8) }
        if provider == "cursor", event == "beforeSubmitPrompt" { return Data("{\"continue\":true}\n".utf8) }
        if ["cursor", "geminiCLI", "copilotCLI", "antigravity"].contains(provider) { return Data("{}\n".utf8) }
        return nil
    }
}

/// Runs the user's existing status line in a separate process group. One total
/// deadline covers input, output EOF and process exit; descendants share cleanup.
public enum BoundedStatusLineCommand {
    public static func run(command: String, input: Data, timeoutSeconds: TimeInterval = 5,
                           maximumOutputBytes: Int = 65_536) -> Data? {
        execute("/bin/sh", arguments: ["-c", command], input: input, timeoutSeconds: timeoutSeconds,
                maximumOutputBytes: maximumOutputBytes, requireSuccess: false)
    }

    public static func execute(_ executable: String, arguments: [String], input: Data = Data(),
                               timeoutSeconds: TimeInterval, maximumOutputBytes: Int = 65_536,
                               requireSuccess: Bool = true, environmentOverrides: [String: String] = [:],
                               directory: URL? = nil) -> Data? {
        let deadline = ProcessInfo.processInfo.systemUptime + max(0.01, timeoutSeconds)
        var inputPipe: [Int32] = [-1, -1], outputPipe: [Int32] = [-1, -1]
        guard pipe(&inputPipe) == 0 else { return nil }
        guard pipe(&outputPipe) == 0 else { inputPipe.forEach { Darwin.close($0) }; return nil }
        var inputOpen = true
        defer {
            if inputOpen { Darwin.close(inputPipe[1]) }
            Darwin.close(outputPipe[0])
        }
        for fd in inputPipe + outputPipe { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
        _ = fcntl(inputPipe[1], F_SETNOSIGPIPE, 1)
        var actions: posix_spawn_file_actions_t?, attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else {
            Darwin.close(inputPipe[0]); Darwin.close(outputPipe[1]); return nil
        }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else {
            Darwin.close(inputPipe[0]); Darwin.close(outputPipe[1]); return nil
        }
        defer { posix_spawnattr_destroy(&attributes) }
        let prepared = [
            directory.map { posix_spawn_file_actions_addchdir_np(&actions, $0.path) } ?? 0,
            posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP)),
            posix_spawnattr_setpgroup(&attributes, 0),
            posix_spawn_file_actions_adddup2(&actions, inputPipe[0], STDIN_FILENO),
            posix_spawn_file_actions_adddup2(&actions, outputPipe[1], STDOUT_FILENO),
            posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0),
            posix_spawn_file_actions_addclose(&actions, inputPipe[1]),
            posix_spawn_file_actions_addclose(&actions, outputPipe[0])
        ].allSatisfy { $0 == 0 }
        let commandArguments = [executable] + arguments
        var arguments: [UnsafeMutablePointer<CChar>?] = commandArguments.map { strdup($0) }
        arguments.append(nil)
        let childEnvironment = ProcessInfo.processInfo.environment.merging(environmentOverrides) { _, override in override }
        var environment = childEnvironment.map { strdup($0.key + "=" + $0.value) } + [nil]
        defer { arguments.forEach { free($0) }; environment.forEach { free($0) } }
        var pid: pid_t = 0
        let spawned = prepared ? arguments.withUnsafeMutableBufferPointer { argv in
            environment.withUnsafeMutableBufferPointer { env in
                posix_spawn(&pid, executable, &actions, &attributes, argv.baseAddress!, env.baseAddress!)
            }
        } : EINVAL
        Darwin.close(inputPipe[0]); Darwin.close(outputPipe[1])
        guard spawned == 0 else { return nil }
        var exited = false, status: Int32 = 0
        defer {
            // The group is created atomically by spawn, so no unrelated shell
            // or QuotaView process can become a termination target.
            kill(-pid, SIGKILL)
            if !exited {
                while waitpid(pid, &status, 0) < 0 && errno == EINTR { }
            }
        }
        guard fcntl(inputPipe[1], F_SETFL, O_NONBLOCK) == 0,
              fcntl(outputPipe[0], F_SETFL, O_NONBLOCK) == 0 else { return nil }
        var written = 0, output = Data(), eof = false
        var bytes = [UInt8](repeating: 0, count: 8_192)
        while ProcessInfo.processInfo.systemUptime < deadline {
            if inputOpen, written == input.count { Darwin.close(inputPipe[1]); inputOpen = false }
            if !exited {
                let result = waitpid(pid, &status, WNOHANG)
                if result == pid { exited = true }
                else if result < 0 && errno != EINTR { return nil }
            }
            if exited && eof { return !requireSuccess || status == 0 ? output : nil }
            var descriptors = [pollfd(fd: eof ? -1 : outputPipe[0], events: Int16(POLLIN), revents: 0),
                               pollfd(fd: inputOpen ? inputPipe[1] : -1, events: Int16(POLLOUT), revents: 0)]
            let remaining = max(1, (deadline - ProcessInfo.processInfo.systemUptime) * 1_000)
            let ready = poll(&descriptors, 2, Int32(min(20, remaining)))
            if ready < 0 { if errno == EINTR { continue }; return nil }
            if inputOpen, descriptors[1].revents != 0 {
                let count = input.withUnsafeBytes { Darwin.write(inputPipe[1], $0.baseAddress!.advanced(by: written), input.count - written) }
                if count > 0 { written += count }
                else if count < 0 && ![EINTR, EAGAIN, EWOULDBLOCK].contains(errno) {
                    Darwin.close(inputPipe[1]); inputOpen = false
                }
            }
            if !eof, descriptors[0].revents != 0 {
                let count = Darwin.read(outputPipe[0], &bytes, bytes.count)
                if count == 0 { eof = true }
                else if count > 0 {
                    guard count <= maximumOutputBytes - output.count else { return nil }
                    output.append(bytes, count: count)
                } else if ![EINTR, EAGAIN, EWOULDBLOCK].contains(errno) { return nil }
            }
        }
        return nil
    }
}

/// Shared Devin hooks run in both clients. Classify the launching process chain
/// locally; never trust a provider label in stdin or forward process paths.
public enum DevinHookSource {
    public static func provider(ancestorPaths: [String], complete: Bool) -> String? {
        var sawCLI = false
        for path in ancestorPaths {
            let name = URL(fileURLWithPath: path).lastPathComponent.lowercased()
            // A CLI launched inside the desktop's integrated terminal remains CLI.
            if sawCLI && ["sh", "bash", "zsh", "fish", "nu", "pwsh"].contains(name) { return "devinCLI" }
            if ["devin", "devin-cli"].contains(name) { sawCLI = true }
            for app in ["Devin.app", "Devin Desktop.app"] {
                if path.contains("/" + app + "/Contents/MacOS/") || path.contains("/" + app + "/Contents/Frameworks/") {
                    return "devinDesktop"
                }
            }
        }
        // An unreadable/truncated chain cannot prove that the desktop is absent.
        return complete ? "devinCLI" : nil
    }
    public static func currentProvider() -> String? {
        var pid = getppid(), visited: Set<pid_t> = [], paths: [String] = []
        for _ in 0..<32 {
            if pid <= 1 { return provider(ancestorPaths: paths, complete: true) }
            guard visited.insert(pid).inserted else { break }
            var info = proc_bsdinfo(), buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
                  proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { break }
            paths.append(String(cString: buffer)); pid = pid_t(info.pbi_ppid)
        }
        return provider(ancestorPaths: paths, complete: false)
    }
    /// Devin imports Claude hooks by default. Its payload omits the transcript
    /// field that Claude supplies; do not turn inherited hooks into Claude tasks.
    public static func isInheritedClaudeHook(_ payload: [String: Any], environment: [String: String]) -> Bool {
        environment["DEVIN_PROJECT_DIR"] != nil && payload["transcript_path"] == nil
    }
}
