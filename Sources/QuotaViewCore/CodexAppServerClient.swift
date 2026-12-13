import Darwin
import Foundation

/// Codex's own discovery result. Hook commands and trust hashes stay local.
public struct CodexHookMetadata: Decodable, Equatable, Sendable {
    public let key: String
    public let eventName: String
    public let handlerType: String
    public let command: String?
    public let sourcePath: String
    public let source: String
    public let pluginId: String?
    public let enabled: Bool
    public let isManaged: Bool
    public let currentHash: String
    public let trustStatus: String
}

public struct CodexOwnedHookState: Equatable, Sendable {
    public let hooks: [CodexHookMetadata]
    public let expectedEvents: Set<String>
    public let issues: [String]

    public var isComplete: Bool {
        !expectedEvents.isEmpty && issues.isEmpty
            && hooks.count == expectedEvents.count
            && Set(hooks.map(\.eventName)) == expectedEvents
    }

    public var isEnabled: Bool {
        !hooks.isEmpty && hooks.allSatisfy(\.enabled)
    }

    public var isTrusted: Bool {
        isComplete && isEnabled
            && hooks.allSatisfy { $0.trustStatus == "trusted" }
    }

    public var untrustedCount: Int {
        hooks.filter { $0.trustStatus != "trusted" }.count
    }

    public var trustedHashes: [String: String] {
        Dictionary(hooks.filter { $0.trustStatus == "trusted" }.map {
            ($0.key, $0.currentHash)
        }, uniquingKeysWith: { first, _ in first })
    }
}

public enum CodexHookConfigurationError: LocalizedError, Equatable, Sendable {
    case incomplete
    case disabled
    case authorizationNotConfirmed

    public var errorDescription: String? {
        switch self {
        case .incomplete:
            "QuotaView Hook 配置不完整，未修改 Codex 的授权。"
        case .disabled:
            "QuotaView Hook 已被禁用，未修改 Codex 的授权。"
        case .authorizationNotConfirmed:
            "Codex 未确认当前 Hook 定义的授权，请重试。"
        }
    }
}

/// Effective preference parsed by Codex itself, independent of TOML spelling.
public enum CodexHookFeaturePreference: Equatable, Sendable {
    case absent, enabled, disabled
}

