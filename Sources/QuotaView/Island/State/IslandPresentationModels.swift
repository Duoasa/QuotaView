import AppKit
import SwiftUI
import Combine
import QuotaViewCore
#if canImport(QuotaViewWidgetContract)
import QuotaViewWidgetContract
#endif

// Core usage data stays visible; only the two optional charts follow panel preferences.
struct IslandUsageOptions: Equatable {
    private(set) var providerOrder = IslandAgentProvider.allCases.filter { $0 != .devinCLI }
    var codexEnabled = true
    var claudeEnabled = false
    var quota = true
    var spark = true
    var credits = true
    var dailyTokens = true
    var monthlyTokens = true
    var lifetimeTokens = true
    var cost = true
    var activity = true
    var reset = true
    var hasTokenMetrics: Bool { dailyTokens || monthlyTokens || lifetimeTokens }
    init() {}
    @MainActor init(preferences: AppPreferences) {
        // Devin Desktop and CLI share one quota subscription keyed by .devinDesktop.
        var seen = Set<IslandAgentProvider>()
        providerOrder = preferences.agentSettingsOrder.compactMap { agent in
            if agent == .devinCLI && !preferences.devinCLIEnabled { return nil }
            if agent == .devinDesktop && !preferences.devinDesktopEnabled { return nil }
            let source: IslandAgentProvider = agent.isDevin ? .devinDesktop : agent
            return seen.insert(source).inserted ? source : nil
        }
        codexEnabled = preferences.codexIntegrationEnabled
        claudeEnabled = preferences.claudeCodeEnabled
        cost = preferences.showEstimatedCost; activity = preferences.showTokenActivity
    }
}

/// Enabled quota sources follow their order in Agent settings.
extension IslandUsageOptions {
    func providers(claude: IslandClaudeUsage?, antigravity: AntigravityUsage?,
                   external: [IslandAgentProvider: AgentQuotaState], history: [IslandAgentProvider: [DailyTokenActivity]] = [:]) -> [IslandAgentProvider] {
        providerOrder.filter { provider in
            switch provider {
            case .codex: codexEnabled
            case .claudeCode: claudeEnabled || claude != nil
            case .antigravity: antigravity != nil
            default: (provider.quotaSource != nil && external[provider] != nil) || history[provider]?.isEmpty == false
            }
        }
    }
}

enum IslandUsageQuotaLabels {
    static func title(minutes: Int?, copy: AppCopy, compact: Bool = false) -> String {
        switch minutes {
        case 300: compact ? copy.text("5小时", "5h") : copy.text("5 小时额度", "5-hour quota")
        case 10_080: compact ? copy.text("每周", "Weekly") : copy.text("每周额度", "Weekly quota")
        case .some(let minutes): compact ? copy.text("\(minutes)分钟", "\(minutes)m") : copy.text("\(minutes)分钟额度", "\(minutes)-minute quota")
        case nil: copy.text("额度", "Quota")
        }
    }

