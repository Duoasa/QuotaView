import CryptoKit
import Foundation

public enum CodexActivityHookEvent: String, Codable, CaseIterable, Sendable {
    case sessionStart = "SessionStart"
    case sessionEnd = "SessionEnd"
    case userPromptSubmit = "UserPromptSubmit"
    case preToolUse = "PreToolUse"
    case permissionRequest = "PermissionRequest"
    case postToolUse = "PostToolUse"
    case preCompact = "PreCompact"
    case postCompact = "PostCompact"
    case subagentStart = "SubagentStart"
    case subagentStop = "SubagentStop"
    case interrupt = "Interrupt"
    case stop = "Stop"
}

public enum CodexActivityToolCategory: String, Codable, Sendable {
    case shell
    case fileEdit
    case mcp
    case subagent
    case goal
    case localTool
    case unknown
}

public enum CodexActivityEventSource: String, Codable, Sendable {
    case hook
    case appServer
    case localRollout
}

public enum CodexActivityPlanSource: String, Codable, Sendable {
    case legacyTool
    case appServer
    case localRollout
}

public enum CodexActivityTurnCompletionStatus: String, Codable, Sendable {
    case completed
    case interrupted
    case failed
}

public enum CodexActivityGoalStatus: String, Codable, Sendable {
    case active
    case paused
    case blocked
    case usageLimited
    case budgetLimited
    case complete
}

public enum CodexActivityWaitReason: String, Codable, Sendable {
    case approval
    case userInput
}

public enum CodexActivitySessionStartSource: String, Codable, Sendable {
    case startup
    case resume
    case clear
    case compact
}

public struct CodexActivityPlanProgress: Codable, Equatable, Sendable {
    public static let maximumStepCount = 100
    public static let maximumActiveFraction = 0.95
    public static let inProgressStepWeight = 0.10

    public let completedSteps: Int
    public let inProgressSteps: Int
    public let pendingSteps: Int

    public init(
        completedSteps: Int,
        inProgressSteps: Int,
        pendingSteps: Int
    ) {
        self.completedSteps = completedSteps
        self.inProgressSteps = inProgressSteps
        self.pendingSteps = pendingSteps
    }

    /// Count a complete native checklist. An unknown state invalidates the snapshot.
    public init?(statuses: [String], completedStatus: String) {
        guard (1...Self.maximumStepCount).contains(statuses.count) else { return nil }
        var completed = 0, active = 0, pending = 0
        for status in statuses {
            switch status {
            case completedStatus: completed += 1
            case "in_progress": active += 1
            case "pending": pending += 1
            default: return nil
            }
        }
        self.init(completedSteps: completed, inProgressSteps: active, pendingSteps: pending)
    }

    public var totalSteps: Int {
        let (partial, firstOverflow) = completedSteps.addingReportingOverflow(inProgressSteps)
        let (total, secondOverflow) = partial.addingReportingOverflow(pendingSteps)
        return firstOverflow || secondOverflow ? -1 : total
    }

    public var approximateFraction: Double? {
        guard completedSteps >= 0,
              inProgressSteps >= 0,
              pendingSteps >= 0,
              (1...Self.maximumStepCount).contains(totalSteps)
        else {
            return nil
        }

        let weightedCompleted = Double(completedSteps)
            + Double(inProgressSteps) * Self.inProgressStepWeight
        return min(
            weightedCompleted / Double(totalSteps),
            Self.maximumActiveFraction
        )
    }
}

/// A question's delivery mode is independent of task execution and RPC ownership.
public enum CodexUserInputMode: String, Codable, Equatable, Sendable {
    case synchronous, asynchronous

    public static func forToolName(_ name: String?) -> Self? {
        switch name?.split(separator: ".").last {
        case "request_user_input": return .synchronous
        case "request_user_input_async": return .asynchronous
        default: return nil
        }
    }
}

public struct CodexActivityEvent: Codable, Equatable, Sendable {
    public static let minimumSupportedSchemaVersion = 1
    public static let currentSchemaVersion = 3

