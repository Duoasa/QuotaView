import AppKit
import SwiftUI

// Native presentation: presentation follows the supplied Codex request, never a transport.
enum IslandApprovalLayout: String, CaseIterable {
    case dshTool, command, terminalInput, fileChange, network, permissions, connector, questions, toolApproval, form, authorization, verification
    init(_ request: IslandCodexApprovalRequest) {
        if request.kind == .command && (request.isDSH || request.isAntigravity || request.devinProvider != nil || request.isCodexMCPToolApproval) { self = .dshTool; return }
        switch request.kind {
        case .command: self = .command
        case .terminalInput: self = .terminalInput
        case .fileChange: self = .fileChange
        case .network: self = .network
        case .permissions: self = .permissions
        case .questions: self = request.contextItem?["type"].text == "mcpToolCall" ? .connector : .questions
        case .mcpForm: self = request.isApprovalOnlyForm ? .toolApproval : request.supportedForm ? .form : .verification
        case .mcpURL: self = .authorization
        case .nativeOnly: self = .verification
        }
    }
    var icon: String {
        switch self {
        case .dshTool: "checkmark.shield"
        case .command: "terminal"
        case .terminalInput: "keyboard"
        case .fileChange: "doc.badge.gearshape"
        case .network: "network"
        case .permissions: "folder.badge.person.crop"
        case .connector: "square.stack.3d.up"
        case .questions: "text.bubble"
        case .toolApproval: "checkmark.shield"
        case .form: "list.bullet.rectangle"
        case .authorization: "arrow.up.right.square"
        case .verification: "lock.shield"
        }
    }
}

// Shared with measured layout; aligned with 1.0 borderless translucent cards
// and solid opaque dark code/command panels (no translucent-on-translucent nesting).
enum IslandApprovalAppearance {
    static let raised = Color.white.opacity(0.09)
    static let codeSurface = Color(white: 0.075)
    static let codeHeaderSurface = Color(white: 0.105)
    static let border = Color.white.opacity(0.08)
    static let secondary = Color.white.opacity(0.76)
    static let muted = Color.white.opacity(0.54)
    static let subtle = Color.white.opacity(0.42)
    static let radius: CGFloat = 12
    static let codeRadius: CGFloat = 10
    static let buttonRadius: CGFloat = 12
}

struct IslandApprovalSelectionStyle: ButtonStyle {
    var selected = false
    func makeBody(configuration: Configuration) -> some View {
        Surface(configuration: configuration, selected: selected)
    }
    private struct Surface: View {
        let configuration: Configuration
        let selected: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @Environment(\.colorSchemeContrast) private var contrast
        @State private var hovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: IslandApprovalAppearance.radius, style: .continuous)
            let activeHover = hovered && enabled
            let pressed = configuration.isPressed && enabled
            let fill: Color = if reduceTransparency {
                if selected {
                    Color(white: pressed ? 0.25 : 0.28)
                } else {
                    Color(white: pressed ? 0.16 : activeHover ? 0.15 : 0.10)
                }
            } else if selected {
                Color.white.opacity(pressed ? 0.21 : activeHover ? 0.27 : 0.24)
            } else {
                Color.white.opacity(pressed ? 0.12 : activeHover ? 0.10 : 0.05)
            }

            configuration.label
                .background(fill, in: shape)
                .overlay {
                    if selected {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.62), .white.opacity(0.28)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1.25
                        )
                        .allowsHitTesting(false)
                    } else if contrast == .increased {
                        shape.strokeBorder(.white.opacity(0.24), lineWidth: 0.5)
                            .allowsHitTesting(false)
                    }
                }
                .shadow(color: .black.opacity(selected ? 0.26 : 0), radius: selected ? 10 : 0, y: selected ? 3 : 0)
                .scaleEffect(pressed && !reduceMotion ? 0.992 : 1)
                .opacity(enabled ? (pressed ? 0.92 : 1) : 0.55)
                .contentShape(shape)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: selected)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: pressed)
                .onHover { hovered = $0 }
                .onDisappear { hovered = false }
                .modifier(IslandApprovalElementFade())
        }
    }
}