    static func accountTitle(_ title: String, copy: AppCopy, compact: Bool = false) -> String {
        if compact {
            switch title {
            case "Gemini 5-hour": return copy.text("Gemini 5小时", "Gemini 5h")
            case "Gemini weekly": return copy.text("Gemini 每周", "Gemini Weekly")
            case "Claude/GPT 5-hour": return copy.text("Claude/GPT 5小时", "Claude/GPT 5h")
            case "Claude/GPT weekly": return copy.text("Claude/GPT 每周", "Claude/GPT Weekly")
            case "5-hour": return copy.text("5小时", "5h")
            case "Daily": return copy.text("每日", "Daily")
            case "Weekly": return copy.text("每周", "Weekly")
            case "Monthly": return copy.text("每月", "Monthly")
            case "Requests": return copy.text("请求", "Requests")
            case "Plan": return copy.text("套餐", "Plan")
            case "Personal limit": return copy.text("个人限额", "Personal")
            default: break
            }
            if let cadence = title.split(separator: " ").last {
                let short: String? = switch cadence.lowercased() {
                case "5-hour": Self.title(minutes: 300, copy: copy, compact: true)
                case "daily": copy.text("每日", "Daily")
                case "weekly": Self.title(minutes: 10_080, copy: copy, compact: true)
                case "monthly": copy.text("每月", "Monthly")
                default: nil
                }
                if let short { return String(title.dropLast(cadence.count)) + short }
            }
            return title
        }
        return switch title {
        case "Gemini 5-hour": copy.text("Gemini 5 小时", "Gemini 5-hour")
        case "Gemini weekly": copy.text("Gemini 周额度", "Gemini weekly")
        case "Claude/GPT 5-hour": copy.text("Claude/GPT 5 小时", "Claude/GPT 5-hour")
        case "Claude/GPT weekly": copy.text("Claude/GPT 周额度", "Claude/GPT weekly")
        case "5-hour": copy.text("5 小时额度", "5-hour quota")
        case "Daily": copy.text("每日额度", "Daily quota")
        case "Weekly": copy.text("每周额度", "Weekly quota")
        case "Monthly": copy.text("每月额度", "Monthly quota")
        case "Requests": copy.text("请求额度", "Requests")
        case "Plan": copy.text("套餐额度", "Plan")
        case "Personal limit": copy.text("个人限额", "Personal limit")
        default: title
        }
    }

    static func orderedAccountWindows(_ windows: [AntigravityAccount.Window]) -> [AntigravityAccount.Window] {
        var familyOrder: [String] = []
        var grouped: [String: [AntigravityAccount.Window]] = [:]
        for item in windows {
            let family = familyKey(for: item.title)
            if grouped[family] == nil { familyOrder.append(family) }
            grouped[family, default: []].append(item)
        }
        return familyOrder.flatMap { family in
            (grouped[family] ?? []).enumerated().sorted { lhs, rhs in
                let leftRank = cadenceRank(for: lhs.element.title)
                let rightRank = cadenceRank(for: rhs.element.title)
                return leftRank != rightRank ? leftRank < rightRank : lhs.offset < rhs.offset
            }.map(\.element)
        }
    }

    static func familyKey(for title: String) -> String {
        for suffix in [" 5-hour", " weekly", " monthly"] where title.lowercased().hasSuffix(suffix) {
            return String(title.dropLast(suffix.count))
        }
        return title
    }

    private static func cadenceRank(for title: String) -> Int {
        let lower = title.lowercased()
        if lower == "5-hour" || lower.hasSuffix(" 5-hour") { return 0 }
        if lower == "weekly" || lower.hasSuffix(" weekly") { return 1 }
        if lower == "monthly" || lower.hasSuffix(" monthly") { return 2 }
        return 3
    }

    static func antigravityEmptyStatus(_ usage: AntigravityUsage?, copy: AppCopy) -> String {
        usage?.didCheckAccount == true
            ? copy.text("实时额度暂不可用", "Live quota unavailable")
            : copy.text("等待数据", "Waiting for data")
    }
}

/// The header and floating capsule share the first enabled quota source in Agent settings.
struct IslandLeadingQuota: Equatable {
    struct Period: Equatable {
        let title: String
        let remaining: Int?
        let resetsAt: Date?

        init(_ title: String, _ remaining: Int?, _ resetsAt: Date?) {
            self.title = title
            self.remaining = remaining.map { min(100, max(0, $0)) }
            self.resetsAt = resetsAt.flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
        }
    }

    let provider: IslandAgentProvider
    var periods: [Period] = []
    var balance: String?
    var summary: Period? { periods.first { $0.remaining != nil } ?? periods.first { $0.resetsAt != nil } }
    var showsRing: Bool { provider != .dsh && balance == nil }