    public let schemaVersion: Int
    public let event: CodexActivityHookEvent
    public let sessionHash: String
    public let turnHash: String?
    public let workspaceName: String?
    public let toolCategory: CodexActivityToolCategory?
    public let sessionStartSource: CodexActivitySessionStartSource?
    public let planProgress: CodexActivityPlanProgress?
    public let sessionKind: CodexActivitySessionKind?
    public let source: CodexActivityEventSource?
    public let planSource: CodexActivityPlanSource?
    public let turnCompletionStatus: CodexActivityTurnCompletionStatus?
    public let goalStatus: CodexActivityGoalStatus?
    public let waitReason: CodexActivityWaitReason?
    /// Correlates a tool request with its result without retaining the raw call ID.
    public let toolCallHash: String?
    /// Public tool name only; distinguishes asynchronous question launch acknowledgements.
    public let toolName: String?
    /// Only the hashed item identity is retained, never the item payload.
    public let compactionItemHash: String?
    public let occurredAt: Date

    public init(
        schemaVersion: Int = currentSchemaVersion,
        event: CodexActivityHookEvent,
        sessionHash: String,
        turnHash: String? = nil,
        workspaceName: String? = nil,
        toolCategory: CodexActivityToolCategory? = nil,
        sessionStartSource: CodexActivitySessionStartSource? = nil,
        planProgress: CodexActivityPlanProgress? = nil,
        sessionKind: CodexActivitySessionKind? = nil,
        source: CodexActivityEventSource? = nil,
        planSource: CodexActivityPlanSource? = nil,
        turnCompletionStatus: CodexActivityTurnCompletionStatus? = nil,
        goalStatus: CodexActivityGoalStatus? = nil,
        waitReason: CodexActivityWaitReason? = nil,
        toolCallHash: String? = nil,
        toolName: String? = nil,
        compactionItemHash: String? = nil,
        occurredAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.event = event
        self.sessionHash = sessionHash
        self.turnHash = turnHash
        self.workspaceName = workspaceName
        self.toolCategory = toolCategory
        self.sessionStartSource = sessionStartSource
        self.planProgress = planProgress
        self.sessionKind = sessionKind
        self.source = source
        self.planSource = planSource
        self.turnCompletionStatus = turnCompletionStatus
        self.goalStatus = goalStatus
        self.waitReason = waitReason
        self.toolCallHash = toolCallHash
        self.toolName = toolName
        self.compactionItemHash = compactionItemHash
        self.occurredAt = occurredAt
    }
}

public extension CodexActivityEvent {
    var userInputMode: CodexUserInputMode? { CodexUserInputMode.forToolName(toolName) }
    var effectiveWaitReason: CodexActivityWaitReason? {
        if userInputMode != nil { return .userInput }
        if let waitReason { return waitReason }
        // Hook PermissionRequest payloads do not carry waitReason. Normalize
        // the event's approval semantics before matching native wait evidence;
        // nil would leave the Hook alias unbound after the real RPC disappears.
        // This identifies a permission request, not a macOS system dialog.
        return event == .permissionRequest ? .approval : nil
    }

    func classified(as kind: CodexActivitySessionKind, sessionHash canonicalSession: String? = nil) -> Self {
        Self(schemaVersion: schemaVersion, event: event, sessionHash: canonicalSession ?? sessionHash,
             turnHash: turnHash, workspaceName: workspaceName, toolCategory: toolCategory,
             sessionStartSource: sessionStartSource, planProgress: planProgress,
             sessionKind: kind, source: source, planSource: planSource,
             turnCompletionStatus: turnCompletionStatus, goalStatus: goalStatus,
             waitReason: waitReason, toolCallHash: toolCallHash, toolName: toolName, compactionItemHash: compactionItemHash,
             occurredAt: occurredAt)
    }
}

public struct CodexActivityBridgeEnvelope: Codable, Equatable, Sendable {
    public let authenticationToken: String
    public let installationIdentifier: String
    public let eventID: String?
    public let activity: CodexActivityEvent

