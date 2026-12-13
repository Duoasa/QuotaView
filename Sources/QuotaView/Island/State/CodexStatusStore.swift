import AppKit
import Combine
import Foundation
import QuotaViewCore
import SwiftUI

@MainActor
final class CodexStatusStore: ObservableObject {
    @Published private(set) var islandUsage: IslandUsagePresentation = .loading
    @Published private(set) var snapshot: CurrentCodexPresentation?
    @Published private(set) var providerState: ProviderLoadState
    @Published private(set) var isRefreshing = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var operationAvailability:
        AccountOperationAvailability = .demoOnly

    @Published private(set) var proxyTestState: ProxyConnectionTestState = .idle
    private var proxyTestTask: Task<Void, Never>?
    private var proxyTestRevision: UInt64 = 0
    private var configurationRevision: UInt64 = 0
    private var refreshRevision: UInt64 = 0
    private var proxyCancellable: AnyCancellable?
    private let proxyClientFactory: @Sendable (ProxyConfiguration) -> CodexAppServerClient
    private var coordinator: RefreshCoordinator
    private let providerID: ProviderID
    private let projector: CurrentCodexPresentationProjector
    private let diagnostics: UserDefaults
    private let demoExecutor: any QuotaActionExecutor
    private let widgetSnapshotWriter: QuotaViewWidgetSnapshotWriter?
    private weak var preferences: AppPreferences?
    private var pollingTask: Task<Void, Never>?
    private var accountWatchTask: Task<Void, Never>?
    private let localAuthURL: URL?
    private var wakeObserver: NSObjectProtocol?
    private var wakeRefreshTask: Task<Void, Never>?
    private(set) var lastFetchHadMissingOptionalUsage = false
    private var demandCancellable: AnyCancellable?
    private var widgetLocaleCancellable: AnyCancellable?
    private let cacheURL: URL?
    private let localAccount: @Sendable () -> CodexLocalHistoryAccount?
    private var selectedLocalAccount: CodexLocalHistoryAccount?
    private var needsNewAccountRequest = false
    private var history: HistoryArchive
    private var historyNeedsSaving = false
    private var visibleHistoryKey: String?
    private var visibleStatistics: CodexTokenStatistics? {
        visibleHistoryKey.flatMap { history.accounts[$0] }
    }
    private static let failureRetryBackoffSeconds: [Int] = [3, 8, 20, 60]
    lazy var resetController: CodexResetController = {
        let journalURL = CodexResetController.defaultJournalURL
        return CodexResetController(journalURL: journalURL, makeCoordinator: { [weak self] in
            let configuration = self?.preferences?.proxyConfiguration ?? .default
            let client = self?.proxyClientFactory(configuration) ?? CodexAppServerClient(proxyConfiguration: configuration)
            return CodexRateLimitResetCoordinator(client: client, journalURL: journalURL,
                isConsumptionAllowed: { [weak self] in
                    guard let preferences = self?.preferences else { return false }
                    return !preferences.resetCreditUsageDisabled
                })
        }, refresh: { [weak self] in await self?.refresh() }, preferences: preferences)
    }()