    init?(display: CodexMultitaskDisplay, copy: AppCopy) {
        guard !display.privacyMode, let provider = display.usageOptions.providers(claude: display.claudeUsage,
            antigravity: display.antigravityUsage, external: display.agentQuotas).first else { return nil }
        self.provider = provider
        func title(_ minutes: Int?) -> String { IslandUsageQuotaLabels.title(minutes: minutes, copy: copy, compact: true) }
        switch provider {
        case .codex:
            guard let snapshot = display.usageSnapshot else {
                if display.usageState.isCurrent || display.usageState == .loading {
                    periods = [Period(title(nil), display.remainingPercent, display.quotaResetsAt)]
                }
                return
            }
            guard display.usageState.isCurrent else { return }
            if snapshot.quotaWindows.isEmpty {
                periods = [Period(title(snapshot.windowDurationMinutes), snapshot.remainingPercent, snapshot.resetsAt)]
            } else {
                let standard = IslandFloatingQuotaPeriods.windows(snapshot.quotaWindows)
                if standard.contains(where: { $0 != nil }) {
                    periods = standard.map { Period(title($0?.windowDurationMinutes ?? 10_080), $0?.remainingPercent, $0?.resetsAt) }
                } else {
                    periods = snapshot.quotaWindows.prefix(2).map { Period(title($0.windowDurationMinutes), $0.remainingPercent, $0.resetsAt) }
                }
            }
        case .claudeCode:
            let claude = display.claudeUsage
            periods = [Period(title(300), claude?.fiveHour?.remainingPercent, claude?.fiveHour?.resetsAt),
                       Period(title(10_080), claude?.sevenDay?.remainingPercent, claude?.sevenDay?.resetsAt)]
        case .antigravity:
            let gemini = (display.antigravityUsage?.account?.windows ?? []).filter {
                $0.title.split(whereSeparator: { $0.isWhitespace || $0 == "-" }).first?.lowercased() == "gemini"
            }
            let ordered = IslandUsageQuotaLabels.orderedAccountWindows(gemini)
            guard let first = ordered.first else { return }
            let family = IslandUsageQuotaLabels.familyKey(for: first.title)
            periods = ordered.prefix { IslandUsageQuotaLabels.familyKey(for: $0.title) == family }.prefix(2).map {
                let cadence = $0.title.dropFirst(family.count).trimmingCharacters(in: .whitespaces)
                let label = cadence.isEmpty ? title(nil) : IslandUsageQuotaLabels.accountTitle(cadence, copy: copy, compact: true)
                return Period(label, $0.remaining, $0.resetsAt)
            }
        default:
            guard let report = display.agentQuotas[provider]?.report else { return }
            if let value = report.balance?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty { balance = value }
            periods = report.windows.prefix(2).map {
                Period(IslandUsageQuotaLabels.accountTitle($0.title, copy: copy, compact: true), $0.remaining, $0.resetsAt)
            }
        }
    }
}

/// Display preferences do not discard the underlying task observations.
struct IslandTaskCardOptions: Equatable {
    var outputRate = true
    var tokens = true
    var duration = true
    var model = true
    init() {}
    @MainActor init(preferences: AppPreferences) {
        outputRate = preferences.cardShowsOutputRate
        tokens = preferences.cardShowsTokens
        duration = preferences.cardShowsDuration
        model = preferences.cardShowsModel
    }
    func applying(to value: IslandSessionMetadata) -> IslandSessionMetadata {
        .init(modelName: model ? value.modelName : "", reasoningEffort: model ? value.reasoningEffort : "",
              elapsedSeconds: duration ? value.elapsedSeconds : nil,
              subagents: value.subagents.map { child in
                  .init(id: child.id, title: child.title, status: child.status, visualState: child.visualState,
                        model: model ? child.model : "", duration: duration ? child.duration : "", detail: child.detail,
                        avatar: child.avatar, provider: child.provider)
              })
    }
}