    public init(
        authenticationToken: String,
        installationIdentifier: String,
        eventID: String? = nil,
        activity: CodexActivityEvent
    ) {
        self.authenticationToken = authenticationToken
        self.installationIdentifier = installationIdentifier
        self.eventID = eventID
        self.activity = activity
    }
}

public enum CodexActivityDeliverySource: String, Codable, Sendable {
    case liveSocket
    case liveQueue
    case startupReplay
    case localRollout
}

public struct CodexActivityDelivery: Equatable, Sendable {
    public let eventID: String?
    public let source: CodexActivityDeliverySource
    public let activity: CodexActivityEvent

    public init(
        eventID: String? = nil,
        source: CodexActivityDeliverySource,
        activity: CodexActivityEvent
    ) {
        self.eventID = eventID
        self.source = source
        self.activity = activity
    }
}

/// Request-average output speed, including waiting before the first output.
public struct CodexOutputRateSample: Equatable, Sendable {
    public let tokensPerSecond: Double
    public let outputTokens: Int64
    public let duration: TimeInterval
    public let occurredAt: Date
    public init?(outputTokens: Int64, startedAt: Date, endedAt: Date) {
        self.init(outputTokens: outputTokens, duration: endedAt.timeIntervalSince(startedAt), occurredAt: endedAt)
    }
    private init?(outputTokens: Int64, duration: TimeInterval, occurredAt: Date) {
        guard outputTokens > 0, duration > 0, duration.isFinite else { return nil }
        let rate = Double(outputTokens) / duration
        guard rate.isFinite else { return nil }
        tokensPerSecond = rate
        self.occurredAt = occurredAt
        self.outputTokens = outputTokens
        self.duration = duration
    }
    public func combined(with previous: CodexOutputRateSample?) -> CodexOutputRateSample? {
        guard let previous else { return self }
        let (total, overflow) = outputTokens.addingReportingOverflow(previous.outputTokens)
        guard !overflow else { return nil }
        return .init(outputTokens: total, duration: duration + previous.duration, occurredAt: occurredAt)
    }
    public var symbolName: String {
        switch tokensPerSecond {
        case ..<20: return "tortoise.circle.fill"
        case ..<60: return "hare.circle.fill"
        case ..<120: return "car.circle.fill"
        default: return "airplane.circle.fill"
        }
    }
    public var title: String { String(format: "%.0f tok/s", tokensPerSecond) }
    public func isVisible(at now: Date) -> Bool {
        (0..<30).contains(now.timeIntervalSince(occurredAt))
    }
}

/// Per-turn response ledger. Streaming revisions replace a response instead of
/// counting it again; averages are sum(output) / sum(request duration).
public struct AgentOutputRateLedger: Sendable {
    private var samples: [String: CodexOutputRateSample] = [:]
    public init() {}
    @discardableResult public mutating func record(id: String, output: Int64, start: Date, end: Date) -> Bool {
        guard !id.isEmpty, id.utf8.count <= 512, output <= 1_000_000_000,
              let sample = CodexOutputRateSample(outputTokens: output, startedAt: start, endedAt: end),
              samples[id] != sample else { return false }
        if let old = samples[id] {
            guard sample.outputTokens > old.outputTokens, sample.occurredAt >= old.occurredAt else { return false }
        } else if samples.count >= 8192 { return false }
        samples[id] = sample
        return true
    }
    public var latest: CodexOutputRateSample? { samples.values.max { $0.occurredAt < $1.occurredAt } }
    public var average: CodexOutputRateSample? {
        samples.values.sorted { $0.occurredAt < $1.occurredAt }.reduce(nil) { $1.combined(with: $0) }
    }
}

public struct CodexActivityTokenUsageUpdate: Equatable, Sendable {
    public let sessionHash: String
    public let turnHash: String
    public let cumulativeTotalTokens: Int64
    public let lastReportedTotalTokens: Int64
    /// Authoritative per-turn sum from Codex's response usage records.
    /// Nil keeps compatibility with legacy cumulative notifications.
    public let directTurnTotalTokens: Int64?
    public let outputRate: CodexOutputRateSample?
    public let averageOutputRate: CodexOutputRateSample?
    public let occurredAt: Date

