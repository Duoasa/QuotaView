import Foundation
import Darwin
import os

public enum CodexLocalRolloutDecodedUpdate: Equatable, Sendable {
    case activity(CodexActivityEvent)
    case tokenUsage(CodexActivityTokenUsageUpdate)
    case tokenUsageReplay([CodexActivityTokenUsageUpdate])
    /// A verified identity update, without inventing another lifecycle event.
    case sessionMetadata
}

/// Bounded display fields read from the verified thread row. These are not
/// evidence of an active turn and never convey a request/response capability.
public struct CodexLocalRolloutThreadMetadata: Equatable, Sendable {
    public let title: String?
    public let titleIsExplicitName: Bool
    public let model: String?
    public let reasoningEffort: String?
    public internal(set) var desktopThreadID: UUID?
    public let cumulativeTotalTokens: Int64?
    public init(title: String? = nil, titleIsExplicitName: Bool = false,
                model: String? = nil, reasoningEffort: String? = nil,
                cumulativeTotalTokens: Int64? = nil, desktopThreadID: UUID? = nil) {
        self.desktopThreadID = desktopThreadID
        func bounded(_ value: String?, _ limit: Int) -> String? {
            guard let value else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && trimmed.utf8.count <= limit ? trimmed : nil
        }
        self.title = bounded(title, 512)
        self.titleIsExplicitName = self.title != nil && titleIsExplicitName
        self.model = bounded(model, 256)
        self.reasoningEffort = bounded(reasoningEffort, 64)
        self.cumulativeTotalTokens = cumulativeTotalTokens.flatMap { $0 >= 0 ? $0 : nil }
    }
    var isEmpty: Bool { title == nil && model == nil && reasoningEffort == nil && cumulativeTotalTokens == nil && desktopThreadID == nil }
}

/// Transient read-only discovery identity from validated session metadata.
/// It is never an RPC capability, never persisted, and contains no user content.
public struct CodexLocalRolloutThreadIdentity: Equatable, Sendable {
    public let threadID: String
    public let sessionHash: String
    public let sessionKind: CodexActivitySessionKind
    public let executionTurnHash: String?
    public let subagentIdentity: CodexActivitySubagentIdentity?
    public let threadMetadata: CodexLocalRolloutThreadMetadata?
    public init(threadID: String, sessionHash: String, sessionKind: CodexActivitySessionKind,
                executionTurnHash: String? = nil, subagentIdentity: CodexActivitySubagentIdentity? = nil,
                threadMetadata: CodexLocalRolloutThreadMetadata? = nil) {
        self.threadID = threadID; self.sessionHash = sessionHash; self.sessionKind = sessionKind
        self.executionTurnHash = executionTurnHash
        self.subagentIdentity = subagentIdentity
        self.threadMetadata = threadMetadata
    }
}

public struct CodexLocalRolloutDecodedRecord: Equatable, Sendable {
    public let eventID: String?
    public let update: CodexLocalRolloutDecodedUpdate
    /// Context recovered from disk is not proof that a task is currently running.
    public let requiresLiveConfirmation: Bool
    public let threadIdentity: CodexLocalRolloutThreadIdentity?

    public init(
        eventID: String?,
        update: CodexLocalRolloutDecodedUpdate,
        requiresLiveConfirmation: Bool = false,
        threadIdentity: CodexLocalRolloutThreadIdentity? = nil
    ) {
        self.eventID = eventID
        self.update = update
        self.requiresLiveConfirmation = requiresLiveConfirmation
        self.threadIdentity = threadIdentity
    }
}

public struct CodexLocalRolloutLineDecoder: Sendable {
    public static let maximumLineBytes = 1_048_576

    private let sessionHash: String
    private let workspaceName: String?
    private(set) var sessionKind: CodexActivitySessionKind
    private(set) var activeTurnHash: String?
    private var rateBoundary: Date?
    private var averageOutputRate: CodexOutputRateSample?
    private var latestOutputRate: CodexOutputRateSample?
    private var rateRequestStart: Date?
    private var lastRateResponse: String?
    private var metadataRecoveryTurnHash: String?
    private(set) var isMetadataRecoveredTurn = false
    private var pendingQuestionCalls: [String] = []
    private var pendingAsyncQuestionCalls: [String] = []
    var asynchronousQuestionCallIDs: Set<String> { Set(pendingAsyncQuestionCalls) }

    public init(sessionHash: String, workspaceName: String? = nil, sessionKind: CodexActivitySessionKind = .unknown,
                metadataRecoveryTurnHash: String? = nil) {
        self.sessionHash = sessionHash
        self.workspaceName = workspaceName
        self.sessionKind = sessionKind
        self.metadataRecoveryTurnHash = metadataRecoveryTurnHash
    }

    mutating func restrictMetadataRecovery(to turnHash: String?) {
        metadataRecoveryTurnHash = turnHash
        if isMetadataRecoveredTurn, activeTurnHash != turnHash {
            activeTurnHash = nil
            isMetadataRecoveredTurn = false
            pendingQuestionCalls.removeAll(); pendingAsyncQuestionCalls.removeAll()
        }
    }

    mutating func refineSessionKind(_ kind: CodexActivitySessionKind) {
        if kind == .internalTask { sessionKind = .internalTask }
        else if kind == .subagent, sessionKind != .memoryConsolidation { sessionKind = .subagent }
        else { sessionKind = .resolving(sessionKind, kind) }
    }

    public mutating func decode(
        line: Data,
        now: Date = Date()
    ) -> CodexLocalRolloutDecodedRecord? {
        guard let envelope = CodexRolloutEnvelope(line) else { return nil }
        return decode(envelope, now: now)
    }

    fileprivate mutating func decode(_ envelope: CodexRolloutEnvelope, now: Date = Date()) -> CodexLocalRolloutDecodedRecord? {
        let payload = envelope.payload
        let recordType = envelope.type
        if recordType == "session_meta" {
            guard Self.hashedIdentifier(payload["id"]) == sessionHash else { return nil }
            let kind = CodexActivitySessionKind.classify(metadata: payload)
            refineSessionKind(kind)
            return nil // Discovery owns metadata publication; no synthetic lifecycle event.
        }

        if recordType == "turn_context" {
            // Only an independently admitted live execution may bind a missing
            // start. Context alone must never manufacture a lifecycle event.
            if let thread = payload["thread_id"], Self.hashedIdentifier(thread) != sessionHash { return nil }
            let contextTurn = Self.hashedIdentifier(payload["turn_id"])
            if contextTurn != activeTurnHash {
                rateBoundary = nil
                rateRequestStart = nil
                averageOutputRate = nil
                latestOutputRate = nil
                lastRateResponse = nil
            }
            if isMetadataRecoveredTurn, contextTurn != activeTurnHash {
                activeTurnHash = nil
                isMetadataRecoveredTurn = false
                pendingQuestionCalls.removeAll(); pendingAsyncQuestionCalls.removeAll()
            }
            if let contextTurn, contextTurn == metadataRecoveryTurnHash, contextTurn != activeTurnHash {
                activeTurnHash = contextTurn
                isMetadataRecoveredTurn = true
            }
            return nil
        }

        let occurredAt = envelope.timestamp ?? now
        let eventID = Self.eventID(
            sessionHash: sessionHash,
            ordinal: envelope.ordinal,
            recordType: recordType,
            payloadType: payload["type"] as? String
        )

        // Only source timestamps can establish speed. Arrival time cannot replace
        // a missing timestamp when replaying a transcript.
        let validRateDate = envelope.timestamp == .distantPast ? nil : envelope.timestamp
        if recordType == "event_msg", payload["type"] as? String == "task_started" {
            rateBoundary = validRateDate
            rateRequestStart = nil
            lastRateResponse = nil
            averageOutputRate = nil
            latestOutputRate = nil
        }
        if recordType == "response_item", activeTurnHash != nil {
            let kind = payload["type"] as? String ?? ""
            if kind.hasSuffix("_output") || (kind == "message" && payload["role"] as? String == "user") {
                rateBoundary = validRateDate
            } else if kind == "reasoning" || kind.hasSuffix("_call") || (kind == "message" && payload["role"] as? String == "assistant") {
                if rateRequestStart == nil { rateRequestStart = rateBoundary }
            }
        }

        if recordType == "token_usage_record" {
            guard let turnHash = activeTurnHash,
                  Self.hashedIdentifier(payload["turn_id"]) == turnHash,
                  Self.hashedIdentifier(payload["thread_id"]) == sessionHash,
                  let turn = payload["turn_token_usage"] as? [String: Any],
                  let thread = payload["thread_token_usage"] as? [String: Any],
                  let usage = payload["usage"] as? [String: Any],
                  let direct = CodexActivityNumeric.nonnegativeInteger(turn["total_tokens"]),
                  let cumulative = CodexActivityNumeric.nonnegativeInteger(thread["total_tokens"]),
                  let last = CodexActivityNumeric.nonnegativeInteger(usage["total_tokens"]),
                  cumulative >= direct, direct >= last
            else { return nil }
            let response = Self.hashedIdentifier(payload["response_id"])
            let start = rateRequestStart ?? rateBoundary
            var rate: CodexOutputRateSample?
            if let response, response != lastRateResponse {
                if let start, let end = validRateDate,
                   let output = CodexActivityNumeric.nonnegativeInteger(usage["output_tokens"]) {
                    rate = CodexOutputRateSample(outputTokens: output, startedAt: start, endedAt: end)
                }
                if let rate {
                    averageOutputRate = rate.combined(with: averageOutputRate)
                    latestOutputRate = rate
                }
                lastRateResponse = response
                rateBoundary = validRateDate
                rateRequestStart = nil
            }
            return CodexLocalRolloutDecodedRecord(
                eventID: eventID,
                update: .tokenUsage(CodexActivityTokenUsageUpdate(
                    sessionHash: sessionHash,
                    turnHash: turnHash,
                    cumulativeTotalTokens: cumulative,
                    lastReportedTotalTokens: last,
                    directTurnTotalTokens: direct,
                    outputRate: latestOutputRate,
                    averageOutputRate: averageOutputRate,
                    occurredAt: occurredAt
                ))
            )
        }

        if recordType == "event_msg" {
            return decodeEventMessage(
                payload,
                eventID: eventID,
                occurredAt: occurredAt
            )
        }

        guard recordType == "response_item" else { return nil }
        return decodeToolCall(
            payload,
            eventID: eventID,
            occurredAt: occurredAt
        )
    }