// Real metadata; nil duration and absent model remain unknown.
struct IslandSessionMetadata: Equatable {
    var modelName: String
    var reasoningEffort: String
    var elapsedSeconds: Int?
    var subagents: [IslandSubagentPresentation] = []
    var modelTitle: String {
        [shortModelName, shortReasoningEffort].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    var fullModelTitle: String {
        [modelName, reasoningEffort].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: " · ")
    }
    private var shortModelName: String {
        let name = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        // Match the human model name used by the native reference, retaining version and family.
        if let range = name.range(of: #"\b\d+(?:\.\d+)*[-\s]+(?:astra|sol|luna|terra)\b"#,
                                  options: [.regularExpression, .caseInsensitive]) {
            return name[range].split(whereSeparator: { $0 == "-" || $0.isWhitespace })
                .map { $0.capitalized }.joined(separator: " ")
        }
        return name
    }
    private var shortReasoningEffort: String {
        let primary = reasoningEffort.components(separatedBy: " · ").first ?? ""
        let key = primary.lowercased().filter { $0.isLetter || $0.isNumber }
        switch key {
        case "": return ""
        case "none", "无": return "None"
        case "minimal", "min", "最低": return "Min"
        case "low", "低": return "Low"
        case "medium", "med", "中": return "Medium"
        case "high", "高": return "High"
        case "xhigh", "extrahigh", "超高": return "XHigh"
        case "max", "maximum", "maximumreasoning", "最高": return "Max"
        case "ultra": return "Ultra"
        case "auto", "automatic", "自动": return "Auto"
        default: return primary
        }
    }
    var usesExtraLine: Bool {
        (modelTitle as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: IslandBoardLayout.metadataFont, weight: .regular)]).width > 190
    }
    // Child activity occupies one bounded third row inside the same card.
    // Admitting more children changes horizontal content, never the row height.
    var subagentGroupHeight: CGFloat { subagents.isEmpty ? 0 : IslandBoardLayout.subagentRowHeight }
    var subagentRowHeight: CGFloat { subagentGroupHeight }
    func taskGroupHeight(width: CGFloat) -> CGFloat { cardHeight(width: width) }
    func cardHeight(width: CGFloat) -> CGFloat { primaryContentHeight(width: width) + subagentRowHeight }
    func primaryContentHeight(width: CGFloat) -> CGFloat {
        guard usesExtraLine else { return IslandBoardLayout.rowHeight }
        let rect = (modelTitle as NSString).boundingRect(with: .init(width: max(80, width - IslandBoardLayout.contentInset * 2), height: 10000),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: NSFont.systemFont(ofSize: IslandBoardLayout.metadataFont, weight: .regular)])
        return IslandBoardLayout.rowHeight + ceil(rect.height) + IslandBoardLayout.lineGap
    }
    var durationTitle: String {
        guard let elapsedSeconds else { return "—" }; let seconds = max(0, elapsedSeconds)
        if seconds < 60 { return "<1m" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h \((seconds % 3600) / 60)m"
    }
}


struct IslandSubagentPresentation: Equatable, Identifiable {
    let id: String
    let title: String
    let status: String
    let visualState: CodexActivityVisualState
    let model: String
    let duration: String
    let detail: String
    var avatar: CodexActivitySubagentAvatar? = nil
    var provider: IslandAgentProvider = .codex
}

extension AppCopy {
    func quotaCountdown(until reset: Date?, now: Date) -> String {
        guard let reset else { return "—" }
        let seconds = max(0, reset.timeIntervalSince(now))
        if seconds == 0 { return text("待刷新", "Due") }
        if seconds >= 86_400 { return text("\(Int(seconds / 86_400))天", "\(Int(seconds / 86_400))d") }
        if seconds >= 3_600 { return text("\(Int(seconds / 3_600))时", "\(Int(seconds / 3_600))h") }
        return text("\(max(1, Int(ceil(seconds / 60))))分", "\(max(1, Int(ceil(seconds / 60))))m")
    }

    func resetCountdown(until reset: Date?, now: Date = Date()) -> String {
        guard let reset, reset.timeIntervalSince1970 > 0 else { return "—" }
        let countdown = quotaCountdown(until: reset, now: now)
        if reset.timeIntervalSince(now) <= 0 { return countdown }
        return text("\(countdown)重置", "Resets \(countdown)")
    }