    public init(
        sessionHash: String,
        turnHash: String,
        cumulativeTotalTokens: Int64,
        lastReportedTotalTokens: Int64,
        directTurnTotalTokens: Int64? = nil,
        outputRate: CodexOutputRateSample? = nil,
        averageOutputRate: CodexOutputRateSample? = nil,
        occurredAt: Date = Date()
    ) {
        self.sessionHash = sessionHash
        self.turnHash = turnHash
        self.cumulativeTotalTokens = cumulativeTotalTokens
        self.lastReportedTotalTokens = lastReportedTotalTokens
        self.directTurnTotalTokens = directTurnTotalTokens
        self.outputRate = outputRate
        self.averageOutputRate = averageOutputRate
        self.occurredAt = occurredAt
    }
}

public enum CodexActivityVisualState: String, Codable, CaseIterable, Sendable {
    case disconnectedCodex
    case standby
    case thinking
    case working
    case compactingContext
    case awaitingConfirmation
    case completed
    case error
    case unavailable
}

public enum CodexActivityPresentation: String, Codable, Sendable {
    case hidden
    case expanded
    case compact
}

public enum CodexActivityTurnLifecycle: String, Codable, Sendable {
    case idle
    case active
    case completed
    case unconfirmed
}

public struct CodexActivitySnapshot: Equatable, Sendable {
    public let taskIdentity: CodexActivityTaskIdentity?
    public let sessionHash: String
    public let state: CodexActivityVisualState
    public let workspaceName: String?
    public let operationKey: CodexActivityOperationKey
    public let toolCategory: CodexActivityToolCategory?
    public let approximateProgressFraction: Double?
    public let occurredAt: Date

    public init(
        sessionHash: String,
        taskIdentity: CodexActivityTaskIdentity? = nil,
        state: CodexActivityVisualState,
        workspaceName: String?,
        operationKey: CodexActivityOperationKey,
        toolCategory: CodexActivityToolCategory?,
        approximateProgressFraction: Double?,
        occurredAt: Date
    ) {
        self.sessionHash = sessionHash
        self.taskIdentity = taskIdentity
        self.state = state
        self.workspaceName = workspaceName
        self.operationKey = operationKey
        self.toolCategory = toolCategory
        self.approximateProgressFraction = approximateProgressFraction
        self.occurredAt = occurredAt
    }
}

public enum CodexActivityOperationKey: String, Codable, Sendable {
    case connectingSession
    case sessionEnded
    case analyzingRequest
    case executingShell
    case editingFiles
    case callingExternalTool
    case coordinatingSubagent
    case usingLocalTool
    case executingPlan
    case managingGoal
    case followingGoal
    case goalPaused
    case goalBlocked
    case goalLimited
    case goalCompleted
    case usingTool
    case awaitingApproval
    case awaitingUserInput
    case reviewingToolResult
    case compactingContext
    case continuingAfterCompaction
    case subagentStarted
    case subagentStopped
    case turnCompleted
    case turnInterrupted
    case turnFailed
    case bridgeUnavailable
    case malformedEvent
}