    private mutating func decodeEventMessage(
        _ payload: [String: Any],
        eventID: String?,
        occurredAt: Date
    ) -> CodexLocalRolloutDecodedRecord? {
        guard let type = payload["type"] as? String else { return nil }

        switch type {
        case "item_started", "item_completed":
            guard let turnHash = activeTurnHash,
                  Self.hashedIdentifier(payload["turn_id"]) == turnHash,
                  Self.hashedIdentifier(payload["thread_id"]) == sessionHash,
                  let item = payload["item"] as? [String: Any],
                  item["type"] as? String == "ContextCompaction"
            else { return nil }
            return CodexLocalRolloutDecodedRecord(
                eventID: eventID,
                update: .activity(CodexActivityEvent(
                    event: type == "item_started" ? .preCompact : .postCompact,
                    sessionHash: sessionHash,
                    turnHash: turnHash,
                    workspaceName: workspaceName,
                    sessionKind: sessionKind,
                    source: .localRollout,
                    compactionItemHash: Self.hashedIdentifier(item["id"]),
                    occurredAt: occurredAt
                ))
            )

        case "task_started":
            guard let turnHash = Self.hashedIdentifier(
                payload["turn_id"]
            ) else {
                return nil
            }
            activeTurnHash = turnHash
            isMetadataRecoveredTurn = false
            pendingQuestionCalls.removeAll(); pendingAsyncQuestionCalls.removeAll()
            return CodexLocalRolloutDecodedRecord(
                eventID: eventID,
                update: .activity(
                    CodexActivityEvent(
                        event: .userPromptSubmit,
                        sessionHash: sessionHash,
                        turnHash: turnHash,
                        workspaceName: workspaceName,
                        sessionKind: sessionKind,
                        source: .localRollout,
                        occurredAt: occurredAt
                    )
                )
            )

        case "token_count":
            guard let turnHash = activeTurnHash,
                  let info = payload["info"] as? [String: Any],
                  let total = info["total_token_usage"]
                    as? [String: Any],
                  let last = info["last_token_usage"]
                    as? [String: Any],
                  let cumulative = CodexActivityNumeric.nonnegativeInteger(
                    total["total_tokens"]
                  ),
                  let lastReported = CodexActivityNumeric.nonnegativeInteger(
                    last["total_tokens"]
                  ),
                  cumulative >= lastReported
            else {
                return nil
            }
            return CodexLocalRolloutDecodedRecord(
                eventID: eventID,
                update: .tokenUsage(
                    CodexActivityTokenUsageUpdate(
                        sessionHash: sessionHash,
                        turnHash: turnHash,
                        cumulativeTotalTokens: cumulative,
                        lastReportedTotalTokens: lastReported,
                        occurredAt: occurredAt
                    )
                )
            )

        case "task_complete":
            guard let turnHash = Self.hashedIdentifier(
                payload["turn_id"]
            ), turnHash == activeTurnHash else {
                return nil
            }
            activeTurnHash = nil
            pendingQuestionCalls.removeAll(); pendingAsyncQuestionCalls.removeAll()
            return CodexLocalRolloutDecodedRecord(
                eventID: eventID,
                update: .activity(
                    CodexActivityEvent(
                        event: .stop,
                        sessionHash: sessionHash,
                        turnHash: turnHash,
                        workspaceName: workspaceName,
                        sessionKind: sessionKind,
                        source: .localRollout,
                        turnCompletionStatus: .completed,
                        occurredAt: occurredAt
                    )
                )
            )

        case "turn_aborted":
            guard let turnHash = activeTurnHash else { return nil }
            if let reportedTurn = Self.hashedIdentifier(payload["turn_id"]),
               reportedTurn != turnHash { return nil }
            activeTurnHash = nil
            pendingQuestionCalls.removeAll(); pendingAsyncQuestionCalls.removeAll()
            return CodexLocalRolloutDecodedRecord(
                eventID: eventID,
                update: .activity(
                    CodexActivityEvent(
                        event: .interrupt,
                        sessionHash: sessionHash,
                        turnHash: turnHash,
                        workspaceName: workspaceName,
                        sessionKind: sessionKind,
                        source: .localRollout,
                        turnCompletionStatus: .interrupted,
                        occurredAt: occurredAt
                    )
                )
            )

        default:
            return nil
        }
    }

    private mutating func decodeToolCall(
        _ payload: [String: Any],
        eventID: String?,
        occurredAt: Date
    ) -> CodexLocalRolloutDecodedRecord? {
        guard let turnHash = activeTurnHash, let itemType = payload["type"] as? String else { return nil }
        if ["function_call_output", "custom_tool_call_output"].contains(itemType),
           let callID = payload["call_id"] as? String,
           let index = pendingQuestionCalls.firstIndex(of: callID) {
            pendingQuestionCalls.remove(at: index)
            return .init(eventID: eventID, update: .activity(.init(
                event: .postToolUse, sessionHash: sessionHash, turnHash: turnHash,
                workspaceName: workspaceName, toolCategory: .localTool,
                sessionKind: sessionKind, source: .localRollout, waitReason: .userInput,
                toolCallHash: Self.hashedIdentifier(callID), toolName: "request_user_input", occurredAt: occurredAt)))
        }
        guard itemType == "function_call" || itemType == "custom_tool_call",
              let name = payload["name"] as? String,
              !name.isEmpty
        else {
            return nil
        }

        let inputMode = CodexUserInputMode.forToolName(name)
        let asksQuestion = inputMode != nil
        let asynchronousQuestion = inputMode == .asynchronous
        let callHash = Self.hashedIdentifier(payload["call_id"])
        if asksQuestion, let callID = payload["call_id"] as? String, !callID.isEmpty, callID.utf8.count <= 1024 {
            if asynchronousQuestion {
                pendingAsyncQuestionCalls.removeAll { $0 == callID }; pendingAsyncQuestionCalls.append(callID)
                if pendingAsyncQuestionCalls.count > 128 { pendingAsyncQuestionCalls.removeFirst() }
            } else {
                pendingQuestionCalls.removeAll { $0 == callID }; pendingQuestionCalls.append(callID)
                if pendingQuestionCalls.count > 128 { pendingQuestionCalls.removeFirst() }
            }
        }
        let planProgress = CodexLocalRolloutPlanParser.parse(
            toolName: name,
            arguments: payload["arguments"],
            input: payload["input"]
        )
        return CodexLocalRolloutDecodedRecord(
            eventID: eventID,
            update: .activity(
                CodexActivityEvent(
                    // Async launches present a question while the turn continues.
                    // Only the synchronous tool call itself proves a blocking wait.
                    event: asksQuestion && !asynchronousQuestion ? .permissionRequest : .preToolUse,
                    sessionHash: sessionHash,
                    turnHash: turnHash,
                    workspaceName: workspaceName,
                    toolCategory: CodexActivityPrivacy.toolCategory(
                        for: name
                    ),
                    planProgress: planProgress,
                    sessionKind: sessionKind,
                    source: .localRollout,
                    planSource: planProgress == nil
                        ? nil
                        : .localRollout,
                    waitReason: asksQuestion ? .userInput : nil,
                    toolCallHash: callHash,
                    toolName: String(name.prefix(256)),
                    occurredAt: occurredAt
                )
            )
        )
    }