public actor CodexAppServerClient: CodexResetTransport {
    public enum ClientError: LocalizedError, Equatable {
        case executableNotFound
        case launchFailed(String)
        case connectionClosed
        case invalidMessage
        case requestTimedOut(String)
        case messageTooLarge
        case cancelled
        case server(code: Int?, message: String)

        public var errorDescription: String? {
            switch self {
            case .executableNotFound:
                "找不到 Codex。请安装 ChatGPT/Codex，或通过 CODEX_EXECUTABLE 指定路径。"
            case .launchFailed(let message):
                "无法启动 Codex App Server：\(message)"
            case .connectionClosed:
                "Codex App Server 已断开连接。"
            case .invalidMessage:
                "Codex 返回了无法识别的数据。"
            case .requestTimedOut(let method):
                "读取 \(method) 超时。"
            case .messageTooLarge:
                "Codex 返回的数据超过安全大小限制。"
            case .cancelled:
                "Codex 状态读取已取消。"
            case .server(_, let message):
                "Codex 返回错误：\(message)"
            }
        }
    }

    private struct PendingRequest {
        let method: String
        let continuation: CheckedContinuation<Data, Error>
        var timer: Task<Void, Never>? = nil
    }

    private let proxyConfiguration: ProxyConfiguration
    private let inheritedEnvironment: [String: String]
    private let executablePath: String?
    private let startupTimeoutNanoseconds: UInt64
    private let requestTimeoutNanoseconds: UInt64
    private let localHistoryAccount: @Sendable () -> CodexLocalHistoryAccount?
    private var connectionHistoryAccount: CodexLocalHistoryAccount?
    private let maximumLineBytes: Int
    private let clientVersion: String
    private var socksBridge: SOCKS5HTTPBridge?
    private var process: Process?
    private var inputHandle: FileHandle?
    private var outputTask: Task<Void, Never>?
    private var errorTask: Task<Void, Never>?
    private var pending: [Int: PendingRequest] = [:]
    private var nextRequestID = 1
    private var connectionGeneration: UInt64 = 0
    private var initialized = false
    private var verifyConnectionAfterTimeout = false
    private var lastStandardError = ""
    private var activityNotificationHandler:
        (@Sendable (CodexActivityEvent) async -> Void)?

    private nonisolated static let allThreadSourceKinds = [
        "cli",
        "vscode",
        "exec",
        "appServer",
        "subAgent",
        "subAgentReview",
        "subAgentCompact",
        "subAgentThreadSpawn",
        "subAgentOther",
        "unknown"
    ]

    public init(
        executablePath: String? = CodexExecutableLocator.locate(),
        proxyConfiguration: ProxyConfiguration = .default,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        localHistoryAccount: @escaping @Sendable () -> CodexLocalHistoryAccount? = { nil },
        startupTimeoutSeconds: TimeInterval = 45,
        requestTimeoutSeconds: TimeInterval = 15,
        maximumLineBytes: Int = 1_048_576,
        clientVersion: String = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "0.4.0"
    ) {
        self.localHistoryAccount = localHistoryAccount
        self.proxyConfiguration = proxyConfiguration
        self.inheritedEnvironment = environment
        self.executablePath = executablePath
        self.startupTimeoutNanoseconds = UInt64(
            max(startupTimeoutSeconds, 1) * 1_000_000_000
        )
        self.requestTimeoutNanoseconds = UInt64(
            max(requestTimeoutSeconds, 1) * 1_000_000_000
        )
        self.maximumLineBytes = max(maximumLineBytes, 1_024)
        self.clientVersion = clientVersion
    }

    public func fetchPayload(
        now: Date = Date(),
        includeUsage: Bool = true,
        deadline: Date? = nil,
        onHistoryOnly: (@Sendable (String, AccountUsageResponse) async -> Void)? = nil,
        onQuotaReady: (@Sendable (CodexProviderPayload) async -> Void)? = nil
    ) async throws -> CodexProviderPayload {
        let account = localHistoryAccount()
        if connectionHistoryAccount != account {
            stop()
            connectionHistoryAccount = account
        }
        try Task.checkCancellation()
        if verifyConnectionAfterTimeout, initialized, process?.isRunning == true {
            // Quota depends on a remote service. Only recycle a timed-out child if
            // it also cannot answer this local, non-refreshing account query.
            let timeout = try remainingTimeout(2_000_000_000, until: deadline)
            let generation = connectionGeneration
            do {
                let _: EmptyResult = try await request(method: "account/read", params: ["refreshToken": false],
                                                       timeoutNanoseconds: timeout)
            } catch ClientError.server {
                // A JSON-RPC error is also a response from a functioning transport.
            } catch let error as ClientError where error == .connectionClosed || error == .requestTimedOut("account/read") {
                try Task.checkCancellation()
                guard connectionGeneration == generation else { throw ClientError.cancelled }
                stop()
            }
            if generation == connectionGeneration { verifyConnectionAfterTimeout = false }
        }
        try Task.checkCancellation()
        try await connectIfNeeded(deadline: deadline)
        let generation = connectionGeneration
        do {
            return try await executeFetchPayload(now: now, includeUsage: includeUsage, deadline: deadline,
                                                 onHistoryOnly: onHistoryOnly, onQuotaReady: onQuotaReady)
        } catch let error as ClientError {
            if connectionGeneration == generation {
                switch error {
                case .requestTimedOut: verifyConnectionAfterTimeout = true
                case .connectionClosed: stop()
                default: break
                }
            }
            throw error
        }
    }

    private func executeFetchPayload(
        now: Date,
        includeUsage: Bool,
        deadline: Date?,
        onHistoryOnly: (@Sendable (String, AccountUsageResponse) async -> Void)?,
        onQuotaReady: (@Sendable (CodexProviderPayload) async -> Void)?
    ) async throws -> CodexProviderPayload {
        let quotaTimeout = try remainingTimeout(requestTimeoutNanoseconds, until: deadline)
        let generation = connectionGeneration
        let local = localHistoryAccount()
        let usageDeadline = deadline ?? Date().addingTimeInterval(Double(requestTimeoutNanoseconds) / 1_000_000_000)
        let identity = Task {
            includeUsage || local != nil ? await self.historyIdentity(until: usageDeadline) : nil
        }
        defer { identity.cancel() }
        func quotaScope(_ account: CodexResetAccountResponse?, _ limits: AccountRateLimitsResponse) throws -> String? {
            if let local, let account, local.conflicts(with: account) {
                if generation == connectionGeneration { stop() }
                throw ClientError.server(code: 403, message: "Account changed")
            }
            return account?.historyScope(plan: (limits.rateLimitsByLimitId?["codex"] ?? limits.rateLimits).planType)
        }
        guard includeUsage else {
            let rateLimits: AccountRateLimitsResponse = try await request(
                method: "account/rateLimits/read", timeoutNanoseconds: quotaTimeout
            )
            if let deadline, Date() > deadline { throw ClientError.requestTimedOut("account/rateLimits/read") }
            let account = await identity.value
            return CodexProviderPayload(rateLimits: rateLimits, usage: nil, capturedAt: now, optionalIssues: [],
                historyAccountID: try quotaScope(account, rateLimits))
        }

        async let rateLimits: AccountRateLimitsResponse = request(
            method: "account/rateLimits/read", timeoutNanoseconds: quotaTimeout
        )
        async let history = readScopedHistory(before: identity, local: local, until: usageDeadline)
        let resolvedRateLimits: AccountRateLimitsResponse
        do {
            resolvedRateLimits = try await rateLimits
        } catch {
            if let onHistoryOnly, !Task.isCancelled, Self.canPublishHistory(after: error) {
                let (usage, account) = await history
                if let usage, let scope = account?.historyScope(plan: account?.account?.planType),
                   generation == connectionGeneration, localHistoryAccount() == local, local?.matches(scope) != false {
                    await onHistoryOnly(scope, usage)
                }
            }
            throw error
        }
        if let deadline, Date() > deadline { throw ClientError.requestTimedOut("account/rateLimits/read") }
        if let onQuotaReady {
            let account = local != nil ? await identity.value : nil
            await onQuotaReady(CodexProviderPayload(rateLimits: resolvedRateLimits, usage: nil,
                capturedAt: now, optionalIssues: [],
                historyAccountID: try quotaScope(account, resolvedRateLimits)))
        }
        let (resolvedUsage, account) = await history
        let optionalIssues: [SanitizedErrorSummary] = resolvedUsage == nil
            ? [SanitizedErrorSummary("account/usage/read unavailable")]
            : []

        return CodexProviderPayload(
            rateLimits: resolvedRateLimits,
            usage: resolvedUsage,
            capturedAt: now,
            optionalIssues: optionalIssues,
            historyAccountID: try quotaScope(account, resolvedRateLimits)
        )
    }

    private func historyIdentity(until deadline: Date) async -> CodexResetAccountResponse? {
        try? await request(method: "account/read", params: ["refreshToken": false], includeNullParams: false,
                           timeoutNanoseconds: remainingTimeout(min(requestTimeoutNanoseconds, 5_000_000_000), until: deadline))
    }

    private func readScopedHistory(before identity: Task<CodexResetAccountResponse?, Never>, local: CodexLocalHistoryAccount?,
                                   until deadline: Date) async -> (AccountUsageResponse?, CodexResetAccountResponse?) {
        let before = await identity.value
        let usage: AccountUsageResponse? = try? await request(method: "account/usage/read",
            timeoutNanoseconds: remainingTimeout(requestTimeoutNanoseconds, until: deadline))
        guard localHistoryAccount() == local else { return (nil, nil) }
        if let local, let before, let scope = before.historyScope(plan: before.account?.planType), local.matches(scope) {
            return (usage, before)
        }
        guard let after = await historyIdentity(until: deadline) else { return (usage, nil) }
        if before == nil, let local, let scope = after.historyScope(plan: after.account?.planType),
           localHistoryAccount() == local, local.matches(scope) { return (usage, after) }
        guard let before, before.account != nil else { return (usage, nil) }
        guard before.account == after.account else { return (nil, nil) }
        return (usage, after)
    }

    private nonisolated static func canPublishHistory(after error: Error) -> Bool {
        guard let clientError = error as? ClientError else {
            return !(error is CancellationError)
        }
        switch clientError {
        case .connectionClosed, .requestTimedOut, .launchFailed:
            return true
        case .server(let code, _):
            return code != 401 && code != 403
        case .executableNotFound, .invalidMessage, .messageTooLarge, .cancelled:
            return false
        }
    }

    public func readResetAccount() async throws -> CodexResetAccountResponse {
        try await connectIfNeeded()
        return try await request(method: "account/read", params: ["refreshToken": false], includeNullParams: false)
    }

    public func stopResetConnection() { stop() }

    public func readResetLimits() async throws -> AccountRateLimitsResponse {
        try await connectIfNeeded()
        return try await request(method: "account/rateLimits/read")
    }

    public func consumeResetCredit(creditID: String, idempotencyKey: String) async throws -> CodexResetOutcome {
        struct Response: Decodable { let outcome: CodexResetOutcome }
        guard !creditID.isEmpty, !idempotencyKey.isEmpty else { throw ClientError.invalidMessage }
        try await connectIfNeeded()
        let response: Response = try await request(method: "account/rateLimitResetCredit/consume",
            params: ["creditId": creditID, "idempotencyKey": idempotencyKey], includeNullParams: false)
        return response.outcome
    }

    public func fetchThreadDisplayName(
        matchingSessionHash sessionHash: String
    ) async throws -> String? {
        try await connectIfNeeded()

        let response: ThreadListResponse
        do {
            response = try await requestThreadList(
                includeAllSourceKinds: true
            )
        } catch let error as ClientError {
            guard case .server = error else {
                stop()
                throw error
            }
            do {
                response = try await requestThreadList(
                    includeAllSourceKinds: false
                )
            } catch {
                stop()
                throw error
            }
        } catch {
            stop()
            throw error
        }

        return response.data.first {
            $0.matches(sessionHash: sessionHash)
        }?.privacySafeDisplayName
    }

    /// Reads only the Hook feature preference; complete configuration stays local.
    public func readHookFeaturePreference(featureName: String = "hooks") async throws -> CodexHookFeaturePreference {
        guard ["hooks", "codex_hooks"].contains(featureName) else { throw ClientError.invalidMessage }
        try await connectIfNeeded()
        let response: HookFeatureReadResponse = try await request(
            method: "config/read", params: ["includeLayers": true], includeNullParams: false
        )
        guard let enabled = response.config.features?.value(for: featureName) else { return .absent }
        // Packaged defaults are not a user or administrator opt-out.
        let origin = response.origins["features." + featureName] ?? response.origins["features"]
        if origin?.name.type == "packagedDefaults" { return .absent }
        return enabled ? .enabled : .disabled
    }

    private struct HookFeatureReadResponse: Decodable {
        let config: Configuration
        let origins: [String: Origin]
        struct Configuration: Decodable {
            let features: Features?
            // Decode only the two supported Hook keys. Other native features
            // may legitimately contain nulls or different future value types.
            struct Features: Decodable {
                let hooks: Bool?
                let codexHooks: Bool?
                enum CodingKeys: String, CodingKey { case hooks; case codexHooks = "codex_hooks" }
                func value(for name: String) -> Bool? { name == "hooks" ? hooks : codexHooks }
            }
        }
        struct Origin: Decodable {
            let name: Source
            struct Source: Decodable { let type: String }
        }
    }

    /// Discovery and authorization deliberately use the same native metadata.
    /// Matching a product name inside a command is never sufficient ownership.
    public func inspectOwnedHooks(
        sourceURL: URL,
        command: String,
        expectedEvents: Set<String>,
        cwds: [URL] = []
    ) async throws -> CodexOwnedHookState {
        try await connectIfNeeded()
        let response: HooksListResponse = try await request(
            method: "hooks/list",
            params: ["cwds": cwds.map { $0.standardizedFileURL.path }],
            includeNullParams: false
        )
        let canonicalSource = sourceURL.standardizedFileURL
            .resolvingSymlinksInPath().path
        let normalizedEvents = Set(expectedEvents.map(Self.nativeHookEventName))
        var owned: [String: CodexHookMetadata] = [:]
        var issues: [String] = []
        for entry in response.data {
            for error in entry.errors {
                if error.path.map({ Self.canonicalPath($0) == canonicalSource }) ?? true {
                    issues.append(error.message)
                }
            }
            for hook in entry.hooks where hook.handlerType == "command"
                && hook.command == command && hook.source == "user"
                && !hook.isManaged && hook.pluginId == nil
                && Self.canonicalPath(hook.sourcePath) == canonicalSource {
                if let prior = owned[hook.key], prior != hook {
                    issues.append("Conflicting native Hook definitions")
                }
                owned[hook.key] = hook
                if hook.key.isEmpty || hook.key.utf8.count > 4_096
                    || !Self.isNativeHookHash(hook.currentHash) {
                    issues.append("Invalid native Hook identity")
                }
                if !["trusted", "untrusted", "modified"].contains(hook.trustStatus) {
                    issues.append("Unsupported native Hook trust state")
                }
            }
        }
        if command.isEmpty || command.utf8.count > 16_384 {
            issues.append("Invalid owned Hook command")
        }
        return CodexOwnedHookState(
            hooks: owned.values.sorted { $0.key < $1.key },
            expectedEvents: normalizedEvents,
            issues: issues
        )
    }

    /// Called only after the user authorizes QuotaView's installed observers.
    /// Writes only the discovered hashes for this exact command and source.
    public func authorizeOwnedHooks(
        sourceURL: URL,
        command: String,
        expectedEvents: Set<String>,
        cwds: [URL] = []
    ) async throws -> CodexOwnedHookState {
        let configuredHome = inheritedEnvironment["CODEX_HOME"].flatMap {
            $0.isEmpty ? nil : URL(fileURLWithPath: $0)
        } ?? URL(fileURLWithPath: inheritedEnvironment["HOME"]
            ?? FileManager.default.homeDirectoryForCurrentUser.path)
            .appendingPathComponent(".codex", isDirectory: true)
        // A user hooks.json may legitimately be a symlink into a dotfiles
        // directory. Match the client's actual user source, not its parent.
        guard sourceURL.standardizedFileURL.resolvingSymlinksInPath().path
            == configuredHome.appendingPathComponent("hooks.json")
                .standardizedFileURL.resolvingSymlinksInPath().path else {
            throw CodexHookConfigurationError.incomplete
        }
        let before = try await inspectOwnedHooks(
            sourceURL: sourceURL, command: command,
            expectedEvents: expectedEvents, cwds: cwds
        )
        try Task.checkCancellation()
        guard before.isComplete else { throw CodexHookConfigurationError.incomplete }
        guard before.isEnabled else { throw CodexHookConfigurationError.disabled }
        if before.isTrusted { return before }

        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let edits: [[String: Any]] = try before.hooks.filter {
            $0.trustStatus != "trusted"
        }.map { hook in
            let quotedKey = String(decoding: try encoder.encode(hook.key), as: UTF8.self)
            return [
                "keyPath": "hooks.state.\(quotedKey).trusted_hash",
                "value": hook.currentHash,
                "mergeStrategy": "replace"
            ]
        }
        try Task.checkCancellation()
        let _: EmptyResult = try await request(
            method: "config/batchWrite",
            params: [
                "edits": edits,
                "reloadUserConfig": true
            ],
            includeNullParams: false
        )
        let after = try await inspectOwnedHooks(
            sourceURL: sourceURL, command: command,
            expectedEvents: expectedEvents, cwds: cwds
        )
        // If definitions changed during the request, the old hashes cannot
        // authorize them and the UI must continue to show pending authorization.
        let originalHashes = Dictionary(uniqueKeysWithValues: before.hooks.map {
            ($0.key, $0.currentHash)
        })
        guard after.isTrusted, after.trustedHashes == originalHashes else {
            throw CodexHookConfigurationError.authorizationNotConfirmed
        }
        return after
    }

    private struct HooksListResponse: Decodable {
        struct Entry: Decodable {
            struct Issue: Decodable {
                let message: String
                let path: String?
            }
            let hooks: [CodexHookMetadata]
            let errors: [Issue]
        }
        let data: [Entry]
    }

    private nonisolated static func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }

    private nonisolated static func nativeHookEventName(_ name: String) -> String {
        guard let first = name.first else { return name }
        return first.lowercased() + name.dropFirst()
    }

    private nonisolated static func isNativeHookHash(_ value: String) -> Bool {
        guard value.hasPrefix("sha256:"), value.utf8.count == 71 else { return false }
        return value.dropFirst(7).allSatisfy { "0123456789abcdef".contains($0) }
    }

    public func setActivityNotificationHandler(
        _ handler: (@Sendable (CodexActivityEvent) async -> Void)?
    ) {
        activityNotificationHandler = handler
    }

    public func stop() {
        connectionGeneration &+= 1
        socksBridge?.stop()
        socksBridge = nil
        outputTask?.cancel()
        errorTask?.cancel()
        outputTask = nil
        errorTask = nil

        inputHandle?.closeFile()
        inputHandle = nil

        if process?.isRunning == true {
            process?.terminate()
        }
        process = nil
        initialized = false
        verifyConnectionAfterTimeout = false
        failAllPending(with: ClientError.connectionClosed)
    }

    private func remainingTimeout(_ normal: UInt64, until deadline: Date?) throws -> UInt64 {
        guard let deadline else { return normal }
        let seconds = deadline.timeIntervalSinceNow - 0.05
        guard seconds > 0 else { throw ClientError.requestTimedOut("quota refresh") }
        return UInt64(min(Double(normal), seconds * 1_000_000_000))
    }

    static func makeInputPipe() throws -> Pipe {
        let pipe = Pipe()
        // A child can exit between checking isRunning and writing a request.
        // Report EPIPE to writeMessage without changing process-wide signal handling.
        guard fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
            throw ClientError.launchFailed(String(cString: strerror(errno)))
        }
        return pipe
    }

    private func connectIfNeeded(deadline: Date? = nil) async throws {
        if initialized, process?.isRunning == true {
            return
        }

        stop()

        guard let executablePath else {
            throw ClientError.executableNotFound
        }

        let process = Process()
        let standardInput = try Self.makeInputPipe()
        let standardOutput = Pipe()
        let standardError = Pipe()

        process.executableURL = URL(fileURLWithPath: executablePath)
        // These private stdio clients never run conversations or plugin tools.
        // Use per-process config overrides so the user's interactive Codex keeps its plugins.
        process.arguments = ["app-server", "-c", "features.plugins=false", "-c", "features.remote_plugin=false"]
        var effectiveProxy = proxyConfiguration
        if proxyConfiguration.isEnabled, proxyConfiguration.scheme == .socks5 {
            let generation = connectionGeneration
            let bridge = SOCKS5HTTPBridge()
            socksBridge = bridge
            do {
                let port = try await bridge.start(configuration: proxyConfiguration)
                try Task.checkCancellation()
                guard generation == connectionGeneration else { throw ClientError.cancelled }
                effectiveProxy = ProxyConfiguration(isEnabled: true, port: String(port))
            } catch {
                bridge.stop()
                if generation == connectionGeneration { socksBridge = nil }
                throw error
            }
        }
        var environment = try effectiveProxy.applying(to: inheritedEnvironment)
        // Also deny Git transports in case a different Codex build ignores the feature overrides.
        environment["GIT_ALLOW_PROTOCOL"] = ""
        process.environment = environment
        process.standardInput = standardInput
        process.standardOutput = standardOutput
        process.standardError = standardError

        do {
            try process.run()
        } catch {
            socksBridge?.stop()
            socksBridge = nil
            throw ClientError.launchFailed(error.localizedDescription)
        }

        self.process = process
        self.inputHandle = standardInput.fileHandleForWriting
        self.lastStandardError = ""
        let connectionGeneration = self.connectionGeneration

        let outputHandle = standardOutput.fileHandleForReading
        let outputStream = Self.dataStream(from: outputHandle)
        let outputClient = self
        let maximumLineBytes = self.maximumLineBytes
        outputTask = Task.detached(priority: .utility) {
            do {
                try await Self.readLines(
                    from: outputStream,
                    maximumLineBytes: maximumLineBytes
                ) { line in
                    await outputClient.handleOutputLine(line)
                }
                await outputClient.handleConnectionClosed(
                    generation: connectionGeneration
                )
            } catch {
                await outputClient.handleOversizedOutput(
                    generation: connectionGeneration
                )
            }
        }

        let errorHandle = standardError.fileHandleForReading
        let errorStream = Self.dataStream(from: errorHandle)
        let errorClient = self
        errorTask = Task.detached(priority: .utility) {
            try? await Self.readLines(
                from: errorStream,
                maximumLineBytes: maximumLineBytes,
                discardOversizedLines: true
            ) { line in
                await errorClient.recordStandardError(line)
            }
        }

        process.terminationHandler = { [weak self] _ in
            Task {
                await self?.handleConnectionClosed(
                    generation: connectionGeneration
                )
            }
        }

        do {
            let _: EmptyResult = try await request(
                method: "initialize",
                params: [
                    "clientInfo": [
                        "name": "quotaview",
                        "title": "QuotaView",
                        "version": clientVersion
                    ]
                ],
                includeNullParams: false,
                timeoutNanoseconds: try remainingTimeout(startupTimeoutNanoseconds, until: deadline)
            )
            try sendNotification(method: "initialized", params: [:])
            initialized = true
        } catch {
            let detail = lastStandardError.isEmpty
                ? error.localizedDescription
                : lastStandardError
            stop()
            throw ClientError.launchFailed(detail)
        }
    }

    private struct EmptyResult: Decodable {}

    private struct ThreadListResponse: Decodable {
        let data: [CodexThreadMetadata]
    }

    private func requestThreadList(
        includeAllSourceKinds: Bool
    ) async throws -> ThreadListResponse {
        var params: [String: Any] = [
            "limit": 100,
            "useStateDbOnly": true
        ]
        if includeAllSourceKinds {
            params["sourceKinds"] = Self.allThreadSourceKinds
        }
        return try await request(
            method: "thread/list",
            params: params,
            includeNullParams: false
        )
    }

    private func request<Response: Decodable>(
        method: String,
        params: [String: Any]? = nil,
        includeNullParams: Bool = true,
        timeoutNanoseconds: UInt64? = nil
    ) async throws -> Response {
        let resultData = try await requestData(
            method: method,
            params: params,
            includeNullParams: includeNullParams,
            timeoutNanoseconds: timeoutNanoseconds
        )

        do {
            return try JSONDecoder().decode(Response.self, from: resultData)
        } catch {
            throw ClientError.invalidMessage
        }
    }

    private func requestData(
        method: String,
        params: [String: Any]?,
        includeNullParams: Bool,
        timeoutNanoseconds: UInt64?
    ) async throws -> Data {
        guard process?.isRunning == true, inputHandle != nil else {
            throw ClientError.connectionClosed
        }

        let id = nextRequestID
        nextRequestID += 1
        let timeout = timeoutNanoseconds ?? requestTimeoutNanoseconds

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending[id] = PendingRequest(
                    method: method,
                    continuation: continuation
                )

                do {
                    var message: [String: Any] = [
                        "method": method,
                        "id": id
                    ]

                    if let params {
                        message["params"] = params
                    } else if includeNullParams {
                        message["params"] = NSNull()
                    }

                    try writeMessage(message)
                } catch {
                    pending.removeValue(forKey: id)
                    continuation.resume(throwing: error)
                    return
                }

                pending[id]?.timer = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: timeout)
                    guard !Task.isCancelled else { return }
                    await self?.expireRequest(id: id)
                }
            }
        } onCancel: { [weak self] in
            Task {
                await self?.cancelRequest(id: id)
            }
        }
    }

    private func sendNotification(
        method: String,
        params: [String: Any]
    ) throws {
        try writeMessage([
            "method": method,
            "params": params
        ])
    }

    private func writeMessage(_ message: [String: Any]) throws {
        guard let inputHandle else {
            throw ClientError.connectionClosed
        }

        var data = try JSONSerialization.data(withJSONObject: message)
        data.append(0x0A)

        do {
            try inputHandle.write(contentsOf: data)
        } catch {
            throw ClientError.connectionClosed
        }
    }

    private func handleOutputLine(_ line: String) async {
        guard
            let data = line.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data),
            let message = object as? [String: Any]
        else {
            return
        }

        if message["method"] != nil, let id = message["id"] {
            // A server request has its own ID namespace. This read-only client
            // cannot answer approvals; decline the method without touching RPCs.
            try? writeMessage(["id": id, "error": ["code": -32601, "message": "Method not supported"]])
            return
        }
        guard let id = message["id"] as? Int else {
            guard let event = CodexAppServerActivityNotificationDecoder
                    .decode(data: data),
                  let activityNotificationHandler
            else {
                return
            }
            await activityNotificationHandler(event)
            return
        }

        guard let request = pending.removeValue(forKey: id) else {
            return
        }
        request.timer?.cancel()

        if let error = message["error"] as? [String: Any] {
            request.continuation.resume(
                throwing: ClientError.server(
                    code: error["code"] as? Int,
                    message: error["message"] as? String ?? "未知错误"
                )
            )
            return
        }

        guard let result = message["result"] else {
            request.continuation.resume(throwing: ClientError.invalidMessage)
            return
        }

        do {
            let resultData = try JSONSerialization.data(withJSONObject: result)
            request.continuation.resume(returning: resultData)
        } catch {
            request.continuation.resume(throwing: ClientError.invalidMessage)
        }
    }

    private func expireRequest(id: Int) {
        guard let request = pending.removeValue(forKey: id) else {
            return
        }
        request.timer?.cancel()
        request.continuation.resume(
            throwing: ClientError.requestTimedOut(request.method)
        )
    }

    private func cancelRequest(id: Int) {
        guard let request = pending.removeValue(forKey: id) else {
            return
        }
        request.timer?.cancel()
        request.continuation.resume(
            throwing: ClientError.cancelled
        )
    }

    private func recordStandardError(_ line: String) {
        guard !line.isEmpty else { return }
        lastStandardError = String(line.prefix(4_096))
    }

    private func handleConnectionClosed(
        generation: UInt64
    ) {
        guard generation == connectionGeneration,
              process != nil
        else {
            return
        }
        initialized = false
        verifyConnectionAfterTimeout = false
        failAllPending(with: ClientError.connectionClosed)
    }

    private func handleOversizedOutput(
        generation: UInt64
    ) {
        guard generation == connectionGeneration,
              process != nil
        else {
            return
        }
        failAllPending(with: ClientError.messageTooLarge)
        stop()
    }

    private func failAllPending(with error: Error) {
        let requests = pending.values
        pending.removeAll()
        for request in requests {
            request.timer?.cancel()
            request.continuation.resume(throwing: error)
        }
    }

    private nonisolated static func dataStream(
        from handle: FileHandle
    ) -> AsyncStream<Data> {
        AsyncStream { continuation in
            handle.readabilityHandler = { readableHandle in
                let data = readableHandle.availableData

                if data.isEmpty {
                    readableHandle.readabilityHandler = nil
                    continuation.finish()
                } else {
                    continuation.yield(data)
                }
            }

            continuation.onTermination = { _ in
                handle.readabilityHandler = nil
            }
        }
    }

    private enum LineReadError: Error {
        case lineTooLarge
    }

    nonisolated static func readLines(
        from stream: AsyncStream<Data>,
        maximumLineBytes: Int,
        discardOversizedLines: Bool = false,
        onLine: @escaping @Sendable (String) async -> Void
    ) async throws {
        var buffer = Data()
        var discarding = false
        for await chunk in stream {
            var start = chunk.startIndex
            while start < chunk.endIndex {
                let newline = chunk[start...].firstIndex(of: 0x0A)
                let end = newline ?? chunk.endIndex
                if !discarding {
                    if end - start > maximumLineBytes - buffer.count {
                        guard discardOversizedLines else { throw LineReadError.lineTooLarge }
                        discarding = true; buffer.removeAll(keepingCapacity: true)
                    } else { buffer.append(chunk[start..<end]) }
                }
                guard let newline else { break }
                if !discarding {
                    if buffer.last == 0x0D { buffer.removeLast() }
                    if let line = String(data: buffer, encoding: .utf8) { await onLine(line) }
                }
                buffer.removeAll(keepingCapacity: true); discarding = false
                start = chunk.index(after: newline)
            }
        }
        if !discarding, !buffer.isEmpty, let line = String(data: buffer, encoding: .utf8) { await onLine(line) }
    }
}