    init(
        provider: (any UsageProviderAdapter)? = nil,
        preferences: AppPreferences? = nil,
        diagnostics: UserDefaults = .standard,
        projector: CurrentCodexPresentationProjector =
            CurrentCodexPresentationProjector(),
        demoExecutor: any QuotaActionExecutor =
            DemoQuotaActionExecutor(),
        widgetSnapshotWriter: QuotaViewWidgetSnapshotWriter? = nil,
        cacheURL: URL? = nil,
        localHistoryAccount: (@Sendable () -> CodexLocalHistoryAccount?)? = nil,
        localAuthURL: URL? = nil,
        proxyClientFactory: @escaping @Sendable (ProxyConfiguration) -> CodexAppServerClient = {
            CodexAppServerClient(proxyConfiguration: $0, localHistoryAccount: { CodexLocalHistoryAccount.current() })
        }
    ) {
        self.proxyClientFactory = proxyClientFactory
        let resolvedCacheURL = cacheURL ?? (provider == nil ? Self.defaultCacheURL() : nil)
        self.cacheURL = resolvedCacheURL
        let usesInstalledAccount = provider == nil
        self.localAuthURL = localAuthURL ?? (usesInstalledAccount && localHistoryAccount == nil ? CodexLocalHistoryAccount.authURL() : nil)
        self.localAccount = localHistoryAccount ?? { usesInstalledAccount ? CodexLocalHistoryAccount.current() : nil }
        self.history = HistoryArchive.load(from: resolvedCacheURL)
        let provider = provider ?? CodexProviderAdapter(client:
            proxyClientFactory(preferences?.proxyConfiguration ?? .default))
        let showsTokenUsage = preferences.map {
            $0.showDailyTokens
                || $0.showThirtyDayTokens
                || $0.showLifetimeTokens
                || $0.showTokenActivity
                || $0.showEstimatedCost
        } ?? true
        let writer = widgetSnapshotWriter ?? QuotaViewWidgetSnapshotWriter.forEmbeddedWidget()
        self.widgetSnapshotWriter = writer
        let plan = Self.makeDemandPlan(
            providerID: provider.descriptor.id,
            includesTokenUsage: showsTokenUsage,
            includesWidget: writer != nil
        )

        self.coordinator = RefreshCoordinator(
            provider: provider, followsAccountChanges: true,
            demand: plan
        )
        self.providerID = provider.descriptor.id
        self.providerState = .idle(lastSnapshot: nil)
        self.diagnostics = diagnostics
        self.projector = projector
        self.demoExecutor = demoExecutor
        self.preferences = preferences
        selectLocalAccount(localAccount())
        islandUsage.savedStatistics = visibleStatistics

        if let preferences {
            proxyCancellable = preferences.$proxyConfiguration
                .removeDuplicates()
                .dropFirst()
                .receive(on: RunLoop.main)
                .sink { [weak self] configuration in
                    self?.replaceProxyConfiguration(configuration)
                }

            demandCancellable = Publishers.CombineLatest(
                Publishers.CombineLatest3(
                    preferences.$showDailyTokens,
                    preferences.$showThirtyDayTokens,
                    preferences.$showLifetimeTokens
                ),
                Publishers.CombineLatest(
                    preferences.$showTokenActivity,
                    preferences.$showEstimatedCost
                )
            )
            .map { metrics, charts in
                metrics.0 || metrics.1 || metrics.2
                    || charts.0 || charts.1
            }
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] includesTokenUsage in
                Task { @MainActor in
                    await self?.updateDemand(
                        includesTokenUsage: includesTokenUsage
                    )
                }
            }