    private static func hashedIdentifier(_ value: Any?) -> String? {
        guard let value = value as? String, !value.isEmpty else {
            return nil
        }
        return CodexActivityPrivacy.hashIdentifier(value)
    }

    private static func eventID(
        sessionHash: String,
        ordinal: Any?,
        recordType: String,
        payloadType: String?
    ) -> String? {
        guard let ordinal = CodexActivityNumeric.nonnegativeInteger(ordinal) else {
            return nil
        }
        return "rollout:\(sessionHash):\(ordinal):\(recordType):\(payloadType ?? "-")"
    }

}

struct CodexRolloutEnvelope {
    let line: Data
    let type: String
    let payload: [String: Any]
    let ordinal: Any?
    let timestamp: Date?

    init?(_ line: Data) {
        guard !line.isEmpty, line.count <= CodexLocalRolloutLineDecoder.maximumLineBytes,
              let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let type = object["type"] as? String, let payload = object["payload"] as? [String: Any] else { return nil }
        self.line = line; self.type = type; self.payload = payload
        ordinal = object["ordinal"]
        timestamp = LocalLogTimestamp.date(object["timestamp"])
    }
}

public enum CodexLocalActivityHealth: Sendable, Equatable {
    case disabled, checking, waitingForRecords, ready, receiving, unreadable, unsupported

    public var hasReadError: Bool { self == .unreadable || self == .unsupported }
}