struct IslandApprovalInput: View {
    let placeholder: String
    let secret: Bool
    @Binding var value: String
    var selected: Bool? = nil
    var onSelect: (() -> Void)? = nil
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.islandLiquidGlassEnabled) private var liquid
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: IslandApprovalAppearance.radius, style: .continuous)
        let activeRing = focused || selected == true
        HStack(spacing: 8) {
            if secret { Image(systemName: "lock").font(.system(size: 11.5)).foregroundStyle(IslandApprovalAppearance.muted) }
            Group {
                if secret { SecureField(placeholder, text: $value, prompt: Text(placeholder).foregroundStyle(IslandApprovalAppearance.subtle)) }
                else { TextField(placeholder, text: $value, prompt: Text(placeholder).foregroundStyle(IslandApprovalAppearance.subtle)) }
            }.textFieldStyle(.plain).focused($focused).accessibilityLabel(placeholder)
        }
        .font(.system(size: 12.5, weight: .regular)).foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(height: IslandApprovalMetrics.inputHeight)
        .background(
            liquid && !reduceTransparency ? Color.black.opacity(0.38) : IslandApprovalAppearance.codeSurface,
            in: shape
        )
        .overlay {
            if activeRing {
                shape.strokeBorder(Color.white.opacity(0.38), lineWidth: 1)
                    .allowsHitTesting(false)
            } else if contrast == .increased {
                shape.strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: activeRing)
        .contentShape(shape)
        .onTapGesture { guard enabled else { return }; onSelect?(); focused = true }
        .onChange(of: focused) { _, value in
            guard enabled else { focused = false; return }
            if value { onSelect?() }
        }
        .onChange(of: enabled) { _, value in if !value { focused = false } }
    }
}

enum IslandApprovalCodePreview {
    static let maximumLines = 5
    static let maximumCharacters = 2_048
    static let fontSize: CGFloat = 11.5
    static func text(_ value: String) -> String { String(value.prefix(maximumCharacters)) }
    static func height(_ value: String, width: CGFloat) -> CGFloat {
        IslandTaskTextMetrics.limitedHeight(text(value), lines: maximumLines, size: fontSize, code: true, width: width)
    }
    static func isTruncated(_ value: String, width: CGFloat) -> Bool {
        value.count > maximumCharacters
            || IslandTaskTextMetrics.height(text(value), size: fontSize, code: true, width: width) > height(value, width: width)
    }
}

enum IslandApprovalTypedMetrics {
    static let headingHeight: CGFloat = 22
    static let sectionSpacing: CGFloat = 10
    static func text(_ value: String, width: CGFloat, code: Bool = false) -> CGFloat {
        IslandTaskTextMetrics.height(value, size: code ? 11 : 12, code: code, width: width)
    }
    static func code(_ value: String, caption: String, width: CGFloat, complete: Bool = false) -> CGFloat {
        30 + 20 + IslandApprovalCodePreview.height(value, width: width - 28)
            + (caption.isEmpty ? 0 : 0.5 + 16 + IslandTaskTextMetrics.limitedHeight(caption, lines: 2, code: true, width: width - 54))
    }
    static let maximumDiffBodyHeight: CGFloat = 112
    static let maximumArgumentsBodyHeight: CGFloat = 112
    private static let diffGlyphWidth = ceil(NSFont.monospacedSystemFont(ofSize: 11, weight: .regular).maximumAdvancement.width)
    private static let singleDiffLineHeight = text("M", width: 40, code: true)

