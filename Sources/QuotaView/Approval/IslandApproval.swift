import AppKit
import SwiftUI
import OSLog

enum IslandTaskTextMetrics {
    static func height(_ text: String, size: CGFloat = 11, semibold: Bool = false,
                       code: Bool = false, width: CGFloat) -> CGFloat {
        let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 2
        let font = code ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
            : NSFont.systemFont(ofSize: size, weight: semibold ? .semibold : .regular)
        let rect = (text as NSString).boundingRect(with: CGSize(width: max(40, width), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font, .paragraphStyle: paragraph])
        return max(18, ceil(rect.height) + 2)
    }
    static func limitedHeight(_ text: String, lines: Int, size: CGFloat = 11,
                              semibold: Bool = false, code: Bool = false, width: CGFloat) -> CGFloat {
        let font = code ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
            : NSFont.systemFont(ofSize: size, weight: semibold ? .semibold : .regular)
        let limit = ceil(font.ascender - font.descender + font.leading) * CGFloat(lines)
            + CGFloat(max(0, lines - 1)) * 2 + 2
        return min(height(text, size: size, semibold: semibold, code: code, width: width), max(18, limit))
    }
}

struct IslandApprovalDecisionOption: Identifiable {
    let action: IslandApprovalAction
    let title: IslandDetailText
    let detail: IslandDetailText
    var id: String { action.id }
    var isRule: Bool { action.result["decision"].object != nil }
}

enum IslandApprovalDecisionChoices {
    static func options(_ request: IslandCodexApprovalRequest) -> [IslandApprovalDecisionOption] {
        request.actions.compactMap { action in
            let decision = action.result["decision"]
            if request.isAntigravity && decision.text == "accept" {
                return .init(action: action, title: action.label, detail: .init(request.params["command"].text))
            }
            switch decision.text {
            case "accept": return .init(action: action, title: .init("仅一次", "Once"), detail: .init("下次仍需确认", "Ask again next time"))
            case "acceptForSession": return .init(action: action, title: .init("本会话", "This session"), detail: .init("本次批准在会话内有效", "This approval lasts for the session"))
            case "acceptAlways": return .init(action: action, title: .init("始终允许", "Always"), detail: .init("写入 Claude Code 权限规则", "Saves a Claude Code permission rule"))
            default:
                if let rule = decision["acceptWithExecpolicyAmendment"].object {
                    let prefix = rule["execpolicy_amendment"]?.array.map(\.text).joined(separator: " ") ?? ""
                    return .init(action: action, title: .init("允许并记住命令规则", "Allow and remember command rule"), detail: .init(prefix))
                }
                let rule = decision["applyNetworkPolicyAmendment"]["network_policy_amendment"]
                if rule.object != nil {
                    return .init(action: action, title: rule["action"].text == "allow"
                        ? .init("允许并记住此域名", "Allow and remember this host") : .init("阻止并记住此域名", "Block and remember this host"),
                        detail: .init(rule["host"].text))
                }
                return nil
            }
        }
    }
    static func selected(_ request: IslandCodexApprovalRequest, id: String?) -> IslandApprovalDecisionOption? {
        let options = options(request)
        return options.first { $0.id == id } ?? options.first { $0.action.result["decision"].text == "accept" }
    }
    static func optionHeight(_ option: IslandApprovalDecisionOption, width: CGFloat, english: Bool, language: AppPreferences.Language? = nil) -> CGFloat {
        IslandTaskTextMetrics.limitedHeight(option.title.value(language ?? (english ? .english : .simplifiedChinese)), lines: 2, size: 12.5, semibold: true, width: width - 58)
            + 3 + IslandTaskTextMetrics.limitedHeight(option.detail.value(language ?? (english ? .english : .simplifiedChinese)), lines: 2, size: option.isRule ? 11 : 11.5, code: option.isRule, width: width - 58) + 16
    }
    static func height(_ request: IslandCodexApprovalRequest, width: CGFloat, english: Bool, language: AppPreferences.Language? = nil) -> CGFloat {
        let options = options(request)
        guard options.count > 1 else { return 0 }
        let scopes = options.filter { !$0.isRule }, rules = options.filter(\.isRule)
        let scopeWidth = (width - CGFloat(max(0, scopes.count - 1)) * 8) / CGFloat(max(1, scopes.count))
        let scopeHeight = scopes.map { optionHeight($0, width: scopeWidth, english: english, language: language) }.max() ?? 0
        return 22 + (scopes.isEmpty ? 0 : scopeHeight + 6)
            + rules.reduce(0) { $0 + optionHeight($1, width: width, english: english, language: language) + 6 } - 6
    }
}

struct IslandApprovalMetrics {
    static let maximumContentViewport: CGFloat = 480
    static let topInset: CGFloat = 8
    static let gap: CGFloat = 12
    static let inset: CGFloat = 14
    static let buttonHeight: CGFloat = 38
    static let inputHeight: CGFloat = 38
    static let footerHeight: CGFloat = IslandChromeMetrics.footerHeight
    static let actionFooterGap: CGFloat = 14
    static var fixedHeight: CGFloat { gap + buttonHeight + actionFooterGap + footerHeight }
    let conversationURL: URL?
    let maximumViewportHeight: CGFloat
    let cardHeight: CGFloat
    let questionHeadingWidth: CGFloat
    let questionHeight: CGFloat
    let impactHeight: CGFloat
    let failureHeight: CGFloat
    let controlsHeight: CGFloat
    let filesHeight: CGFloat
    let decisionsHeight: CGFloat
    let contentHeight: CGFloat
    let contentWidth: CGFloat
    var headerBlockHeight: CGFloat { Self.topInset + cardHeight + Self.gap }
    let bodyHeight: CGFloat
    var viewportHeight: CGFloat { min(contentHeight, maximumViewportHeight) }
    var pinsTaskCard: Bool {
        viewportHeight >= headerBlockHeight + min(Self.inputHeight, bodyHeight)
    }
    var sectionGap: CGFloat {
        let count = [bodyHeight, decisionsHeight, failureHeight].filter { $0 > 0 }.count
        return min(Self.gap, remainingHeight / CGFloat(max(1, count * 2)))
    }
    private var remainingHeight: CGFloat {
        max(0, viewportHeight - (pinsTaskCard ? headerBlockHeight : 0) - bottomInset)
    }
    var bottomInset: CGFloat { min(IslandBoardLayout.rowSpacing, viewportHeight / 8) }