public actor CodexLocalRolloutActivityClient {
    public struct Configuration: Sendable, Equatable {
        public let isEnabled: Bool
        public let codexHomeURL: URL
        public let pollIntervalSeconds: TimeInterval
        public let candidateRefreshSeconds: TimeInterval
        public let maximumCandidateCount: Int
        public let startupTailBytes: Int

        public init(
            isEnabled: Bool,
            codexHomeURL: URL,
            pollIntervalSeconds: TimeInterval = 0.25,
            candidateRefreshSeconds: TimeInterval = 1,
            maximumCandidateCount: Int = 24,
            startupTailBytes: Int = 16 * 1_048_576
        ) {
            self.isEnabled = isEnabled
            self.codexHomeURL = codexHomeURL.standardizedFileURL
            self.pollIntervalSeconds = max(pollIntervalSeconds, 0.1)
            self.candidateRefreshSeconds = max(
                candidateRefreshSeconds,
                pollIntervalSeconds
            )
            self.maximumCandidateCount = min(128, max(1, maximumCandidateCount))
            self.startupTailBytes = max(
                CodexLocalRolloutLineDecoder.maximumLineBytes,
                min(startupTailBytes, 16 * 1_048_576)
            )
        }

        public static func live(
            environment: [String: String] =
                ProcessInfo.processInfo.environment,
            fileManager: FileManager = .default
        ) -> Configuration {
            let home: URL
            if let configured = environment["CODEX_HOME"],
               !configured.isEmpty
            {
                home = URL(fileURLWithPath: configured)
            } else {
                home = fileManager.homeDirectoryForCurrentUser
                    .appendingPathComponent(".codex", isDirectory: true)
            }
            return Configuration(
                isEnabled:
                    environment["QUOTAVIEW_DISABLE_LOCAL_ROLLOUT"] != "1",
                codexHomeURL: home
            )
        }
    }

    /// Coverage diagnostics contain counts only, never thread IDs or log text.
    public struct MetadataReadSummary: Equatable, Sendable {
        public let status: CodexLocalExecutionMetadata.ReadResult.Status
        public let preferredCount: Int
        public let memoryCount: Int
        public let resolvedCount: Int
        public let failedCount: Int
    }

    private var metadataReadHandler: (@Sendable (MetadataReadSummary) async -> Void)?
    private var lastMetadataReadSummary: MetadataReadSummary?
    public func setExecutionMetadataReadHandler(_ handler: (@Sendable (MetadataReadSummary) async -> Void)?) {
        metadataReadHandler = handler
        lastMetadataReadSummary = nil
    }

    public typealias UpdateHandler = @Sendable (
        CodexLocalRolloutDecodedRecord,
        Bool
    ) async -> Void
    public typealias ConnectionStateHandler = @Sendable (
        CodexSharedAppServerConnectionState
    ) async -> Void
    public typealias HealthHandler = @Sendable (CodexLocalActivityHealth) async -> Void

    private typealias Candidate = CodexLocalRolloutDiscovery.Candidate

    private struct FileIdentity: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t

        init(_ stamp: LocalLogFileStamp) {
            device = stamp.device
            inode = stamp.inode
        }

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
        }

        init?(handle: FileHandle) {
            var info = stat()
            guard fstat(handle.fileDescriptor, &info) == 0 else { return nil }
            device = info.st_dev
            inode = info.st_ino
        }
    }

    private struct CheckedEOF: Sendable {
        let candidate: Candidate
        let stamp: LocalLogFileStamp
        let activeTurn: String?
    }

    private struct TailState: Sendable {
        var checkedEOF: CheckedEOF?
        let fileIdentity: FileIdentity
        let sessionHash: String
        var offset: UInt64
        var lines: LocalLogLines
        var decoder: CodexLocalRolloutLineDecoder
        var subagentIdentity: CodexActivitySubagentIdentity?
        var threadMetadata: CodexLocalRolloutThreadMetadata?
        var recoveryAttemptedTurnHash: String?
    }

    private var configuration: Configuration
    private let fileManager: FileManager
    private var publicContentHandler: (@Sendable (CodexLocalPublicContent) async -> Void)?
    public func setPublicContentHandler(_ handler: (@Sendable (CodexLocalPublicContent) async -> Void)?) { publicContentHandler = handler }
    private var updateHandler: UpdateHandler?
    private var connectionStateHandler: ConnectionStateHandler?
    private var healthHandler: HealthHandler?
    private var health: CodexLocalActivityHealth = .disabled
    private var startedAt = Date.distantFuture
    private var receivedActivity = false
    private var readFailed = false
    private var unsupportedMetadata = false
    private var discovery: CodexLocalRolloutDiscovery
    private var maintenanceTask: Task<Void, Never>?
    private enum WatchKind { case tail, directory, partialHeader }
    private var watches: [URL: (identity: FileIdentity, kind: WatchKind, source: DispatchSourceFileSystemObject)] = [:]
    private var changedDirectories = Set<URL>()
    private var changedFiles = Set<URL>()
    private var fullPollPending = false
    private var fileWakeTask: Task<Void, Never>?

    private var tailStates: [URL: TailState] = [:]
    private var candidates: [Candidate] = []
    private var lastCandidateRefresh = Date.distantPast
    private var executionMetadata: Set<CodexLocalExecutionMetadata.Identity> = []
    private var executionMetadataService: CodexLocalExecutionMetadata.Service
    private var preferredExecutions: (@Sendable () async -> [CodexLocalExecutionMetadata.Execution])?
    private var activeExecutionProvider: (@Sendable () async -> [CodexLocalExecutionMetadata.Execution])?
    private var activeExecutionTurns: [String: String] = [:]

    /// The owner supplies only currently admitted user/subagent executions in
    /// this root/generation. Historical or unknown turns must not be returned.
    public func setActiveExecutionProvider(_ provider: (@Sendable () async -> [CodexLocalExecutionMetadata.Execution])?) {
        activeExecutionProvider = provider
        activeExecutionTurns.removeAll()
    }

    public func setExecutionMetadataService(_ service: CodexLocalExecutionMetadata.Service,
        preferredExecutions: (@Sendable () async -> [CodexLocalExecutionMetadata.Execution])? = nil) {
        executionMetadataService = service
        self.preferredExecutions = preferredExecutions
        executionMetadata.removeAll()
        lastCandidateRefresh = .distantPast
    }
    private var isStarted = false
    private var generation: UInt64 = 0
    private var pollingGeneration: UInt64?
    private var connectionState:
        CodexSharedAppServerConnectionState = .disabled

    public init(
        configuration: Configuration = .live(),
        fileManager: FileManager = .default
    ) {
        self.configuration = configuration
        self.fileManager = fileManager
        executionMetadataService = .init(codexHome: configuration.codexHomeURL)
        discovery = CodexLocalRolloutDiscovery(codexHomeURL: configuration.codexHomeURL,
            maximumCandidateCount: configuration.maximumCandidateCount, fileManager: fileManager)
    }

    public func start(
        handler: @escaping UpdateHandler,
        connectionStateHandler: @escaping ConnectionStateHandler,
        healthHandler: HealthHandler? = nil
    ) async {
        updateHandler = handler
        self.connectionStateHandler = connectionStateHandler
        self.healthHandler = healthHandler
        guard configuration.isEnabled else {
            await publishHealth(.disabled, force: true)
            await publishConnectionState(.disabled)
            return
        }
        guard !isStarted else {
            let run = generation
            await connectionStateHandler(connectionState)
            guard isStarted, generation == run else { return }
            await publishHealth(health, force: true)
            return
        }
        isStarted = true
        startedAt = Date()
        generation &+= 1
        let run = generation
        await publishConnectionState(.discovering)
        guard isStarted, generation == run else { return }
        await publishHealth(.checking)
        guard isStarted, generation == run else { return }
        let client = self
        maintenanceTask = Task(priority: .utility) {
            await client.runMaintenanceLoop(generation: run)
        }
    }

    public func stop() async {
        isStarted = false
        generation &+= 1
        lastCandidateRefresh = .distantPast
        maintenanceTask?.cancel()
        maintenanceTask = nil
        fileWakeTask?.cancel()
        fileWakeTask = nil
        changedFiles.removeAll()
        changedDirectories.removeAll()
        fullPollPending = false
        for watch in watches.values { watch.source.cancel() }
        watches.removeAll()
        let callback = healthHandler
        updateHandler = nil
        publicContentHandler = nil
        connectionStateHandler = nil
        healthHandler = nil
        receivedActivity = false
        discovery.reset()
        executionMetadata.removeAll()
        activeExecutionProvider = nil
        activeExecutionTurns.removeAll()
        metadataReadHandler = nil
        lastMetadataReadSummary = nil
        tailStates.removeAll()
        candidates.removeAll()
        health = .disabled
        connectionState = .disabled
        let stoppedGeneration = generation
        await executionMetadataService.close()
        guard generation == stoppedGeneration else { return }
        await callback?(.disabled)
    }

    func pollOnceForTesting() async {
        await pollOnce(now: Date())
    }

    /// Recheck preserves live cursors and task state; it never touches Codex configuration.
    public func recheck() async {
        guard isStarted, configuration.isEnabled else {
            await publishHealth(.disabled, force: true)
            return
        }
        lastCandidateRefresh = .distantPast
        discovery.recheck()
        let run = generation
        await publishHealth(.checking)
        guard isStarted, generation == run, !Task.isCancelled else { return }
        await pollOnce(now: Date())
    }

    @discardableResult
    public func setDataDirectory(_ url: URL) -> Bool {
        guard !isStarted else { return false }
        configuration = .init(isEnabled: configuration.isEnabled, codexHomeURL: url,
                              pollIntervalSeconds: configuration.pollIntervalSeconds,
                              candidateRefreshSeconds: configuration.candidateRefreshSeconds,
                              maximumCandidateCount: configuration.maximumCandidateCount,
                              startupTailBytes: configuration.startupTailBytes)
        executionMetadataService = .init(codexHome: url)
        executionMetadata.removeAll()
        activeExecutionTurns.removeAll()
        discovery = CodexLocalRolloutDiscovery(codexHomeURL: url,
            maximumCandidateCount: configuration.maximumCandidateCount, fileManager: fileManager)
        return true
    }

    private func runMaintenanceLoop(generation run: UInt64) async {
        while isStarted, generation == run, !Task.isCancelled {
            await pollOnce(now: Date())
            do {
                try await Task.sleep(
                    nanoseconds: UInt64(
                        configuration.pollIntervalSeconds
                            * 1_000_000_000
                    )
                )
            } catch {
                return
            }
        }
    }

    // Watch this day's directory and its ancestors before scanning. A new day, month or
    // year can then create its entire subtree between any two maintenance polls.
    private func watchDirectories(days: Set<URL>, generation run: UInt64) -> Set<URL> {
        let root = discovery.sessionsURL
        var targets: Set<URL> = [root]
        for day in days {
            let month = day.deletingLastPathComponent()
            targets.formUnion([day, month, month.deletingLastPathComponent()])
        }
        let rootPath = discovery.resolvedSessionsPrefix()
        if !fileManager.fileExists(atPath: root.path) { targets.insert(configuration.codexHomeURL) }
        var observed = Set<URL>()
        for url in targets {
            var info = stat()
            // The configured sessions root may itself be an alias. Keep the logical
            // watch key for discovery and open the verified physical directory.
            let target = url == root ? url.resolvingSymlinksInPath() : url
            guard lstat(target.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { continue }
            if url != configuration.codexHomeURL, url != root {
                guard let rootPath, let path = CodexLocalRolloutDiscovery.resolvedDirectoryPath(url.path),
                      path.hasPrefix(rootPath) else { continue }
            }
            watch(url, identity: FileIdentity(info), kind: .directory, generation: run, openAt: target)
            observed.insert(url)
        }
        return observed
    }

    @discardableResult
    private func watch(_ file: URL, identity: FileIdentity, kind: WatchKind = .tail, generation run: UInt64, openAt target: URL? = nil) -> Bool {
        if let watch = watches[file], watch.identity == identity, watch.kind == kind { return false }
        watches.removeValue(forKey: file)?.source.cancel()
        let fd = Darwin.open((target ?? file).path, O_EVTONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return false }
        var info = stat()
        let expectedType = kind == .directory ? S_IFDIR : S_IFREG
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == expectedType, FileIdentity(info) == identity else {
            Darwin.close(fd)
            return false
        }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .delete, .revoke], queue: .global(qos: .utility))
        let queued = OSAllocatedUnfairLock(initialState: false)
        source.setEventHandler { [weak self] in
            let shouldWake = queued.withLock { pending in
                if pending { return false }
                pending = true
                return true
            }
            if shouldWake {
                Task { await self?.fileChanged(file, identity: identity, generation: run, queued: queued) }
            }
        }
        source.setCancelHandler { Darwin.close(fd) }
        watches[file] = (identity, kind, source)
        source.resume()
        return true
    }

    private func fileChanged(_ file: URL, identity: FileIdentity, generation run: UInt64,
                             queued: OSAllocatedUnfairLock<Bool>) async {
        queued.withLock { $0 = false }
        guard isStarted, generation == run, let watch = watches[file], watch.identity == identity else { return }
        switch watch.kind {
        case .tail:
            changedFiles.insert(file)
        case .directory, .partialHeader:
            if file == configuration.codexHomeURL, !fileManager.fileExists(atPath: discovery.sessionsURL.path) { return }
            changedDirectories.insert(watch.kind == .directory ? file : file.deletingLastPathComponent())
            fullPollPending = true
        }
        if pollingGeneration == nil, fileWakeTask == nil { await flushFileChanges(generation: run) }
    }

    private func scheduleFileRefresh() {
        guard isStarted, pollingGeneration == nil, fileWakeTask == nil, fullPollPending || !changedFiles.isEmpty else { return }
        let run = generation
        fileWakeTask = Task(priority: .utility) { [weak self] in await self?.flushFileChanges(generation: run) }
    }

    private func flushFileChanges(generation run: UInt64) async {
        guard isStarted, generation == run else { return }
        fileWakeTask = nil
        guard pollingGeneration == nil, fullPollPending || !changedFiles.isEmpty else { return }
        let files = changedFiles
        changedFiles.removeAll(keepingCapacity: true)
        await pollOnce(now: Date(), changed: fullPollPending ? nil : files)
    }

    private func pollOnce(now: Date, changed: Set<URL>? = nil) async {
        let run = generation
        guard isStarted else { return }
        if pollingGeneration == run {
            // A busy tail must not starve the periodic scan of other conversations.
            if changed == nil { fullPollPending = true }
            return
        }
        if changed == nil {
            fullPollPending = false
            changedFiles.removeAll(keepingCapacity: true)
        }
        pollingGeneration = run
        defer {
            if pollingGeneration == run {
                pollingGeneration = nil
                scheduleFileRefresh()
            }
        }
        let scheduled = now.timeIntervalSince(lastCandidateRefresh) >= configuration.candidateRefreshSeconds
        if changed == nil, scheduled || !changedDirectories.isEmpty {
            let directories = changedDirectories
            changedDirectories.removeAll(keepingCapacity: true)
            let preferred = await preferredExecutions?() ?? []
            guard isStarted, generation == run, !Task.isCancelled else { return }
            let service = executionMetadataService
            // The log database and rollout directories are independent sources. Join
            // their reads before publishing any classification or replaying a tail.
            async let metadata = service.read(preferred: preferred, now: now)
            let days = discovery.recentDayDirectories(at: now)
            let observed = watchDirectories(days: days, generation: run)
            candidates = discovery.recentCandidates(changedDirectories: directories, days: days, scanHistory: scheduled,
                observedFiles: Set(tailStates.keys))
            for (file, stamp) in discovery.partialHeaders {
                if watch(file, identity: FileIdentity(stamp), kind: .partialHeader, generation: run),
                   LocalLogFileStamp(file) != stamp {
                    // The writer completed the header between its read and watch registration.
                    changedDirectories.insert(file.deletingLastPathComponent())
                    fullPollPending = true
                }
            }
            // A scan of one changed folder cannot establish recovery in other folders.
            readFailed = discovery.readFailed || (!scheduled && readFailed)
            unsupportedMetadata = discovery.unsupportedMetadata || (!scheduled && unsupportedMetadata)
            if scheduled { lastCandidateRefresh = now }
            let result = await metadata
            guard isStarted, generation == run, !Task.isCancelled else { return }
            let summary = MetadataReadSummary(status: result.status, preferredCount: preferred.count,
                memoryCount: result.identities.count, resolvedCount: result.resolvedSessions.count,
                failedCount: result.failedSessions.count)
            if summary != lastMetadataReadSummary {
                lastMetadataReadSummary = summary
                await metadataReadHandler?(summary)
                guard isStarted, generation == run, !Task.isCancelled else { return }
            }
            let identities = Set(result.identities)
            let changed = identities.subtracting(executionMetadata)
            executionMetadata = executionMetadata.filter { !result.resolvedSessions.contains($0.sessionHash) }
            executionMetadata.formUnion(identities)
            if executionMetadata.count > 128 {
                let wanted = Set(preferred.map(\.sessionHash))
                executionMetadata = Set(executionMetadata.sorted {
                    wanted.contains($0.sessionHash) && !wanted.contains($1.sessionHash)
                }.prefix(128))
            }
            for identity in changed {
                guard isStarted, generation == run, !Task.isCancelled else { return }
                await updateHandler?(.init(eventID: nil, update: .sessionMetadata,
                    threadIdentity: .init(threadID: identity.threadID, sessionHash: identity.sessionHash,
                        sessionKind: .memoryConsolidation, executionTurnHash: identity.turnHash)), false)
            }
            let reclassified = discovery.excludedIdentities.compactMap { file, identity in
                tailStates[file]?.sessionHash == identity.sessionHash ? identity : nil
            }
            let retained = Set(candidates.map(\.fileURL))
            tailStates = tailStates.filter { retained.contains($0.key) }
            for path in watches.keys where !retained.contains(path) && !observed.contains(path) && discovery.partialHeaders[path] == nil {
                watches.removeValue(forKey: path)?.source.cancel()
                changedFiles.remove(path)
            }
            for identity in reclassified {
                guard isStarted, generation == run, !Task.isCancelled else { return }
                await updateHandler?(.init(eventID: nil, update: .sessionMetadata, threadIdentity: identity), false)
            }
        }

        let active = await activeExecutionProvider?() ?? []
        guard isStarted, generation == run, !Task.isCancelled else { return }
        activeExecutionTurns = Dictionary(active.prefix(128).compactMap { identity in
            identity.turnHash.map { (identity.sessionHash, $0) }
        }, uniquingKeysWith: { first, _ in first })
        for candidate in pendingCandidates(changed: changed) {
            guard isStarted, generation == run, !Task.isCancelled else { return }
            await consume(candidate: candidate, generation: run)
        }
        guard isStarted, generation == run else { return }
        let next: CodexLocalActivityHealth = readFailed ? .unreadable
            : !tailStates.isEmpty ? (receivedActivity ? .receiving : .ready)
            : unsupportedMetadata ? .unsupported : .waitingForRecords
        await publishHealth(next)
        guard isStarted, generation == run else { return }
        await publishConnectionState(next == .ready || next == .receiving ? .connected : .discovering)
    }

    /// Skip an EOF only if the file, its classification/display metadata and its
    /// active execution are all unchanged. Resolve the root for this synchronous
    /// check only. Any candidate that needs work is revalidated before reading.
    private func pendingCandidates(changed: Set<URL>?) -> [Candidate] {
        if let changed { return candidates.filter { changed.contains($0.fileURL) } }
        lazy var root = discovery.resolvedSessionsPrefix()
        return candidates.filter { candidate in
            guard let eof = tailStates[candidate.fileURL]?.checkedEOF,
                  eof.activeTurn == activeExecutionTurns[candidate.sessionHash],
                  eof.candidate == candidate else { return true }
            return CodexLocalRolloutDiscovery.rolloutStamp(candidate.fileURL, rootPath: root) != eof.stamp
        }
    }

    private func consume(candidate: Candidate, generation run: UInt64) async {
        let root = discovery.sessionsURL
        guard let stamp = CodexLocalRolloutDiscovery.rolloutStamp(candidate.fileURL, sessionsURL: root) else {
            tailStates.removeValue(forKey: candidate.fileURL)
            watches.removeValue(forKey: candidate.fileURL)?.source.cancel()
            return
        }
        guard var state = tailStates[candidate.fileURL] else {
            await bootstrap(candidate: candidate, generation: run)
            return
        }
        state.checkedEOF = nil

        if stamp.size < state.offset || FileIdentity(stamp) != state.fileIdentity
            || state.sessionHash != candidate.sessionHash {
            tailStates.removeValue(forKey: candidate.fileURL)
            await bootstrap(candidate: candidate, generation: run)
            return
        }
        guard let metadata = discovery.sessionMetadata(from: candidate.fileURL, stamp: stamp),
              metadata.threadID == candidate.threadID, metadata.sessionHash == candidate.sessionHash,
              metadata.kind == candidate.metadataKind else {
            tailStates.removeValue(forKey: candidate.fileURL); lastCandidateRefresh = .distantPast
            return
        }
        let activeTurn = activeExecutionTurns[candidate.sessionHash]
        let recoveryTurn = [CodexActivitySessionKind.user, .subagent].contains(candidate.sessionKind) ? activeTurn : nil
        if state.decoder.isMetadataRecoveredTurn, recoveryTurn == nil { state.recoveryAttemptedTurnHash = nil }
        state.decoder.restrictMetadataRecovery(to: recoveryTurn)
        if let recoveryTurn, state.decoder.activeTurnHash != recoveryTurn,
           state.recoveryAttemptedTurnHash != recoveryTurn {
            await bootstrap(candidate: candidate, generation: run)
            return
        }
        let previousKind = state.decoder.sessionKind
        let previousChild = state.subagentIdentity
        let previousMetadata = state.threadMetadata
        state.decoder.refineSessionKind(candidate.sessionKind)
        state.subagentIdentity = metadata.subagentIdentity?.withTitle(candidate.title)
        state.threadMetadata = candidate.threadMetadata
        if state.decoder.sessionKind != previousKind || state.subagentIdentity != previousChild
            || state.threadMetadata != previousMetadata {
            // Classification can arrive after the last rollout append. Publish
            // metadata alone and retain the original decoder/turn/cursor.
            tailStates[candidate.fileURL] = state
            await updateHandler?(.init(eventID: nil, update: .sessionMetadata,
                threadIdentity: .init(threadID: candidate.threadID, sessionHash: candidate.sessionHash,
                                      sessionKind: state.decoder.sessionKind,
                                      subagentIdentity: state.subagentIdentity,
                                      threadMetadata: state.threadMetadata)), false)
            guard isStarted, generation == run, !Task.isCancelled,
                  tailStates[candidate.fileURL]?.offset == state.offset else { return }
        }
        if state.subagentIdentity != previousChild {
            await publishSubagentTitle(state.subagentIdentity, turnHash: state.decoder.activeTurnHash, generation: run)
            guard isStarted, generation == run, !Task.isCancelled else { return }
        }
        if stamp.size == state.offset {
            state.checkedEOF = CheckedEOF(candidate: candidate, stamp: stamp, activeTurn: activeTurn)
        }
        tailStates[candidate.fileURL] = state
        guard stamp.size > state.offset else { return }
        guard let handle = try? FileHandle(forReadingFrom: candidate.fileURL)
        else {
            readFailed = true
            return
        }
        defer { try? handle.close() }
        guard FileIdentity(handle: handle) == state.fileIdentity else {
            tailStates.removeValue(forKey: candidate.fileURL)
            await bootstrap(candidate: candidate, generation: run)
            return
        }
        do {
            try handle.seek(toOffset: state.offset)
            let data = try handle.read(upToCount: 1_048_576) ?? Data()
            state.offset = try handle.offset()
            if !data.isEmpty, state.offset < stamp.size { changedFiles.insert(candidate.fileURL) }
            var records: [(CodexLocalRolloutDecodedRecord?, CodexLocalPublicContent?)] = []
            var decoder = state.decoder
            let sessionHash = state.sessionHash
            state.lines.consume(data) { line in
                guard let envelope = CodexRolloutEnvelope(line) else { return }
                let record = decoder.decode(envelope)
                let content = publicContentHandler == nil ? nil : CodexLocalPublicContent.project(envelope, sessionHash: sessionHash, activeTurnHash: decoder.activeTurnHash, asynchronousQuestionCallIDs: decoder.asynchronousQuestionCallIDs)?.content
                if record != nil || content != nil { records.append((record, content)) }
            }
            state.decoder = decoder
            // Commit the cursor before any reentrant callback can stop/restart us.
            tailStates[candidate.fileURL] = state
            for (record, content) in records {
                guard isStarted, generation == run, !Task.isCancelled else { return }
                if let record {
                    receivedActivity = true
                    await updateHandler?(.init(eventID: record.eventID, update: record.update,
                        requiresLiveConfirmation: record.requiresLiveConfirmation,
                        threadIdentity: .init(threadID: candidate.threadID, sessionHash: candidate.sessionHash, sessionKind: candidate.sessionKind,
                                              subagentIdentity: state.subagentIdentity,
                                              threadMetadata: state.threadMetadata)), false)
                }
                guard isStarted, generation == run else { return }
                if let content { await publicContentHandler?(content) }
            }
        } catch {
            readFailed = true
            return
        }
    }

    private func bootstrap(candidate: Candidate, generation run: UInt64) async {
        guard let handle = try? FileHandle(forReadingFrom: candidate.fileURL)
        else {
            readFailed = true
            return
        }
        defer { try? handle.close() }

        do {
            guard let fileIdentity = FileIdentity(handle: handle),
                  let metadata = discovery.sessionMetadata(from: candidate.fileURL),
                  metadata.sessionHash == candidate.sessionHash, metadata.threadID == candidate.threadID,
                  metadata.kind == candidate.metadataKind else {
                lastCandidateRefresh = .distantPast
                return
            }
            watch(candidate.fileURL, identity: fileIdentity, generation: run)
            let size = try handle.seekToEnd()
            let start = size > UInt64(configuration.startupTailBytes)
                ? size - UInt64(configuration.startupTailBytes)
                : 0
            try handle.seek(toOffset: start > 0 ? start - 1 : 0)
            let beginsInRecord = start > 0 ? try handle.read(upToCount: 1)?.first != 0x0A : false
            let data = try handle.read(upToCount: Int(size - start)) ?? Data()
            let actualOffset = try handle.offset()
            var lines = LocalLogLines(limit: CodexLocalRolloutLineDecoder.maximumLineBytes, discardingFirst: beginsInRecord)

            let recoveryTurn = [CodexActivitySessionKind.user, .subagent].contains(candidate.sessionKind)
                ? activeExecutionTurns[candidate.sessionHash] : nil
            var decoder = CodexLocalRolloutLineDecoder(
                sessionHash: candidate.sessionHash,
                workspaceName: candidate.workspaceName,
                sessionKind: candidate.sessionKind,
                metadataRecoveryTurnHash: recoveryTurn
            )
            var recoveryTokens: [CodexActivityTokenUsageUpdate] = []
            var replay = BootstrapReplay()
            var freshStart = false
            var publicReplay = CodexLocalPublicReplayBuffer()
            var latestPublicMetadata: CodexLocalPublicContent?
            lines.consume(data) { line in
                guard let envelope = CodexRolloutEnvelope(line) else { return }
                let decoded = decoder.decode(envelope)
                publicReplay.selectTurn(decoder.activeTurnHash)
                if let projection = publicContentHandler == nil ? nil : CodexLocalPublicContent.project(envelope, sessionHash: candidate.sessionHash, activeTurnHash: decoder.activeTurnHash, asynchronousQuestionCallIDs: decoder.asynchronousQuestionCallIDs) {
                    if projection.type == "metadata" {
                        // Model/effort must survive a busy turn's 200-output
                        // replay cap without retaining additional user content.
                        latestPublicMetadata = projection.content
                    } else {
                        publicReplay.append(projection.content, isAssistantMessage: projection.type == "message",
                                            isAcceptedReply: projection.type == "questionReply")
                    }
                }
                guard let record = decoded else { return }
                if case .tokenUsage(let usage) = record.update, decoder.isMetadataRecoveredTurn {
                    recoveryTokens.append(usage)
                    if recoveryTokens.count > 256 { recoveryTokens.removeFirst() }
                }
                if case .activity(let event) = record.update, event.event == .userPromptSubmit {
                    // Do not use the decoder's missing-timestamp fallback as live evidence.
                    let now = Date()
                    freshStart = envelope.timestamp.map { $0 >= startedAt && $0 >= now.addingTimeInterval(-5)
                        && $0 <= now.addingTimeInterval(2) } ?? false
                }
                replay.record(record)
            }
            let child = metadata.subagentIdentity?.withTitle(candidate.title)
            tailStates[candidate.fileURL] = TailState(
                fileIdentity: fileIdentity, sessionHash: candidate.sessionHash,
                offset: actualOffset, lines: lines, decoder: decoder, subagentIdentity: child,
                threadMetadata: candidate.threadMetadata, recoveryAttemptedTurnHash: recoveryTurn
            )
            if child != nil || candidate.threadMetadata != nil {
                await updateHandler?(.init(eventID: nil, update: .sessionMetadata,
                    threadIdentity: .init(threadID: candidate.threadID, sessionHash: candidate.sessionHash,
                        sessionKind: candidate.sessionKind, subagentIdentity: child,
                        threadMetadata: candidate.threadMetadata)), true)
                guard isStarted, generation == run, !Task.isCancelled else { return }
            }
            if replay.isActive, !decoder.isMetadataRecoveredTurn {
                if freshStart { receivedActivity = true }
                for record in replay.records {
                    guard isStarted, generation == run, !Task.isCancelled else { return }
                    await updateHandler?(.init(eventID: record.eventID, update: record.update,
                                              requiresLiveConfirmation: !freshStart,
                                              threadIdentity: .init(threadID: candidate.threadID, sessionHash: candidate.sessionHash, sessionKind: candidate.sessionKind,
                                                                    subagentIdentity: child,
                                                                    threadMetadata: candidate.threadMetadata)), true)
                }
                await publishSubagentTitle(child, turnHash: decoder.activeTurnHash, generation: run)
                guard isStarted, generation == run, !Task.isCancelled else { return }
                if let content = latestPublicMetadata, content.turnHash == decoder.activeTurnHash {
                    await publicContentHandler?(content)
                }
                for content in publicReplay.contentsForDelivery {
                    guard isStarted, generation == run else { return }
                    await publicContentHandler?(content)
                }
            } else if decoder.isMetadataRecoveredTurn, let turn = decoder.activeTurnHash, turn == recoveryTurn {
                // Repair presentation for an already-live execution. Neither
                // lifecycle events nor old questions gain authority from disk.
                let currentTokens = recoveryTokens.filter { $0.turnHash == turn }
                if !currentTokens.isEmpty {
                    await updateHandler?(.init(eventID: nil, update: .tokenUsageReplay(currentTokens),
                        requiresLiveConfirmation: true,
                        threadIdentity: .init(threadID: candidate.threadID, sessionHash: candidate.sessionHash,
                            sessionKind: candidate.sessionKind, threadMetadata: candidate.threadMetadata)), true)
                }
                guard isStarted, generation == run, !Task.isCancelled else { return }
                if let content = latestPublicMetadata, content.turnHash == turn {
                    await publicContentHandler?(content)
                }
                let currentContent = publicReplay.contents.filter { $0.turnHash == turn }
                let observedToolIDs = Set(currentContent.compactMap { content -> String? in
                    guard let fields = (try? JSONSerialization.jsonObject(with: content.data)) as? [String: Any],
                          fields["type"] as? String == "tool", let name = fields["name"] as? String,
                          !CodexLocalQuestionContent.isQuestionTool(name) else { return nil }
                    return fields["id"] as? String
                })
                for content in currentContent {
                    guard isStarted, generation == run, !Task.isCancelled else { return }
                    guard var fields = (try? JSONSerialization.jsonObject(with: content.data)) as? [String: Any],
                          let type = fields["type"] as? String else { continue }
                    let ordinaryTool = type == "tool"
                        && (fields["id"] as? String).map(observedToolIDs.contains) == true
                    let ordinaryOutput = type == "output"
                        && (fields["id"] as? String).map(observedToolIDs.contains) == true
                    guard type == "message" || ordinaryTool || ordinaryOutput else { continue }
                    // Consumers restore public text only. An observed old tool
                    // is not evidence that it is still running or awaiting input.
                    fields["presentationRecovery"] = true
                    guard let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) else { continue }
                    await publicContentHandler?(.init(sessionHash: content.sessionHash, turnHash: content.turnHash,
                        data: data, occurredAt: content.occurredAt))
                }
            }
        } catch {
            readFailed = true
            return
        }
    }

    private func publishSubagentTitle(_ child: CodexActivitySubagentIdentity?, turnHash: String?, generation run: UInt64) async {
        guard isStarted, generation == run, let child, let turnHash, let title = child.title,
              let data = try? JSONSerialization.data(withJSONObject: ["type": "metadata", "title": title]) else { return }
        await publicContentHandler?(.init(sessionHash: child.sessionHash, turnHash: turnHash, data: data, occurredAt: Date()))
    }

    private func publishHealth(_ value: CodexLocalActivityHealth, force: Bool = false) async {
        guard force || health != value else { return }
        health = value
        await healthHandler?(value)
    }

    private func publishConnectionState(
        _ state: CodexSharedAppServerConnectionState
    ) async {
        guard connectionState != state else { return }
        connectionState = state
        await connectionStateHandler?(state)
    }
}