public enum CodexActivityReducer {
    public static func snapshot(
        for event: CodexActivityEvent,
        approximateProgressFraction: Double? = nil,
        activeGoalStatus: CodexActivityGoalStatus? = nil
    ) -> CodexActivitySnapshot? {
        guard event.schemaVersion
                >= CodexActivityEvent.minimumSupportedSchemaVersion,
              event.schemaVersion
                <= CodexActivityEvent.currentSchemaVersion,
              !event.sessionHash.isEmpty
        else {
            return nil
        }

        let state: CodexActivityVisualState
        let operation: CodexActivityOperationKey

        switch event.event {
        case .sessionStart:
            if event.sessionStartSource == .compact {
                state = .thinking
                operation = .continuingAfterCompaction
            } else {
                state = .standby
                operation = .connectingSession
            }
        case .sessionEnd:
            state = .standby
            operation = .sessionEnded
        case .userPromptSubmit:
            state = .thinking
            operation = .analyzingRequest
        case .preToolUse:
            state = .working
            operation = event.planSource != nil
                ? .executingPlan
                : operationForTool(event.toolCategory)
        case .permissionRequest:
            if event.userInputMode == .asynchronous {
                // A Hook may report the async launcher as PermissionRequest.
                // Its public tool identity does not establish a blocking wait.
                state = .working
                operation = operationForTool(event.toolCategory)
            } else {
                state = .awaitingConfirmation
                operation = event.effectiveWaitReason == .userInput
                    ? .awaitingUserInput
                    : .awaitingApproval
            }
        case .postToolUse:
            switch event.goalStatus {
            case .active:
                state = .thinking
                operation = .followingGoal
            case .paused:
                state = .standby
                operation = .goalPaused
            case .blocked:
                state = .error
                operation = .goalBlocked
            case .usageLimited, .budgetLimited:
                state = .unavailable
                operation = .goalLimited
            case .complete:
                state = .thinking
                operation = .goalCompleted
            case nil:
                state = .thinking
                operation = event.toolCategory == .goal
                    ? .managingGoal
                    : .reviewingToolResult
            }
        case .preCompact:
            state = .compactingContext
            operation = .compactingContext
        case .postCompact:
            state = .thinking
            operation = .continuingAfterCompaction
        case .subagentStart:
            state = .working
            operation = .subagentStarted
        case .subagentStop:
            state = .thinking
            operation = .subagentStopped
        case .interrupt:
            state = .standby
            operation = .turnInterrupted
        case .stop:
            switch event.turnCompletionStatus {
            case .interrupted:
                state = .standby
                operation = .turnInterrupted
            case .failed:
                state = .error
                operation = .turnFailed
            case .completed, nil:
                switch activeGoalStatus {
                case .active:
                    state = .standby
                    operation = .followingGoal
                case .paused:
                    state = .standby
                    operation = .goalPaused
                case .blocked:
                    state = .error
                    operation = .goalBlocked
                case .usageLimited, .budgetLimited:
                    state = .unavailable
                    operation = .goalLimited
                case .complete, nil:
                    state = .completed
                    operation = .turnCompleted
                }
            }
        }

        let isCompletedTurn = event.event == .stop
            && event.turnCompletionStatus != .interrupted
            && event.turnCompletionStatus != .failed
            && (activeGoalStatus == nil || activeGoalStatus == .complete)

        return CodexActivitySnapshot(
            sessionHash: event.sessionHash,
            state: state,
            workspaceName: event.workspaceName,
            operationKey: operation,
            toolCategory: event.toolCategory,
            approximateProgressFraction:
                isCompletedTurn
                ? 1
                : approximateProgressFraction
                    ?? event.planProgress?.approximateFraction,
            occurredAt: event.occurredAt
        )
    }

    public static func shouldHideImmediately(
        after event: CodexActivityEvent
    ) -> Bool {
        event.event == .sessionEnd
    }

    public static func shouldStartInactivityCycle(
        after event: CodexActivityEvent
    ) -> Bool {
        switch event.event {
        case .stop, .interrupt:
            true
        case .postToolUse:
            event.goalStatus != nil && event.goalStatus != .active && event.goalStatus != .complete
        case .sessionStart:
            event.sessionStartSource != .compact
        default:
            false
        }
    }

    public static func isSettledContinuationEvent(
        after event: CodexActivityEvent
    ) -> Bool {
        switch event.event {
        case .postToolUse, .postCompact, .subagentStop:
            true
        default:
            false
        }
    }