    // Short sections keep their intrinsic height. Long sections share the remaining viewport.
    var sectionHeights: (body: CGFloat, decisions: CGFloat, failure: CGFloat) {
        let sizes = [bodyHeight, decisionsHeight, failureHeight]
        let present = sizes.filter { $0 > 0 }.sorted()
        var space = remainingHeight - CGFloat(max(0, present.count - 1)) * sectionGap
        var limit: CGFloat = 0
        for (index, size) in present.enumerated() {
            limit = max(0, space) / CGFloat(present.count - index)
            if size >= limit { break }
            space -= size
        }
        return (min(bodyHeight, limit), min(decisionsHeight, limit), min(failureHeight, limit))
    }
    var height: CGFloat { viewportHeight + Self.fixedHeight }

    static func optionHeight(_ label: String, description: String, width: CGFloat) -> CGFloat {
        IslandTaskTextMetrics.limitedHeight(label, lines: 2, size: 12.5, semibold: true, width: width - 58)
            + (description.isEmpty ? 0 : IslandTaskTextMetrics.limitedHeight(description, lines: 2, size: 11.5, width: width - 58) + 3) + 16
    }
    static let questionNumberSize: CGFloat = 22
    static let questionHeadingGap: CGFloat = 10
    static func questionTextWidth(_ width: CGFloat) -> CGFloat { max(40, width - questionNumberSize - questionHeadingGap) }
    static func questionTitleRowHeight(_ question: IslandApprovalQuestion, width: CGFloat) -> CGFloat {
        max(questionNumberSize, IslandTaskTextMetrics.height(question.title, size: 13.5, semibold: true,
            width: questionTextWidth(width)))
    }
    static func questionHeaderLabelHeight(_ question: IslandApprovalQuestion, width: CGFloat) -> CGFloat {
        question.header.isEmpty ? 0 : IslandTaskTextMetrics.height(question.header, size: 11, width: questionTextWidth(width))
    }
    static func questionHeader(_ question: IslandApprovalQuestion, width: CGFloat) -> CGFloat {
        questionTitleRowHeight(question, width: width)
            + (question.header.isEmpty ? 0 : 4 + questionHeaderLabelHeight(question, width: width))
    }
    static func permissionHeight(_ permission: IslandApprovalPermission, width: CGFloat) -> CGFloat {
        max(60, IslandTaskTextMetrics.limitedHeight(permission.title, lines: 2, size: 11, code: true, width: width - 100) + 44)
    }
    static func formFieldHeight(_ field: IslandApprovalField) -> CGFloat {
        let label = IslandTaskTextMetrics.height(field.title + (field.required ? " *" : ""), size: 12, semibold: true, width: 140)
            + (field.schema["description"].text.isEmpty ? 0 : 4 + IslandTaskTextMetrics.height(field.schema["description"].text, width: 140))
        let control = field.schema["type"].text == "array"
            ? CGFloat(field.choices.count) * 32 + CGFloat(max(0, field.choices.count - 1)) * 6 : inputHeight
        return max(label, control) + 24
    }
    init(request: IslandConfirmation, width: CGFloat, english: Bool, maximumViewportHeight: CGFloat, cardHeight: CGFloat = IslandBoardLayout.rowHeight, language: AppPreferences.Language? = nil, conversationURL: URL? = nil) {
        self.conversationURL = conversationURL
        self.maximumViewportHeight = max(0, min(Self.maximumContentViewport, maximumViewportHeight))
        self.cardHeight = cardHeight
        contentWidth = width
        let copy = AppCopy(language: language ?? (english ? .english : .simplifiedChinese))
        let needsInlineLink = conversationURL != nil && !request.showsOriginalQuestionAction && (request.protocolRequest.map { IslandApprovalLayout($0) == .questions } ?? true)
        if needsInlineLink {
            let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
            let labels = [copy.text("前往对话", "Open conversation"), copy.text("打开失败，重试", "Couldn’t open. Retry")]
            let labelWidth = labels.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            questionHeadingWidth = max(40, width - ceil(labelWidth) - 16 - 4 - 8)
        } else { questionHeadingWidth = width }
        let measuredQuestion = IslandTaskTextMetrics.height(request.question.value(language ?? (english ? .english : .simplifiedChinese)), size: 13.5, semibold: true, width: questionHeadingWidth)
        questionHeight = needsInlineLink ? max(IslandTaskDetailMetrics.headerHeight, measuredQuestion) : measuredQuestion
        impactHeight = IslandTaskTextMetrics.height(request.impact.value(language ?? (english ? .english : .simplifiedChinese)), size: 12, width: width - Self.inset * 2)
        let failure: String
        switch request.phase {
        case .failed(_, let message): failure = message.value(language ?? (english ? .english : .simplifiedChinese))
        default: failure = ""
        }
        failureHeight = failure.isEmpty ? 0 : IslandTaskTextMetrics.height(failure, width: width - 48) + 24
        var h: CGFloat = 0
        if let wire = request.protocolRequest {
            switch wire.kind {
            case .questions:
                for (index, q) in wire.questions.enumerated() {
                    var group = Self.questionHeader(q, width: index == 0 ? questionHeadingWidth : width)
                    if !q.options.isEmpty {
                        if IslandApprovalLayout(wire) == .connector {
                            let optionWidth = (width - CGFloat(max(0, q.options.count - 1)) * 8) / CGFloat(max(1, q.options.count))
                            group += 8 + (q.options.map { Self.optionHeight($0["label"].text, description: $0["description"].text, width: optionWidth) }.max() ?? 0)
                        } else {
                            group += q.options.reduce(0) { $0 + Self.optionHeight($1["label"].text, description: $1["description"].text, width: width) + 8 }
                        }
                    }
                    if q.allowsCustomAnswer && request.canRespond { group += 8 + Self.inputHeight }
                    h += group
                }
                h += CGFloat(max(0, wire.questions.count - 1)) * 20
            case .permissions:
                h = wire.permissions.reduce(0) { $0 + Self.permissionHeight($1, width: width) }
                    + CGFloat(max(0, wire.permissions.count - 1)) * 8 + 12 + Self.inputHeight
            case .mcpForm:
                if wire.supportedForm { h = wire.fields.reduce(0) { $0 + Self.formFieldHeight($1) } }
            default: break
            }
        }
        controlsHeight = h
        let changes = request.protocolRequest.flatMap { $0.kind == .fileChange ? $0.contextItem?["changes"].array : nil } ?? []
        let measuredFiles = IslandApprovalTypedMetrics.filesHeight(changes, width: width)
        filesHeight = measuredFiles
        decisionsHeight = request.protocolRequest.map { IslandApprovalDecisionChoices.height($0, width: width, english: english, language: language) } ?? 0
        let impactBlock = request.impact.value(language ?? (english ? .english : .simplifiedChinese)).isEmpty ? 0 : Self.inset * 2 + 16 + 4 + impactHeight + Self.gap
        bodyHeight = request.protocolRequest.map { IslandApprovalTypedMetrics.height($0, width: width, controls: h, filesHeight: measuredFiles, english: english, language: language) }
            ?? (questionHeight + Self.gap + impactBlock + controlsHeight)
        contentHeight = Self.topInset + cardHeight + Self.gap + bodyHeight
            + (decisionsHeight > 0 ? Self.gap + decisionsHeight : 0)
            + (failureHeight > 0 ? Self.gap + failureHeight : 0) + IslandBoardLayout.rowSpacing
    }
}