    static func diffLineHeight(_ line: String, width: CGFloat) -> CGFloat {
        // Printable ASCII uses one fixed-pitch glyph per byte. Leave wrapping, tabs
        // and fallback fonts to the same native text measurement used by the row.
        let bytes = line.utf8
        if diffGlyphWidth > 0, CGFloat(bytes.count) * diffGlyphWidth < width,
           bytes.allSatisfy({ (32...126).contains($0) }) {
            return singleDiffLineHeight + 4
        }
        return text(line, width: width, code: true) + 4
    }
    static func diffText(_ change: IslandApprovalJSON) -> String {
        let raw = change["diff"].text.isEmpty ? change["diff"]["text"].text : change["diff"].text
        let kind = change["kind"]
        let path = change["path"].text
        let header: String
        switch kind["type"].text {
        case "add": header = "*** Add File: " + path
        case "delete": header = "*** Delete File: " + path
        case "update":
            let destination = kind["move_path"].text
            guard !destination.isEmpty || raw.isEmpty else { return raw }
            header = "*** Update File: " + path + (destination.isEmpty ? "" : "\n*** Move to: " + destination)
        default: return raw
        }
        return raw.isEmpty ? header : header + "\n" + raw
    }
    static func diffRawBodyHeight(_ change: IslandApprovalJSON, width: CGFloat, upTo limit: CGFloat = .infinity) -> CGFloat {
        diffRawBodyHeight(lines: diffText(change).components(separatedBy: "\n"), width: width, upTo: limit)
    }
    static func diffRawBodyHeight(lines: [String], width: CGFloat, upTo limit: CGFloat) -> CGFloat {
        var height: CGFloat = 0
        for line in lines {
            height += diffLineHeight(line, width: width - 46)
            if height >= limit { return limit }
        }
        return height
    }
    static func diffBodyHeight(_ change: IslandApprovalJSON, width: CGFloat) -> CGFloat {
        diffRawBodyHeight(change, width: width, upTo: maximumDiffBodyHeight)
    }
    static func diff(_ change: IslandApprovalJSON, width: CGFloat, full: Bool = false) -> CGFloat {
        36 + IslandTaskTextMetrics.limitedHeight(change["path"].text, lines: 1, code: true, width: width - 28)
            + (full ? diffRawBodyHeight(change, width: width) : diffBodyHeight(change, width: width))
    }
    static func filesHeight(_ changes: [IslandApprovalJSON], width: CGFloat) -> CGFloat {
        changes.reduce(0) { $0 + diff($1, width: width, full: changes.count > 1) }
            + CGFloat(max(0, changes.count - 1)) * sectionSpacing
    }
    static func arguments(_ request: IslandCodexApprovalRequest) -> [(String, String)] {
        let arguments = request.contextItem?["arguments"] ?? .null
        if let object = arguments.object {
            return object.keys.sorted().map { ($0, object[$0]!.text.isEmpty ? object[$0]!.pretty : object[$0]!.text) }
        }
        return [("arguments", arguments.pretty)]
    }
    static func argumentsRawBodyHeight(_ request: IslandCodexApprovalRequest, width: CGFloat) -> CGFloat {
        arguments(request).reduce(CGFloat(0)) {
            $0 + max(text($1.0, width: 112, code: true), text($1.1, width: width - 156, code: true)) + 18
        }
    }
    static func argumentsBodyHeight(_ request: IslandCodexApprovalRequest, width: CGFloat) -> CGFloat {
        min(maximumArgumentsBodyHeight, argumentsRawBodyHeight(request, width: width))
    }
    static func argumentsHeight(_ request: IslandCodexApprovalRequest, width: CGFloat) -> CGFloat {
        30 + argumentsBodyHeight(request, width: width)
    }
    static func destinationHeight(name: String, subtitle: String, width: CGFloat) -> CGFloat {
        max(70, 24 + IslandTaskTextMetrics.height(name, size: 14, semibold: true, width: width - 180)
            + 4 + IslandTaskTextMetrics.height(subtitle, size: 11.5, width: width - 180))
    }
    static func height(_ request: IslandCodexApprovalRequest, width: CGFloat, controls: CGFloat, filesHeight: CGFloat, english: Bool, language: AppPreferences.Language? = nil) -> CGFloat {
        let copy = AppCopy(language: language ?? (english ? .english : .simplifiedChinese))
        let reason = request.params["reason"].text
        let note = reason.isEmpty ? 0 : sectionSpacing + 18 + text(reason, width: width - 22)
        switch IslandApprovalLayout(request) {
        case .dshTool: return headingHeight + sectionSpacing + code(request.detail, caption: request.params["cwd"].text, width: width, complete: true) + note
        case .command: return headingHeight + sectionSpacing + code(request.detail, caption: request.params["cwd"].text, width: width) + note
        case .terminalInput: return headingHeight + sectionSpacing + 28 + sectionSpacing + code(request.detail.debugDescription, caption: "", width: width) + note
        case .fileChange:
            let changes = request.contextItem?["changes"].array ?? []
            return headingHeight + sectionSpacing + (changes.isEmpty ? text(request.detail, width: width)
                : filesHeight) + note
        case .network: return headingHeight + sectionSpacing + destinationHeight(name: request.params["networkApprovalContext"]["host"].text,
            subtitle: copy.text("请求网络访问", "Requested network access"), width: width) + note
        case .permissions: return headingHeight + sectionSpacing + controls + note
        case .connector: return headingHeight + sectionSpacing + argumentsHeight(request, width: width) + sectionSpacing + 4 + controls
        case .questions: return controls
        case .toolApproval: return headingHeight + (request.detail.isEmpty ? 0 : sectionSpacing + text(request.detail, width: width))
        case .form: return headingHeight + sectionSpacing + controls + (request.detail.isEmpty ? 0 : sectionSpacing + text(request.detail, width: width))
        case .authorization:
            return headingHeight + sectionSpacing + destinationHeight(name: request.url?.host ?? request.params["serverName"].text,
                subtitle: request.params["serverName"].text, width: width) + sectionSpacing + text(request.params["url"].text, width: width, code: true) + sectionSpacing + 4 + 64
                + (request.detail.isEmpty ? 0 : sectionSpacing + text(request.detail, width: width))
        case .verification: return headingHeight + sectionSpacing + destinationHeight(name: copy.text("在 Codex 中验证", "Verify in Codex"),
            subtitle: request.params["serverName"].text, width: width) + sectionSpacing + text(request.detail, width: width) + sectionSpacing + 36
        }
    }
}