    private static func operationForTool(
        _ category: CodexActivityToolCategory?
    ) -> CodexActivityOperationKey {
        switch category {
        case .shell:
            .executingShell
        case .fileEdit:
            .editingFiles
        case .mcp:
            .callingExternalTool
        case .subagent:
            .coordinatingSubagent
        case .goal:
            .managingGoal
        case .localTool:
            .usingLocalTool
        case .unknown, nil:
            .usingTool
        }
    }
}

public enum CodexActivityPrivacy {
    private static let hexDigits = Array("0123456789abcdef".utf8)

    public static func hashIdentifier(_ identifier: String) -> String {
        let digest = SHA256.hash(data: Data(identifier.utf8))
        var bytes: [UInt8] = []
        bytes.reserveCapacity(SHA256.Digest.byteCount * 2)
        for byte in digest {
            bytes.append(hexDigits[Int(byte >> 4)])
            bytes.append(hexDigits[Int(byte & 0x0f)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    public static func workspaceName(from path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        let name = URL(fileURLWithPath: path)
            .standardizedFileURL
            .lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name.prefix(80))
    }

    public static func toolCategory(
        for canonicalName: String?
    ) -> CodexActivityToolCategory? {
        guard let canonicalName, !canonicalName.isEmpty else {
            return nil
        }

        if canonicalName == "Bash" || canonicalName == "exec_command" {
            return .shell
        }
        if ["apply_patch", "Edit", "Write"].contains(canonicalName) {
            return .fileEdit
        }
        if canonicalName == "Agent"
            || canonicalName == "spawn_agent"
            || canonicalName.contains("subagent")
        {
            return .subagent
        }
        if ["create_goal", "get_goal", "update_goal"].contains(
            canonicalName
        ) || canonicalName.hasSuffix("__create_goal")
            || canonicalName.hasSuffix("__get_goal")
            || canonicalName.hasSuffix("__update_goal")
        {
            return .goal
        }
        if canonicalName.hasPrefix("mcp__") {
            return .mcp
        }
        return .localTool
    }
}

public struct CodexThreadMetadata: Decodable, Equatable, Sendable {
    public let id: String
    public let sessionId: String?
    public let cwd: String?
    public let name: String?

    public init(
        id: String,
        sessionId: String?,
        cwd: String?,
        name: String?
    ) {
        self.id = id
        self.sessionId = sessionId
        self.cwd = cwd
        self.name = name
    }

    public func matches(sessionHash: String) -> Bool {
        CodexActivityPrivacy.hashIdentifier(id) == sessionHash
            || sessionId.map(CodexActivityPrivacy.hashIdentifier)
                == sessionHash
    }

    public var privacySafeDisplayName: String? {
        if let name {
            let trimmed = name.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            if !trimmed.isEmpty {
                return String(trimmed.prefix(120))
            }
        }
        return CodexActivityPrivacy.workspaceName(from: cwd)
    }
}

enum CodexActivityNumeric {
    static func nonnegativeInteger(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID()
        else {
            return nil
        }
        // JSON whole numbers already have an integer representation; converting each
        // counter to decimal text and parsing it again is unnecessary.
        if !CFNumberIsFloatType(number) {
            let integer = number.int64Value
            return integer >= 0 ? integer : nil
        }
        if let integer = Int64(number.stringValue) {
            return integer >= 0 ? integer : nil
        }
        let double = number.doubleValue
        guard double.isFinite,
              double >= 0,
              double.rounded(.towardZero) == double,
              double < 9_223_372_036_854_775_808.0
        else {
            return nil
        }
        return number.int64Value
    }

}

/// A request owner emits this only after an exact, previously observed native
/// request was resolved. It carries execution state, never response ownership.
public struct CodexActivityRequestSettlement: Equatable, Sendable {
    public let sessionHash: String
    public let turnHash: String
    public let connectionEpoch: UInt64
    public let stillWaiting: Bool

    public init(sessionHash: String, turnHash: String,
                connectionEpoch: UInt64, stillWaiting: Bool) {
        self.sessionHash = sessionHash
        self.turnHash = turnHash
        self.connectionEpoch = connectionEpoch
        self.stillWaiting = stillWaiting
    }
}
