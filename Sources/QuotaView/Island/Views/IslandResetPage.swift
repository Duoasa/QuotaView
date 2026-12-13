import AppKit
import SwiftUI
import QuotaViewCore

// Both card slots live in one fixed canvas. Anchors follow measured layout, so
// language, real values and notch hardware do not require hard-coded origins.
enum IslandResetTicketSlot: Hashable { case usage, reset }
struct IslandResetTicketAnchors: PreferenceKey {
    static var defaultValue: [IslandResetTicketSlot: Anchor<CGRect>] = [:]
    static func reduce(value: inout [IslandResetTicketSlot: Anchor<CGRect>], nextValue: () -> [IslandResetTicketSlot: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

struct IslandResetPageData {
    enum CreditAvailability: Equatable { case unknown, empty, available }
    let snapshot: CurrentCodexPresentation?
    var creditAvailability: CreditAvailability {
        guard let credits else { return .unknown }
        return credits == 0 ? .empty : .available
    }
    var credits: Int? { snapshot?.availableResetCredits.map { max(0, $0) } }
    var remainingPercent: Int? {
        let window = snapshot?.quotaWindows.first { $0.windowDurationMinutes == 10080 } ?? snapshot?.quotaWindows.first
        return (window?.remainingPercent ?? snapshot?.remainingPercent).map { min(100, max(0, $0)) }
    }
    var creditsAfterOne: Int? { credits.map { max(0, $0 - 1) } }
    var canRequestReset: Bool { creditAvailability == .available && remainingPercent != nil }
    func expiringCredits(at now: Date) -> [Date] {
        guard creditAvailability == .available else { return [] }
        let deadline = now.addingTimeInterval(7 * 24 * 60 * 60)
        return (snapshot?.resetCreditExpirations ?? [])
            .filter { $0 > now && $0 <= deadline }
            .sorted()
    }
    func actionTitle(copy: AppCopy) -> String {
        switch creditAvailability {
        case .empty: return copy.text("暂无可用重置卡", "No reset credits available")
        case .unknown: return copy.text("等待重置卡数据", "Waiting for reset credits")
        case .available:
            guard remainingPercent != nil else { return copy.text("等待额度数据", "Waiting for quota data") }
            return copy.text("额度重置", "Quota Reset")
        }
    }
    func caption(copy: AppCopy) -> String {
        switch creditAvailability {
        case .empty: return copy.text("没有可用重置次数", "No reset credits available")
        case .unknown: return copy.text("次数不可用", "Credits unavailable")
        case .available:
            guard canRequestReset else { return copy.text("等待额度数据", "Waiting for quota data") }
            return copy.text("确认后使用 1 次重置机会", "Uses one reset credit after confirmation")
        }
    }
}

struct IslandResetPage: View {
    @Environment(\.appLanguage) private var appLanguage
    let data: IslandResetPageData
    let usageState: IslandUsagePresentation.State
    let english: Bool
    let playbackEnabled: Bool
    let hidesTicket: Bool
    let utilities: IslandUtilityActions
    var maximumHeight: CGFloat? = nil
    let onHeightChange: (CGFloat) -> Void
    var provider: IslandAgentProvider = .codex
    var resetController: CodexResetController? = nil
    var ticketIsEmptyOverride: Bool? = nil
    var isPresented = true
    @State private var copiedCommand = false
    private var isClaude: Bool { provider == .claudeCode }
    static let claudeResetCommand = "/limit-reset"
    private var copy: AppCopy { .init(language: appLanguage ?? (english ? .english : .simplifiedChinese)) }
    private let titleMuted = Color.white.opacity(0.72)
    private let labelMuted = Color.white.opacity(0.58)
    private let bodyMuted = Color.white.opacity(0.68)
    private let bulletMuted = Color.white.opacity(0.38)
    private let captionMuted = Color.white.opacity(0.48)
    private let contentInset: CGFloat = 14

    var body: some View {
        let expiringCredits = data.expiringCredits(at: Date())
        IslandPageLayout(maximumHeight: maximumHeight, onHeightChange: onHeightChange) {
            VStack(spacing: 10) {
                VStack(spacing: 14) {
                    VStack(spacing: 14) {
                        Group {
                            if let resetController, !isClaude {
                                IslandResetAnimatedTicket(controller: resetController,
                                    playbackEnabled: playbackEnabled, isPresented: isPresented,
                                    isEmpty: data.creditAvailability == .empty)
                            } else {
                                IslandResetTicket(playbackEnabled: playbackEnabled, size: IslandResetTicketFlight.cardSize,
                                                  provider: provider, isEmpty: ticketIsEmptyOverride ?? (data.creditAvailability == .empty))
                            }
                        }
                        .opacity(hidesTicket ? 0 : 1)
                        .anchorPreference(key: IslandResetTicketAnchors.self, value: .bounds) { [.reset: $0] }
                        .accessibilityHidden(true)

                        HStack(spacing: 6) {
                            Text(copy.text("额度重置", "Quota reset"))
                                .foregroundStyle(titleMuted)
                            if isClaude {
                                Text(Self.claudeResetCommand)
                                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.white)
                            } else {
                                Text(data.credits.map { copy.text("\($0)次", "\($0) left") } ?? "—")
                                    .foregroundStyle((data.credits ?? 0) > 0 ? .white : Color.white.opacity(0.50))
                                    .monospacedDigit()
                            }
                        }
                        .font(AstaSans.semiBold(16))
                        .tracking(-0.2)
                    }
                    .padding(.top, 10)
                    .padding(.bottom, 4)
                    .frame(maxWidth: .infinity)

                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(usageState.isStale
                                    ? copy.text("上次剩余额度", "Previous remaining quota")
                                    : copy.text("剩余额度", "Remaining quota"))
                                    .font(AstaSans.medium(12))
                                    .foregroundStyle(labelMuted)
                                Spacer(minLength: 8)
                                Text(data.remainingPercent.map { "\($0)%" } ?? "—")
                                    .font(AstaSans.semiBold(14))
                                    .foregroundStyle(data.remainingPercent != nil ? .white : Color.white.opacity(0.44))
                                    .monospacedDigit()
                            }
                            .accessibilityElement(children: .combine)
                            if usageState.isStale {
                                Text(copy.text("显示上次数据", "Showing previous data"))
                                    .font(AstaSans.regular(11))
                                    .foregroundStyle(captionMuted)
                            }
                        }
                        .padding(.horizontal, contentInset)

                        if !isClaude, !expiringCredits.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(Array(expiringCredits.enumerated()), id: \.offset) { index, expiry in
                                    if index > 0 {
                                        Rectangle()
                                            .fill(Color.white.opacity(0.07))
                                            .frame(height: 0.5)
                                            .allowsHitTesting(false)
                                    }
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text(copy.text("即将到期", "Expiring soon"))
                                            .font(AstaSans.semiBold(12))
                                            .foregroundStyle(Color.white.opacity(0.94))
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 8)
                                        let date = expiry.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute()
                                            .locale(Locale(identifier: copy.language.localeIdentifier)))
                                        let fullDate = expiry.formatted(.dateTime.year().month().day().hour().minute().timeZone()
                                            .locale(Locale(identifier: copy.language.localeIdentifier)))
                                        Text(date)
                                            .font(AstaSans.regular(11.5))
                                            .foregroundStyle(bodyMuted)
                                            .monospacedDigit()
                                            .fixedSize()
                                            .help(copy.text("将于 \(fullDate) 到期", "Expires on \(fullDate)"))
                                            .accessibilityLabel(copy.text("将于 \(fullDate) 到期", "Expires on \(fullDate)"))
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .accessibilityElement(children: .combine)
                                }
                            }
                            .padding(.horizontal, contentInset)
                            .padding(.vertical, 12)
                            .islandCardSurface(RoundedRectangle(cornerRadius: 14, style: .continuous),
                                fill: Color(white: 0.075, opacity: 0.72), solid: Color(white: 0.075))
                        }