extension View {
    /// Each overflowing section owns its scrolling; the task and action bars stay fixed.
    @ViewBuilder func approvalViewport(document: CGFloat, available: CGFloat?, forceScroll: Bool = false) -> some View {
        if let available {
            if document > available || forceScroll {
                QuotaViewVerticalScrollView(darkSurface: true, trailingInset: 3, topInset: 4, bottomInset: 4) {
                    self.fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: max(0, available))
            } else {
                self.frame(height: document, alignment: .topLeading)
            }
        } else {
            self.fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct IslandApprovalTypedContent: View {
    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let request: IslandCodexApprovalRequest
    let width: CGFloat
    let english: Bool
    let openedURL: Bool
    let handoffMessage: String?
    var conversationURL: URL? = nil
    let controlsHeight: CGFloat
    let filesHeight: CGFloat
    let overflow: CGFloat
    let controls: () -> AnyView
    private var layout: IslandApprovalLayout { .init(request) }
    private var muted: Color { IslandApprovalAppearance.muted }
    private var secondary: Color { IslandApprovalAppearance.secondary }
    private func text(_ zh: LocalizedCopy, _ en: LocalizedCopy) -> String { AppCopy(language: appLanguage ?? (english ? .english : .simplifiedChinese)).text(zh, en) }
    private var reason: String { request.params["reason"].text }
    private var primaryScrollHeight: CGFloat {
        switch layout {
        case .dshTool, .command: IslandApprovalCodePreview.height(request.detail, width: width - 28)
        case .terminalInput: IslandApprovalCodePreview.height(request.detail.debugDescription, width: width - 28)
        case .fileChange:
            if let changes = request.contextItem?["changes"].array, let first = changes.first {
                changes.count == 1 ? IslandApprovalTypedMetrics.diffBodyHeight(first, width: width)
                    : filesHeight
            } else { 0 }
        case .connector: max(controlsHeight, IslandApprovalTypedMetrics.argumentsBodyHeight(request, width: width))
        case .questions, .permissions, .form: controlsHeight
        default: 0
        }
    }

    private var needsCombinedRequestViewport: Bool {
        guard overflow > 0 else { return false }
        let height = primaryScrollHeight
        return height - overflow < min(IslandApprovalMetrics.inputHeight, height)
    }

    var body: some View {
        // When even the heading, explanation and a single control cannot fit together,
        // scroll this request section and expand its evidence inline to avoid nested scrolling.
        if needsCombinedRequestViewport {
            QuotaViewVerticalScrollView(darkSurface: true, trailingInset: 3, topInset: 4, bottomInset: 4) {
                sections(reducingBy: nil).fixedSize(horizontal: false, vertical: true)
            }
            .scrollBounceBehavior(.basedOnSize)
        } else {
            sections(reducingBy: overflow)
        }
    }

    // Keep the other approval layouts out of the type SwiftUI resolves on first display.
    private func section<Content: View>(@ViewBuilder content: () -> Content) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: IslandApprovalTypedMetrics.sectionSpacing, content: content)
            .frame(maxWidth: .infinity, alignment: .leading))
    }

