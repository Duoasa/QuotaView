import AppKit
import Combine
import Foundation
import LocalAuthentication
import Security

extension IslandAgentProvider {
    var quotaSource: String? {
        switch self {
        case .dsh: "deepseek"
        case .kimiCode: "kimi"
        case .openCode: "opencodego"
        case .geminiCLI: "gemini"
        case .copilotCLI: "copilot"
        case .cursor: "cursor"
        case .devinCLI, .devinDesktop: "devin"
        default: nil
        }
    }
    var quotaName: String {
        switch self {
        case .openCode: "OpenCode Go"
        case .dsh: "DeepSeek"
        case .devinDesktop, .devinCLI: "Devin"
        default: displayName
        }
    }
}

struct AgentQuotaReport: Equatable, Sendable, Codable {
    struct Window: Equatable, Sendable, Codable {
        let title: String
        let remaining: Int
        let resetsAt: Date?
    }
    let provider: String
    let windows: [Window]
    let balance: String?
    let updatedAt: Date
}

enum AgentQuotaState: Equatable {
    case loading, unavailable, current(AgentQuotaReport)
    var report: AgentQuotaReport? {
        if case let .current(value) = self { return value }; return nil
    }
}

private enum QuotaCredentials {
    static func query(_ source: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "QuotaView") + ".agent-quota",
         kSecAttrAccount as String: source]
    }
    static func read(_ source: String) -> Data? {
        var query = query(source)
        query[kSecReturnData as String] = true
        let context = LAContext()
        context.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = context
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return Data() }
        return status == errSecSuccess ? value as? Data : nil
    }
    static func save(_ value: Data, source: String) -> Bool {
        let query = query(source)
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let fields = [kSecValueData as String: value]
        let status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = query
        item[kSecValueData as String] = value
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

@MainActor
final class AgentQuotaStore: ObservableObject {
    let preferences: AppPreferences
    let defaults: UserDefaults
    let island: IslandSession
    private var observation: AnyCancellable?
    private var wakeObserver: NSObjectProtocol?
    private var wakeRefreshTask: Task<Void, Never>?
    private var timers: [IslandAgentProvider: Task<Void, Never>] = [:]
    private var generations: [IslandAgentProvider: UUID] = [:]
    private var consecutiveFailures: [IslandAgentProvider: Int] = [:]
    enum ConnectionState: Equatable { case disabled, checking, ready, needsLogin, unavailable }
    @Published private(set) var connections: [IslandAgentProvider: ConnectionState] = [:]
    private var fetching: [IslandAgentProvider: Task<Result<AgentQuotaReport, Error>, Never>] = [:]
    private var historyTasks: [IslandAgentProvider: Task<Void, Never>] = [:]
    private let tokenHistory: AgentTokenHistory?
    private let readCredential: @Sendable (String) -> Data?
    private let makeClient: @Sendable (Bool) -> NativeQuotaClient
    private let cacheURL: URL?
    private struct CachedReport: Codable {
        let scope: String
        let report: AgentQuotaReport
    }
    private var currentScopes: [IslandAgentProvider: String] = [:]
    private var cachedReports: [String: CachedReport]
    private static let failureRetryBackoffSeconds: [Int] = [5, 15, 45, 300]

    init(preferences: AppPreferences, defaults: UserDefaults, island: IslandSession, cacheURL: URL? = nil,
         readCredential: @escaping @Sendable (String) -> Data? = { QuotaCredentials.read($0) },
         makeClient: @escaping @Sendable (Bool) -> NativeQuotaClient = { NativeQuotaClient(allowCredentialPrompt: $0) }) {
        self.readCredential = readCredential
        self.makeClient = makeClient
        self.preferences = preferences
        self.defaults = defaults
        self.island = island
        let resolvedCacheURL = cacheURL ?? (defaults === UserDefaults.standard ? Self.defaultCacheURL() : nil)
        self.cacheURL = resolvedCacheURL
        self.tokenHistory = resolvedCacheURL.map {
            AgentTokenHistory(url: $0.deletingLastPathComponent().appendingPathComponent("agent-token-history.sqlite"))
        }
        self.cachedReports = Self.loadCache(from: resolvedCacheURL)
    }

    static func retryIntervalSeconds(consecutiveFailures: Int) -> Int {
        guard consecutiveFailures > 0 else { return 300 }
        let index = min(consecutiveFailures - 1, failureRetryBackoffSeconds.count - 1)
        return failureRetryBackoffSeconds[index]
    }
    func isEnabled(_ agent: IslandAgentProvider) -> Bool {
        guard let id = agent.quotaSource else { return false }
        return defaults.bool(forKey: "quota.read." + id)
    }
    func enable(_ enabled: Bool, for agent: IslandAgentProvider) {
        guard let id = agent.quotaSource else { return }
        objectWillChange.send()
        defaults.set(enabled, forKey: "quota.read." + id)
        reconcile(promptFor: enabled ? agent : nil)
    }

    /// Connecting is explicit consent to discover existing local login, but an
    /// earlier quota opt-out survives reconnects and application upgrades.
    func connect(_ provider: IslandAgentProvider) {
        guard let source = provider.quotaSource else { return }
        if defaults.object(forKey: "quota.read." + source) == nil {
            defaults.set(true, forKey: "quota.read." + source)
        }
        guard isEnabled(provider) else { return }
        retry(provider, allowCredentialPrompt: true)
    }

    func connectionState(_ provider: IslandAgentProvider) -> ConnectionState {
        guard isEnabled(provider) else { return .disabled }
        return connections[provider.isDevin ? .devinDesktop : provider] ?? .unavailable
    }

    func retry(_ provider: IslandAgentProvider, allowCredentialPrompt: Bool = false) {
        let target: IslandAgentProvider = provider.isDevin ? .devinDesktop : provider
        cancel(target, keepLastReading: true)
        reconcile(promptFor: allowCredentialPrompt ? target : nil)
    }

    var savedKimiRegion: String { defaults.string(forKey: "quota.kimi.region") ?? "china" }

    func save(_ value: String, organization: String, kimiRegion: String, for agent: IslandAgentProvider) -> Bool {
        guard let source = agent.quotaSource, value.utf8.count <= 12_000,
              organization.utf8.count <= 256 else { return false }
        let data = value.isEmpty ? Data() : (try? JSONEncoder().encode(["credential": value, "organization": organization, "kimiRegion": kimiRegion]))
        guard let data, QuotaCredentials.save(data, source: source) else { return false }
        if agent == .kimiCode {
            if value.isEmpty { defaults.removeObject(forKey: "quota.kimi.region") }
            else { defaults.set(kimiRegion, forKey: "quota.kimi.region") }
        }
        let target: IslandAgentProvider = agent.isDevin ? .devinDesktop : agent
        cancel(target); reconcile()
        return true
    }
    func start() {
        guard observation == nil else { return }
        observation = preferences.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.reconcile() }
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleWakeRefresh() }
            }
        }
        reconcile()
    }
    func stop() {
        observation = nil
        for task in historyTasks.values { task.cancel() }
        historyTasks.removeAll()
        island.agentTokenDays = [:]
        wakeRefreshTask?.cancel(); wakeRefreshTask = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        for provider in Array(timers.keys) { cancel(provider) }
    }
    private func scheduleWakeRefresh() {
        wakeRefreshTask?.cancel()
        wakeRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            for provider in Array(self.timers.keys) {
                await self.refresh(provider)
            }
        }
    }
    private func cancel(_ provider: IslandAgentProvider, keepLastReading: Bool = false) {
        timers.removeValue(forKey: provider)?.cancel()
        generations[provider] = nil
        fetching.removeValue(forKey: provider)?.cancel()
        if !keepLastReading || island.agentQuotas[provider]?.report == nil {
            currentScopes[provider] = nil
            island.agentQuotas[provider] = nil
            connections[provider] = nil
        }
    }
    private func integrationActive(_ provider: IslandAgentProvider) -> Bool {
        switch provider {
        case .geminiCLI: preferences.geminiCLIEnabled
        case .copilotCLI: preferences.copilotCLIEnabled
        case .cursor: preferences.cursorEnabled
        case .zCode: preferences.zCodeEnabled
        case .pi: preferences.piEnabled
        case .workBuddy: preferences.workBuddyEnabled
        case .qoder: preferences.qoderEnabled
        case .t3Code: preferences.t3CodeEnabled
        case .dsh: preferences.dshEnabled
        case .openCode: preferences.openCodeEnabled
        case .kimiCode: preferences.kimiCodeEnabled
        case .devinDesktop: preferences.devinDesktopEnabled || preferences.devinCLIEnabled
        default: false
        }
    }
    private func reconcile(promptFor: IslandAgentProvider? = nil) {
        guard observation != nil else { return }
        reconcileLocalHistory()
        for provider in IslandAgentProvider.allCases where provider.quotaSource != nil && provider != .devinCLI {
            let active = isEnabled(provider) && integrationActive(provider) && !preferences.codexIslandPrivacy
            if !active {
                if timers[provider] != nil || island.agentQuotas[provider] != nil { cancel(provider) }
            } else if timers[provider] == nil {
                generations[provider] = UUID()
                consecutiveFailures[provider] = 0
                if island.agentQuotas[provider]?.report == nil {
                    island.agentQuotas[provider] = .loading
                }
                connections[provider] = .checking
                timers[provider] = Task { [weak self] in
                    var prompt = promptFor == provider || (provider.isDevin && promptFor?.isDevin == true)
                    while !Task.isCancelled {
                        await self?.refresh(provider, allowCredentialPrompt: prompt)
                        prompt = false
                        guard let self else { return }
                        let delay = Self.retryIntervalSeconds(consecutiveFailures: self.consecutiveFailures[provider, default: 0])
                        do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    }
                }
            }
        }
    }
    func refresh(_ requested: IslandAgentProvider, allowCredentialPrompt: Bool = false) async {
        let provider: IslandAgentProvider = requested.isDevin ? .devinDesktop : requested
        guard let id = generations[provider], fetching[provider] == nil, let source = provider.quotaSource else { return }
        connections[provider] = .checking
        let readCredential = readCredential, makeClient = makeClient
        let read = Task.detached(priority: .utility) { [weak self] () -> Result<AgentQuotaReport, Error> in
            guard let input = readCredential(source) else { return .failure(URLError(.resourceUnavailable)) }
            do {
                let client = makeClient(allowCredentialPrompt)
                let result = try await client.fetch(provider, credentialData: input) { [weak self] scope in
                    await self?.selectAccount(scope, for: provider, generation: id)
                }
                return .success(result)
            } catch { return .failure(error) }
        }
        fetching[provider] = read
        let result = await read.value
        guard generations[provider] == id else { return }
        fetching[provider] = nil
        switch result {
        case .success(let report):
            consecutiveFailures[provider] = 0
            island.agentQuotas[provider] = .current(report)
            connections[provider] = .ready
            saveCachedReport(report, for: provider)
        case .failure(let error):
            let code = (error as? NativeQuotaClient.HTTPStatus)?.code
            let authError = (error as? URLError)?.code == .userAuthenticationRequired || code == 401 || code == 403
            consecutiveFailures[provider, default: 0] += 1
            if authError {
                island.agentQuotas[provider] = .unavailable
                connections[provider] = .needsLogin
                removeCachedReport(for: provider)
            } else {
                // Keep the last valid reading during transient network hiccups instead of blanking the card.
                if island.agentQuotas[provider]?.report == nil {
                    island.agentQuotas[provider] = .unavailable
                }
                connections[provider] = .unavailable
            }
        }
    }

    private func selectAccount(_ scope: String, for provider: IslandAgentProvider, generation: UUID) {
        guard generations[provider] == generation, let source = provider.quotaSource else { return }
        currentScopes[provider] = scope
        if let entry = cachedReports[source + ":" + scope], entry.scope == scope, entry.report.updatedAt <= Date() {
            island.agentQuotas[provider] = .current(entry.report)
        } else {
            island.agentQuotas[provider] = .loading
        }
    }

    private func saveCachedReport(_ report: AgentQuotaReport, for provider: IslandAgentProvider) {
        guard let source = provider.quotaSource, let scope = currentScopes[provider] else { return }
        cachedReports[source + ":" + scope] = CachedReport(scope: scope, report: report)
        persistCache()
    }

    private func removeCachedReport(for provider: IslandAgentProvider) {
        guard let source = provider.quotaSource, let scope = currentScopes[provider],
              cachedReports.removeValue(forKey: source + ":" + scope) != nil else { return }
        persistCache()
    }

    private func persistCache() {
        guard let cacheURL else { return }
        let directory = cacheURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(cachedReports) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }

    /// A local history tab can be active without an online quota subscription.
    func refreshUsage(_ requested: IslandAgentProvider) async {
        let provider: IslandAgentProvider = requested.isDevin ? .devinDesktop : requested
        guard observation != nil, integrationActive(provider), !preferences.codexIslandPrivacy else { return }
        if historyTasks[provider] != nil {
            await scanHistory(for: provider)
        }
        if isEnabled(provider), !preferences.codexIslandPrivacy {
            await refresh(provider)
        }
    }

    private func scanHistory(for agent: IslandAgentProvider) async {
        guard let tokenHistory, observation != nil, integrationActive(agent), !preferences.codexIslandPrivacy else { return }
        let roots = (defaults.stringArray(forKey: "integrations.dsh.additionalHomes") ?? []).map { URL(fileURLWithPath: $0) }
        let days = await tokenHistory.scan(agent, additionalRoots: roots)
        guard !Task.isCancelled, observation != nil else { return }
        publishHistory(days, for: agent)
    }

    private func reconcileLocalHistory() {
        guard let tokenHistory else { return }
        for agent in AgentTokenHistory.providers {
            guard integrationActive(agent), !preferences.codexIslandPrivacy else {
                historyTasks.removeValue(forKey: agent)?.cancel()
                island.agentTokenDays[agent] = nil
                continue
            }
            guard historyTasks[agent] == nil else { continue }
            historyTasks[agent] = Task { [weak self] in
                let cached = await tokenHistory.saved(agent)
                guard !Task.isCancelled else { return }
                self?.publishHistory(cached, for: agent)
                while !Task.isCancelled {
                    await self?.scanHistory(for: agent)
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                }
            }
        }
    }

    private func publishHistory(_ days: [DailyTokenActivity], for agent: IslandAgentProvider) {
        guard !days.isEmpty, integrationActive(agent), !preferences.codexIslandPrivacy else { return }
        island.agentTokenDays[agent] = days
    }

    private static func defaultCacheURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let folder = Bundle.main.bundleIdentifier == "com.quotaview.development073"
            ? "QuotaView-073-Development" : "QuotaView"
        return base
            .appendingPathComponent(folder, isDirectory: true)
            .appendingPathComponent("agent-quotas-cache.json")
    }

    private static func loadCache(from url: URL?) -> [String: CachedReport] {
        guard let url, let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: CachedReport].self, from: data) else {
            return [:]
        }
        var reports = decoded
        for (source, entry) in decoded where !source.contains(":") {
            reports[source] = nil
            let key = source + ":" + entry.scope
            if reports[key] == nil { reports[key] = entry }
        }
        return reports
    }
}