                        VStack(alignment: .leading, spacing: 9) {
                            if isClaude {
                                Text(copy.text("在 Claude Code 中使用重置", "Use resets in Claude Code"))
                                    .font(AstaSans.semiBold(12.5))
                                    .foregroundStyle(Color.white.opacity(0.96))
                                VStack(alignment: .leading, spacing: 7) {
                                    warning(copy.text("运行 /limit-reset 查看剩余次数与使用期限。", "Run /limit-reset to see resets left and their deadline."))
                                    warning(copy.text("每次重置立即恢复额度，每周重置日保持不变。", "Each reset refills your limits now; your weekly reset day stays the same."))
                                    warning(copy.text("QuotaView 只读取本机数据，不会替你使用重置。", "QuotaView reads local data only and never uses a reset for you."))
                                }
                            } else {
                                switch data.creditAvailability {
                                case .empty:
                                    Text(copy.text("暂无可用重置卡", "No reset credits available"))
                                        .font(AstaSans.semiBold(12.5))
                                        .foregroundStyle(Color.white.opacity(0.96))
                                    Text(copy.text("返回用量页查看额度与恢复时间。", "Return to usage to check your quota and reset time."))
                                        .foregroundStyle(bodyMuted)
                                        .fixedSize(horizontal: false, vertical: true)
                                case .unknown:
                                    Text(copy.text("重置卡数据暂不可用", "Reset credits unavailable"))
                                        .font(AstaSans.semiBold(12.5))
                                        .foregroundStyle(Color.white.opacity(0.96))
                                    Text(copy.text("刷新以获取重置次数。", "Refresh to check reset credits."))
                                        .foregroundStyle(bodyMuted)
                                        .fixedSize(horizontal: false, vertical: true)
                                case .available:
                                    Text(copy.text("⚠️ 重置须知", "⚠️ Before resetting"))
                                        .font(AstaSans.semiBold(12.5))
                                        .foregroundStyle(Color.white.opacity(0.96))
                                    VStack(alignment: .leading, spacing: 7) {
                                        warning(copy.text("重置会消耗 1 次机会。", "Resetting uses one reset credit."))
                                        warning(copy.text("立即重置符合条件的 Codex 用量周期。", "Eligible Codex usage cycles reset immediately."))
                                        warning(copy.text("重置后无法撤销。", "A reset cannot be undone."))
                                    }
                                }
                            }
                        }
                        .font(AstaSans.regular(12))
                        .lineSpacing(3.5)
                        .padding(.horizontal, contentInset)
                        .padding(.vertical, 13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .islandCardSurface(RoundedRectangle(cornerRadius: 14, style: .continuous),
                            fill: Color(white: 0.075, opacity: 0.72),
                            solid: Color(white: 0.075))
                    }