    private func sections(reducingBy reduction: CGFloat?) -> AnyView {
        switch layout {
        case .dshTool:
            return section {
                heading(text("确认工具操作", "Review tool action"), trailing: request.params["toolName"].text)
                codePanel(text("操作参数", "Action parameters"), value: request.detail, caption: request.params["cwd"].text, reduction: reduction)
                if !reason.isEmpty { reasonNote }
            }
        case .command:
            return section {
                heading(text("允许执行这条命令？", "Allow this command?"))
                codePanel(text("执行命令", "Command to run"), value: request.detail, caption: request.params["cwd"].text, reduction: reduction)
                if !reason.isEmpty { reasonNote }
            }
        case .terminalInput:
            return section {
                heading(text("发送终端输入", "Send terminal input"))
                HStack(spacing: 8) {
                    Circle().fill(Color(red: 1, green: 0.76, blue: 0.44)).frame(width: 6, height: 6)
                    Text(text("终端等待输入", "Terminal awaiting input"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.78))
                    Spacer()
                    Text(text("发送后继续", "Resumes after input"))
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(IslandApprovalAppearance.subtle)
                }.frame(height: 28)
                codePanel(text("待发送内容", "Input to send"), value: request.detail.debugDescription,
                    caption: "", trailing: text("换行以 \\n 表示", "Line endings shown as \\n"), reduction: reduction)
                if !reason.isEmpty { reasonNote }
            }
        case .fileChange:
            return section {
                heading(text("检查文件修改", "Review file changes"), trailing: "\(request.contextItem?["changes"].array.count ?? 0) " + text("个文件", "files"))
                let changes = request.contextItem?["changes"].array ?? []
                if changes.count > 1 {
                    VStack(alignment: .leading, spacing: IslandApprovalTypedMetrics.sectionSpacing) {
                        ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
                            diffPanel(change, reduction: nil)
                        }
                    }
                    .approvalViewport(document: filesHeight, available: reduction.map { filesHeight - $0 })
                } else if let change = changes.first {
                    diffPanel(change, reduction: reduction)
                } else {
                    note(request.detail)
                }
                if !reason.isEmpty { reasonNote }
            }
        case .network:
            return section {
                heading(text("允许访问这个地址？", "Allow access to this host?"))
                destination(icon: "globe", name: request.params["networkApprovalContext"]["host"].text,
                    subtitle: text("请求网络访问", "Requested network access"),
                    badge: request.params["networkApprovalContext"]["protocol"].text.uppercased())
                if !reason.isEmpty { reasonNote }
            }
        case .permissions:
            return section {
                heading(text("选择授权范围", "Choose access to grant"), trailing: text("按需勾选", "Select as needed"))
                controls().approvalViewport(document: controlsHeight, available: reduction.map { controlsHeight - $0 })
                if !reason.isEmpty { reasonNote }
            }
        case .connector:
            return section {
                heading(text("确认工具操作", "Review tool action"), trailing: request.contextItem?["server"].text ?? "")
                let argsHeight = IslandApprovalTypedMetrics.argumentsBodyHeight(request, width: width)
                let shrinkControls = controlsHeight >= argsHeight
                argumentsPanel(reduction: reduction.map { shrinkControls ? 0 : $0 })
                controls().approvalViewport(document: controlsHeight, available: reduction.map { controlsHeight - (shrinkControls ? $0 : 0) })
                    .padding(.top, 4)
            }
        case .questions:
            return section {
                controls().approvalViewport(document: controlsHeight, available: reduction.map { controlsHeight - $0 })
            }
        case .toolApproval:
            return section {
                heading(text("批准工具操作", "Approve tool action"))
                if !request.detail.isEmpty { note(request.detail) }
            }
        case .form:
            return section {
                heading(text("填写工具表单", "Complete the tool form"), trailing: text("* 必填", "* Required"))
                controls().approvalViewport(document: controlsHeight, available: reduction.map { controlsHeight - $0 })
                if !request.detail.isEmpty { note(request.detail) }
            }
        case .authorization:
            return section {
                heading(text("连接外部服务", "Connect an external provider"))
                destination(icon: "arrow.up.right.square", name: request.url?.host ?? request.params["serverName"].text,
                    subtitle: request.params["serverName"].text, badge: text("外部授权", "Authorization"))
                note(request.params["url"].text, code: true)
                HStack(spacing: 8) {
                    step(1, title: text("打开授权页面", "Open authorization"), subtitle: text("在服务商页面完成", "Complete with the provider"), complete: openedURL)
                    Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(muted)
                    step(2, title: text("返回并继续", "Return and continue"), subtitle: text("继续任务", "Resume this task"), complete: false)
                }.frame(height: 64).padding(.top, 4)
                if !request.detail.isEmpty { note(request.detail) }
            }
        case .verification:
            return section {
                heading(text("需要身份验证", "Identity verification required"))
                destination(icon: "lock.shield", name: text("在 Codex 中验证", "Verify in Codex"),
                    subtitle: request.params["serverName"].text, badge: "Codex")
                note(request.detail)
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.right")
                    Text(handoffMessage ?? text("请在 Codex 中验证", "Verify in Codex"))
                }.font(.system(size: 11)).foregroundStyle(secondary).frame(height: 36)
            }
        }
    }

    private func heading(_ title: String, trailing: String = "") -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .tracking(-0.15)
                .foregroundStyle(Color.white.opacity(0.96))
            Spacer(minLength: 8)
            if !trailing.isEmpty {
                Text(trailing)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(IslandApprovalAppearance.muted)
                    .lineLimit(1)
            }
            if let url = conversationURL {
                IslandConversationButton(url: url, language: appLanguage ?? (english ? .english : .simplifiedChinese), fontSize: 11.5)
                    .fixedSize().id(url)
            }
        }.frame(height: IslandApprovalTypedMetrics.headingHeight).modifier(IslandApprovalElementFade())
    }
    private func note(_ value: String, code: Bool = false) -> some View {
        Text(value).font(.system(size: code ? 11 : 12, design: code ? .monospaced : .default))
            .foregroundStyle(secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: IslandApprovalTypedMetrics.text(value, width: width, code: code), alignment: .topLeading)
            .textSelection(.enabled).modifier(IslandApprovalElementFade())
    }
    private var reasonNote: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(IslandApprovalAppearance.subtle)
                .frame(width: 14, height: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(text("请求原因", "Reason"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(IslandApprovalAppearance.subtle)
                    .frame(height: 16)
                Text(reason)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(IslandApprovalAppearance.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .frame(height: IslandApprovalTypedMetrics.text(reason, width: width - 22), alignment: .topLeading)
            }
        }.modifier(IslandApprovalElementFade())
    }
    private func codePanel(_ label: String, value: String, caption: String, trailing: String = "", reduction: CGFloat?) -> some View {
        let shape = RoundedRectangle(cornerRadius: IslandApprovalAppearance.codeRadius, style: .continuous)
        let bodyWidth = width - 28
        let overflows = IslandApprovalCodePreview.isTruncated(value, width: bodyWidth)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: layout.icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(IslandApprovalAppearance.muted)
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.72))
                Spacer()
                if !trailing.isEmpty {
                    Text(trailing)
                        .font(.system(size: 10.5, weight: .regular))
                        .foregroundStyle(IslandApprovalAppearance.subtle)
                }
                ApprovalCopyInlineButton(
                    copyLabel: text("复制", "Copy"),
                    copiedLabel: text("已复制", "Copied"),
                    value: value
                )
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(IslandApprovalAppearance.codeHeaderSurface, in: Rectangle())
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.white.opacity(0.06)).frame(height: 0.5).allowsHitTesting(false)
            }
            let previewHeight = IslandApprovalCodePreview.height(value, width: bodyWidth)
            Text(value)
                .font(.system(size: IslandApprovalCodePreview.fontSize, weight: .regular, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.90)).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .approvalViewport(document: previewHeight, available: reduction.map { previewHeight - $0 }, forceScroll: overflows)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            if !caption.isEmpty {
                Rectangle().fill(Color.white.opacity(0.07)).frame(height: 0.5)
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(IslandApprovalAppearance.subtle)
                        .frame(width: 18, height: 18)
                    Text(caption)
                        .font(.system(size: 11, weight: .regular, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.60)).lineSpacing(2)
                        .lineLimit(2).truncationMode(.middle)
                        .frame(height: IslandTaskTextMetrics.limitedHeight(caption, lines: 2, code: true, width: width - 54), alignment: .topLeading)
                        .textSelection(.enabled)
                }.padding(.horizontal, 14).padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(IslandApprovalAppearance.codeSurface, in: shape)
        .clipShape(shape)
        .modifier(IslandApprovalElementFade())
    }
    private func destination(icon: String, name: String, subtitle: String, badge: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: IslandApprovalAppearance.radius, style: .continuous)
        return HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.84))
                .frame(width: 38, height: 38)
                .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.96)).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .frame(height: IslandTaskTextMetrics.height(name, size: 14, semibold: true, width: width - 180), alignment: .topLeading)
                Text(subtitle)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(IslandApprovalAppearance.muted).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: IslandTaskTextMetrics.height(subtitle, size: 11.5, width: width - 180), alignment: .topLeading)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(badge)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.78))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Color.white.opacity(0.10), in: Capsule())
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
        .frame(height: IslandApprovalTypedMetrics.destinationHeight(name: name, subtitle: subtitle, width: width))
        .background(reduceTransparency ? Color(white: 0.11) : Color.white.opacity(0.06), in: shape)
        .modifier(IslandApprovalElementFade())
    }
    private func step(_ number: Int, title: String, subtitle: String, complete: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: IslandApprovalAppearance.radius, style: .continuous)
        return HStack(spacing: 10) {
            Image(systemName: complete ? "checkmark.circle.fill" : "\(number).circle")
                .font(.system(size: 18, weight: complete ? .semibold : .regular))
                .foregroundStyle(complete ? Color(red: 0.34, green: 0.85, blue: 0.56) : Color.white.opacity(0.68))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(complete ? .white : Color.white.opacity(0.90))
                Text(subtitle)
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(IslandApprovalAppearance.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity).frame(height: 64)
        .background(reduceTransparency ? Color(white: complete ? 0.18 : 0.10) : Color.white.opacity(complete ? 0.14 : 0.05), in: shape)
        .overlay {
            if complete {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.36), .white.opacity(0.14)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
            }
        }
    }
    private func argumentsPanel(reduction: CGFloat?) -> some View {
        let shape = RoundedRectangle(cornerRadius: IslandApprovalAppearance.codeRadius, style: .continuous)
        let args = IslandApprovalTypedMetrics.arguments(request)
        let bodyHeight = IslandApprovalTypedMetrics.argumentsBodyHeight(request, width: width)
        let overflows = IslandApprovalTypedMetrics.argumentsRawBodyHeight(request, width: width) > bodyHeight
        let rows = VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(args.enumerated()), id: \.offset) { index, argument in
                HStack(alignment: .top, spacing: 14) {
                    Text(argument.0)
                        .foregroundStyle(IslandApprovalAppearance.muted)
                        .frame(width: 112, alignment: .leading)
                    Text(argument.1)
                        .foregroundStyle(Color.white.opacity(0.90))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.system(size: 11, weight: .regular, design: .monospaced)).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .frame(height: max(IslandApprovalTypedMetrics.text(argument.0, width: 112, code: true),
                    IslandApprovalTypedMetrics.text(argument.1, width: width - 156, code: true)) + 18)
                .overlay(alignment: .top) {
                    if index > 0 {
                        Rectangle().fill(Color.white.opacity(0.06)).frame(height: 0.5).padding(.horizontal, 14).allowsHitTesting(false)
                    }
                }
            }
        }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(IslandApprovalAppearance.muted)
                Text(request.contextItem?["tool"].text ?? "")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.88))
                Spacer()
                Text(text("工具参数", "Arguments"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(IslandApprovalAppearance.subtle)
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(IslandApprovalAppearance.codeHeaderSurface, in: Rectangle())
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.white.opacity(0.06)).frame(height: 0.5).allowsHitTesting(false)
            }
            rows.approvalViewport(document: bodyHeight, available: reduction.map { bodyHeight - $0 }, forceScroll: overflows)
        }
        .background(IslandApprovalAppearance.codeSurface, in: shape)
        .clipShape(shape)
        .modifier(IslandApprovalElementFade())
    }
    private func diffPanel(_ change: IslandApprovalJSON, reduction: CGFloat?) -> some View {
        let shape = RoundedRectangle(cornerRadius: IslandApprovalAppearance.codeRadius, style: .continuous)
        let rawDiff = IslandApprovalTypedMetrics.diffText(change)
        let lines = rawDiff.components(separatedBy: "\n")
        let addedCount = lines.filter { $0.hasPrefix("+") && !$0.hasPrefix("+++") }.count
        let removedCount = lines.filter { $0.hasPrefix("-") && !$0.hasPrefix("---") }.count
        let diffRows = LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(lines.indices, id: \.self) { index in
                let line = lines[index]
                let added = line.hasPrefix("+") && !line.hasPrefix("+++")
                let removed = line.hasPrefix("-") && !line.hasPrefix("---")
                let hunk = line.hasPrefix("@@")
                HStack(alignment: .top, spacing: 8) {
                    Text(added ? "+" : removed ? "−" : " ")
                        .foregroundStyle(added ? Color(red: 0.34, green: 0.85, blue: 0.56) : removed ? Color(red: 1, green: 0.52, blue: 0.50) : Color.white.opacity(0.35))
                        .frame(width: 10)
                    Text(added || removed ? String(line.dropFirst()) : line)
                        .foregroundStyle(hunk ? Color(red: 0.48, green: 0.74, blue: 1.0) : removed ? Color.white.opacity(0.72) : Color.white.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.system(size: 11, weight: .regular, design: .monospaced)).lineSpacing(2)
                .padding(.horizontal, 14).padding(.vertical, 2)
                .frame(minHeight: IslandApprovalTypedMetrics.diffLineHeight(line, width: width - 46))
                .background(
                    added ? Color(red: 0.055, green: 0.14, blue: 0.085)
                        : removed ? Color(red: 0.16, green: 0.07, blue: 0.075) : Color.clear,
                    in: Rectangle()
                )
            }
        }
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(IslandApprovalAppearance.muted)
                    Text((change["path"].text as NSString).lastPathComponent)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.94))
                    Spacer()
                    HStack(spacing: 6) {
                        Text("+\(addedCount)")
                            .foregroundStyle(Color(red: 0.34, green: 0.85, blue: 0.56))
                        Text("−\(removedCount)")
                            .foregroundStyle(Color(red: 1, green: 0.50, blue: 0.48))
                    }
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    ApprovalCopyInlineButton(
                        copyLabel: text("复制", "Copy"),
                        copiedLabel: text("已复制", "Copied"),
                        value: rawDiff
                    )
                }.frame(height: 18)
                Text(change["path"].text)
                    .help(change["path"].text)
                    .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(IslandApprovalAppearance.subtle)
                    .lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
                    .frame(height: IslandTaskTextMetrics.limitedHeight(change["path"].text, lines: 1, code: true, width: width - 28), alignment: .topLeading)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(IslandApprovalAppearance.codeHeaderSurface, in: Rectangle())
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.white.opacity(0.06)).frame(height: 0.5).allowsHitTesting(false)
            }
            if let reduction {
                let limit = IslandApprovalTypedMetrics.maximumDiffBodyHeight
                let document = IslandApprovalTypedMetrics.diffRawBodyHeight(lines: lines, width: width, upTo: limit + 1)
                diffRows.approvalViewport(document: document, available: min(document, limit) - reduction)
            } else {
                diffRows.fixedSize(horizontal: false, vertical: true)
            }
        }
        .background(IslandApprovalAppearance.codeSurface, in: shape)
        .clipShape(shape)
        .modifier(IslandApprovalElementFade())
    }
}