/// One recent assistant progress record shares the existing content budget with
/// tools/outputs. Keeping this slot prevents a busy tool stream from erasing the
/// public progress summary, without retaining a second unbounded text buffer.
struct CodexLocalPublicReplayBuffer {
    static let maximumCount = 200
    static let maximumBytes = 2_097_152
    private(set) var contents: [CodexLocalPublicContent] = []
    private(set) var byteCount = 0
    private var currentTurn: String?
    private var protectedMessageIndex: Int?

    private var containsReplies = false

    /// A single startup read can contain both a question and its accepted reply.
    /// Deliver the receipt, but never publish a transient form for that pair.
    var contentsForDelivery: [CodexLocalPublicContent] {
        guard containsReplies else { return contents }
        var answers: [String: Set<String>] = [:]
        return contents.reversed().map { content in
            guard let fields = try? JSONSerialization.jsonObject(with: content.data) as? [String: Any] else { return content }
            let scope = content.sessionHash + ":" + content.turnHash
            switch fields["type"] as? String {
            case "questionReply":
                for proof in fields["replies"] as? [[String: String]] ?? [] {
                    if let id = proof["questionItemHash"], let title = proof["questionHash"] {
                        answers[scope, default: []].insert(id + ":" + title)
                    }
                }
            case "questionRequest":
                guard let answered = answers[scope], fields["asynchronous"] as? Bool == true,
                      let call = fields["id"] as? String, let questions = fields["questions"] as? [[String: Any]],
                      !questions.isEmpty else { return content }
                var matched: [[String: String]] = []
                for (index, question) in questions.enumerated() {
                    guard let id = CodexLocalAsyncReplyContent.identityHash(source: call, index: index),
                          let title = question["question"] as? String else { return content }
                    let questionHash = CodexActivityPrivacy.hashIdentifier(title)
                    guard answered.contains(id + ":" + questionHash) else { return content }
                    matched.append(["questionItemHash": id, "questionHash": questionHash])
                }
                // The original and every matching later receipt are both in this
                // bounded replay. An owner snapshot may still arrive after them.
                let receipt: [String: Any] = ["type": "questionReply", "verifiedReplay": true, "replies": matched]
                guard let data = try? JSONSerialization.data(withJSONObject: receipt) else { return content }
                return .init(sessionHash: content.sessionHash, turnHash: content.turnHash, data: data, occurredAt: content.occurredAt)
            default: break
            }
            return content
        }.reversed()
    }