                    if isClaude {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(Self.claudeResetCommand, forType: .string)
                            copiedCommand = true
                        } label: {
                            Text(copiedCommand ? copy.text("已复制，到 Claude Code 中运行", "Copied. Run it in Claude Code.")
                                : copy.text("复制 /limit-reset", "Copy /limit-reset"))
                                .font(AstaSans.semiBold(13.5))
                                .frame(maxWidth: .infinity)
                                .frame(height: IslandApprovalMetrics.buttonHeight)
                        }
                        .buttonStyle(IslandResetActionButtonStyle(destructive: false))
                        .frame(maxWidth: .infinity)
                        .accessibilityHint(copy.text("复制命令，不会使用重置", "Copies the command; no reset is used"))
                    } else if let resetController, data.snapshot != nil {
                        IslandCodexResetControls(controller: resetController, data: data, copy: copy, isCurrent: usageState == .current)
                    } else {
                        Text(copy.text("重置服务不可用", "Reset service unavailable"))
                            .font(AstaSans.regular(11))
                            .foregroundStyle(captionMuted)
                    }
                }

                if isClaude {
                    Text(copy.text("重置次数与期限只在 Claude Code 中显示。", "Resets left and deadlines are shown only in Claude Code."))
                        .font(AstaSans.regular(11))
                        .lineSpacing(2)
                        .foregroundStyle(captionMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, IslandBoardLayout.listInset)
            .padding(.top, 10)
        } footer: {
            IslandChromeFooter {
                Text((data.snapshot?.lastUpdatedAt).map {
                    copy.text("更新于 ", "Updated ") + $0.formatted(date: .omitted, time: .shortened)
                } ?? copy.text("等待更新", "Waiting for data"))
                .lineLimit(1)
            } trailing: { utilities }
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .contain)
        .onChange(of: provider) { _, _ in resetController?.cancelConfirmation(); copiedCommand = false }
        .onChange(of: data.credits) { _, credits in if credits == nil { resetController?.cancelConfirmation() } }
        .onChange(of: isPresented) { _, visible in if !visible { resetController?.cancelConfirmation() } }
    }

    private func warning(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Text("•")
                .foregroundStyle(bulletMuted)
            Text(text)
                .foregroundStyle(bodyMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
// A reversible, sampled 3D flight. Only the card's compositor layers animate;
// both pages retain their final layout throughout the transition.
enum IslandResetTicketFlight {
    static let cardSize = CGSize(width: 201.29, height: 120)
    static let duration: TimeInterval = 0.76
    struct Sample {
        let position: CGPoint
        let transform: CATransform3D
    }
    static func sample(progress: CGFloat, source: CGRect, destination: CGRect) -> Sample {
        let lift = sin(.pi * progress)
        let width = source.width + (destination.width - source.width) * progress
        let height = source.height + (destination.height - source.height) * progress
        var transform = CATransform3DIdentity
        transform.m34 = -1 / 650
        transform = CATransform3DRotate(transform, lift * .pi / 10, 1, 0, 0)
        // Unwrapped yaw completes a full turn; sampled matrices preserve the
        // 90°/180°/270° faces instead of interpolating identical 0°/360° endpoints.
        transform = CATransform3DRotate(transform, -progress * .pi * 2, 0, 1, 0)
        transform = CATransform3DRotate(transform, -lift * .pi / 30, 0, 0, 1)
        transform = CATransform3DScale(transform, width / cardSize.width, height / cardSize.height, 1)
        return Sample(position: .init(x: source.midX + (destination.midX - source.midX) * progress,
            y: source.midY + (destination.midY - source.midY) * progress - 24 * lift), transform: transform)
    }
    // Both directions start moving immediately, then gently overshoot and settle.
    // Reverse the spatial progress on return, keeping the elapsed-time easing forward.
    static func progress(at time: Double) -> CGFloat {
        let t = min(1, max(0, time))
        if t <= 0.72 {
            let u = t / 0.72
            return CGFloat(1.025 * (1 - pow(1 - u, 3)))
        }
        let u = (t - 0.72) / 0.28
        return CGFloat(1 + 0.025 * pow(1 - u, 2))
    }
}

// The next card rises straight from below at its final size and orientation.
// A quick rise and damped rebound settle without changing the card orientation.
enum IslandResetTicketRefill {
    static let padding = CGSize(width: 18, height: 20)
    static let canvasSize = CGSize(width: IslandResetTicketFlight.cardSize.width + padding.width * 2,
                                   height: IslandResetTicketFlight.cardSize.height + padding.height * 2)
    static let duration: TimeInterval = 0.48
    static let entryOffset: CGFloat = 10
    static let lowerFadeHeight: CGFloat = 6
    static func smooth(_ value: Double) -> CGFloat {
        let t = min(1, max(0, value))
        return CGFloat(t * t * (3 - 2 * t))
    }
    static func opacity(at time: Double) -> CGFloat { smooth(time / 0.30) }
    static func sample(at time: Double, source: CGRect, destination: CGRect) -> IslandResetTicketFlight.Sample {
        let t = min(1, max(0, time))
        let travel: CGFloat
        if t < 0.58 {
            travel = 1.4 * smooth(t / 0.58)
        } else if t < 0.80 {
            travel = 1.4 - 0.5 * smooth((t - 0.58) / 0.22)
        } else {
            travel = 0.9 + 0.1 * smooth((t - 0.80) / 0.20)
        }
        return .init(position: CGPoint(x: destination.midX,
            y: source.midY + (destination.midY - source.midY) * travel), transform: CATransform3DIdentity)
    }
}

private final class IslandResetTicketFlightObserver: NSObject, CAAnimationDelegate {
    let onStart: () -> Void
    let onStop: () -> Void
    init(onStart: @escaping () -> Void, onStop: @escaping () -> Void) {
        self.onStart = onStart; self.onStop = onStop
    }
    func animationDidStart(_ anim: CAAnimation) { onStart() }
    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) { onStop() }
}

final class IslandResetTicketFlightHost: NSView {
    override var isFlipped: Bool { true }
    private let card = CALayer()
    private let face = CALayer()
    private let mark = CALayer()
    private let refillMask = CAGradientLayer()
    private var refillClipBottom: CGFloat = 0
    var refillEntrance = false {
        didSet { if refillEntrance != oldValue { updateRefillMask() } }
    }
    var isEmpty = false {
        didSet { if isEmpty != oldValue { applyArtwork() } }
    }
    var provider: IslandAgentProvider = .codex {
        didSet { if provider != oldValue { applyArtwork() } }
    }
    private static let animationKey = "island.reset-ticket.flight"
    private struct Request {
        let serial: UInt64
        let toReset: Bool
        let source: CGRect
        let destination: CGRect
    }
    private var pendingRequest: Request?
    private var animationGeneration: UInt64 = 0
    var onStart: (UInt64) -> Void = { _ in }
    var onCompletion: (UInt64) -> Void = { _ in }
    private var serial: UInt64?
    private var movingToReset = false
    private var startedAt: CFTimeInterval = 0
    private var flightDuration: TimeInterval = 0
    private var startProgress: CGFloat = 0
    private var endProgress: CGFloat = 1
    private var source = CGRect.zero
    private var destination = CGRect.zero
    var flightAnimation: CAAnimationGroup? { card.animation(forKey: Self.animationKey) as? CAAnimationGroup }
    var cardPosition: CGPoint { card.position }
    var cardTransform: CATransform3D { card.transform }
    var cardOpacity: Float { card.opacity }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        refillMask.colors = [NSColor.white.cgColor, NSColor.white.cgColor,
                             NSColor.clear.cgColor, NSColor.clear.cgColor]
        refillMask.startPoint = CGPoint(x: 0.5, y: 0)
        refillMask.endPoint = CGPoint(x: 0.5, y: 1)
        layer?.addSublayer(card)
        card.bounds = CGRect(origin: .zero, size: IslandResetTicketFlight.cardSize)
        card.isDoubleSided = true
        card.addSublayer(face); card.addSublayer(mark)
        face.frame = card.bounds
        mark.bounds = CGRect(x: 0, y: 0, width: 45.3649, height: 45.302)
        mark.position = CGPoint(x: card.bounds.midX, y: card.bounds.midY)
        applyArtwork()
        face.contentsGravity = .resizeAspect; mark.contentsGravity = .resizeAspect
        face.contentsScale = 2; mark.contentsScale = 2
        card.shadowColor = NSColor.black.cgColor; card.shadowOpacity = 0.2
        card.shadowRadius = 5; card.shadowOffset = CGSize(width: 0, height: 3)
        card.shadowPath = CGPath(roundedRect: card.bounds, cornerWidth: 8.625, cornerHeight: 8.625, transform: nil)
        card.isHidden = true
    }
    required init?(coder: NSCoder) { nil }
    private func applyArtwork() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        card.opacity = 1
        if isEmpty {
            face.contents = IslandResetTicketArtwork.emptyFaceCGImage
            mark.contents = IslandResetTicketArtwork.emptyMarkCGImage
        } else {
            var faceRect = face.bounds, markRect = mark.bounds
            face.contents = NSImage(named: IslandResetTicketArtwork.faceName(provider))?
                .cgImage(forProposedRect: &faceRect, context: nil, hints: nil)
            mark.contents = IslandResetTicketArtwork.mark(provider)?.cgImage(forProposedRect: &markRect, context: nil, hints: nil)
        }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() }
        else { needsLayout = true }
    }
    private func updateRefillMask() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard refillEntrance, Self.valid(bounds), refillClipBottom.isFinite else {
            layer?.mask = nil; return
        }
        let start = min(1, max(0, refillClipBottom / bounds.height))
        let end = min(1, max(start, (refillClipBottom + IslandResetTicketRefill.lowerFadeHeight) / bounds.height))
        let locations = [NSNumber(value: 0), NSNumber(value: Double(start)), NSNumber(value: Double(end)), NSNumber(value: 1)]
        if refillMask.frame != bounds { refillMask.frame = bounds }
        if refillMask.locations != locations { refillMask.locations = locations }
        if layer?.mask !== refillMask { layer?.mask = refillMask }
    }
    override func layout() {
        super.layout()
        updateRefillMask()
        startIfReady()
    }
    func configure(serial: UInt64, toReset: Bool, active: Bool, source: CGRect, destination: CGRect, reduceMotion: Bool) {
        if refillClipBottom != destination.maxY {
            refillClipBottom = destination.maxY
            updateRefillMask()
        }
        guard active, !reduceMotion else { stop(); return }
        pendingRequest = Request(serial: serial, toReset: toReset, source: source, destination: destination)
        startIfReady()
    }
    private func startIfReady() {
        // updateNSView can precede window attachment and the first layout. Keep
        // the request until those arrive instead of silently dropping its start.
        guard let request = pendingRequest, window != nil, Self.valid(bounds),
              Self.valid(request.source), Self.valid(request.destination) else { return }
        let serial = request.serial, toReset = request.toReset
        let source = request.source, destination = request.destination
        guard self.serial != serial else { return }
        let reversing = flightAnimation != nil && movingToReset != toReset
        let now = CACurrentMediaTime()
        let from = reversing ? currentProgress(at: now) : (toReset ? CGFloat(0) : CGFloat(1))
        let to: CGFloat = toReset ? 1 : 0
        let oldPosition = card.presentation()?.position
        let oldTransform = card.presentation()?.transform
        if !reversing { self.source = source; self.destination = destination }
        self.serial = serial; movingToReset = toReset
        animationGeneration &+= 1
        let generation = animationGeneration
        startedAt = now; flightDuration = refillEntrance ? IslandResetTicketRefill.duration : IslandResetTicketFlight.duration
        startProgress = from; endProgress = to
        let steps = 60
        let samples = (0...steps).map { index -> IslandResetTicketFlight.Sample in
            let time = Double(index) / Double(steps)
            if refillEntrance { return IslandResetTicketRefill.sample(at: time, source: self.source, destination: self.destination) }
            let p = IslandResetTicketFlight.progress(at: time)
            return IslandResetTicketFlight.sample(progress: from + (to - from) * p, source: self.source, destination: self.destination)
        }
        let position = CAKeyframeAnimation(keyPath: "position")
        position.values = samples.map { NSValue(point: $0.position) }
        let transform = CAKeyframeAnimation(keyPath: "transform")
        transform.values = samples.map { NSValue(caTransform3D: $0.transform) }
        if reversing, let oldPosition, let oldTransform {
            position.values?[0] = NSValue(point: oldPosition)
            transform.values?[0] = NSValue(caTransform3D: oldTransform)
        }
        let final = refillEntrance ? IslandResetTicketRefill.sample(at: 1, source: self.source, destination: self.destination)
            : IslandResetTicketFlight.sample(progress: to, source: self.source, destination: self.destination)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        card.isHidden = false; card.position = final.position; card.transform = final.transform
        CATransaction.commit()
        let animation = CAAnimationGroup()
        position.duration = flightDuration; transform.duration = flightDuration
        animation.animations = [position, transform]; animation.duration = flightDuration
        if refillEntrance {
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = (0...steps).map { NSNumber(value: Double(IslandResetTicketRefill.opacity(at: Double($0) / Double(steps))) * Double(card.opacity)) }
            opacity.duration = flightDuration
            animation.animations?.append(opacity)
        }
        // Let the compositor assign the start at transaction commit. Using the
        // pre-layout wall clock would consume early frames while glass settles.
        animation.beginTime = 0
        animation.isRemovedOnCompletion = false; animation.fillMode = .forwards
        animation.delegate = IslandResetTicketFlightObserver(onStart: { [weak self] in
            let beganAt = CACurrentMediaTime()
            // Deliver outside SwiftUI's update/layout transaction. Generation
            // guards discard callbacks from a replaced or reversed flight.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.animationGeneration == generation, self.serial == serial else { return }
                self.startedAt = beganAt
                self.onStart(serial)
            }
        }, onStop: { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.animationGeneration == generation, self.serial == serial else { return }
                self.onCompletion(serial)
            }
        })
        card.add(animation, forKey: Self.animationKey)
    }
    private func currentProgress(at now: CFTimeInterval) -> CGFloat {
        let time = min(1, max(0, (now - startedAt) / max(0.001, flightDuration)))
        let p = IslandResetTicketFlight.progress(at: time)
        return startProgress + (endProgress - startProgress) * p
    }
    private static func valid(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.width.isFinite && rect.height.isFinite && rect.width > 0 && rect.height > 0
    }
    func stop() {
        let stoppedSerial = pendingRequest?.serial ?? serial
        let completion = onCompletion
        pendingRequest = nil; animationGeneration &+= 1
        serial = nil; card.removeAnimation(forKey: Self.animationKey)
        CATransaction.begin(); CATransaction.setDisableActions(true); card.isHidden = true; CATransaction.commit()
        // A dismantled/hidden host must also restore the page's static ticket.
        if let stoppedSerial { DispatchQueue.main.async { completion(stoppedSerial) } }
    }
}
struct IslandResetTicketFlightView: NSViewRepresentable {
    let serial: UInt64
    let toReset: Bool
    let active: Bool
    let source: CGRect
    let destination: CGRect
    let reduceMotion: Bool
    var refillEntrance = false
    var provider: IslandAgentProvider = .codex
    var isEmpty = false
    var onStart: (UInt64) -> Void = { _ in }
    var onCompletion: (UInt64) -> Void = { _ in }
    func makeNSView(context: Context) -> IslandResetTicketFlightHost { .init(frame: .zero) }
    func updateNSView(_ view: IslandResetTicketFlightHost, context: Context) {
        view.provider = provider
        view.isEmpty = isEmpty
        view.refillEntrance = refillEntrance
        view.onStart = onStart; view.onCompletion = onCompletion
        view.configure(serial: serial, toReset: toReset, active: active, source: source, destination: destination, reduceMotion: reduceMotion)
    }
    static func dismantleNSView(_ view: IslandResetTicketFlightHost, coordinator: ()) { view.stop() }
}
