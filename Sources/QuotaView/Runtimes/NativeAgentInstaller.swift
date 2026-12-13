import AppKit
import Darwin
import Foundation
import QuotaViewCore

/// Owns only QuotaView's marked integration blocks. Other tools' hooks remain intact.
struct NativeAgentInstaller: Sendable {
    let provider: IslandAgentProvider
    let socketURL: URL
    let authenticationToken: String
    let home: URL
    let support: URL
    let bundledHelper: URL
    private let discoversSystemHomes: Bool
    private let qoderCNHome: URL?
    private let grokHome: URL?

    init(provider: IslandAgentProvider, socketURL: URL, authenticationToken: String, homeOverride: URL? = nil, supportOverride: URL? = nil, helperOverride: URL? = nil) {
        self.provider = provider; self.socketURL = socketURL; self.authenticationToken = authenticationToken
        discoversSystemHomes = homeOverride == nil
        let environment = ProcessInfo.processInfo.environment
        let userHome = FileManager.default.homeDirectoryForCurrentUser
        if provider == .cursor && homeOverride == nil {
            let custom = environment["GROK_HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
            grokHome = (custom ?? userHome.appendingPathComponent(".grok")).resolvingSymlinksInPath()
        } else { grokHome = nil }
        if provider == .qoder && homeOverride == nil {
            let custom = environment["QODERCN_CONFIG_DIR"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
            qoderCNHome = (custom ?? userHome.appendingPathComponent(".qoder-cn")).resolvingSymlinksInPath()
        } else { qoderCNHome = nil }
        let location: (key: String, folder: String)
        switch provider {
        case .dsh: location = ("DSH_HOME", ".dsh")
        case .kimiCode: location = ("KIMI_CODE_HOME", ".kimi-code")
        case .cursor: location = ("CURSOR_CONFIG_DIR", ".cursor")
        case .pi: location = ("PI_CODING_AGENT_DIR", ".pi/agent")
        case .qoder: location = ("QODER_CONFIG_DIR", ".qoder")
        case .zCode: location = ("", ".zcode/cli")
        case .geminiCLI: location = ("GEMINI_CLI_HOME", ".gemini")
        case .antigravity: location = ("", ".gemini/config")
        case .openCode: location = ("OPENCODE_CONFIG_DIR", ".config/opencode")
        case .copilotCLI: location = ("COPILOT_HOME", ".copilot")
        case .devinDesktop, .devinCLI: location = ("", ".config/devin")
        default: location = ("", "")
        }
        var defaultHome = userHome.appendingPathComponent(location.folder)
        if provider == .openCode, let xdg = environment["XDG_CONFIG_HOME"], xdg.hasPrefix("/") {
            defaultHome = URL(fileURLWithPath: xdg).appendingPathComponent("opencode")
        }
        // GEMINI_CLI_HOME overrides the user home, not the .gemini directory.
        let custom = environment[location.key].flatMap { value -> URL? in
            guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let url = URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
            return provider == .geminiCLI ? url.appendingPathComponent(".gemini") : url
        }
        home = (homeOverride ?? custom ?? defaultHome).resolvingSymlinksInPath()
        support = supportOverride ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("QuotaView/Channels/" + ClaudeCodeChannel.identifier + "/" + provider.rawValue)
        bundledHelper = helperOverride ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/QuotaViewActivityHook")
    }

    var route: URL { support.appendingPathComponent("route.json") }
    var helper: URL { support.appendingPathComponent("QuotaViewActivityHook") }
    var plugin: URL { support.appendingPathComponent("quotaview-dsh.mjs") }
    private var desktopPlugin: URL { support.appendingPathComponent("official-desktop-navigation") }

    private func isOfficialDesktopProfile(home: URL, profile: String) -> Bool {
        let standard = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".dsh")
        return profile == "desktop" && home.resolvingSymlinksInPath().standardizedFileURL.path == standard.resolvingSymlinksInPath().standardizedFileURL.path
    }
    var marker: String { "quotaview-" + ClaudeCodeChannel.identifier + "-" + provider.rawValue }
    private var begin: String { "# >>> " + marker + " >>>" }
    private var end: String { "# <<< " + marker + " <<<" }

    enum Failure: Error { case missingInstallation, invalidConfiguration, configurationChanged, missingHelper, listenerUnavailable }

    private struct Route: Codable, Equatable {
        let version: Int
        let socketPath: String
        let authenticationToken: String
        let interactiveApprovals: Bool
        let agentProvider: String
    }

    private func routeConfiguration(interactiveApprovals: Bool) -> Route {
        let supportsReplies = provider == .openCode || provider.isDevin || provider == .dsh
        return Route(version: 1, socketPath: socketURL.path, authenticationToken: authenticationToken,
                     interactiveApprovals: supportsReplies && interactiveApprovals, agentProvider: provider.rawValue)
    }

    func writeRoute(interactiveApprovals: Bool) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try privateWrite(encoder.encode(routeConfiguration(interactiveApprovals: interactiveApprovals)), to: route)
    }