            if writer != nil {
                widgetLocaleCancellable = Publishers.CombineLatest3(
                    preferences.$followsSystemLanguage,
                    preferences.$customLanguage,
                    preferences.$systemLocaleRevision
                )
                .dropFirst()
                .receive(on: RunLoop.main)
                .sink { [weak self] _, _, _ in
                    self?.publishWidgetSnapshot()
                }
            }
        }
    }

    var accessibilityStatus: String {
        if let errorMessage {
            return "QuotaView：\(errorMessage)"
        }
        if let snapshot {
            return "Codex \(snapshot.availability.displayName)，剩余 \(snapshot.remainingPercent)%"
        }
        return "QuotaView 正在连接"
    }

    var hasCurrentCodexStatus: Bool {
        snapshot != nil && errorMessage == nil
    }

    var hasAvailableResetCredit: Bool {
        hasCurrentCodexStatus
            && snapshot?.canUseResetCredit == true
    }

    static func retryIntervalSeconds(consecutiveFailures: Int) -> Int {
        guard consecutiveFailures > 0 else { return 60 }
        let index = min(consecutiveFailures - 1, failureRetryBackoffSeconds.count - 1)
        return failureRetryBackoffSeconds[index]
    }

    func start() {
        guard pollingTask == nil else {
            return
        }

        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleWakeRefresh() }
            }
        }

        if let localAuthURL {
            let initialStamp = LocalLogFileStamp(localAuthURL)
            accountWatchTask = Task { [weak self] in
                var previous = initialStamp
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(200))
                    guard !Task.isCancelled, let self else { return }
                    let stamp = LocalLogFileStamp(localAuthURL)
                    guard stamp != previous else { continue }
                    previous = stamp
                    let account = localAccount()
                    if account != selectedLocalAccount {
                        selectLocalAccount(account)
                        // Keep observing further changes while the replacement request runs.
                        scheduleAccountRefresh()
                    }
                }
            }
        }
        pollingTask = Task { [weak self] in
            let clock = ContinuousClock()
            var isFirstRefresh = true
            var consecutiveFailures = 0

            while !Task.isCancelled {
                await self?.refresh(
                    reason: isFirstRefresh ? .startup : .background,
                    policy: .coalesce
                )
                isFirstRefresh = false

                guard let self else { break }
                if self.hasCurrentCodexStatus && !self.lastFetchHadMissingOptionalUsage {
                    consecutiveFailures = 0
                } else {
                    consecutiveFailures += 1
                }
                let delaySeconds = Self.retryIntervalSeconds(consecutiveFailures: consecutiveFailures)
                let nextTick = clock.now + .seconds(delaySeconds)

                do {
                    try await clock.sleep(until: nextTick)
                } catch {
                    break
                }
            }
        }
    }

    private func scheduleWakeRefresh() {
        wakeRefreshTask?.cancel()
        wakeRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            await self.refresh(reason: .systemWake, policy: .coalesce)
        }
    }

    private func scheduleAccountRefresh() {
        wakeRefreshTask?.cancel()
        wakeRefreshTask = Task { [weak self] in await self?.refresh(reason: .configurationChanged) }
    }

    func refresh(
        reason: RefreshReason = .manual,
        policy: RefreshReplacementPolicy = .replace
    ) async {
        let localAtStart = localAccount()
        selectLocalAccount(localAtStart)
        let revision = configurationRevision
        let coordinator = self.coordinator
        let replacement: RefreshReplacementPolicy = needsNewAccountRequest ? .replace : policy
        needsNewAccountRequest = false
        if replacement == .replace { refreshRevision &+= 1 }
        let requestRevision = refreshRevision
        let previous = providerState.latestSnapshot
        providerState = .refreshing(previous: previous)
        if islandUsage.snapshot == nil { islandUsage = .init(snapshot: nil, state: .loading, savedStatistics: visibleStatistics) }
        isRefreshing = true

        let outcome = await coordinator.requestRefresh(
            reason: reason,
            policy: replacement, onHistoryOnly: { [weak self] scope, lifetime, observations in
                guard let self, !Task.isCancelled, revision == self.configurationRevision,
                      requestRevision == self.refreshRevision, localAtStart == self.localAccount(),
                      localAtStart?.matches(scope) != false else { return }
                let update = CodexTokenStatistics(lifetime: lifetime.flatMap { $0 >= 0 ? $0 : nil },
                                                  days: self.projector.tokenActivity(from: observations))
                self.recordHistory(update, serverScope: scope, local: localAtStart)
                self.islandUsage.savedStatistics = self.visibleStatistics
            }
        ) { [weak self] partial in
            guard let self, !Task.isCancelled, revision == self.configurationRevision,
                  requestRevision == self.refreshRevision,
                  var quota = self.projector.makePresentation(from: partial),
                  self.localAccount() == localAtStart else { return }
            if let localAtStart {
                guard let scope = partial.snapshot.accountScope, scope.stability == .stable,
                      localAtStart.matches(scope.pseudonymousID) else { return }
                if localAtStart.canBindQuota(to: scope.pseudonymousID) { self.saveVerifiedQuota(quota, for: localAtStart) }
            }
            if let visible = self.snapshot, self.islandUsage.state.isCurrent,
               visible.planType == quota.planType, visible.quotaWindows == quota.quotaWindows,
               visible.availableResetCredits == quota.availableResetCredits { return }
            // Only an independently identified account can supply history to an early quota result.
            let saved = localAtStart == nil ? nil : self.visibleStatistics
            if let saved { quota.statistics = saved }
            self.islandUsage = .init(snapshot: quota, state: .current, savedStatistics: saved)
            self.snapshot = quota
            self.errorMessage = nil
        }

        guard revision == configurationRevision, requestRevision == refreshRevision else { return }
        let localAtEnd = localAccount()
        if localAtStart != localAtEnd {
            selectLocalAccount(localAtEnd)
            isRefreshing = false
            return
        }
        switch outcome {
        case .applied(let result, _):
            if let localAtEnd {
                if let scope = result.snapshot.accountScope, scope.stability == .stable {
                    guard localAtEnd.matches(scope.pseudonymousID) else {
                        applyFailure(.permissionDenied, previous: nil)
                        break
                    }
                } else if history.quotas?[localAtEnd.key] != nil || history.blocked.contains(localAtEnd.key) {
                    // Keep the verified reading until the server identifies the replacement.
                    applyFailure(.unavailable, previous: nil)
                    break
                }
            }
            guard var presentation =
                    projector.makePresentation(from: result)
            else {
                applyFailure(
                    .protocolViolation,
                    previous: previous
                )
                break
            }

            let wantsTokenUsage = preferences.map {
                $0.showDailyTokens || $0.showThirtyDayTokens || $0.showLifetimeTokens
                    || $0.showTokenActivity || $0.showEstimatedCost
            } ?? true
            let usageUnavailable = !result.diagnostics.optionalIssues.isEmpty
            lastFetchHadMissingOptionalUsage = wantsTokenUsage && usageUnavailable
            if let localAtEnd, let scope = result.snapshot.accountScope, scope.stability == .stable,
               localAtEnd.canBindQuota(to: scope.pseudonymousID) {
                saveVerifiedQuota(presentation, for: localAtEnd)
            }
            if wantsTokenUsage, let scope = result.snapshot.accountScope, scope.stability == .stable {
                recordHistory(presentation.statistics, serverScope: scope.pseudonymousID, local: localAtEnd)
                if let saved = visibleStatistics { presentation.statistics = saved }
            } else if let localAtEnd, visibleHistoryKey == localAtEnd.key, let saved = visibleStatistics {
                // Missing identity on one request cannot replace the last verified archive.
                presentation.statistics = saved
            } else {
                visibleHistoryKey = nil
            }

            providerState = .available(result.snapshot)
            snapshot = presentation
            errorMessage = nil
            islandUsage = .init(snapshot: presentation, state: .current, savedStatistics: visibleStatistics)
            recordSuccess(presentation)
            publishWidgetSnapshot()

        case .failed(let error, _):
            applyFailure(error, previous: previous)

        case .disabled:
            applyFailure(
                .unavailable,
                previous: previous
            )

        case .stopped:
            islandUsage = .init(snapshot: nil, state: .unavailable(.unavailable))
            snapshot = nil
            errorMessage = nil
            providerState = .idle(lastSnapshot: previous)

        case .discarded:
            break
        }

        let stillRefreshing = await coordinator.isRefreshing
        guard revision == configurationRevision else { return }
        isRefreshing = stillRefreshing
        if !isRefreshing,
           case .refreshing(let previous) = providerState {
            providerState = .idle(lastSnapshot: previous)
        }
    }

    private func replaceProxyConfiguration(_ configuration: ProxyConfiguration) {
        resetController.cancelConfirmation()
        configurationRevision &+= 1
        let revision = configurationRevision
        // A changed connection cannot borrow a snapshot from the old provider.
        islandUsage = .init(snapshot: nil, state: .loading, savedStatistics: visibleStatistics)
        cancelProxyTest()
        let oldCoordinator = coordinator
        let provider = CodexProviderAdapter(client: proxyClientFactory(configuration))
        let includesUsage = preferences.map {
            $0.showDailyTokens || $0.showThirtyDayTokens || $0.showLifetimeTokens
                || $0.showTokenActivity || $0.showEstimatedCost
        } ?? true
        coordinator = RefreshCoordinator(provider: provider, followsAccountChanges: true, demand: Self.makeDemandPlan(
            providerID: provider.descriptor.id, includesTokenUsage: includesUsage,
            includesWidget: widgetSnapshotWriter != nil))
        Task { [weak self] in
            await oldCoordinator.stop()
            guard let self, self.configurationRevision == revision else { return }
            await self.refresh()
        }
    }

    func testProxyConnection(_ configuration: ProxyConfiguration) {
        cancelProxyTest()
        let validated: ProxyConfiguration
        do {
            validated = try configuration.validated()
        } catch {
            proxyTestState = .failed(.classify(error))
            return
        }
        let revision = proxyTestRevision
        let client = proxyClientFactory(validated)
        proxyTestState = .testing
        proxyTestTask = Task { [weak self] in
            let result: ProxyConnectionTestState
            do {
                try Task.checkCancellation()
                let payload = try await client.fetchPayload(includeUsage: false)
                _ = try CodexProviderAdapter.makeResult(payload: payload)
                result = .success
            } catch {
                result = .failed(.classify(error))
            }
            await client.stop()
            guard !Task.isCancelled, let self,
                  self.proxyTestRevision == revision else { return }
            self.proxyTestState = result
            self.proxyTestTask = nil
        }
    }

    func cancelProxyTest() {
        proxyTestRevision &+= 1
        proxyTestTask?.cancel()
        proxyTestTask = nil
        proxyTestState = .idle
    }

    func performDemoReset() async -> Bool {
        guard operationAvailability == .demoOnly,
              hasAvailableResetCredit
        else {
            return false
        }

        let request = QuotaActionRequest(
            providerID: CodexDomainCatalog.providerID,
            windowID: CodexDomainCatalog.primaryRateWindowID
        )
        let result = await demoExecutor.execute(
            request,
            authorization: .demo
        )

        guard case .simulated(let receipt) = result else {
            return false
        }
        return receipt.isSimulation
    }

    func stop() async {
        resetController.cancelConfirmation()
        cancelProxyTest()
        configurationRevision &+= 1
        pollingTask?.cancel()
        pollingTask = nil
        accountWatchTask?.cancel()
        accountWatchTask = nil
        wakeRefreshTask?.cancel()
        wakeRefreshTask = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        await coordinator.stop()
        islandUsage = .init(snapshot: nil, state: .unavailable(.unavailable))
        isRefreshing = false
    }

    private func applyFailure(
        _ error: ProviderError,
        previous: ProviderSnapshot?
    ) {
        providerState = .unavailable(
            previous: previous,
            error: error
        )
        islandUsage = islandUsage.failed(error)
        if error == .permissionDenied, let key = selectedLocalAccount?.key ?? visibleHistoryKey {
            history.blocked.insert(key)
            history.quotas?.removeValue(forKey: key)
            historyNeedsSaving = true
            persistHistoryIfNeeded()
            visibleHistoryKey = nil
        } else if error != .permissionDenied, islandUsage.snapshot == nil,
                  let key = selectedLocalAccount?.key, !history.blocked.contains(key), let quota = history.quotas?[key] {
            islandUsage = .init(snapshot: quota, state: .stale(error))
        }
        islandUsage.savedStatistics = visibleStatistics
        snapshot = nil
        errorMessage = error.localizedDescription
        recordFailure(error)
        publishWidgetSnapshot()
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
            .appendingPathComponent("codex-usage-cache.json")
    }

    private func recordHistory(_ update: CodexTokenStatistics, serverScope: String, local: CodexLocalHistoryAccount?) {
        let key = local.flatMap { $0.matches(serverScope) ? $0.key : nil } ?? serverScope
        visibleHistoryKey = key
        let legacy = key != serverScope ? history.accounts.removeValue(forKey: serverScope) : nil
        var merged = history.accounts[key] ?? .init(lifetime: nil, days: [])
        if let legacy { merged = merged.merging(legacy) }
        merged = merged.merging(update)
        guard merged.hasData else { return }
        let unblocked = history.blocked.remove(key) != nil
        if history.accounts[key] != merged || legacy != nil || unblocked {
            history.accounts[key] = merged
            historyNeedsSaving = true
        }
        persistHistoryIfNeeded()
    }

    private func persistHistoryIfNeeded() {
        guard historyNeedsSaving, let cacheURL else { return }
        if history.save(to: cacheURL) { historyNeedsSaving = false }
    }

    private func selectLocalAccount(_ account: CodexLocalHistoryAccount?) {
        guard selectedLocalAccount != account else { return }
        needsNewAccountRequest = true
        refreshRevision &+= 1
        selectedLocalAccount = account
        visibleHistoryKey = account.flatMap { history.blocked.contains($0.key) ? nil : $0.key }
        snapshot = nil
        providerState = .idle(lastSnapshot: nil)
        let quota = visibleHistoryKey.flatMap { history.quotas?[$0] }
        islandUsage = .init(snapshot: quota, state: .loading,
                            savedStatistics: visibleStatistics)
    }

    private func saveVerifiedQuota(_ presentation: CurrentCodexPresentation, for account: CodexLocalHistoryAccount) {
        let quota = presentation.quotaForNextLaunch
        let unblocked = history.blocked.remove(account.key) != nil
        if history.quotas?[account.key] != quota || unblocked {
            if history.quotas == nil { history.quotas = [:] }
            history.quotas?[account.key] = quota
            historyNeedsSaving = true
        }
        persistHistoryIfNeeded()
    }

    private struct HistoryArchive: Codable {
        var accounts: [String: CodexTokenStatistics] = [:]
        var blocked: Set<String> = []
        var quotas: [String: CurrentCodexPresentation]?

        init(accounts: [String: CodexTokenStatistics] = [:]) { self.accounts = accounts }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            accounts = try values.decode([String: CodexTokenStatistics].self, forKey: .accounts)
            blocked = try values.decode(Set<String>.self, forKey: .blocked)
            // A damaged or newer quota format must not discard independent Token history.
            quotas = try? values.decode([String: CurrentCodexPresentation].self, forKey: .quotas)
        }

        private struct Legacy: Decodable {
            let accountID: String
            let presentation: CurrentCodexPresentation
        }

        static func load(from url: URL?) -> Self {
            guard let url, let data = try? Data(contentsOf: url) else { return Self() }
            if let stored = try? JSONDecoder().decode(Self.self, from: data) { return stored }
            if let legacy = try? JSONDecoder().decode(Legacy.self, from: data), !legacy.accountID.isEmpty,
               legacy.presentation.statistics.hasData { return Self(accounts: [legacy.accountID: legacy.presentation.statistics]) }
            return Self()
        }

        func save(to url: URL) -> Bool {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(self)
                try data.write(to: url, options: .atomic)
                return true
            } catch { return false }
        }
    }

    private func recordSuccess(
        _ snapshot: CurrentCodexPresentation
    ) {
        diagnostics.set(
            snapshot.lastUpdatedAt.timeIntervalSince1970,
            forKey: "diagnostics.lastSuccessAt"
        )
        diagnostics.set(
            snapshot.usedPercent,
            forKey: "diagnostics.lastUsedPercent"
        )
        diagnostics.set(
            snapshot.availability.rawValue,
            forKey: "diagnostics.lastAvailability"
        )
        diagnostics.removeObject(
            forKey: "diagnostics.lastError"
        )
        diagnostics.removeObject(
            forKey: "diagnostics.lastErrorAt"
        )
    }

    private func recordFailure(_ error: ProviderError) {
        diagnostics.set(error.islandDiagnosticCategory, forKey: "diagnostics.lastFailureCategory")
        diagnostics.set(Date().timeIntervalSince1970, forKey: "diagnostics.lastFailureAt")
        diagnostics.set(
            error.localizedDescription,
            forKey: "diagnostics.lastError"
        )
        diagnostics.set(
            Date().timeIntervalSince1970,
            forKey: "diagnostics.lastErrorAt"
        )
    }

    private func updateDemand(
        includesTokenUsage: Bool
    ) async {
        let plan = Self.makeDemandPlan(
            providerID: providerID,
            includesTokenUsage: includesTokenUsage,
            includesWidget: widgetSnapshotWriter != nil
        )
        await coordinator.updateDemand(plan)
        await refresh(
            reason: .configurationChanged,
            policy: .replace
        )
    }

    static func makeDemandPlan(
        providerID: ProviderID,
        includesTokenUsage: Bool,
        includesWidget: Bool
    ) -> ProviderDemandPlan {
        var panelCapabilities: ProviderCapabilities = [
            .rateWindows,
            .balances,
            .resetCredits
        ]
        if includesTokenUsage {
            panelCapabilities.formUnion([
                .currentUsage,
                .historicalUsage
            ])
        }

        let demandPlanner = DataDemandPlanner()
        var demands = [
            ConsumerDemand(
                consumer: .menuBar,
                providerID: providerID,
                capabilities: [.rateWindows],
                freshness: .interactive
            ),
            ConsumerDemand(
                consumer: .panel,
                providerID: providerID,
                capabilities: panelCapabilities,
                freshness: .interactive
            )
        ]
        if includesWidget {
            demands.append(ConsumerDemand(
                consumer: .widget,
                providerID: providerID,
                capabilities: [
                    .rateWindows,
                    .balances,
                    .currentUsage,
                    .historicalUsage,
                    .resetCredits
                ],
                freshness: .background
            ))
        }

        return demandPlanner.plans(
            for: demands,
            enabledProviders: [providerID]
        )[providerID] ?? ProviderDemandPlan(
            providerID: providerID,
            capabilities: panelCapabilities,
            freshness: .interactive,
            consumers: Set(demands.map(\.consumer))
        )
    }

    private func publishWidgetSnapshot() {
        guard let widgetSnapshotWriter,
              Bundle.main.bundleIdentifier != "com.quotaview.development073" else { return }
        let localeIdentifier = preferences?.resolvedLanguage
            .localeIdentifier
            ?? AppPreferences.Language.systemResolved.localeIdentifier
        widgetSnapshotWriter.publish(
            presentation: snapshot,
            isAvailable: hasCurrentCodexStatus,
            localeIdentifier: localeIdentifier
        )
    }
}
