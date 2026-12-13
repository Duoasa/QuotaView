import AppKit
import Combine
import Foundation
import QuotaViewCore
#if SWIFT_PACKAGE
import QuotaViewActivityHookSupport
#endif

/// A value-only result crossing from the I/O worker to the UI actor.
struct ClaudeCodeTranscriptBatch: Sendable {
    var tail: ClaudeCodeTranscriptTail
    var records: [ClaudeCodeTranscriptRecord]
    var consumedLines: Bool

    static func read(_ cursor: ClaudeCodeTranscriptTail, backfilling: Bool) -> Self {
        var tail = cursor
        let lines = tail.readLines(maximumBytes: 2_097_152)
        var records = lines.flatMap { ClaudeCodeTranscriptDecoder.records($0) }
        if backfilling,
           let prompt = records.lastIndex(where: { if case .userPrompt = $0 { return true }; return false }) {
            let titles = records[..<prompt].filter { if case .customTitle = $0 { return true }; return false }
            let first: Int
            if prompt > 0, case .requestBoundary = records[prompt - 1] { first = prompt - 1 }
            else { first = prompt }
            records = titles + records[first...]
        }
        return Self(tail: tail, records: records, consumedLines: !lines.isEmpty)
    }
}

/// A plan belongs to the root turn. Apply only an acknowledged tool result whose
/// start was seen in that turn. TaskList can restore a previously existing list.
private struct ClaudeCodeTurnPlan {
    private var pendingCalls: [String: String] = [:]
    private var tasks: [String: String] = [:]
    private var needsSnapshot = false
    private(set) var progress: CodexActivityPlanProgress?

    mutating func started(_ payload: [String: Any]) {
        guard let tool = payload["tool_name"] as? String, ["TaskCreate", "TaskUpdate", "TaskList", "TodoWrite"].contains(tool),
              let call = payload["tool_use_id"] as? String, (1...256).contains(call.utf8.count), pendingCalls.count < 128 else { return }
        pendingCalls[call] = tool
    }

    mutating func finished(_ payload: [String: Any], succeeded: Bool) {
        guard let call = payload["tool_use_id"] as? String, let expected = pendingCalls.removeValue(forKey: call),
              succeeded, payload["tool_name"] as? String == expected,
              let result = payload["plan_result"] as? [String: Any] else { return }
        func identifier(_ value: Any?) -> String? {
            guard let id = value as? String, (1...128).contains(id.utf8.count) else { return nil }
            return id
        }
        if result["oversized"] as? Bool == true {
            needsSnapshot = true
            tasks.removeAll()
            progress = nil
            return
        }
        switch expected {
        case "TaskList", "TodoWrite":
            guard let steps = result["steps"] as? [[String: String]], steps.count <= CodexActivityPlanProgress.maximumStepCount else { return }
            let statuses = steps.compactMap { $0["status"] }
            let snapshot = CodexActivityPlanProgress(statuses: statuses, completedStatus: "completed")
            guard statuses.count == steps.count, steps.isEmpty || snapshot != nil else { return }
            var next: [String: String] = [:]
            if expected == "TaskList" {
                for step in steps {
                    guard let id = identifier(step["id"]), next[id] == nil else { return }
                    next[id] = step["status"]
                }
            }
            tasks = next
            needsSnapshot = false
            progress = snapshot
            return
        case "TaskCreate":
            guard !needsSnapshot, let id = identifier(result["id"]), tasks[id] == nil else { return }
            guard tasks.count < CodexActivityPlanProgress.maximumStepCount else {
                needsSnapshot = true
                tasks.removeAll()
                progress = nil
                return
            }
            tasks[id] = "pending"
        case "TaskUpdate":
            guard !needsSnapshot, let id = identifier(result["id"]), let status = result["status"] as? String,
                  ["pending", "in_progress", "completed", "deleted"].contains(status) else { return }
            guard tasks[id] != nil else {
                needsSnapshot = true
                progress = nil
                return
            }
            tasks[id] = status == "deleted" ? nil : status
        default: return
        }
        progress = CodexActivityPlanProgress(statuses: Array(tasks.values), completedStatus: "completed")
    }
}

/// Claude Code usage for the island usage page, from local sources only:
/// status-line windows, Desktop history, Claude Code's cached usage, profile and transcripts.
struct IslandClaudeUsage: Equatable {
    enum QuotaState: Equatable {
        /// Optional quota collection is off and no cached window is available.
        case off
        /// A source is enabled but has not reported current windows yet.
        case waiting
        case available
    }
    var presentation: CurrentCodexPresentation
    var fiveHour: CodexQuotaWindowPresentation?
    var sevenDay: CodexQuotaWindowPresentation?
    var fiveHourSampledAt: Date?
    var sevenDaySampledAt: Date?
    var quotaState: QuotaState
    var planName: String?
    var extraUsageEnabled: Bool?
    var extraUsagePercent: Int?
}

@MainActor
final class ClaudeCodeRuntime: ObservableObject {
    enum ConnectionStatus: Equatable {
        case disabled, configuring, awaitingEvent, connected
        case failed(String)
    }

    @Published private(set) var status: ConnectionStatus = .disabled
    @Published private(set) var installerState = ClaudeCodeInstaller.State()
    @Published private(set) var rateLimits: ClaudeCodeRateLimits?
    @Published private(set) var usage: ClaudeCodeUsageSummary?
    @Published private(set) var profile: ClaudeCodeAccountProfile?
    @Published private(set) var lastEventAt: Date?
    var configurationDirectory: URL { installer.configurationDirectory }