    /// On-demand settings check of this runtime's generated route and local listener.
    func hasInteractiveRoute() -> Bool {
        var info = stat()
        guard lstat(socketURL.path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == getuid() else { return false }
        let fd = Darwin.open(route.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_mode & 0o077 == 0, info.st_size > 0, info.st_size <= 65_536 else { return false }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try? file.read(upToCount: 65_537), data.count <= 65_536,
              let stored = try? JSONDecoder().decode(Route.self, from: data) else { return false }
        return stored.interactiveApprovals && stored == routeConfiguration(interactiveApprovals: true)
    }

    /// Returns the homes configured during this pass. The ledger also remembers
    /// earlier profiles so disabling can remove our block after a client moves.
    func configure(enabled: Bool, additionalHomes: [URL] = [], interactiveApprovals: Bool = true) throws -> [URL] {
        let fm = FileManager.default
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        chmod(support.path, 0o700)
        // Both Devin surfaces share the same user config, including across
        // QuotaView channels. Serialize updates with one private per-user lock.
        let lockURL = provider.isDevin
            ? FileManager.default.temporaryDirectory.appendingPathComponent("quotaview-devin-" + String(CodexActivityPrivacy.hashIdentifier(home.path).prefix(20)) + ".lock")
            : support.appendingPathComponent("install.lock")
        let lock = Darwin.open(lockURL.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw Failure.invalidConfiguration }
        defer { flock(lock, LOCK_UN); Darwin.close(lock) }
        var lockInfo = stat()
        guard fstat(lock, &lockInfo) == 0, lockInfo.st_uid == getuid(),
              (lockInfo.st_mode & S_IFMT) == S_IFREG else { throw Failure.invalidConfiguration }
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while flock(lock, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR else { throw Failure.invalidConfiguration }
            guard !Task.isCancelled, ProcessInfo.processInfo.systemUptime < deadline else { throw Failure.configurationChanged }
            usleep(10_000)
        }
        if provider == .cursor, let grokHome, fm.fileExists(atPath: grokHome.path) {
            return try configureGrok(enabled: enabled, terminalHome: grokHome)
        }
        if provider == .qoder {
            // The global and Chinese editions each have one settings file shared by IDE and CLI.
            let roots = [home, qoderCNHome].compactMap { $0 }.filter { fm.fileExists(atPath: $0.path) }
            if roots.isEmpty && enabled { throw Failure.missingInstallation }
            let editions = Set(roots).map { root in
                NativeAgentInstaller(provider: .qoder, socketURL: socketURL, authenticationToken: authenticationToken,
                                     homeOverride: root, supportOverride: support, helperOverride: bundledHelper)
            }
            // Refuse invalid configuration before changing either edition.
            for edition in editions {
                _ = try edition.configureExternal(enabled: enabled, interactiveApprovals: false, validateOnly: true)
            }
            return try editions.flatMap { try $0.configureExternal(enabled: enabled, interactiveApprovals: false) }
        }
        if provider.usesExternalHooks { return try configureExternal(enabled: enabled, interactiveApprovals: interactiveApprovals) }
        let discovered = configurationFiles(additionalHomes: additionalHomes)
        let ledger = support.appendingPathComponent("installed-profiles.json")
        let recorded: [String]
        if provider == .dsh, let data = try read(ledger) {
            guard let paths = try? JSONDecoder().decode([String].self, from: data), paths.count <= 512,
                  paths.allSatisfy({ $0.hasPrefix("/") && URL(fileURLWithPath: $0).lastPathComponent == "cordis.patch.yml" })
            else { throw Failure.invalidConfiguration }
            recorded = paths
        } else { recorded = [] }
        let currentPaths = Set(discovered.map { $0.path.path })
        guard Set(recorded).union(currentPaths).count <= 512 else { throw Failure.invalidConfiguration }
        let stale = recorded.filter { !currentPaths.contains($0) && fm.fileExists(atPath: $0) }
            .map { Destination(path: URL(fileURLWithPath: $0), home: URL(fileURLWithPath: $0).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()) }
        let destinations = discovered + stale
        if enabled {
            guard !discovered.isEmpty else { throw Failure.missingInstallation }
            guard fm.isExecutableFile(atPath: bundledHelper.path) else { throw Failure.missingHelper }
            try privateWrite(Data(contentsOf: bundledHelper), to: helper, mode: 0o700)
            try writeRoute(interactiveApprovals: interactiveApprovals)
            if provider == .dsh {
                let source = NativeAgentDSHPlugin.source.replacingOccurrences(of: "__ROUTE_PATH__", with: jsonString(route.path))
                try privateWrite(Data(source.utf8), to: plugin)
                if discovered.contains(where: { isOfficialDesktopProfile(home: $0.home, profile: $0.path.deletingLastPathComponent().lastPathComponent) }) {
                    try fm.createDirectory(at: desktopPlugin, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    let package = "quotaview-navigation-" + ClaudeCodeChannel.identifier
                    let client = NativeAgentDSHPlugin.desktopClient.replacingOccurrences(of: "__PACKAGE__", with: package)
                    let manifest = NativeAgentDSHPlugin.desktopManifest.replacingOccurrences(of: "__PACKAGE__", with: package)
                    try privateWrite(Data(client.utf8), to: desktopPlugin.appendingPathComponent("client.js"))
                    try privateWrite(Data(manifest.utf8), to: desktopPlugin.appendingPathComponent("package.json"))
                    try privateWrite(Data("export { apply } from '../quotaview-dsh.mjs';".utf8), to: desktopPlugin.appendingPathComponent("host.mjs"))
                }
            }
        }
        // Prepare every edit before changing a profile. No partial update for malformed input.
        let edits = try destinations.map { destination -> (URL, Data?, String) in
            let path = destination.path
            let original = try read(path)
            let text = original.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            if original != nil && String(data: original!, encoding: .utf8) == nil { throw Failure.invalidConfiguration }
            var result = try removingBlock(text)
            if enabled && currentPaths.contains(path.path) {
                if provider == .kimiCode && Self.hasConflictingKimiHooks(result) {
                    throw Failure.invalidConfiguration
                }
                // A standalone empty YAML array cannot precede insert entries.
                if provider == .dsh {
                    let body = result.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
                        .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if body == "[]" {
                        result = result.replacingOccurrences(of: #"(?m)^\s*\[\]\s*$"#, with: "", options: .regularExpression)
                    } else if !body.isEmpty && !body.hasPrefix("-") {
                        throw Failure.invalidConfiguration
                    }
                }
                result += "\n" + begin + "\n" + block(home: destination.home, profile: path.deletingLastPathComponent().lastPathComponent) + "\n" + end + "\n"
            }
            return (path, original, result)
        }
        // Record intent first: a partial write failure must remain removable.
        if provider == .dsh {
            let paths = Set(recorded).union(enabled ? currentPaths : [])
            try privateWrite(JSONEncoder().encode(paths.sorted()), to: ledger)
        }
        for (path, original, result) in edits where original != Data(result.utf8) && !(original == nil && result.isEmpty) {
            guard try read(path) == original else { throw Failure.configurationChanged }
            if let original {
                let backup = path.appendingPathExtension("quotaview-" + String(CodexActivityPrivacy.hashIdentifier(String(decoding: original, as: UTF8.self)).prefix(12)) + ".backup")
                if !fm.fileExists(atPath: backup.path) { try privateWrite(original, to: backup) }
            }
            let permissions = (try? fm.attributesOfItem(atPath: path.path)[.posixPermissions] as? NSNumber)?.uint16Value ?? 0o600
            try privateWrite(Data(result.utf8), to: path, mode: mode_t(permissions))
        }
        // Installed helpers stay available for sessions that have cached a hook.
        // A stopped listener fails open; deleting an executable would break those sessions.
        if provider == .dsh {
            // Retain unavailable paths for cleanup when their volume returns.
            let unavailable = recorded.filter { !fm.fileExists(atPath: $0) }
            try privateWrite(JSONEncoder().encode(Set(unavailable).union(enabled ? currentPaths : []).sorted()), to: ledger)
        }
        return enabled ? Array(Set(discovered.map(\.home))).sorted { $0.path < $1.path } : []
    }

    func configureConversationEditor(enabled: Bool) async {
        guard discoversSystemHomes, provider == .cursor || provider == .devinDesktop else { return }
        await Task.detached(priority: .utility) {
            // Optional navigation is reconciled after the activity listener is ready.
            try? IslandConversationEditor.configure(provider, enabled: enabled)
        }.value
    }

    private struct Destination { let path: URL; let home: URL }

    private func configurationFiles(additionalHomes: [URL]) -> [Destination] {
        if provider == .kimiCode {
            guard FileManager.default.fileExists(atPath: home.path) else { return [] }
            return [Destination(path: home.appendingPathComponent("config.toml").resolvingSymlinksInPath(), home: home)]
        }
        let fm = FileManager.default
        let standardHome = fm.homeDirectoryForCurrentUser.appendingPathComponent(".dsh")
        var homes = [home] + additionalHomes
        if discoversSystemHomes { homes.append(standardHome) }
        // Desktop wrappers commonly put DSH_HOME directly under their app data
        // directory. Inspect only this bounded shape, never recursive backups,
        // sessions, credentials, or app-specific brand names.
        if discoversSystemHomes, let applicationSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
           let apps = try? fm.contentsOfDirectory(at: applicationSupport, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
            for app in apps where !Self.isArchive(app) {
                for name in ["harness-home", "harness", ".dsh"] {
                    let candidate = app.appendingPathComponent(name).resolvingSymlinksInPath()
                    if !Self.isArchive(candidate) { homes.append(candidate) }
                }
            }
        }
        var seen = Set<String>()
        return Set(homes.map { $0.resolvingSymlinksInPath().standardizedFileURL }).sorted { $0.path < $1.path }
            .flatMap { root in Self.dshProfiles(in: root).compactMap { profile in
                let path = profile.appendingPathComponent("cordis.patch.yml").resolvingSymlinksInPath()
                return !Self.isArchive(path) && seen.insert(path.path).inserted ? Destination(path: path, home: root) : nil
            }}
    }

    /// Accept a DSH home or its profiles/profile directory from the directory picker.
    static func dshHome(for selection: URL) -> URL? {
        let url = selection.resolvingSymlinksInPath().standardizedFileURL
        let candidates = [url, url.deletingLastPathComponent(), url.deletingLastPathComponent().deletingLastPathComponent(),
                          url.appendingPathComponent("harness-home"), url.appendingPathComponent("harness"), url.appendingPathComponent(".dsh")]
        return candidates.first { !dshProfiles(in: $0).isEmpty }
    }

    private static func isArchive(_ url: URL) -> Bool {
        url.pathComponents.contains { component in
            let name = component.lowercased()
            return ["backup", "migration", "archive", "snapshot", ".trash"].contains { name.contains($0) }
        }
    }

    private static func dshProfiles(in home: URL) -> [URL] {
        let fm = FileManager.default
        let root = home.appendingPathComponent("profiles")
        let profiles = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return profiles.map { $0.resolvingSymlinksInPath() }.filter { profile in
            guard !isArchive(profile), fm.fileExists(atPath: profile.appendingPathComponent("cordis.yml").path),
                  let attributes = try? fm.attributesOfItem(atPath: profile.path),
                  (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
                  let size = try? profile.appendingPathComponent("package.json").resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size <= 262_144,
                  let data = try? Data(contentsOf: profile.appendingPathComponent("package.json")),
                  let manifest = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let dsh = manifest["dsh"] as? [String: Any], dsh["profile"] is [String: Any] else { return false }
            return true
        }.sorted { $0.path < $1.path }
    }

    private func block(home: URL, profile: String) -> String {
        if provider == .dsh {
            let namespace = CodexActivityPrivacy.hashIdentifier(home.resolvingSymlinksInPath().standardizedFileURL.path)
            let official = isOfficialDesktopProfile(home: home, profile: profile)
            let entry = official ? desktopPlugin.appendingPathComponent("host.mjs") : plugin
            return "- insert:\n    - id: " + marker + "\n      name: " + jsonString(entry.path)
                + "\n      config:\n        sourceNamespace: " + jsonString(namespace)
                + (official ? "\n        officialDesktopNavigation: true" : "")
                + "\n        interactiveProfile: " + (["desktop", "web", "tui"].contains(profile) ? "true" : "false")
        }
        let command = quote(helper.path) + " --agent-hook --configuration " + quote(route.path)
        let events = ["SessionStart", "SessionEnd", "UserPromptSubmit", "TurnStarted", "PreToolUse", "PostToolUse", "PostToolUseFailure",
                      "PermissionRequest", "PermissionResult", "PreCompact", "PostCompact", "Stop", "StopFailure", "Interrupt"]
        return events.map { "[[hooks]]\nevent = " + tomlString($0) + "\ncommand = " + tomlString(command) + "\ntimeout = 2\n" }.joined(separator: "\n")
    }
    private func removingBlock(_ text: String) throws -> String {
        var result = text
        while let start = result.range(of: "(?m)^" + NSRegularExpression.escapedPattern(for: begin) + "$", options: .regularExpression) {
            guard let finish = result.range(of: "(?m)^" + NSRegularExpression.escapedPattern(for: end) + "(?:\\n|$)", options: .regularExpression, range: start.upperBound..<result.endIndex) else { throw Failure.invalidConfiguration }
            let lower = start.lowerBound > result.startIndex && result[result.index(before: start.lowerBound)] == "\n"
                ? result.index(before: start.lowerBound) : start.lowerBound
            result.removeSubrange(lower..<finish.upperBound)
        }
        if result.contains(end) { throw Failure.invalidConfiguration }
        return result
    }
    func read(_ path: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        let size = try path.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 4_194_304 else { throw Failure.invalidConfiguration }
        return try Data(contentsOf: path)
    }
    func privateWrite(_ data: Data, to url: URL, mode: mode_t = 0o600) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".quotaview-" + UUID().uuidString)
        let fd = Darwin.open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
        guard fd >= 0 else { throw Failure.invalidConfiguration }
        defer { Darwin.close(fd); unlink(temporary.path) }
        guard fchmod(fd, mode) == 0 else { throw Failure.invalidConfiguration }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw Failure.invalidConfiguration }
                offset += count
            }
        }
        guard fsync(fd) == 0, rename(temporary.path, url.path) == 0 else { throw Failure.invalidConfiguration }
    }
    /// JSON permits \/, whereas TOML does not. Escape every forbidden control
    /// scalar explicitly without changing slash or non-ASCII path characters.
    func tomlString(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x22: result += "\\\""
            case 0x5c: result += "\\\\"
            case 0...0x1f, 0x7f: result += String(format: "\\u%04X", scalar.value)
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }

    static func hasConflictingKimiHooks(_ text: String) -> Bool {
        let key = #"(?:hooks|"hooks"|'hooks')"#
        var arraySeen = false
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { continue }
            // Escaped table/key names need a full TOML parser. Refuse ambiguous
            // edits rather than risk introducing a second definition of hooks.
            let prefix = line.prefix { $0 != "=" && $0 != "#" }
            if (line.hasPrefix("[") || line.hasPrefix("\"")), prefix.contains("\\") { return true }
            if line.range(of: #"^\[\[\s*"# + key + #"\s*\]\]"#, options: .regularExpression) != nil {
                arraySeen = true; continue
            }
            if line.range(of: #"^"# + key + #"\s*(?:=|\.)"#, options: .regularExpression) != nil { return true }
            if line.range(of: #"^\[\s*"# + key + #"\s*\]"#, options: .regularExpression) != nil { return true }
            if !arraySeen, line.range(of: #"^\[\[?\s*"# + key + #"\s*\."#, options: .regularExpression) != nil { return true }
        }
        return false
    }

    func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    func jsonString(_ text: String) -> String {
        String(data: try! JSONEncoder().encode(text), encoding: .utf8)!
    }
}