    mutating func selectTurn(_ turn: String?) {
        if currentTurn != turn { protectedMessageIndex = nil }
        currentTurn = turn
    }

    mutating func append(_ content: CodexLocalPublicContent, isAssistantMessage: Bool, isAcceptedReply: Bool = false) {
        if isAcceptedReply { containsReplies = true }
        selectTurn(content.turnHash)
        contents.append(content)
        byteCount += content.data.count
        if isAssistantMessage { protectedMessageIndex = contents.count - 1 }
        while contents.count > Self.maximumCount || byteCount > Self.maximumBytes {
            // Prefer the oldest ordinary record; a sole oversized message is
            // still removed, so the same hard byte/count bounds always apply.
            let removedIndex = protectedMessageIndex == 0 && contents.count > 1 ? 1 : 0
            byteCount -= contents.remove(at: removedIndex).data.count
            if let protected = protectedMessageIndex {
                protectedMessageIndex = protected == removedIndex ? nil
                    : protected > removedIndex ? protected - 1 : protected
            }
        }
    }
}

private struct BootstrapReplay {
    private var start: CodexLocalRolloutDecodedRecord?
    private var plan: CodexLocalRolloutDecodedRecord?
    private var compaction: CodexLocalRolloutDecodedRecord?
    private var legacyTokens: [CodexActivityTokenUsageUpdate] = []
    private var directTokens: CodexLocalRolloutDecodedRecord?
    private(set) var isActive = false

