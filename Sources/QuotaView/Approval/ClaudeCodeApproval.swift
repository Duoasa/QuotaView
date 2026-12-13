import Foundation
import QuotaViewCore

/// Maps a Claude Code PermissionRequest onto the island's typed request model,
/// and the island's chosen result back onto Claude Code's Hook decision.
enum ClaudeCodeApproval {
    enum Failure: Error { case unsupportedInput }
    static func request(eventID: String, sessionKey: String, turnKey: String, toolName: String,
                        toolInput: [String: Any], toolUseID: String, cwd: String?,
                        hasSuggestions: Bool) throws -> IslandCodexApprovalRequest {
        var params: [String: Any] = ["threadId": sessionKey, "turnId": turnKey, "itemId": toolUseID, "claudeCode": true]
        if let cwd { params["cwd"] = cwd }
        let method: String
        var context: [String: Any]?
        switch toolName {
        case "AskUserQuestion":
            method = "item/tool/requestUserInput"
            let questions = toolInput["questions"] as? [[String: Any]] ?? []
            let titles = questions.compactMap { $0["question"] as? String }
            guard !questions.isEmpty, titles.count == questions.count,
                  titles.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  Set(titles).count == titles.count else { throw Failure.unsupportedInput }
            params["questions"] = questions.map { question -> [String: Any] in
                let text = question["question"] as? String ?? ""
                return ["id": text, "question": text, "header": question["header"] as? String ?? "",
                        "options": (question["options"] as? [[String: Any]] ?? []).map {
                            ["label": $0["label"] as? String ?? "", "description": $0["description"] as? String ?? ""]
                        },
                        "multiSelect": question["multiSelect"] as? Bool ?? false, "isOther": true]
            }
        case "Edit", "MultiEdit", "Write", "NotebookEdit":
            method = "item/fileChange/requestApproval"
            params["availableDecisions"] = decisions(hasSuggestions)
            let path = toolInput["file_path"] as? String ?? toolInput["notebook_path"] as? String ?? ""
            guard !path.isEmpty else { throw Failure.unsupportedInput }
            params["reason"] = toolName
            context = ["changes": [["path": path, "diff": try diff(toolName, input: toolInput)]]]
        case "Bash":
            method = "item/commandExecution/requestApproval"
            params["availableDecisions"] = decisions(hasSuggestions)
            params["command"] = toolInput["command"] as? String ?? ""
            if let description = toolInput["description"] as? String, !description.isEmpty { params["reason"] = description }
        default:
            method = "item/commandExecution/requestApproval"
            params["availableDecisions"] = decisions(hasSuggestions)
            params["command"] = try summary(toolName, input: toolInput)
            params["reason"] = toolName
        }
        let data = try JSONSerialization.data(withJSONObject: ["method": method, "id": "claude:" + eventID, "params": params],
                                              options: [.sortedKeys])
        var wire = try IslandCodexApprovalRequest(data: data)
        if let context { wire.contextItem = try IslandApprovalJSON(any: context) }
        return wire
    }

    static func eventID(of wire: IslandCodexApprovalRequest) -> String? {
        let id = wire.rpcID.text
        return id.hasPrefix("claude:") ? String(id.dropFirst(7)) : nil
    }

    /// Hook `decision` object, or nil for a result the island should not have produced.
    static func decision(for wire: IslandCodexApprovalRequest, result: IslandApprovalJSON,
                         toolInput: [String: Any], suggestions: [Any]) -> [String: Any]? {
        if wire.kind == .questions {
            let answers = result["answers"].object ?? [:]
            guard !answers.isEmpty else {
                return ["behavior": "deny", "message": "The user skipped these questions in QuotaView."]
            }
            var mapped: [String: String] = [:]
            for question in wire.questions {
                guard let answer = answers[question.id]?["answers"].array.first?.text, !answer.isEmpty else { return nil }
                mapped[question.title] = answer
            }
            var updated = toolInput
            updated["answers"] = mapped
            return ["behavior": "allow", "updatedInput": updated]
        }
        switch result["decision"].text {
        case "accept": return ["behavior": "allow"]
        case "acceptAlways": return ["behavior": "allow", "updatedPermissions": suggestions]
        case "acceptForSession":
            return ["behavior": "allow", "updatedPermissions": suggestions.map { suggestion -> Any in
                guard var object = suggestion as? [String: Any] else { return suggestion }
                object["destination"] = "session"
                return object
            }]
        case "decline": return ["behavior": "deny", "message": "The user declined this request in QuotaView."]
        case "cancel": return ["behavior": "deny", "message": "The user cancelled this request in QuotaView.", "interrupt": true]
        default: return nil
        }
    }

    private static func decisions(_ hasSuggestions: Bool) -> [String] {
        ["accept"] + (hasSuggestions ? ["acceptForSession", "acceptAlways"] : []) + ["decline", "cancel"]
    }

    private static func summary(_ toolName: String, input: [String: Any]) throws -> String {
        guard JSONSerialization.isValidJSONObject(input) else { throw Failure.unsupportedInput }
        let data = try JSONSerialization.data(withJSONObject: input, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
        // Never offer approval on a silently truncated parameter set. Let the
        // original Claude prompt handle input too large for the island.
        guard data.count <= 65_536 else { throw Failure.unsupportedInput }
        return toolName + "\n" + String(decoding: data, as: UTF8.self)
    }

    private static func diff(_ toolName: String, input: [String: Any]) throws -> String {
        func lines(_ prefix: String, _ text: String) -> String {
            text.components(separatedBy: "\n").map { prefix + $0 }.joined(separator: "\n")
        }
        func edit(_ change: [String: Any]) throws -> String {
            guard let old = change["old_string"] as? String, let new = change["new_string"] as? String else {
                throw Failure.unsupportedInput
            }
            let scope = change["replace_all"] as? Bool == true ? "@@ replace_all=true @@\n" : ""
            return scope + lines("-", old) + "\n" + lines("+", new)
        }
        switch toolName {
        case "Edit": return try edit(input)
        case "MultiEdit":
            guard let edits = input["edits"] as? [[String: Any]], !edits.isEmpty else { throw Failure.unsupportedInput }
            return try edits.map(edit).joined(separator: "\n@@\n")
        case "Write":
            guard let content = input["content"] as? String else { throw Failure.unsupportedInput }
            return lines("+", content)
        default:
            var fields = input
            for key in ["notebook_path", "file_path", "new_source"] { fields.removeValue(forKey: key) }
            let mode = input["edit_mode"] as? String ?? "replace"
            fields["edit_mode"] = mode
            let metadata = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
            let header = "@@ " + String(decoding: metadata, as: UTF8.self) + " @@"
            if mode == "delete" { return header }
            guard let source = input["new_source"] as? String else { throw Failure.unsupportedInput }
            return header + "\n" + lines("+", source)
        }
    }
}