struct IslandApprovalQuestionHeading: View {
    let question: IslandApprovalQuestion
    let number: Int
    let width: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !question.header.isEmpty {
                Text(question.header)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(IslandApprovalAppearance.muted).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: IslandApprovalMetrics.questionTextWidth(width),
                        height: IslandApprovalMetrics.questionHeaderLabelHeight(question, width: width), alignment: .topLeading)
                    .padding(.leading, IslandApprovalMetrics.questionNumberSize + IslandApprovalMetrics.questionHeadingGap)
            }
            HStack(alignment: .firstTextBaseline, spacing: IslandApprovalMetrics.questionHeadingGap) {
                Text(String(format: "%02d", number))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.80))
                    .frame(width: IslandApprovalMetrics.questionNumberSize, height: IslandApprovalMetrics.questionNumberSize)
                    .background(
                        reduceTransparency ? Color(white: 0.16) : Color.white.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                Text(question.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .tracking(-0.1)
                    .foregroundStyle(Color.white.opacity(0.96)).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: IslandApprovalMetrics.questionTextWidth(width), alignment: .leading)
            }.frame(height: IslandApprovalMetrics.questionTitleRowHeight(question, width: width), alignment: .topLeading)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

// The View and interaction smokes share this entry, including the actual
// request-specific Board binding. Choosing or editing only changes its draft;
// response capability and phase are checked again at the explicit send action.
@MainActor
struct IslandQuestionInteractionEntry {
    let request: IslandConfirmation
    let draft: Binding<IslandApprovalDraft>
    let onDecision: (UUID, IslandConfirmationDecision) -> Void

    private var wire: IslandCodexApprovalRequest? {
        guard let wire = request.protocolRequest, wire.kind == .questions,
              wire.supportedQuestions, !wire.observationOnly else { return nil }
        return wire
    }
    var canEdit: Bool { request.canRespond && request.phase.canSubmit && wire != nil }
    var canConfirm: Bool { confirmationResult != nil }
    var canSkip: Bool {
        guard canEdit, let wire else { return false }
        return wire.questionSkipResult != nil
            || (wire.userInputMode == .asynchronous && wire.desktopHandle?.kind == .asynchronousQuestion)
    }
    private var confirmationResult: IslandApprovalJSON? {
        guard canEdit, let wire, let result = draft.wrappedValue.result(for: wire),
              wire.permits(result) else { return nil }
        return result
    }
    private func question(_ id: String) -> IslandApprovalQuestion? {
        request.protocolRequest?.questions.first { $0.id == id }
    }
    func isSelected(_ label: String, questionID: String) -> Bool {
        guard let question = question(questionID), question.options.contains(where: { $0["label"].text == label }) else { return false }
        return draft.wrappedValue.selections[questionID]?.contains(label) == true
    }
    func isCustomSelected(questionID: String) -> Bool {
        guard let question = question(questionID) else { return false }
        return question.allowsCustomAnswer && draft.wrappedValue.usesCustomAnswer(for: question)
    }
    func isAnswered(questionID: String) -> Bool {
        guard let question = question(questionID) else { return false }
        return draft.wrappedValue.answer(for: question) != nil
    }
    @discardableResult
    func choose(_ label: String, questionID: String) -> Bool {
        guard canEdit, let question = question(questionID),
              question.options.contains(where: { $0["label"].text == label }) else { return false }
        var value = draft.wrappedValue
        value.selectAnswer(label, for: question)
        if request.provider == .codex, wire?.localObservation?.asynchronous == true {
            CodexDesktopQuestionInput.log.notice("Island question choice selected")
        }
        draft.wrappedValue = value
        return true
    }
    @discardableResult
    func chooseCustom(questionID: String) -> Bool {
        guard canEdit, let question = question(questionID), question.allowsCustomAnswer else { return false }
        var value = draft.wrappedValue
        value.selectCustomAnswer(for: question)
        draft.wrappedValue = value
        return true
    }
    @discardableResult
    func edit(_ text: String, questionID: String) -> Bool {
        guard canEdit, let question = question(questionID), question.allowsCustomAnswer else { return false }
        var value = draft.wrappedValue
        value.setAnswer(text, for: question)
        draft.wrappedValue = value
        return true
    }
    func answerBinding(questionID: String) -> Binding<String> {
        .init(get: { draft.wrappedValue.values[questionID] ?? "" },
              set: { _ = edit($0, questionID: questionID) })
    }
    @discardableResult
    func confirm() -> Bool {
        guard let result = confirmationResult else { return false }
        onDecision(request.id, wire?.nativeQuestionCard != nil ? .sendVisibleCodexQuestion(result) : .reply(result))
        return true
    }
    @discardableResult
    func skip() -> Bool {
        guard canSkip else { return false }
        onDecision(request.id, .skipQuestion)
        return true
    }
}