private struct ApprovalCopyInlineButton: View {
    let copyLabel: String
    let copiedLabel: String
    let value: String
    @State private var hovered = false
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 9.5, weight: .medium))
                Text(copied ? copiedLabel : copyLabel)
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(copied ? Color(red: 0.34, green: 0.85, blue: 0.56) : hovered ? .white : Color.white.opacity(0.52))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.12), value: hovered)
        .onHover { hovered = $0 }
        .onDisappear { hovered = false; copied = false }
    }
}

struct IslandApprovalActionStyle: ButtonStyle {
    let primary: Bool
    var destructive = false
    var emphasized = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.islandUsesNativeGlass) private var nativeGlass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered = false

    private func foreground(pressed: Bool) -> Color {
        guard enabled else { return Color.white.opacity(0.36) }
        if destructive {
            if emphasized { return .white }
            return hovered || pressed ? .white : Color(red: 1, green: 0.72, blue: 0.70)
        }
        if primary { return Color(white: 0.08) }
        return hovered || pressed ? .white : Color.white.opacity(0.90)
    }

    private var tint: Color {
        guard enabled else { return .white.opacity(0.04) }
        if destructive {
            return emphasized
                ? Color(red: 0.74, green: 0.12, blue: 0.14).opacity(0.84)
                : Color(nsColor: .systemRed).opacity(0.28)
        }
        if primary { return .white.opacity(0.88) }
        return .white.opacity(0.06)
    }

    private var solidTint: Color {
        guard enabled else { return Color(white: 0.12) }
        if destructive {
            return emphasized
                ? Color(red: 0.74, green: 0.14, blue: 0.16)
                : Color(red: 0.34, green: 0.11, blue: 0.12)
        }
        if primary { return Color(white: 0.94) }
        return Color(white: 0.14)
    }

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: IslandApprovalAppearance.buttonRadius, style: .continuous)
        let pressed = configuration.isPressed && enabled
        configuration.label
            .foregroundStyle(foreground(pressed: pressed))
            .islandGlass(
                shape,
                tint: tint,
                solidTint: solidTint,
                clearSurface: !(enabled && (primary || emphasized)),
                interactive: enabled
            )
            .overlay {
                if contrast == .increased && !primary {
                    shape.strokeBorder(Color.white.opacity(enabled ? 0.30 : 0.14), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
            }
            .brightness(nativeGlass || !enabled ? 0 : pressed ? -0.07 : hovered ? 0.05 : 0)
            .contentShape(shape)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .onHover { hovered = enabled && $0 }
            .onChange(of: enabled) { _, isEnabled in if !isEnabled { hovered = false } }
            .onDisappear { hovered = false }
            .environment(\.colorScheme, .dark)
    }
}

// Allocate the complete action row to the actual buttons; absent actions leave no slot.
struct IslandApprovalActionLayout: Layout {
    private let spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? IslandBoardLayout.expandedWidth - 2 * IslandBoardLayout.listInset,
               height: subviews.isEmpty ? 0 : IslandApprovalMetrics.buttonHeight)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let count = subviews.count
        guard count > 0 else { return }
        let available = max(0, bounds.width - CGFloat(count - 1) * spacing)
        var x = bounds.minX
        for (index, view) in subviews.enumerated() {
            // One fills the row, two split it equally, three use 3:3:4 with primary last.
            let fraction: CGFloat = count == 3 ? (index == 2 ? 0.4 : 0.3) : 1 / CGFloat(count)
            let width = index == count - 1 ? max(0, bounds.maxX - x) : available * fraction
            view.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                       proposal: ProposedViewSize(width: width, height: IslandApprovalMetrics.buttonHeight))
            x += width + spacing
        }
    }
}