    func detailedResetCountdown(until reset: Date?, now: Date = Date()) -> String {
        guard let reset, reset.timeIntervalSince1970 > 0 else { return "—" }
        let seconds = max(0, reset.timeIntervalSince(now))
        if seconds == 0 { return text("待刷新", "Due") }
        if seconds < 3_600 {
            let minutes = max(1, Int(ceil(seconds / 60)))
            return text("\(minutes)分钟重置", "Resets \(minutes)m")
        }
        let hours = max(1, Int(ceil(seconds / 3_600)))
        let days = hours / 24
        let remainder = hours % 24
        if days > 0 {
            if remainder > 0 {
                return text("\(days)天\(remainder)时重置", "Resets \(days)d \(remainder)h")
            }
            return text("\(days)天重置", "Resets \(days)d")
        }
        return text("\(hours)小时重置", "Resets \(hours)h")
    }

    var islandSubagentTitle: String { text("Codex 子 Agent", "Codex agent") }
    var islandSubagentStatusUnavailable: String { text("状态待更新", "Status unavailable") }
    var islandSubagentInterrupted: String { text("已中断", "Interrupted") }
    var islandSubagentGroupName: String { text("Codex子agent", "Codex agents") }
    func islandSubagentGroupName(_ provider: IslandAgentProvider) -> String {
        provider == .codex ? islandSubagentGroupName : text("\(provider.displayName) 子 Agent", "\(provider.displayName) agents")
    }
    func islandSubagentGroupTitle(count: Int) -> String {
        "\(islandSubagentGroupName) (\(count))"
    }
    func islandMoreSubagents(count: Int) -> String {
        text("另有 \(count) 个子 Agent", "\(count) more agents")
    }
}