    private struct Session {
        let id: String
        let key: String
        var host: ClaudeConversationHost?
        var cwd: String?
        var transcriptPath: String?
        var tail: ClaudeCodeTranscriptTail?
        var turnID: String?
        var turnKey: String?
        var turnActive = false
        var plan = ClaudeCodeTurnPlan()
        var backfilling = false
        var rateBoundary: Date?
        var rateStarts: [String: Date] = [:]
        var rateLedger = AgentOutputRateLedger()
        var usageKeys: Set<String> = []
        var turnTokens: Int64? = 0
        var lastAssistant: (id: String, text: String)?
        var model: String?
        var effort: String?
        var hasTitle = false
        /// A title found before the island admitted this session's card.
        var pendingTitle: (text: String, explicit: Bool)?
        var agentTurns: [String: String] = [:]
        var updatedAt = Date()
    }

    private struct Approval {
        let eventID: String
        let sessionKey: String
        let toolUseID: String
        let rpcID: IslandApprovalJSON
        var awaitsDecision: Bool
        let toolInput: [String: Any]
        let suggestions: [Any]
    }

    private let preferences: AppPreferences
    private let island: IslandSession
    private let installer: ClaudeCodeInstaller
    private let bridge: ClaudeCodeBridge
    private let desktopHistoryURL: URL
    private let usageRefreshInterval: TimeInterval
    private var statusLineValidFrom = Date()
    private var desktopReports: [ClaudeCodeRateLimits] = []
    private var usageRefreshPending = false
    private let scanner: ClaudeCodeUsageScanner
    private let transcriptReader: @Sendable (ClaudeCodeTranscriptTail, Bool) -> ClaudeCodeTranscriptBatch
    private var sessions: [String: Session] = [:]
    private var approvals: [String: Approval] = [:]
    private var tailTimer: Timer?
    private var usageTimer: Timer?
    private var usageTask: Task<Void, Never>?
    private var configurationTask: Task<Void, Never>?
    // Hooks, transcript polls and disconnects share one ordered lane. Suspending
    // for background decoding must never let Stop or the next prompt overtake it.
    private var transcriptTask: Task<Void, Never>?
    private var transcriptGeneration = UUID()
    private var transcriptPollPending = false
    private var configurationRevision = UUID()
    private var preferenceCancellable: AnyCancellable?
    private var appliedConfiguration: (enabled: Bool, configuration: ClaudeCodeInstaller.Configuration)?
    private var bridgeRunning = false
    private var isRunning = false
    private var connectedThisRun = false