    mutating func record(_ record: CodexLocalRolloutDecodedRecord) {
        switch record.update {
        case .tokenUsageReplay, .sessionMetadata:
            break // Neither metadata nor a recovery batch invents a lifecycle start.
        case .activity(let event):
            switch event.event {
            case .userPromptSubmit:
                self = BootstrapReplay()
                start = record
                isActive = true
            case .stop, .interrupt, .sessionEnd:
                self = BootstrapReplay()
            case .preCompact, .postCompact:
                if isActive { compaction = record }
            case .preToolUse:
                if isActive {
                    compaction = nil
                    if event.planProgress != nil { plan = record }
                }
            default:
                break
            }
        case .tokenUsage(let update):
            if isActive {
                if let total = update.directTurnTotalTokens {
                    if case .tokenUsage(let previous) = directTokens?.update,
                       let previousTotal = previous.directTurnTotalTokens,
                       previousTotal > total { break }
                    directTokens = record
                } else {
                    legacyTokens.append(update)
                }
            }
        }
    }

    var records: [CodexLocalRolloutDecodedRecord] {
        // Usage and activity are independent streams. Preserve direct usage
        // even when the final record is a legacy rebroadcast without ordinal.
        var result = [start, plan, compaction].compactMap { $0 }
        var usage = legacyTokens
        if case .tokenUsage(let direct) = directTokens?.update { usage.append(direct) }
        // Preserve every numeric segment, but publish only the recovered total.
        if !usage.isEmpty {
            result.append(.init(eventID: nil, update: .tokenUsageReplay(usage)))
        }
        return result
    }
}

private enum CodexLocalRolloutPlanParser {
    private static let wrappedToolNames: Set<String> = [
        "exec", "functions.exec", "functions__exec"
    ]

    static func parse(
        toolName: String,
        arguments: Any?,
        input: Any?
    ) -> CodexActivityPlanProgress? {
        if toolName == "update_plan" {
            return direct(arguments ?? input)
        }
        guard wrappedToolNames.contains(toolName),
              let source = input as? String,
              source.utf8.count
                <= CodexLocalRolloutLineDecoder.maximumLineBytes
        else {
            return nil
        }
        return LoosePlanScanner(source: source).lastPlan()
    }

    private static func direct(_ value: Any?) -> CodexActivityPlanProgress? {
        let object: [String: Any]?
        if let value = value as? [String: Any] {
            object = value
        } else if let value = value as? String,
                  let data = value.data(using: .utf8),
                  data.count <= CodexLocalRolloutLineDecoder.maximumLineBytes
        {
            object = (try? JSONSerialization.jsonObject(with: data))
                as? [String: Any]
        } else {
            object = nil
        }
        guard let plan = object?["plan"] as? [[String: Any]],
              (1...CodexActivityPlanProgress.maximumStepCount)
                .contains(plan.count)
        else {
            return nil
        }
        var counts = PlanCounts()
        for item in plan {
            guard let status = item["status"] as? String,
                  counts.record(status)
            else {
                return nil
            }
        }
        return counts.progress
    }
}

private struct PlanCounts {
    var completed = 0
    var inProgress = 0
    var pending = 0