struct IslandApprovalView: View {
    @Environment(\.appLanguage) private var appLanguage
    let task: CodexMultitaskRenderTask
    let metadata: IslandSessionMetadata?
    let request: IslandConfirmation
    let metrics: IslandApprovalMetrics
    let english: Bool
    let visible: Bool
    let playbackEnabled: Bool
    let reduceMotion: Bool
    @Binding var draft: IslandApprovalDraft
    let onDecision: (UUID, IslandConfirmationDecision) -> Void
    var onDismiss: (() -> Void)? = nil
    var showsLocalDismiss = false
    var onArchive: (() -> Void)? = nil
    var progressEffect: AppPreferences.CodexActivityProgressEffect = .dropField
    var utilities: IslandUtilityActions? = nil
    @State private var codexJumpMessage = ""
    @State private var headerVisible = false
    @State private var taskHeaderHovered = false
    private var muted: Color { IslandApprovalAppearance.muted }
    private var secondary: Color { IslandApprovalAppearance.secondary }
    private func text(_ zh: LocalizedCopy, _ en: LocalizedCopy) -> String { AppCopy(language: appLanguage ?? (english ? .english : .simplifiedChinese)).text(zh, en) }
    private var wire: IslandCodexApprovalRequest? { request.protocolRequest }
    var questionInteraction: IslandQuestionInteractionEntry {
        .init(request: request, draft: $draft, onDecision: onDecision)
    }
    private var actions: [IslandApprovalAction] {
        wire?.actions ?? []
    }
    private var firstNegative: IslandApprovalAction? {
        actions.first { $0.result["decision"].text == "decline" || $0.result["action"].text == "decline" || $0.id == "deny" }
    }
    var primaryAction: IslandApprovalAction? {
        if let wire {
            let label: IslandDetailText? = switch wire.kind {
            case .questions: wire.nativeQuestionCard != nil
                ? .init("确认并发送", "Confirm and send") : .init("确认", "Confirm")
            case .permissions: .init("授予所选权限", "Grant selected")
            case .mcpForm: wire.isApprovalOnlyForm ? .init("批准", "Approve") : .init("提交参数", "Submit form")
            case .mcpURL: .init("完成授权，继续", "Authorization complete, continue")
            default: nil
            }
            if let label {
                return .init(id: "submit", label: label, result: draft.result(for: wire) ?? .null, affirmative: true)
            }
        }
        guard var action = wire.flatMap({ IslandApprovalDecisionChoices.selected($0, id: draft.decisionID)?.action })
            ?? actions.first(where: { $0.result["decision"] == .string("accept") }) else { return nil }
        if wire?.isAntigravity == true { return action }
        if wire?.isDSH == true || wire?.isCodexMCPToolApproval == true { action.label = .init("仅本次允许", "Allow once"); return action }
        if let wire, action.result["decision"] == .string("accept") {
            switch wire.kind {
            case .command: action.label = .init("允许执行", "Allow command")
            case .terminalInput: action.label = .init("发送输入", "Send input")
            case .fileChange: action.label = .init("允许修改", "Allow changes")
            case .network: action.label = .init("允许访问", "Allow access")
            default: break
            }
        }
        return action
    }
    private var cancelAction: IslandApprovalAction? {
        guard var action = actions.first(where: { $0.result["decision"].text == "cancel" || $0.result["action"].text == "cancel" }) else { return nil }
        action.label = .init("取消请求", "Cancel request")
        return action
    }
    private var submitting: Bool { if case .submitting = request.phase { true } else { false } }
    private var canDismissLocally: Bool { showsLocalDismiss && onDismiss != nil && !submitting }
    private var submittingTitle: String {
        if wire?.nativeQuestionCard != nil { return text("发送中…", "Sending…") }
        return wire?.isApprovalOnlyForm == true ? text("批准中…", "Approving…") : text("提交中…", "Submitting…")
    }

    var body: some View {
        VStack(spacing: 0) {
            requestContent
                .padding(.horizontal, IslandBoardLayout.listInset)
            actionBar.padding(.horizontal, IslandBoardLayout.listInset).padding(.top, IslandApprovalMetrics.gap)
            IslandChromeFooter {
                Text(request.provider.displayName + " · " + (request.canRespond ? text("可处理", "Interactive") : text("仅查看", "Read-only")))
                    .lineLimit(1)
            } trailing: {
                Text(footerStatus).lineLimit(1).truncationMode(.tail)
                if let utilities { utilities }
            }.padding(.top, IslandApprovalMetrics.actionFooterGap)
        }.frame(height: metrics.height, alignment: .top)
            .preferredColorScheme(.dark)
    }

    private var actionBar: some View {
        IslandApprovalActionLayout {
            if !request.canRespond || wire?.kind == .nativeOnly || (wire?.kind == .mcpForm && wire?.supportedForm == false) || (wire?.kind == .questions && wire?.supportedQuestions == false) || wire?.kind == .mcpURL {
                specialButton(request.provider == .openCode ? text("在 OpenCode 中处理", "Continue in OpenCode") : request.provider == .antigravity ? text("在 Antigravity 中处理", "Continue in Antigravity") : isDSH ? text("在 DeepSeek Harness 中处理", "Continue in DeepSeek Harness") : isClaude ? text("在终端处理", "Use terminal") : request.provider == .codex ? (wire?.kind == .questions && metrics.conversationURL != nil ? text("前往原题", "Open original question") : text("在 Codex 处理", "Open Codex")) : text("在原会话中处理", "Use original chat"), icon: "arrow.up.right", enabled: true) { openOriginalConversation() }
                if showsLocalDismiss { localDismissButton }
            } else if wire?.kind == .questions {
                if let delegate = actions.first(where: { $0.id == "dshDelegate" }) {
                    actionButton(delegate)
                } else if wire?.isOpenCode == true || wire?.isAntigravity == true || wire?.userInputMode == .asynchronous || (showsLocalDismiss && !request.phase.canSubmit) {
                    if showsLocalDismiss { localDismissButton }
                } else {
                    Button { questionInteraction.skip() } label: {
                        Text(text("跳过", "Skip")).font(.system(size: 12.5, weight: .medium))
                            .frame(maxWidth: .infinity).frame(height: IslandApprovalMetrics.buttonHeight)
                    }.buttonStyle(IslandApprovalActionStyle(primary: false)).disabled(!questionInteraction.canSkip)
                        .help(text("跳过这些问题并通知 \(agentName)", "Skip these questions and notify \(agentName)"))
                }
                if let action = primaryAction { actionButton(action, primary: true) }
            } else {
            if let action = actions.first(where: { $0.result["decision"].text == "dshDelegate" }) { actionButton(action) }
            if let action = cancelAction { actionButton(action) }
            if let action = firstNegative { actionButton(action, destructive: true) }
            if wire?.kind == .mcpURL && !draft.openedURL {
                specialButton(text("打开授权页面", "Open authorization page"), icon: "arrow.up.right", enabled: wire?.url != nil) { draft.openedURL = true }
            } else if wire?.kind == .nativeOnly || (wire?.kind == .mcpForm && wire?.supportedForm == false) {
                specialButton(isClaude ? text("在终端验证", "Verify in terminal") : text("在 Codex 中验证", "Verify in Codex"), icon: "arrow.up.right", enabled: true) { openOriginalConversation() }
            } else if let action = primaryAction { actionButton(action, primary: true) }
            else if firstNegative == nil {
                specialButton(isClaude ? text("在终端处理", "Continue in terminal") : text("在 Codex 中处理", "Continue in Codex"), icon: "arrow.up.right", enabled: true) { openOriginalConversation() }
            }
            if showsLocalDismiss { localDismissButton }
            }
        }
    }

    private var localDismissButton: some View {
        Button {
            guard canDismissLocally else { return }
            onDismiss?()
        } label: {
            Text(text("隐藏此提醒", "Hide reminder")).font(.system(size: 12.5, weight: .medium))
                .frame(maxWidth: .infinity).frame(height: IslandApprovalMetrics.buttonHeight)
        }.buttonStyle(IslandApprovalActionStyle(primary: false)).disabled(!canDismissLocally)
            .help(text("仅隐藏灵动岛提醒，请在\(handlerName)继续处理", "Hide this island reminder; continue in \(handlerNameEnglish)"))
    }