enum IslandTaskStatus: String, CaseIterable {
    case thinking, working, compacting, waiting, completed, failed, unknown, cancelled, queued
    var terminal: Bool {
        switch self {
        case .completed, .failed, .cancelled: true
        default: false
        }
    }
    var visualState: CodexActivityVisualState {
        switch self {
        case .thinking, .queued: .thinking
        case .working: .working
        case .compacting: .compactingContext
        case .waiting: .awaitingConfirmation
        case .completed: .completed
        case .failed: .error
        case .unknown: .unavailable
        case .cancelled: .standby
        }
    }
}
struct IslandDetailText: Equatable {
    var chinese: String { didSet { chineseCopy = nil } }
    var english: String { didSet { englishCopy = nil } }
    private var chineseCopy: LocalizedCopy?
    private var englishCopy: LocalizedCopy?
    init(_ value: String) { chinese = value; english = value }
    init(_ chinese: LocalizedCopy, _ english: LocalizedCopy) {
        self.chinese = chinese.render(); self.english = english.render()
        chineseCopy = chinese; englishCopy = english
    }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.chinese == rhs.chinese && lhs.english == rhs.english
    }
    func value(_ english: Bool) -> String { english ? self.english : chinese }
    func value(_ language: AppPreferences.Language) -> String {
        guard chinese != english else { return chinese }
        return AppCopy(language: language).text(chineseCopy ?? LocalizedCopy(chinese), englishCopy ?? LocalizedCopy(english))
    }
}
struct IslandTraceEntry: Identifiable, Equatable {
    enum Kind { case progress, result, confirmation, failure }
    var id = UUID(); var text: IslandDetailText; var elapsedSeconds: Int = 0
    var kind: Kind = .progress; var publicItem: CodexPublicTraceItem?
}
struct CodexPublicTraceItem: Equatable {
    enum Category { case message, command, fileChange }
    var category: Category; var sourceID: String; var turnID: String
    var status: String?; var output: String?; var sourceTruncated = false; var exitCode: Int?
    var messagePhase: String? = nil
    var isStepTitle = false
}
enum IslandAgentProvider: String, CaseIterable, Equatable, Sendable {
    case codex, claudeCode, dsh, kimiCode, cursor, geminiCLI, openCode, antigravity, copilotCLI, devinDesktop, devinCLI, orca, t3Code, zCode, pi, workBuddy, qoder
    var usesApplicationArtwork: Bool { [.codex, .claudeCode, .antigravity, .orca, .t3Code].contains(self) }
    var readsDesktopTasks: Bool { [.orca, .t3Code, .workBuddy].contains(self) }
    var isObserverOnly: Bool { self != .codex && self != .claudeCode }
    var isDevin: Bool { self == .devinDesktop || self == .devinCLI }
    var usesExternalHooks: Bool { [.cursor, .geminiCLI, .openCode, .antigravity, .copilotCLI, .devinDesktop, .devinCLI, .zCode, .pi, .qoder].contains(self) }
    // Raw values are stable storage and bridge identifiers, independent of product renames.
    var displayName: String {
        switch self {
        case .codex: "Codex"
        case .claudeCode: "Claude Code"
        case .dsh: "DeepSeek Harness"
        case .kimiCode: "Kimi Code CLI"
        case .cursor: "Grok Build"
        case .geminiCLI: "Gemini CLI"
        case .antigravity: "Antigravity"
        case .openCode: "OpenCode"
        case .copilotCLI: "GitHub Copilot CLI"
        case .devinDesktop: "Devin Desktop"
        case .devinCLI: "Devin CLI"
        case .orca: "Orca"
        case .t3Code: "T3 Code"
        case .zCode: "ZCode"
        case .pi: "Pi"
        case .workBuddy: "WorkBuddy"
        case .qoder: "Qoder"
        }
    }
}
enum IslandConfirmationDecision: Equatable { case allowOnce, reject, skipQuestion, reply(IslandApprovalJSON), sendVisibleCodexQuestion(IslandApprovalJSON) }
struct IslandConfirmation: Identifiable, Equatable {
    enum Phase: Equatable {
        case ready, submitting(IslandConfirmationDecision), awaitingQuestionReceipt, sent, resultUnknown, resolved
        case failed(IslandConfirmationDecision, IslandDetailText)
        var canSubmit: Bool { switch self { case .ready, .failed: true; default: false } }
    }
    var showsOriginalQuestionAction: Bool {
        provider == .codex && protocolRequest?.kind == .questions && !canRespond
    }
    var id = UUID(); var question: IslandDetailText; var impact: IslandDetailText
    var resumeOperation = IslandDetailText(""); var phase: Phase = .ready
    var protocolRequest: IslandCodexApprovalRequest?
    var canRespond = false; var queueIndex = 1; var queueCount = 1
    // Local presentation handoff, never an approval or an answer.
    var sourceTaskID: Int?
    var sourceConversationURL: URL?
    var canDismissLocally = false
    var provider: IslandAgentProvider = .codex
}
struct IslandTaskDetailData: Equatable {
    var entries: [IslandTraceEntry]; var confirmation: IslandConfirmation?; var status: IslandTaskStatus
    var removedEntryCount = 0
    var provider: IslandAgentProvider = .codex
    var desktopThreadID: UUID?
    var nativeConversation: IslandConversationTarget?
    var conversationURL: URL? {
        if let nativeConversation, nativeConversation.provider == provider { return nativeConversation.url }
        guard provider == .codex, let desktopThreadID else { return nil }
        return CodexDesktopQuestionInput.conversationURL(for: desktopThreadID)
    }
    var visibleEntries: [IslandTraceEntry] { entries }
    // Older native protocols omit phase. Use their last assistant message only
    // when no explicit final exists; a known commentary/tool is never a result.
    var finalResponse: IslandTraceEntry? {
        entries.last { $0.kind == .result && $0.publicItem?.category == .message }
            ?? entries.last { $0.publicItem?.category == .message && $0.publicItem?.messagePhase == nil }
    }
    var running: Bool { [.thinking, .working, .compacting, .queued].contains(status) }
}