    init(preferences: AppPreferences, island: IslandSession,
         defaults: UserDefaults = .standard,
         installer: ClaudeCodeInstaller? = nil,
         desktopHistoryURL: URL = ClaudeDesktopQuotaHistory.fileURL,
         usageRefreshInterval: TimeInterval = 120,
         transcriptReader: @escaping @Sendable (ClaudeCodeTranscriptTail, Bool) -> ClaudeCodeTranscriptBatch = {
             ClaudeCodeTranscriptBatch.read($0, backfilling: $1)
         }) {
        self.preferences = preferences
        self.island = island
        self.transcriptReader = transcriptReader
        self.desktopHistoryURL = desktopHistoryURL
        self.usageRefreshInterval = usageRefreshInterval
        let tokenKey = "claudeCode.bridge.authenticationToken"
        let token: String
        if let existing = defaults.string(forKey: tokenKey), !existing.isEmpty { token = existing }
        else { token = UUID().uuidString.lowercased(); defaults.set(token, forKey: tokenKey) }
        let installer = installer ?? ClaudeCodeInstaller(socketURL: Self.defaultSocketURL(), authenticationToken: token)
        self.installer = installer
        bridge = ClaudeCodeBridge(socketURL: installer.socketURL, authenticationToken: installer.authenticationToken)
        scanner = ClaudeCodeUsageScanner(projectsURL: installer.projectsURL, archiveURL: installer.statusLineSnapshotURL.deletingLastPathComponent().appendingPathComponent("token-history.sqlite"))
        island.model.claudeResponseCapability = { [weak self] wire in
            guard let self, bridgeRunning, preferences.allowsIslandInteraction(for: .claudeCode),
                  let id = ClaudeCodeApproval.eventID(of: wire) else { return false }
            return approvals[id]?.awaitsDecision == true
        }
        island.model.claudeRespond = { [weak self] wire, result in
            guard let self else { throw CancellationError() }
            try self.respond(wire, result: result)
        }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        preferenceCancellable = preferences.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.reconcile() }
        }
        reconcile()
    }

    func stop() {
        isRunning = false
        preferenceCancellable = nil
        configurationRevision = UUID()
        appliedConfiguration = nil
        configurationTask?.cancel()
        stopBridge()
        status = .disabled
    }

    // MARK: Configuration

    private var desiredConfiguration: ClaudeCodeInstaller.Configuration {
        .init(interactiveApprovals: preferences.claudeCodeInteractiveApprovals, statusLine: preferences.claudeCodeStatusLineEnabled)
    }

    private func reconcile(force: Bool = false) {
        guard isRunning else { return }
        let enabled = preferences.claudeCodeEnabled
        let configuration = desiredConfiguration
        if !preferences.allowsIslandInteraction(for: .claudeCode) { returnApprovalsToTerminal() }
        if !force, let applied = appliedConfiguration, applied.enabled == enabled, applied.configuration == configuration { return }
        let wasEnabled = appliedConfiguration?.enabled ?? false
        appliedConfiguration = (enabled, configuration)
        let revision = UUID()
        configurationRevision = revision
        let installer = installer
        if enabled {
            if usageTimer == nil {
                // Legacy status-line files carry no account identity across launches.
                statusLineValidFrom = Date()
                usageTimer = Timer.scheduledTimer(withTimeInterval: usageRefreshInterval, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshUsage() }
                }
            }
            refreshUsage()
            startBridge()
            guard bridgeRunning else { appliedConfiguration = nil; return }
        } else {
            stopBridge()
        }
        status = .configuring
        let previous = configurationTask
        configurationTask = Task { [weak self] in
            await previous?.value
            // Finish an in-flight file transaction before the next one, but do
            // not start queued work after stop or publish an obsolete result.
            guard let self, !Task.isCancelled, isRunning, configurationRevision == revision else { return }
            let result: Result<ClaudeCodeInstaller.State, Error> = await Task.detached(priority: .utility) {
                do {
                    if enabled { try installer.install(configuration) }
                    else {
                        let state = installer.state()
                        if wasEnabled || force || state.hasOwnedHooks || state.statusLineInstalled {
                            try installer.uninstall()
                        }
                    }
                    return .success(installer.state())
                } catch { return .failure(error) }
            }.value
            guard !Task.isCancelled, isRunning, configurationRevision == revision else { return }
            switch result {
            case .success(let state):
                installerState = state
                if enabled {
                    status = connectedThisRun ? .connected : (state.hooksInstalled ? .awaitingEvent : .failed(AppCopy(language: preferences.resolvedLanguage).text(
                        "Claude Code Hook 未完整写入，请重试。", "Claude Code hooks were not fully written; try again.")))
                } else { status = .disabled }
            case .failure(let error):
                installerState = installer.state()
                status = .failed(error.localizedDescription)
            }
        }
        if !enabled { installerState = installer.state() }
    }

    func retry() { reconcile(force: true) }

    func revealSettingsFile() {
        NSWorkspace.shared.activateFileViewerSelecting([installer.settingsURL])
    }

    private func startBridge() {
        guard !bridgeRunning else { return }
        do {
            // Preserve bridge arrival order even while a transcript read suspends.
            try bridge.start(onMessage: { [weak self] message in
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { self?.enqueueTranscriptWork { await $0.receive(message) } }
                }
            }, onDisconnect: { [weak self] eventID in
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { self?.enqueueTranscriptWork { $0.helperDisconnected(eventID) } }
                }
            })
            bridgeRunning = true
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private func stopBridge() {
        bridge.stop()
        bridgeRunning = false
        transcriptGeneration = UUID()
        transcriptTask?.cancel(); transcriptTask = nil
        transcriptPollPending = false
        usageTask?.cancel(); usageTask = nil
        tailTimer?.invalidate(); tailTimer = nil
        usageTimer?.invalidate(); usageTimer = nil
        for approval in approvals.values {
            island.model.resolveLocalHookRequest(sessionKey: approval.sessionKey, rpcID: approval.rpcID)
        }
        approvals.removeAll()
        ClaudeTerminalNavigation.removeClaudeBindings()
        sessions.removeAll()
        connectedThisRun = false
        desktopReports = []; usageRefreshPending = false
        rateLimits = nil; usage = nil; profile = nil
        island.claudeUsage = nil
    }

    // MARK: Ingress

    private func enqueueTranscriptWork(_ operation: @escaping @MainActor (ClaudeCodeRuntime) async -> Void) {
        let previous = transcriptTask
        let generation = transcriptGeneration
        transcriptTask = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled, isRunning, bridgeRunning,
                  transcriptGeneration == generation else { return }
            await operation(self)
        }
    }

    private func receive(_ message: ClaudeCodeBridgeMessage) async {
        guard isRunning, bridgeRunning, preferences.claudeCodeEnabled,
              let payload = (try? JSONSerialization.jsonObject(with: message.payload)) as? [String: Any] else {
            if message.awaitsDecision { bridge.resolve(eventID: message.eventID, decision: nil) }
            return
        }
        lastEventAt = Date()
        if !connectedThisRun { connectedThisRun = true; status = .connected }
        if message.kind == "statusLine" {
            if preferences.claudeCodeStatusLineEnabled, let limits = ClaudeCodeRateLimits.decode(snapshot: message.payload),
               limits.capturedAt >= statusLineValidFrom, limits.capturedAt <= Date(),
               rateLimits.map({ limits.capturedAt >= $0.capturedAt }) ?? true { rateLimits = limits; publishUsage() }
            return
        }
        guard let event = payload["hook_event_name"] as? String,
              let sessionID = payload["session_id"] as? String, !sessionID.isEmpty, sessionID.utf8.count <= 256 else {
            if message.awaitsDecision { bridge.resolve(eventID: message.eventID, decision: nil) }
            return
        }
        var session = sessions[sessionID] ?? Session(id: sessionID, key: Self.sessionKey(sessionID))
        if (payload["agent_id"] as? String ?? "").isEmpty, let id = UUID(uuidString: sessionID) {
            let fields = payload["claude_host"] as? [String: Any]
            let data = fields.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
            session.host = data.flatMap { $0.count <= 2048 ? try? JSONDecoder().decode(ClaudeConversationHost.self, from: $0) : nil }
            ClaudeTerminalNavigation.bind(event == "SessionEnd" ? nil : session.host?.terminal, to: id)
            if event == "SessionEnd" { session.host?.terminal = nil }
        }
        session.updatedAt = Date()
        if let cwd = payload["cwd"] as? String, !cwd.isEmpty { session.cwd = cwd }
        if let effort = payload["effort"] as? String, !effort.isEmpty { session.effort = effort }
        if let model = payload["model"] as? String, !model.isEmpty, session.model == nil { session.model = model }
        if let path = payload["transcript_path"] as? String, path.hasPrefix("/"), session.transcriptPath != path {
            session.transcriptPath = path
            session.tail = nil
        }
        island.model.setProvider(.claudeCode, for: session.key)
        let agentID = payload["agent_id"] as? String
        sessions[sessionID] = session
        if let agentID, !agentID.isEmpty, event != "PermissionRequest" {
            receiveAgentEvent(event, agentID: agentID, payload: payload, sessionID: sessionID)
            return
        }
        guard await drainTranscript(sessionID) else { return }
        switch event {
        case "UserPromptSubmit":
            guard await beginTurn(sessionID, byPrompt: true) else { return }
            emit(.userPromptSubmit, sessionID, payload)
            publishMetadata(sessionID)
        case "PreToolUse":
            guard await ensureTurn(sessionID) else { return }
            sessions[sessionID]?.plan.started(payload)
            emit(.preToolUse, sessionID, payload)
        case "PostToolUse", "PostToolUseFailure":
            if let current = sessions[sessionID], current.turnActive, let turn = current.turnKey {
                sessions[sessionID]?.plan.finished(payload, succeeded: event == "PostToolUse")
                island.model.receiveObservedPlan(sessions[sessionID]?.plan.progress, key: current.key, turn: turn)
            }
            emit(.postToolUse, sessionID, payload)
            if let id = payload["tool_use_id"] as? String { retireApprovals(sessionID: sessionID, toolUseID: id) }
        case "PermissionRequest":
            guard await ensureTurn(sessionID) else { return }
            admitApproval(message, payload: payload, sessionID: sessionID)
            return
        case "PreCompact":
            guard await ensureTurn(sessionID) else { return }
            emit(.preCompact, sessionID, payload)
        case "PostCompact":
            emit(.postCompact, sessionID, payload)
        case "Stop":
            await finishTurn(sessionID, payload: payload, status: .completed)
        case "StopFailure":
            await finishTurn(sessionID, payload: payload, status: .failed)
        case "SubagentStart", "SubagentStop":
            // Subagent hooks without agent_id carry no child identity.
            break
        case "SessionEnd":
            if sessions[sessionID]?.turnKey != nil { emit(.sessionEnd, sessionID, payload) }
            retireApprovals(sessionID: sessionID, toolUseID: nil)
            sessions.removeValue(forKey: sessionID)
        default:
            break // SessionStart and Notification only refresh session metadata.
        }
        if message.awaitsDecision { bridge.resolve(eventID: message.eventID, decision: nil) }
        scheduleTailTimer()
    }

    private func receiveAgentEvent(_ event: String, agentID: String, payload: [String: Any], sessionID: String) {
        guard var session = sessions[sessionID],
              let identity = CodexActivitySubagentIdentity(threadID: "claude-code-agent:" + agentID,
                  parentThreadID: "claude-code:" + sessionID, nickname: payload["agent_type"] as? String) else { return }
        let previous = island.model.subagents[identity.sessionHash]?.identity
        if let previous, previous.parentSessionHash != identity.parentSessionHash { return }
        // Tool and stop hooks may omit agent_type after SubagentStart supplied it.
        if previous == nil || (identity.nickname != nil && identity.nickname != previous?.nickname) {
            island.model.setProvider(.claudeCode, for: identity.sessionHash)
            island.model.receiveSubagentIdentity(identity)
        }
        let turn = session.agentTurns[agentID] ?? CodexActivityPrivacy.hashIdentifier("claude-agent-turn:" + agentID)
        session.agentTurns[agentID] = turn
        sessions[sessionID] = session
        let hookEvent: CodexActivityHookEvent?
        var completion: CodexActivityTurnCompletionStatus?
        switch event {
        case "SubagentStart": hookEvent = .userPromptSubmit
        case "PreToolUse": hookEvent = .preToolUse
        case "PostToolUse", "PostToolUseFailure": hookEvent = .postToolUse
        case "PreCompact": hookEvent = .preCompact
        case "PostCompact": hookEvent = .postCompact
        case "SubagentStop", "Stop": hookEvent = .stop; completion = .completed
        case "StopFailure": hookEvent = .stop; completion = .failed
        default: hookEvent = nil
        }
        guard let hookEvent else { return }
        let tool = payload["tool_name"] as? String
        island.model.receiveSubagentActivity(CodexActivityEvent(event: hookEvent, sessionHash: identity.sessionHash,
            turnHash: turn, toolCategory: Self.category(tool), source: .hook, turnCompletionStatus: completion, toolName: tool))
        if event == "PreToolUse", let tool {
            let input = (payload["tool_input"] as? [String: Any]).flatMap(Self.json) ?? ""
            sendContent(["type": "tool", "id": payload["tool_use_id"] as? String ?? UUID().uuidString, "name": tool, "text": Self.toolText(input)],
                        session: identity.sessionHash, turn: turn)
        }
        if hookEvent == .stop { sessions[sessionID]?.agentTurns.removeValue(forKey: agentID) }
    }

    // MARK: Turns

    private func ensureTurn(_ sessionID: String) async -> Bool {
        if sessions[sessionID]?.turnActive == true { return true }
        return await beginTurn(sessionID, byPrompt: false)
    }

    private func beginTurn(_ sessionID: String, byPrompt: Bool) async -> Bool {
        guard var session = sessions[sessionID] else { return false }
        let generation = transcriptGeneration
        let turnID = UUID().uuidString.lowercased()
        session.turnID = turnID
        session.turnKey = CodexActivityPrivacy.hashIdentifier("claude-turn:" + sessionID + ":" + turnID)
        session.turnActive = true
        session.plan = .init()
        session.usageKeys.removeAll(); session.turnTokens = 0; session.lastAssistant = nil
        session.rateBoundary = byPrompt ? Date() : nil; session.rateStarts.removeAll(); session.rateLedger = .init()
        if let path = session.transcriptPath, session.tail == nil {
            let size = ClaudeCodeTranscriptTail.fileSize(path) ?? 0
            // A mid-turn admission backfills from the latest real prompt.
            session.backfilling = !byPrompt
            session.tail = .init(path: path, offset: byPrompt ? size : (size > 1_048_576 ? size - 1_048_576 : 0))
        } else { session.backfilling = false }
        sessions[sessionID] = session
        if let path = session.transcriptPath, !session.hasTitle { await discoverTitle(path, sessionID: sessionID) }
        guard transcriptGeneration == generation, !Task.isCancelled,
              isRunning, bridgeRunning, preferences.claudeCodeEnabled else { return false }
        if !byPrompt { emit(.userPromptSubmit, sessionID, [:]); publishMetadata(sessionID) }
        return true
    }

    private func finishTurn(_ sessionID: String, payload: [String: Any], status: CodexActivityTurnCompletionStatus) async {
        guard sessions[sessionID]?.turnActive == true else { return }
        guard await drainTranscript(sessionID) else { return }
        guard var session = sessions[sessionID], session.turnActive else { return }
        if status == .completed, let last = session.lastAssistant {
            sendContent(["type": "message", "id": last.id, "text": last.text, "channel": "final"], sessionID: sessionID)
        } else if status == .failed, let error = payload["error"] as? String ?? payload["message"] as? String, !error.isEmpty {
            sendContent(["type": "message", "id": "stop-failure:" + (session.turnID ?? ""), "text": error, "channel": "final"],
                        sessionID: sessionID)
        }
        emit(.stop, sessionID, payload, completion: status)
        session.turnActive = false
        sessions[sessionID] = session
        retireApprovals(sessionID: sessionID, toolUseID: nil)
        scheduleUsageRefresh()
    }

    private func emit(_ event: CodexActivityHookEvent, _ sessionID: String, _ payload: [String: Any],
                      completion: CodexActivityTurnCompletionStatus? = nil) {
        guard let session = sessions[sessionID] else { return }
        let tool = payload["tool_name"] as? String
        let call = (payload["tool_use_id"] as? String).map { CodexActivityPrivacy.hashIdentifier("claude-tool:" + $0) }
        island.model.receiveLegacy(CodexActivityEvent(event: event, sessionHash: session.key, turnHash: session.turnKey,
            workspaceName: CodexActivityPrivacy.workspaceName(from: session.cwd), toolCategory: Self.category(tool),
            source: .hook, turnCompletionStatus: completion, toolCallHash: call, toolName: tool))
        island.model.setConversation(UUID(uuidString: sessionID).map { .claudeHook($0, desktop: session.host?.desktop, terminal: session.host?.terminal?.valid == true) }, for: session.key, provider: .claudeCode)
        if let pending = session.pendingTitle { setTitle(pending.text, explicit: pending.explicit, sessionID: sessionID) }
    }

    private func setTitle(_ title: String, explicit: Bool, sessionID: String) {
        guard var session = sessions[sessionID] else { return }
        session.hasTitle = true
        if island.model.tasks.contains(where: { $0.key == session.key }) {
            island.model.setTitle(title, for: session.key, source: explicit ? .explicitName : .threadTitle)
            session.pendingTitle = nil
        } else if explicit || session.pendingTitle?.explicit != true {
            session.pendingTitle = (title, explicit)
        }
        sessions[sessionID] = session
    }

    // MARK: Transcript

    private func scheduleTailTimer() {
        let active = sessions.values.contains { $0.turnActive && $0.tail != nil }
        if active, tailTimer == nil {
            tailTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.pollTranscripts() }
            }
            tailTimer?.tolerance = 0.25
        } else if !active { tailTimer?.invalidate(); tailTimer = nil }
    }

    private func pollTranscripts() {
        guard !transcriptPollPending else { return }
        transcriptPollPending = true
        enqueueTranscriptWork { runtime in
            let generation = runtime.transcriptGeneration
            defer { if runtime.transcriptGeneration == generation { runtime.transcriptPollPending = false } }
            let active = runtime.sessions.filter { $0.value.turnActive && $0.value.tail != nil }.map(\.key)
            for id in active {
                guard await runtime.drainTranscript(id) else { return }
            }
            // Idle sessions are forgotten after a day without hooks.
            runtime.sessions = runtime.sessions.filter { key, session in
                if session.turnActive || session.updatedAt.timeIntervalSinceNow > -86_400 { return true }
                if let id = UUID(uuidString: key) { ClaudeTerminalNavigation.bind(nil, to: id) }
                return false
            }
            runtime.scheduleTailTimer()
        }
    }

    private func drainTranscript(_ sessionID: String) async -> Bool {
        guard let session = sessions[sessionID], let tail = session.tail else { return true }
        let generation = transcriptGeneration
        let backfilling = session.backfilling
        let reader = transcriptReader
        let batch = await Task.detached(priority: .utility) { reader(tail, backfilling) }.value
        guard generation == transcriptGeneration, !Task.isCancelled,
              isRunning, bridgeRunning, preferences.claudeCodeEnabled,
              var current = sessions[sessionID], current.turnKey == session.turnKey,
              current.transcriptPath == session.transcriptPath else { return false }
        current.tail = batch.tail
        if batch.consumedLines { current.backfilling = false }
        sessions[sessionID] = current
        for record in batch.records { apply(record, sessionID: sessionID) }
        return true
    }

    private func apply(_ record: ClaudeCodeTranscriptRecord, sessionID: String) {
        guard var session = sessions[sessionID] else { return }
        switch record {
        case .customTitle(let title):
            sessions[sessionID] = session
            setTitle(title, explicit: true, sessionID: sessionID)
            return
        case .summary:
            break
        case .requestBoundary(let date):
            session.rateBoundary = date
        case .userPrompt(let prompt):
            guard !session.hasTitle else { break }
            sessions[sessionID] = session
            setTitle(Self.promptTitle(prompt), explicit: false, sessionID: sessionID)
            return
        case .interrupted:
            guard session.turnActive else { return }
            sessions[sessionID] = session
            emit(.interrupt, sessionID, [:])
            sessions[sessionID]?.turnActive = false
            retireApprovals(sessionID: sessionID, toolUseID: nil)
            return
        case .assistantText(let id, let text):
            session.lastAssistant = (id, text)
            sessions[sessionID] = session
            sendContent(["type": "message", "id": id, "text": text, "channel": "commentary"], sessionID: sessionID)
            return
        case .toolUse(let id, let name, let input):
            sessions[sessionID] = session
            sendContent(["type": "tool", "id": id, "name": name, "text": Self.toolText(input)], sessionID: sessionID)
            return
        case .toolResult(let id, let text, _):
            sessions[sessionID] = session
            sendContent(["type": "output", "id": id, "text": text], sessionID: sessionID)
            retireApprovals(sessionID: sessionID, toolUseID: id)
            return
        case .invalidUsage:
            session.turnTokens = nil
        case .usage(let key, let model, let usage, let timestamp):
            if session.turnActive, let end = timestamp, let turn = session.turnKey,
               let start = session.rateStarts[key] ?? session.rateBoundary, start < end {
                if session.rateStarts.count < 8192 { session.rateStarts[key] = start }
                if session.rateLedger.record(id: key, output: usage.output, start: start, end: end) {
                    island.model.receiveOutputRate(session: session.key, turn: turn,
                        latest: session.rateLedger.latest, average: session.rateLedger.average)
                }
                // An assistant continuation without tools starts after this response.
                session.rateBoundary = max(session.rateBoundary ?? end, end)
            }
            if !session.usageKeys.contains(key), session.usageKeys.count < 100_000 {
                session.usageKeys.insert(key)
                if let previous = session.turnTokens, let total = usage.total {
                    let sum = previous.addingReportingOverflow(total)
                    session.turnTokens = sum.overflow ? nil : sum.partialValue
                } else { session.turnTokens = nil }
                if let turn = session.turnKey, session.turnActive, let total = session.turnTokens {
                    island.model.receiveToken(.init(sessionHash: session.key, turnHash: turn,
                        cumulativeTotalTokens: total, lastReportedTotalTokens: total))
                }
            }
            if session.model != model {
                session.model = model
                sessions[sessionID] = session
                publishMetadata(sessionID)
                return
            }
        }
        sessions[sessionID] = session
    }

    private func discoverTitle(_ path: String, sessionID: String) async {
        let generation = transcriptGeneration
        let turn = sessions[sessionID]?.turnKey
        let (custom, prompt) = await Task.detached(priority: .utility) {
            var custom: String?, prompt: String?
            for line in ClaudeCodeTranscriptTail.headLines(path) {
                for record in ClaudeCodeTranscriptDecoder.records(line) {
                    if case .customTitle(let title) = record { custom = title }
                    if case .userPrompt(let text) = record, prompt == nil { prompt = text }
                }
            }
            return (custom, prompt)
        }.value
        guard generation == transcriptGeneration, !Task.isCancelled,
              isRunning, bridgeRunning, preferences.claudeCodeEnabled,
              sessions[sessionID]?.turnKey == turn, sessions[sessionID]?.transcriptPath == path else { return }
        if let custom { setTitle(custom, explicit: true, sessionID: sessionID) }
        else if let prompt { setTitle(Self.promptTitle(prompt), explicit: false, sessionID: sessionID) }
    }

    private func publishMetadata(_ sessionID: String) {
        guard let session = sessions[sessionID] else { return }
        sendContent(["type": "metadata", "model": session.model.map(ClaudeCodePricing.displayName(for:)) ?? "",
                     "effort": session.effort ?? ""], sessionID: sessionID)
    }

    private func sendContent(_ object: [String: Any], sessionID: String) {
        guard let session = sessions[sessionID], let turn = session.turnKey else { return }
        sendContent(object, session: session.key, turn: turn)
    }

    private func sendContent(_ object: [String: Any], session: String, turn: String) {
        guard JSONSerialization.isValidJSONObject(object), let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        island.model.receiveLocalContent(CodexLocalPublicContent(publicSessionHash: session, turnHash: turn, data: data, occurredAt: Date()))
    }

    // MARK: Approvals

    private func admitApproval(_ message: ClaudeCodeBridgeMessage, payload: [String: Any], sessionID: String) {
        guard let session = sessions[sessionID], let turn = session.turnKey,
              let toolName = payload["tool_name"] as? String, !toolName.isEmpty else {
            if message.awaitsDecision { bridge.resolve(eventID: message.eventID, decision: nil) }
            return
        }
        let rawInput = payload["tool_input"] as? [String: Any]
        // A truncated input cannot be echoed back safely in updatedInput.
        let complete = rawInput != nil && rawInput?["_quotaViewTruncated"] == nil
        let input = rawInput ?? [:]
        let suggestions = payload["permission_suggestions"] as? [Any] ?? []
        let toolUseID = payload["tool_use_id"] as? String ?? message.eventID
        guard let wire = try? ClaudeCodeApproval.request(eventID: message.eventID, sessionKey: session.key, turnKey: turn,
                  toolName: toolName, toolInput: input, toolUseID: toolUseID, cwd: session.cwd,
                  hasSuggestions: !suggestions.isEmpty) else {
            if message.awaitsDecision { bridge.resolve(eventID: message.eventID, decision: nil) }
            return
        }
        // Never hold Claude Code's Hook for a request the island cannot answer.
        let interactive = preferences.allowsIslandInteraction(for: .claudeCode) && message.awaitsDecision
            && complete && (wire.kind != .questions || wire.supportedQuestions)
        if message.awaitsDecision && !interactive { bridge.resolve(eventID: message.eventID, decision: nil) }
        approvals[message.eventID] = Approval(eventID: message.eventID, sessionKey: session.key, toolUseID: toolUseID,
            rpcID: wire.rpcID, awaitsDecision: interactive, toolInput: input, suggestions: suggestions)
        island.model.observeClaudeRequest(wire, sessionKey: session.key, turnKey: turn,
            callHash: CodexActivityPrivacy.hashIdentifier("claude-tool:" + toolUseID), interactive: interactive)
        scheduleTailTimer()
    }

    private func respond(_ wire: IslandCodexApprovalRequest, result: IslandApprovalJSON) throws {
        guard bridgeRunning, preferences.allowsIslandInteraction(for: .claudeCode),
              let eventID = ClaudeCodeApproval.eventID(of: wire),
              let approval = approvals[eventID], approval.awaitsDecision,
              let decision = ClaudeCodeApproval.decision(for: wire, result: result,
                  toolInput: approval.toolInput, suggestions: approval.suggestions) else {
            throw CocoaError(.userCancelled)
        }
        approvals.removeValue(forKey: eventID)
        bridge.resolve(eventID: eventID, decision: decision)
        island.model.resolveLocalHookRequest(sessionKey: approval.sessionKey, rpcID: approval.rpcID)
    }

    private func returnApprovalsToTerminal() {
        for (eventID, var approval) in approvals where approval.awaitsDecision {
            approval.awaitsDecision = false
            approvals[eventID] = approval
            bridge.resolve(eventID: eventID, decision: nil)
            island.model.returnClaudeRequestToTerminal(sessionKey: approval.sessionKey, rpcID: approval.rpcID)
        }
    }

    private func helperDisconnected(_ eventID: String) {
        guard let approval = approvals.removeValue(forKey: eventID) else { return }
        island.model.resolveLocalHookRequest(sessionKey: approval.sessionKey, rpcID: approval.rpcID)
    }

    private func retireApprovals(sessionID: String, toolUseID: String?) {
        let key = Self.sessionKey(sessionID)
        for approval in approvals.values where approval.sessionKey == key && (toolUseID == nil || approval.toolUseID == toolUseID) {
            approvals.removeValue(forKey: approval.eventID)
            if approval.awaitsDecision { bridge.resolve(eventID: approval.eventID, decision: nil) }
            island.model.resolveLocalHookRequest(sessionKey: approval.sessionKey, rpcID: approval.rpcID)
        }
    }

    // MARK: Usage

    private var usageRefreshScheduled = false
    private func scheduleUsageRefresh() {
        guard !usageRefreshScheduled else { return }
        usageRefreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.usageRefreshScheduled = false
            self?.refreshUsage()
        }
    }

    func refreshUsage() {
        guard isRunning, preferences.claudeCodeEnabled else { return }
        guard usageTask == nil else { usageRefreshPending = true; return }
        let scanner = scanner
        let profileURL = installer.globalConfigURL
        let checkedAt = Date()
        let snapshotURL = installer.statusLineSnapshotURL
        let desktopURL = desktopHistoryURL
        let readsWindows = preferences.claudeCodeStatusLineEnabled
        usageTask = Task { [weak self] in
            if self?.usage == nil, let cached = await scanner.savedUsage(), let self, !Task.isCancelled, isRunning, preferences.claudeCodeEnabled {
                usage = cached
                publishUsage()
            }
            let (profile, snapshot, desktop) = await Task.detached(priority: .utility) {
                let profile = ClaudeCodeAccountProfile.read(from: profileURL)
                let snapshot = readsWindows ? (try? Data(contentsOf: snapshotURL)).flatMap(ClaudeCodeRateLimits.decode(snapshot:)) : nil
                let desktop = readsWindows ? ClaudeDesktopQuotaHistory.read(from: desktopURL, organizationID: profile?.organizationID, accountID: profile?.accountID) : []
                return (profile, snapshot, desktop)
            }.value
            guard let self, !Task.isCancelled, isRunning, preferences.claudeCodeEnabled else { return }
            if readsWindows != preferences.claudeCodeStatusLineEnabled {
                usageTask = nil
                usageRefreshPending = false
                refreshUsage()
                return
            }
            if usage != nil, self.profile?.accountID != profile?.accountID || self.profile?.organizationID != profile?.organizationID {
                // Status-line payloads have no account ID. Require a new one after an account change.
                statusLineValidFrom = checkedAt
                if let last = rateLimits, last.capturedAt < checkedAt { rateLimits = nil }
            }
            self.profile = profile
            desktopReports = desktop
            if let snapshot, snapshot.capturedAt >= statusLineValidFrom, snapshot.capturedAt <= Date(),
               rateLimits.map({ snapshot.capturedAt > $0.capturedAt }) ?? true { rateLimits = snapshot }
            publishUsage()
            let summary = await scanner.scan()
            guard !Task.isCancelled, isRunning, preferences.claudeCodeEnabled else { return }
            usage = summary
            usageTask = nil
            publishUsage()
            if usageRefreshPending {
                usageRefreshPending = false
                refreshUsage()
            }
        }
    }

    var usagePresentation: IslandClaudeUsage? {
        Self.presentation(rateLimits: rateLimits, usage: usage, profile: profile, desktop: desktopReports,
                          statusLineEnabled: preferences.claudeCodeStatusLineEnabled)
    }

    private func publishUsage() { island.claudeUsage = usagePresentation }

    nonisolated static func presentation(rateLimits: ClaudeCodeRateLimits?, usage: ClaudeCodeUsageSummary?,
                                         profile: ClaudeCodeAccountProfile? = nil, desktop: [ClaudeCodeRateLimits] = [],
                                         statusLineEnabled: Bool = true,
                                         now: Date = Date()) -> IslandClaudeUsage? {
        let cache = profile?.cachedRateLimits.flatMap { $0.capturedAt <= now ? $0 : nil }
        let live = statusLineEnabled ? rateLimits.flatMap { $0.capturedAt <= now ? $0 : nil } : nil
        let history = statusLineEnabled ? desktop.filter { $0.capturedAt <= now } : []
        guard cache != nil || live != nil || !history.isEmpty || usage != nil || profile != nil else { return nil }

        // Only account-bound CLI cache entries can supply missing Desktop windows or reset times.
        // A status-line event identifies a session, not the signed-in account.
        let sharedAccount = profile?.organizationID?.isEmpty == false && profile?.cacheMatchesAccount == true
        typealias Report = (limits: ClaudeCodeRateLimits, desktop: Bool)
        func window(_ reports: [Report], _ key: KeyPath<ClaudeCodeRateLimits, ClaudeCodeRateLimits.Window?>, minutes: Int, id: String)
            -> (CodexQuotaWindowPresentation?, Date?) {
            let reports = reports.filter { $0.limits[keyPath: key] != nil }.sorted { $0.limits.capturedAt > $1.limits.capturedAt }
            let lastReset = reports.compactMap { $0.limits[keyPath: key]?.resetsAt }.filter { $0 <= now }.max() ?? .distantPast
            let thisCycle = reports.filter { $0.limits.capturedAt >= lastReset }
            let nextReset = thisCycle.lazy.compactMap { $0.limits[keyPath: key]?.resetsAt }.first { $0 > now }
            for report in thisCycle {
                guard let reading = report.limits[keyPath: key] else { continue }
                let ageLimit = report.desktop ? ClaudeDesktopQuotaHistory.freshness : Double(minutes * 60)
                guard reading.resetsAt.map({ $0 > now }) ?? (now.timeIntervalSince(report.limits.capturedAt) < ageLimit) else { continue }
                let remaining = reading.remainingPercent
                return (.init(id: EntityID(rawValue: "claude-code." + id), usedPercent: 100 - remaining,
                              remainingPercent: remaining, windowDurationMinutes: minutes, resetsAt: nextReset), report.limits.capturedAt)
            }
            return (nil, reports.first?.limits.capturedAt)
        }

        var desktopGroup: [Report] = history.map { ($0, true) }
        if !history.isEmpty, sharedAccount, let cache { desktopGroup.append((cache, false)) }
        var groups = [desktopGroup]
        if history.isEmpty || !sharedAccount, let cache { groups.append([(cache, false)]) }
        if let live { groups.append([(live, false)]) }
        // Keep a fresh Desktop result even if an unidentifiable CLI session reports later.
        // When Desktop is stale or absent, fall back to the freshest usable CLI source as a unit.
        let selected = groups.map { reports in
            let five = window(reports, \.fiveHour, minutes: 300, id: "five-hour")
            let week = window(reports, \.sevenDay, minutes: 10_080, id: "seven-day")
            let current = [five, week].compactMap { reading, date in reading == nil ? nil : date }.max()
            let last = [five.1, week.1].compactMap { $0 }.max()
            let desktopSource = reports.contains { $0.desktop }
            let priority = (desktopSource && current != nil ? 1 : 0, current ?? .distantPast, last ?? .distantPast)
            return (five: five, week: week, current: current, last: last, desktop: desktopSource, priority: priority)
        }.max { $0.priority < $1.priority }
        let (fiveHour, fiveHourDate) = selected?.five ?? (nil, nil)
        let (sevenDay, sevenDayDate) = selected?.week ?? (nil, nil)
        let windows = [fiveHour, sevenDay].compactMap { $0 }
        let primary = windows.first
        let lowest = windows.map(\.remainingPercent).min()
        let availability: CurrentCodexPresentation.Availability = lowest.map { $0 <= 0 ? .exhausted : ($0 <= 10 ? .limited : .ready) } ?? .ready
        let days = usage?.days ?? []
        let activity = days.map { DailyTokenActivity(date: $0.date, tokens: $0.tokens, modelPriced: true, estimatedCost: $0.estimatedCost) }
        let latest = days.last
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian); formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        // The footer time describes the quota when one is shown, else the token scan.
        let updated = selected?.current ?? selected?.last ?? usage?.updatedAt ?? now
        let displayProfile = selected?.desktop == true && profile?.organizationID == nil ? nil : profile
        return .init(presentation: .init(availability: availability, planType: "Claude Code",
                usedPercent: primary?.usedPercent ?? 0, remainingPercent: primary?.remainingPercent ?? 0,
                windowDurationMinutes: primary?.windowDurationMinutes, resetsAt: primary?.resetsAt,
                quotaWindows: windows, sparkQuota: nil, creditBalance: nil, hasCredits: false, unlimitedCredits: false,
                availableResetCredits: nil, lifetimeTokens: usage?.lifetimeTokens, recentDailyTokens: latest?.tokens,
                recentDailyDate: latest.map { formatter.string(from: $0.date) }, tokenActivity: activity, lastUpdatedAt: updated),
            fiveHour: fiveHour, sevenDay: sevenDay, fiveHourSampledAt: fiveHourDate, sevenDaySampledAt: sevenDayDate,
            quotaState: !windows.isEmpty ? .available : (statusLineEnabled || cache != nil ? .waiting : .off),
            planName: displayProfile?.planName, extraUsageEnabled: displayProfile?.extraUsageEnabled,
            extraUsagePercent: displayProfile?.extraUsagePercent.map { Int(min(100, max(0, $0)).rounded()) })
    }

    // MARK: Helpers

    nonisolated static func sessionKey(_ sessionID: String) -> String { CodexActivityPrivacy.hashIdentifier("claude-code:" + sessionID) }

    nonisolated static func category(_ tool: String?) -> CodexActivityToolCategory? {
        guard let tool else { return nil }
        switch tool {
        case "Bash", "BashOutput", "KillShell": return .shell
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return .fileEdit
        case "Task", "Agent": return .subagent
        default: return tool.hasPrefix("mcp__") ? .mcp : .localTool
        }
    }

    /// The most identifying argument of common tools; other inputs stay as JSON.
    nonisolated static func toolText(_ input: String) -> String {
        guard let object = input.data(using: .utf8).flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) else {
            return input
        }
        for key in ["command", "file_path", "notebook_path", "url", "pattern", "query", "description", "path"] {
            if let value = object[key] as? String, !value.isEmpty { return value }
        }
        return input
    }

    private static func promptTitle(_ prompt: String) -> String {
        let line = prompt.split(whereSeparator: \.isNewline).first.map(String.init) ?? prompt
        return line.count > 80 ? String(line.prefix(79)) + "…" : line
    }

    private static func json(_ object: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return nil }
        return String(decoding: data.prefix(16_384), as: UTF8.self)
    }

    private static func defaultSocketURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(ClaudeCodeChannel.supportDirectory, isDirectory: true)
            .appendingPathComponent("claude-code.sock")
    }
}