    mutating func record(_ status: String) -> Bool {
        switch status {
        case "completed": completed += 1
        case "in_progress", "inProgress": inProgress += 1
        case "pending": pending += 1
        default: return false
        }
        return true
    }

    var progress: CodexActivityPlanProgress {
        CodexActivityPlanProgress(
            completedSteps: completed,
            inProgressSteps: inProgress,
            pendingSteps: pending
        )
    }
}

private struct LoosePlanScanner {
    private let bytes: [UInt8]

    init(source: String) {
        bytes = Array(source.utf8)
    }

    func lastPlan() -> CodexActivityPlanProgress? {
        var result: CodexActivityPlanProgress?
        var index = 0
        while index < bytes.count {
            if let end = triviaOrLiteralEnd(at: index) {
                index = end
                continue
            }
            guard let argument = updatePlanArgument(at: index) else {
                index += 1
                continue
            }
            if let planRange = planArrayRange(in: argument),
               let progress = countPlan(in: planRange)
            {
                result = progress
            }
            index = max(argument.upperBound, index + 1)
        }
        return result
    }

    private func updatePlanArgument(at start: Int) -> Range<Int>? {
        guard matches("tools", at: start) else { return nil }
        var cursor = start + 5
        skipTrivia(&cursor)
        guard consume(46, &cursor) else { return nil }
        skipTrivia(&cursor)
        guard matches("update_plan", at: cursor) else { return nil }
        cursor += 11
        skipTrivia(&cursor)
        guard consume(40, &cursor),
              let closing = matchingDelimiter(
                from: cursor - 1,
                open: 40,
                close: 41
              )
        else {
            return nil
        }
        return cursor..<closing
    }

    private func planArrayRange(in argument: Range<Int>) -> Range<Int>? {
        var index = argument.lowerBound
        while index < argument.upperBound {
            if let end = commentEnd(at: index) {
                index = end
                continue
            }
            let keyEnd: Int?
            if bytes[index] == 34 || bytes[index] == 39 {
                let literal = stringLiteral(at: index)
                keyEnd = literal?.value == "plan" ? literal?.end : nil
                if keyEnd == nil {
                    index = literal?.end ?? argument.upperBound
                    continue
                }
            } else if matches("plan", at: index) {
                keyEnd = index + 4
            } else {
                keyEnd = nil
            }
            guard let keyEnd else {
                index += 1
                continue
            }
            var cursor = keyEnd
            skipTrivia(&cursor)
            guard cursor < argument.upperBound,
                  consume(58, &cursor)
            else {
                index += 1
                continue
            }
            skipTrivia(&cursor)
            guard cursor < argument.upperBound,
                  bytes[cursor] == 91,
                  let closing = matchingDelimiter(
                    from: cursor,
                    open: 91,
                    close: 93
                  ),
                  closing <= argument.upperBound
            else {
                index += 1
                continue
            }
            return (cursor + 1)..<closing
        }
        return nil
    }

    private func countPlan(
        in range: Range<Int>
    ) -> CodexActivityPlanProgress? {
        var counts = PlanCounts()
        var rootItems = 0
        var objectDepth = 0
        var arrayDepth = 0
        var index = range.lowerBound

        while index < range.upperBound {
            if let end = commentEnd(at: index) {
                index = end
                continue
            }
            if bytes[index] == 34 || bytes[index] == 39 {
                let parsed = stringLiteral(at: index)
                guard let parsed else { return nil }
                if objectDepth == 1, arrayDepth == 0,
                   parsed.value == "status",
                   let status = propertyStringValue(
                    after: parsed.end,
                    upperBound: range.upperBound
                   ), !counts.record(status.value)
                {
                    return nil
                }
                index = parsed.end
                continue
            }
            switch bytes[index] {
            case 123:
                objectDepth += 1
                if objectDepth == 1, arrayDepth == 0 { rootItems += 1 }
            case 125:
                objectDepth -= 1
                if objectDepth < 0 { return nil }
            case 91:
                arrayDepth += 1
            case 93:
                arrayDepth -= 1
                if arrayDepth < 0 { return nil }
            default:
                if objectDepth == 1, arrayDepth == 0,
                   matches("status", at: index),
                   let status = propertyStringValue(
                    after: index + 6,
                    upperBound: range.upperBound
                   ), !counts.record(status.value)
                {
                    return nil
                }
            }
            index += 1
        }

        let statusCount = counts.completed + counts.inProgress + counts.pending
        guard objectDepth == 0,
              arrayDepth == 0,
              rootItems == statusCount,
              (1...CodexActivityPlanProgress.maximumStepCount)
                .contains(rootItems)
        else {
            return nil
        }
        return counts.progress
    }

    private func propertyStringValue(
        after keyEnd: Int,
        upperBound: Int
    ) -> (value: String, end: Int)? {
        var cursor = keyEnd
        skipTrivia(&cursor)
        guard cursor < upperBound, consume(58, &cursor) else {
            return nil
        }
        skipTrivia(&cursor)
        guard cursor < upperBound,
              let value = stringLiteral(at: cursor),
              value.end <= upperBound
        else {
            return nil
        }
        return value
    }

    private func matchingDelimiter(
        from start: Int,
        open: UInt8,
        close: UInt8
    ) -> Int? {
        var depth = 0
        var index = start
        while index < bytes.count {
            if let end = triviaOrLiteralEnd(at: index) {
                index = end
                continue
            }
            if bytes[index] == open { depth += 1 }
            if bytes[index] == close {
                depth -= 1
                if depth == 0 { return index }
            }
            index += 1
        }
        return nil
    }

    private func stringLiteral(
        at start: Int
    ) -> (value: String, end: Int)? {
        guard start < bytes.count,
              bytes[start] == 34 || bytes[start] == 39
        else {
            return nil
        }
        let quote = bytes[start]
        var value: [UInt8] = []
        var index = start + 1
        while index < bytes.count {
            if bytes[index] == 92 {
                guard index + 1 < bytes.count else { return nil }
                value.append(bytes[index + 1])
                index += 2
            } else if bytes[index] == quote {
                return (String(decoding: value, as: UTF8.self), index + 1)
            } else {
                value.append(bytes[index])
                index += 1
            }
        }
        return nil
    }

    private func triviaOrLiteralEnd(at index: Int) -> Int? {
        if let end = commentEnd(at: index) { return end }
        guard index < bytes.count,
              bytes[index] == 34 || bytes[index] == 39 || bytes[index] == 96
        else {
            return nil
        }
        let quote = bytes[index]
        var cursor = index + 1
        while cursor < bytes.count {
            if bytes[cursor] == 92 {
                cursor = min(cursor + 2, bytes.count)
            } else if bytes[cursor] == quote {
                return cursor + 1
            } else {
                cursor += 1
            }
        }
        return bytes.count
    }

    private func commentEnd(at index: Int) -> Int? {
        guard index + 1 < bytes.count, bytes[index] == 47 else {
            return nil
        }
        if bytes[index + 1] == 47 {
            var cursor = index + 2
            while cursor < bytes.count,
                  bytes[cursor] != 10,
                  bytes[cursor] != 13
            {
                cursor += 1
            }
            return cursor
        }
        if bytes[index + 1] == 42 {
            var cursor = index + 2
            while cursor + 1 < bytes.count,
                  !(bytes[cursor] == 42 && bytes[cursor + 1] == 47)
            {
                cursor += 1
            }
            return min(cursor + 2, bytes.count)
        }
        return nil
    }

    private func skipTrivia(_ index: inout Int) {
        while index < bytes.count {
            if [9, 10, 13, 32].contains(bytes[index]) {
                index += 1
            } else if let end = commentEnd(at: index) {
                index = end
            } else {
                return
            }
        }
    }

    private func consume(_ byte: UInt8, _ index: inout Int) -> Bool {
        guard index < bytes.count, bytes[index] == byte else {
            return false
        }
        index += 1
        return true
    }

    private func matches(_ value: String, at index: Int) -> Bool {
        let token = Array(value.utf8)
        guard index >= 0,
              index + token.count <= bytes.count,
              Array(bytes[index..<(index + token.count)]) == token
        else {
            return false
        }
        if index > 0, Self.isIdentifier(bytes[index - 1]) { return false }
        let end = index + token.count
        if end < bytes.count, Self.isIdentifier(bytes[end]) { return false }
        return true
    }

    private static func isIdentifier(_ byte: UInt8) -> Bool {
        (byte >= 48 && byte <= 57)
            || (byte >= 65 && byte <= 90)
            || (byte >= 97 && byte <= 122)
            || byte == 95
            || byte == 36
    }
}
