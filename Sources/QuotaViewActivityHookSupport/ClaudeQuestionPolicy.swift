import Darwin
import Foundation

/// PermissionRequest doesn't include the rule which caused the prompt. Claude
/// checks ask rules again after a hook adds answers to AskUserQuestion.
public enum ClaudeQuestionPolicy {
    public static func requiresOriginalQuestion(environment: [String: String]) -> Bool {
        guard let project = environment["CLAUDE_PROJECT_DIR"], project.hasPrefix("/"),
              let launch = launchSettings(environment: environment) else { return true }
        let projectURL = URL(fileURLWithPath: project, isDirectory: true)
        let config = environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0, relativeTo: projectURL) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        let domain = "com.anthropic.claudecode" as CFString
        var profile: [String: Any] = [:]
        for key in ["permissions", "policyHelper"] {
            if CFPreferencesAppValueIsForced(key as CFString, domain) {
                profile[key] = CFPreferencesCopyAppValue(key as CFString, domain)
            }
        }
        return requiresOriginalQuestion(launch: launch, config: config, project: projectURL, profile: profile)
    }

    struct LaunchSettings {
        var sources: Set<String> = ["user", "project", "local"]
        var settings: String?
    }

    private static func launchSettings(environment: [String: String]) -> LaunchSettings? {
        let owner = environment["CLAUDE_PID"].flatMap(Int32.init)
        var pid = getppid()
        for _ in 0..<12 {
            guard let row = ClaudeConversationHost.ProcessInfoRow.read(pid) else { break }
            if row.isClaudeCandidate && (owner == pid || owner == nil) {
                var query = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
                guard sysctl(&query, 3, nil, &size, nil, 0) == 0, size >= 4, size <= 1_048_576 else { return nil }
                var bytes = [UInt8](repeating: 0, count: size)
                guard sysctl(&query, 3, &bytes, &size, nil, 0) == 0 else { return nil }
                return options(in: bytes.prefix(size))
            }
            pid = row.parent
        }
        return nil
    }

    // Decode only the values of these two flags. Stop at argc, before the
    // environment; other arguments can contain the user's prompt.
    static func options(in bytes: ArraySlice<UInt8>) -> LaunchSettings? {
        guard bytes.count >= 4 else { return nil }
        let argc = Int(bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        guard argc > 0, let exeEnd = bytes.dropFirst(4).firstIndex(of: 0),
              let first = bytes[exeEnd...].firstIndex(where: { $0 != 0 }) else { return nil }
        var result = LaunchSettings(), start = first
        var waitingFor: String?
        for _ in 0..<argc {
            guard let end = bytes[start...].firstIndex(of: 0) else { return nil }
            let arg = bytes[start..<end]
            start = end + 1
            if arg.elementsEqual("--".utf8), waitingFor == nil { break }
            for key in ["--settings", "--setting-sources"] {
                let value: ArraySlice<UInt8>
                if waitingFor == key { value = arg }
                else if waitingFor != nil { continue }
                else if arg.elementsEqual(key.utf8) { waitingFor = key; break }
                else if arg.starts(with: (key + "=").utf8) { value = arg.dropFirst(key.utf8.count + 1) }
                else { continue }
                guard let text = String(bytes: value, encoding: .utf8) else { return nil }
                if key == "--settings" { result.settings = text }
                else { result.sources = Set(text.split(separator: ",").map(String.init)) }
                waitingFor = nil
                break
            }
        }
        return waitingFor == nil ? result : nil
    }

    static func requiresOriginalQuestion(launch: LaunchSettings, config: URL, project: URL,
                                        managed: URL = URL(fileURLWithPath: "/Library/Application Support/ClaudeCode"),
                                        profile: [String: Any] = [:]) -> Bool {
        func hasRule(_ permissions: [String: Any]?) -> Bool {
            let rules = (permissions?["ask"] as? [String] ?? []) + (permissions?["deny"] as? [String] ?? [])
            return rules.contains { rule in
                let value = rule.trimmingCharacters(in: .whitespacesAndNewlines)
                return ["AskUserQuestion", "AskUserQuestion(*)", "AskUserQuestion()", "*"].contains(value)
            }
        }
        func read(_ url: URL) throws -> [String: Any] {
            let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
            if fd < 0 && (errno == ENOENT || errno == ENOTDIR) { return [:] }
            guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? file.close() }
            var info = stat()
            let limit = 2 * 1024 * 1024
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit,
                  let data = try file.read(upToCount: limit + 1), data.count <= limit else { throw CocoaError(.fileReadCorruptFile) }
            return try settings(data)
        }
        func settings(_ data: Data) throws -> [String: Any] {
            guard let object = try JSONSerialization.jsonObject(with: data, options: .json5Allowed) as? [String: Any] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return object
        }

        do {
            var managedFiles = [managed.appendingPathComponent("managed-settings.json")]
            let fragments = managed.appendingPathComponent("managed-settings.d")
            if FileManager.default.fileExists(atPath: fragments.path) {
                managedFiles += try FileManager.default.contentsOfDirectory(at: fragments, includingPropertiesForKeys: nil,
                    options: .skipsHiddenFiles).filter { $0.pathExtension == "json" }
            }
            var managedSettings = try managedFiles.map(read)
            let cache = try read(config.appendingPathComponent("remote-settings.json"))
            managedSettings += [profile, cache["settings"] as? [String: Any] ?? cache]
            // An external policy provider can supply session rules that are
            // not present in any of the settings files.
            if managedSettings.contains(where: { $0["policyHelper"] != nil }) { return true }
            if managedSettings.contains(where: { hasRule($0["permissions"] as? [String: Any]) }) { return true }

            let paths = ["user": config.appendingPathComponent("settings.json"),
                         "project": project.appendingPathComponent(".claude/settings.json"),
                         "local": project.appendingPathComponent(".claude/settings.local.json")]
            for key in launch.sources {
                if let url = paths[key], hasRule(try read(url)["permissions"] as? [String: Any]) { return true }
            }
            if let value = launch.settings {
                let extra = value.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{")
                    ? try settings(Data(value.utf8)) : try read(URL(fileURLWithPath: value, relativeTo: project))
                return hasRule(extra["permissions"] as? [String: Any])
            }
            return false
        } catch {
            return true
        }
    }
}