    private func pinnedTaskCard(width: CGFloat) -> some View {
        IslandTaskCard(progressEffect: progressEffect, task: task, selected: true, metadata: metadata, english: english,
            playback: false, effectVisible: visible && playbackEnabled && task.playbackEnabled,
            reduceMotion: reduceMotion, subagentsVisible: visible && playbackEnabled,
            hovered: taskHeaderHovered, showsArchiveButton: onArchive != nil, cardWidth: width)
            .overlay(alignment: Alignment(horizontal: .trailing, vertical: .islandTaskHeader)) {
                if let onArchive {
                    IslandTaskArchiveButton(english: english, showsArchiveIcon: taskHeaderHovered, provider: task.provider, action: onArchive)
                        .padding(.trailing, IslandBoardLayout.contentInset)
                        .alignmentGuide(.islandTaskHeader) { $0[VerticalAlignment.center] }
                }
            }
            .contentShape(IslandBoardLayout.rowShape)
            .onHover { taskHeaderHovered = $0 }
    }

    var requestContent: some View {
        let heights = metrics.sectionHeights
        return VStack(spacing: 0) {
            if metrics.pinsTaskCard {
                pinnedTaskCard(width: metrics.contentWidth)
                    .padding(.top, IslandApprovalMetrics.topInset)
                    .padding(.bottom, IslandApprovalMetrics.gap)
            }
            VStack(alignment: .leading, spacing: metrics.sectionGap) {
                if let wire {
                    IslandApprovalTypedContent(
                        request: wire, width: metrics.contentWidth, english: english,
                        openedURL: draft.openedURL, handoffMessage: codexJumpMessage, conversationURL: metrics.conversationURL,
                        controlsHeight: metrics.controlsHeight, filesHeight: metrics.filesHeight,
                        overflow: max(0, metrics.bodyHeight - heights.body)
                    ) {
                        AnyView(requestControls(wire))
                    }
                    .frame(height: heights.body, alignment: .top)
                } else {
                    legacyRequestBody.approvalViewport(document: metrics.bodyHeight, available: heights.body)
                }
                if let wire, metrics.decisionsHeight > 0 {
                    decisionChoices(wire).approvalViewport(document: metrics.decisionsHeight, available: heights.decisions)
                }
                if let failure = failureMessage {
                    failurePanel(failure).approvalViewport(document: metrics.failureHeight, available: heights.failure)
                }
            }
            .padding(.bottom, metrics.bottomInset)
        }
    }

    private func requestControls(_ wire: IslandCodexApprovalRequest) -> some View {
        controls(wire)
            .disabled(wire.kind == .questions ? !questionInteraction.canEdit : !request.canRespond || !request.phase.canSubmit)
            .overlay(alignment: .topTrailing) {
                if IslandApprovalLayout(wire) == .questions {
                    let first = wire.questions.first
                    let offset = first.map { $0.header.isEmpty ? 0 : IslandApprovalMetrics.questionHeaderLabelHeight($0, width: metrics.questionHeadingWidth) + 4 } ?? 0
                    questionConversationButton
                        .frame(height: IslandApprovalMetrics.questionNumberSize)
                        .padding(.top, offset)
                }
            }
    }

    private var legacyRequestBody: some View {
        VStack(alignment: .leading, spacing: IslandApprovalMetrics.gap) {
            HStack(spacing: 0) {
                Text(request.question.value(appLanguage ?? (english ? .english : .simplifiedChinese))).font(.system(size: 13, weight: .semibold)).lineSpacing(2)
                    .foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    .frame(width: metrics.questionHeadingWidth, alignment: .leading)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                questionConversationButton
            }.frame(height: metrics.questionHeight)
            if !request.impact.value(appLanguage ?? (english ? .english : .simplifiedChinese)).isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(wire == nil ? text("请求状态", "Request status") : text("请求内容与范围", "Request and scope"))
                        .font(.system(size: 10.5, weight: .medium)).foregroundStyle(IslandApprovalAppearance.subtle).frame(height: 16)
                    Text(request.impact.value(appLanguage ?? (english ? .english : .simplifiedChinese))).font(.system(size: 12)).lineSpacing(2)
                        .foregroundStyle(Color.white.opacity(0.84)).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).frame(height: metrics.impactHeight, alignment: .topLeading)
                        .textSelection(.enabled)
                }.padding(IslandApprovalMetrics.inset).frame(maxWidth: .infinity, alignment: .leading)
                    .background(IslandApprovalAppearance.codeSurface, in: RoundedRectangle(cornerRadius: IslandApprovalAppearance.radius, style: .continuous))
            }
        }
    }

    private func failurePanel(_ failure: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 12, weight: .medium))
                .frame(width: 16)
            Text(failure).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.font(.system(size: 11.5, weight: .regular)).foregroundStyle(Color(red: 1, green: 0.56, blue: 0.54))
            .padding(12).frame(height: metrics.failureHeight, alignment: .topLeading)
            .background(Color(red: 0.22, green: 0.075, blue: 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    @ViewBuilder private var questionConversationButton: some View {
        if !request.showsOriginalQuestionAction, let url = metrics.conversationURL {
            IslandConversationButton(url: url, language: appLanguage ?? (english ? .english : .simplifiedChinese), fontSize: 11.5)
                .fixedSize().id(url)
        }
    }
    private var failureMessage: String? {
        switch request.phase {
        case .failed(_, let message): message.value(appLanguage ?? (english ? .english : .simplifiedChinese))
        default: nil
        }
    }
    @ViewBuilder private func controls(_ request: IslandCodexApprovalRequest) -> some View {
        switch request.kind {
        case .questions:
            VStack(alignment: .leading, spacing: 20) {
                ForEach(Array(request.questions.enumerated()), id: \.offset) { index, q in
                    VStack(alignment: .leading, spacing: 8) {
                        IslandApprovalQuestionHeading(question: q, number: index + 1, width: index == 0 ? metrics.questionHeadingWidth : metrics.contentWidth)
                            .frame(width: index == 0 ? metrics.questionHeadingWidth : metrics.contentWidth, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if IslandApprovalLayout(request) == .connector {
                            HStack(spacing: 8) {
                                let optionWidth = (metrics.contentWidth - CGFloat(max(0, q.options.count - 1)) * 8) / CGFloat(max(1, q.options.count))
                                let rowHeight = q.options.map { IslandApprovalMetrics.optionHeight($0["label"].text,
                                    description: $0["description"].text, width: optionWidth) }.max() ?? 0
                                ForEach(Array(q.options.enumerated()), id: \.offset) { _, option in
                                    optionButton(q, option: option, width: optionWidth, height: rowHeight)
                                }
                            }
                        } else { ForEach(Array(q.options.enumerated()), id: \.offset) { _, option in optionButton(q, option: option) } }
                        if q.allowsCustomAnswer && self.request.canRespond {
                            IslandApprovalInput(placeholder: text(q.options.isEmpty ? "输入你的回答" : "自行输入…",
                                q.options.isEmpty ? "Your answer" : "Enter your own answer…"), secret: q.secret,
                                value: questionInteraction.answerBinding(questionID: q.id),
                                selected: questionInteraction.isCustomSelected(questionID: q.id),
                                onSelect: { questionInteraction.chooseCustom(questionID: q.id) })
                        }
                    }
                }
            }
        case .permissions:
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 8) {
                    ForEach(request.permissions) { permission in
                        let selected = draft.selections["permissions"]?.contains(permission.id) == true
                        Button { selectionBinding("permissions", value: permission.id).wrappedValue.toggle() } label: {
                            HStack(spacing: 12) {
                                Image(systemName: permission.group == "network" ? "network" : permission.group == "write" ? "square.and.pencil" : "folder")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(selected ? .white : Color.white.opacity(0.62))
                                    .frame(width: 32, height: 32)
                                    .background(Color.white.opacity(selected ? 0.14 : 0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(permission.group == "network" ? text("访问网络", "Network access")
                                        : permission.group == "read" ? text("读取文件", "Read files")
                                        : permission.group == "write" ? text("写入文件", "Write files") : text("文件访问", "File access"))
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(selected ? .white : Color.white.opacity(0.80))
                                    Text(permission.group == "network" ? text("允许此任务建立网络连接", "Allow network connections for this task")
                                        : permission.group == "read" || permission.group == "write" ? permission.value.text : permission.title)
                                        .font(.system(size: permission.group == "network" ? 11.5 : 11, design: permission.group == "network" ? .default : .monospaced))
                                        .foregroundStyle(selected ? Color.white.opacity(0.84) : Color.white.opacity(0.48))
                                        .lineSpacing(2).lineLimit(2).truncationMode(.middle)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                selectionMark(selected, multiple: true)
                            }.padding(.horizontal, 14).frame(height: IslandApprovalMetrics.permissionHeight(permission, width: metrics.contentWidth))
                        }.buttonStyle(IslandApprovalSelectionStyle(selected: selected))
                            .accessibilityValue(selected ? text("已选择", "Selected") : text("未选择", "Not selected"))
                    }
                }
                HStack(spacing: 12) {
                    Text(text("授权期限", "Access duration"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.56))
                    Spacer()
                    HStack(spacing: 6) {
                        scopeButton(text("仅本轮", "This turn"), session: false)
                        scopeButton(text("本会话", "This session"), session: true)
                    }.frame(width: 240)
                }.frame(height: IslandApprovalMetrics.inputHeight)
            }
        case .mcpForm:
            if request.supportedForm && !request.isApprovalOnlyForm {
                let shape = RoundedRectangle(cornerRadius: IslandApprovalAppearance.radius, style: .continuous)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(request.fields.enumerated()), id: \.element.id) { index, field in
                        formField(field).overlay(alignment: .top) {
                            if index > 0 { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 0.5).padding(.horizontal, 14) }
                        }
                    }
                }
                .background(Color.white.opacity(0.05), in: shape)
            }
        default: EmptyView()
        }
    }
    private func formField(_ field: IslandApprovalField) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                (Text(field.title) + (field.required ? Text(" *").foregroundColor(Color(red: 1, green: 0.52, blue: 0.50)) : Text("")))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.94))
                    .fixedSize(horizontal: false, vertical: true)
                if !field.schema["description"].text.isEmpty {
                    Text(field.schema["description"].text)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.52)).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.frame(width: 140, alignment: .leading)
            Group {
                if field.schema["type"].text == "array" {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(field.choices.enumerated()), id: \.offset) { _, choice in
                            let selected = draft.selections[field.id]?.contains(choice.pretty) == true
                            Button { selectionBinding(field.id, value: choice.pretty).wrappedValue.toggle() } label: {
                                HStack(spacing: 8) {
                                    selectionMark(selected, multiple: true)
                                    Text(field.label(for: choice))
                                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? .white : Color.white.opacity(0.78))
                                    Spacer()
                                }.padding(.horizontal, 12).frame(height: 32)
                            }.buttonStyle(IslandApprovalSelectionStyle(selected: selected))
                                .accessibilityValue(selected ? text("已选择", "Selected") : text("未选择", "Not selected"))
                        }
                    }
                } else if field.schema["type"].text == "boolean" {
                    HStack(spacing: 6) {
                        booleanButton(field, value: "true", label: text("是", "Yes"))
                        booleanButton(field, value: "false", label: text("否", "No"))
                    }.accessibilityLabel(field.title)
                } else if !field.choices.isEmpty {
                    let menuShape = RoundedRectangle(cornerRadius: IslandApprovalAppearance.radius, style: .continuous)
                    Menu {
                        Button(text("清除选择", "Clear selection")) { draft.values[field.id] = "" }
                        ForEach(Array(field.choices.enumerated()), id: \.offset) { _, choice in
                            Button(field.label(for: choice)) { draft.values[field.id] = choice.text.isEmpty ? choice.pretty : choice.text }
                        }
                    } label: {
                        HStack {
                            let chosen = field.choices.first { ($0.text.isEmpty ? $0.pretty : $0.text) == (draft.values[field.id] ?? "") }
                            Text(chosen.map { field.label(for: $0) } ?? text("请选择", "Choose an option"))
                                .font(.system(size: 12.5, weight: .regular))
                                .foregroundStyle(chosen == nil ? IslandApprovalAppearance.subtle : .white)
                                .lineLimit(1).truncationMode(.tail)
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(IslandApprovalAppearance.muted)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: IslandApprovalMetrics.inputHeight)
                        .background(Color.black.opacity(0.38), in: menuShape)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).accessibilityLabel(field.title)
                } else {
                    IslandApprovalInput(placeholder: text("请输入", "Enter value"), secret: false, value: valueBinding(field.id))
                        .accessibilityLabel(field.title)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.font(.system(size: 12)).padding(.horizontal, 14).padding(.vertical, 12)
            .frame(height: IslandApprovalMetrics.formFieldHeight(field), alignment: .top)
    }
    private func booleanButton(_ field: IslandApprovalField, value: String, label: String) -> some View {
        let selected = draft.values[field.id] == value
        return Button { draft.values[field.id] = value } label: {
            HStack(spacing: 8) {
                selectionMark(selected, multiple: false)
                Text(label)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .white : Color.white.opacity(0.78))
                    .lineLimit(1).truncationMode(.tail)
            }.frame(maxWidth: .infinity).frame(height: IslandApprovalMetrics.inputHeight)
        }.buttonStyle(IslandApprovalSelectionStyle(selected: selected))
            .accessibilityValue(selected ? text("已选择", "Selected") : text("未选择", "Not selected"))
    }
    private func scopeButton(_ label: String, session: Bool) -> some View {
        let selected = draft.sessionScope == session
        return Button { draft.sessionScope = session } label: {
            Text(label)
                .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white : Color.white.opacity(0.68))
                .frame(maxWidth: .infinity).frame(height: IslandApprovalMetrics.inputHeight)
        }.buttonStyle(IslandApprovalSelectionStyle(selected: selected))
            .accessibilityValue(selected ? text("已选择", "Selected") : text("未选择", "Not selected"))
    }
    @ViewBuilder private func optionButton(_ q: IslandApprovalQuestion, option: IslandApprovalJSON, width: CGFloat? = nil, height: CGFloat? = nil) -> some View {
        let label = option["label"].text
        let availableWidth = width ?? metrics.contentWidth
        let selected = questionInteraction.isSelected(label, questionID: q.id)
        let content = HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(selected ? .white : Color.white.opacity(0.78))
                    .lineSpacing(2)
                    .lineLimit(2).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: IslandTaskTextMetrics.limitedHeight(label, lines: 2, size: 12.5, semibold: true, width: availableWidth - 58), alignment: .topLeading)
                if !option["description"].text.isEmpty {
                    Text(option["description"].text)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(selected ? Color.white.opacity(0.86) : Color.white.opacity(0.46))
                        .lineSpacing(2)
                        .lineLimit(2).truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: IslandTaskTextMetrics.limitedHeight(option["description"].text, lines: 2, size: 11.5, width: availableWidth - 58), alignment: .topLeading)
                }
            }.fixedSize(horizontal: false, vertical: true)
            if request.canRespond { selectionMark(selected, multiple: false) }
        }.padding(.horizontal, 14).frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: height ?? IslandApprovalMetrics.optionHeight(label, description: option["description"].text, width: availableWidth))
        if request.canRespond {
            Button { questionInteraction.choose(label, questionID: q.id) } label: { content }
                .buttonStyle(IslandApprovalSelectionStyle(selected: selected))
                .contextMenu { copyContentButton(label + (option["description"].text.isEmpty ? "" : "\n" + option["description"].text)) }
                .accessibilityValue(selected ? text("已选择", "Selected") : text("未选择", "Not selected"))
        } else {
            content.accessibilityElement(children: .combine)
        }
    }
    private func selectionMark(_ selected: Bool, multiple: Bool) -> some View {
        Image(systemName: multiple ? (selected ? "checkmark.square.fill" : "square") : (selected ? "checkmark.circle.fill" : "circle"))
            .font(.system(size: selected ? 17 : 16, weight: .regular))
            .foregroundStyle(selected ? Color.white : Color.white.opacity(0.24))
            .frame(width: 20, height: 20)
    }
    private func answered(_ question: IslandApprovalQuestion) -> Bool {
        questionInteraction.isAnswered(questionID: question.id)
    }
    var footerStatus: String {
        if !codexJumpMessage.isEmpty { return codexJumpMessage }
        switch request.phase {
        case .submitting: return submittingTitle
        case .failed(_, let reason): return reason.value(appLanguage ?? (english ? .english : .simplifiedChinese))
        case .awaitingQuestionReceipt: return text("等待 Codex 确认收件", "Waiting for Codex to confirm receipt")
        case .sent: return text("已发送，等待 \(agentName) 确认", "Sent, awaiting \(agentName) confirmation")
        case .resultUnknown: return text("结果未确认，请在\(handlerName)核对", "Result unconfirmed; check in \(handlerNameEnglish)")
        case .resolved: return text("请求已处理", "Request resolved")
        default: break
        }
        if request.provider == .codex, !request.canRespond, wire?.kind == .questions, wire?.supportedQuestions == true {
            if wire?.localObservation?.asynchronous == true {
                return text("请在 Codex 原对话中选择", "Choose an answer in the original Codex chat")
            }
            return text("暂时无法向 Codex 提交回答", "Cannot submit to Codex right now")
        }
        if !request.canRespond { return text("请在\(handlerName)处理", "Handle this request in \(handlerNameEnglish)") }
        guard let wire else { return text("等待选择", "Awaiting a choice") }
        switch wire.kind {
        case .questions:
            if wire.nativeQuestionCard != nil { return text("确认后发送到当前原题", "Confirm to send the answer in the original question") }
            return text("已填写 \(wire.questions.filter { answered($0) }.count) / \(wire.questions.count) · 确认后发送",
                "\(wire.questions.filter { answered($0) }.count) of \(wire.questions.count) ready · Confirm to send")
        case .permissions:
            return text("已选 \((draft.selections["permissions"] ?? []).count) 项 · \(draft.sessionScope ? "本会话" : "仅本轮")",
                "\((draft.selections["permissions"] ?? []).count) selected · \(draft.sessionScope ? "This session" : "This turn")")
        case .mcpForm:
            if wire.isApprovalOnlyForm { return text("批准后继续", "Resumes after approval") }
            return draft.result(for: wire) == nil ? text("请填写必填项并检查格式", "Complete required fields in the requested format") : text("参数已就绪", "Ready to submit")
        case .mcpURL: return draft.openedURL ? text("完成授权后继续", "Continue when authorization is complete") : text("请打开授权页面", "Open the authorization page")
        case .nativeOnly: return text("请在\(handlerName)处理", "Continue in \(handlerNameEnglish)")
        default: return text("确认后继续", "Resumes after approval")
        }
    }
    private func decisionChoices(_ request: IslandCodexApprovalRequest) -> some View {
        let options = IslandApprovalDecisionChoices.options(request)
        let scopes = options.filter { !$0.isRule }
        let rules = options.filter(\.isRule)
        return VStack(alignment: .leading, spacing: 6) {
            Text(request.kind == .network ? text("访问范围与规则", "Access scope and rules") : text("批准范围", "Approval scope"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.56))
                .frame(height: 16)
            if !scopes.isEmpty {
                let width = (metrics.contentWidth - CGFloat(max(0, scopes.count - 1)) * 8) / CGFloat(scopes.count)
                let height = scopes.map { IslandApprovalDecisionChoices.optionHeight($0, width: width, english: english, language: appLanguage) }.max() ?? 0
                HStack(spacing: 8) {
                    ForEach(scopes) { option in decisionOption(option, request: request, width: width, height: height) }
                }
            }
            ForEach(rules) { option in
                decisionOption(option, request: request, width: metrics.contentWidth,
                    height: IslandApprovalDecisionChoices.optionHeight(option, width: metrics.contentWidth, english: english, language: appLanguage))
            }
        }
    }
    private func decisionOption(_ option: IslandApprovalDecisionOption, request: IslandCodexApprovalRequest, width: CGFloat, height: CGFloat) -> some View {
        let selected = IslandApprovalDecisionChoices.selected(request, id: draft.decisionID)?.id == option.id
        return Button { draft.decisionID = option.id } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(option.title.value(appLanguage ?? (english ? .english : .simplifiedChinese)))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(selected ? .white : Color.white.opacity(0.78))
                        .lineSpacing(2)
                        .lineLimit(2).truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: IslandTaskTextMetrics.limitedHeight(option.title.value(appLanguage ?? (english ? .english : .simplifiedChinese)), lines: 2, size: 12.5, semibold: true, width: width - 58), alignment: .topLeading)
                    Text(option.detail.value(appLanguage ?? (english ? .english : .simplifiedChinese)))
                        .font(.system(size: option.isRule ? 11 : 11.5, weight: .regular, design: option.isRule ? .monospaced : .default))
                        .foregroundStyle(selected ? Color.white.opacity(option.isRule ? 0.90 : 0.86) : Color.white.opacity(option.isRule ? 0.54 : 0.46))
                        .lineSpacing(2)
                        .lineLimit(2).truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: IslandTaskTextMetrics.limitedHeight(option.detail.value(appLanguage ?? (english ? .english : .simplifiedChinese)), lines: 2, size: option.isRule ? 11 : 11.5, code: option.isRule, width: width - 58), alignment: .topLeading)
                }.fixedSize(horizontal: false, vertical: true)
                selectionMark(selected, multiple: false)
            }.padding(.horizontal, 14).frame(maxWidth: .infinity).frame(height: height)
        }.buttonStyle(IslandApprovalSelectionStyle(selected: selected)).disabled(!self.request.phase.canSubmit)
            .contextMenu { copyContentButton(option.title.value(appLanguage ?? (english ? .english : .simplifiedChinese)) + "\n" + option.detail.value(appLanguage ?? (english ? .english : .simplifiedChinese))) }
            .accessibilityValue(selected ? text("已选择", "Selected") : text("未选择", "Not selected"))
    }
    private func copyContentButton(_ value: String) -> some View {
        Button(text("复制完整内容", "Copy full text")) {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value, forType: .string)
        }
    }
    private func valueBinding(_ key: String) -> Binding<String> {
        .init(get: { draft.values[key] ?? "" }, set: { draft.values[key] = $0 })
    }
    private func selectionBinding(_ key: String, value: String) -> Binding<Bool> {
        .init(get: { draft.selections[key]?.contains(value) == true }, set: { enabled in
            var values = draft.selections[key] ?? []
            if enabled { values.insert(value) } else { values.remove(value) }
            draft.selections[key] = values
        })
    }
    private func actionButton(_ action: IslandApprovalAction, primary: Bool = false, destructive: Bool = false) -> some View {
        let enabled = wire?.kind == .questions ? questionInteraction.canConfirm
            : request.canRespond && request.phase.canSubmit && action.result != .null
        return Button { send(action) } label: {
            HStack(spacing: 6) {
                if submitting && primary { ProgressView().controlSize(.small).tint(Color(white: 0.12)) }
                Text(submitting && primary ? submittingTitle : action.label.value(appLanguage ?? (english ? .english : .simplifiedChinese)))
                if primary && !submitting { Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold)) }
            }.font(.system(size: 12.5, weight: primary || destructive ? .semibold : .medium)).frame(maxWidth: .infinity).frame(height: IslandApprovalMetrics.buttonHeight)
        }.buttonStyle(IslandApprovalActionStyle(primary: primary, destructive: destructive)).disabled(!enabled)
            .keyboardShortcut(primary && (wire?.kind == .questions || wire?.kind == .mcpForm) ? KeyboardShortcut(.return, modifiers: .command) : nil)
    }
    private func specialButton(_ title: String, icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
            }.font(.system(size: 12.5, weight: .semibold)).frame(maxWidth: .infinity).frame(height: IslandApprovalMetrics.buttonHeight)
        }.buttonStyle(IslandApprovalActionStyle(primary: true)).disabled(!enabled)
    }
    private func send(_ action: IslandApprovalAction) {
        if wire?.kind == .questions { questionInteraction.confirm(); return }
        guard request.canRespond, request.phase.canSubmit, action.result != .null else { return }
        if wire == nil { onDecision(request.id, action.affirmative ? .allowOnce : .reject) }
        else { onDecision(request.id, .reply(action.result)) }
    }
    private var isDSH: Bool { request.provider == .dsh }
    private var isClaude: Bool { request.provider == .claudeCode }
    private var agentName: String { request.provider.displayName }
    private var handlerName: String { request.provider == .openCode ? "OpenCode" : request.provider == .antigravity ? " Antigravity " : isClaude ? "运行 Claude Code 的终端" : " " + agentName + " " }
    private var handlerNameEnglish: String { request.provider == .openCode ? "OpenCode" : request.provider == .antigravity ? "Antigravity" : isClaude ? "the Claude Code terminal" : agentName }
    private func openOriginalConversation() {
        if request.provider == .codex, wire?.kind == .questions {
            CodexDesktopQuestionInput.log.notice("Island question handed to original conversation")
        }
        if let url = metrics.conversationURL {
            Task { @MainActor in
                if !(await IslandConversationNavigation.open(url)) {
                    codexJumpMessage = text("打开失败，重试", "Couldn’t open. Retry")
                }
            }
            return
        }
        if request.provider == .antigravity { codexJumpMessage = text("请在 Antigravity 中处理。", "Handle this request in Antigravity."); return }
        if request.provider == .openCode {
            codexJumpMessage = text("请在原 OpenCode 会话中处理。", "Use the original OpenCode session.")
            return
        }
        if isDSH { codexJumpMessage = text("请切换到对应的 DeepSeek Harness 客户端处理", "Switch to the corresponding DeepSeek Harness client"); return }
        if isClaude {
            // Claude Code may run in any terminal or IDE; QuotaView cannot identify its window.
            codexJumpMessage = text("请切换到运行 Claude Code 的终端处理", "Switch to the terminal running Claude Code"); return
        }
        if request.provider != .codex {
            codexJumpMessage = text("请在 \(agentName) 中确认。", "Confirm this request in \(agentName).")
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex") else {
            codexJumpMessage = text("未找到 Codex，请手动打开对应任务", "Codex not found; open the task manually"); return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
            Task { @MainActor in
                codexJumpMessage = error == nil ? text("已打开 Codex，请选择对应任务", "Codex opened; select this task")
                    : text("未能打开 Codex，请手动打开对应任务", "Could not open Codex; open the task manually")
            }
        }
    }
}
