import AppKit
import Combine
import SwiftUI
import QuotaViewCore

// Geometry uses NSScreen's public safe/auxiliary regions, not model-specific sizes.
struct IslandNotchGeometry: Equatable {
    let screenFrame: CGRect
    let usableBottomY: CGFloat
    let safeTopInset: CGFloat
    let cameraWidth: CGFloat
    let centerX: CGFloat
    let bandHeight: CGFloat
    let isSimulated: Bool
    var hasCamera: Bool { cameraWidth > 0 }
    var compactWidth: CGFloat { hasCamera && !isSimulated ? cameraWidth + 280 : IslandBoardLayout.compactWidth }
    var maximumExpandedWidth: CGFloat {
        min(max(IslandBoardLayout.expandedWidth, compactWidth + 64), screenFrame.width - 48)
    }
    var minimumExpandedWidth: CGFloat {
        // 144 pt of usable toolbar space on each side, plus insets and camera clearance.
        min(maximumExpandedWidth, max(CGFloat(AppPreferences.IslandExpandedWidth.range.lowerBound), cameraWidth + 360))
    }
    func expandedWidth(preferred: Double) -> CGFloat {
        let requested = AppPreferences.IslandExpandedWidth.normalized(preferred)
        if requested == AppPreferences.IslandExpandedWidth.defaultValue { return maximumExpandedWidth }
        return min(maximumExpandedWidth, max(minimumExpandedWidth, CGFloat(requested)))
    }
    var maximumExpandedHeight: CGFloat { max(0, screenFrame.maxY - usableBottomY - IslandBoardLayout.screenBottomClearance) }
    init(frame: CGRect, safeTop: CGFloat = 0, left: CGRect? = nil, right: CGRect? = nil, simulated: Bool = false, visibleFrame: CGRect? = nil) {
        screenFrame = frame
        safeTopInset = safeTop
        // Keep the top attached to the display edge, reserving only the Dock/bottom clearance.
        usableBottomY = max(frame.minY, min(frame.maxY, visibleFrame?.minY ?? frame.minY))
        isSimulated = simulated
        if safeTop > 0, let left, let right, right.minX > left.maxX {
            cameraWidth = right.minX - left.maxX
            centerX = (left.maxX + right.minX) / 2
            bandHeight = simulated ? safeTop : max(32, safeTop)
        } else {
            cameraWidth = 0; centerX = frame.midX; bandHeight = 30
        }
    }
    static func simulated(in frame: CGRect, visibleFrame: CGRect? = nil) -> Self {
        // Fit the mock camera inside the existing 340 x 30 compact island.
        let halfWidth = (frame.width - 96) / 2
        return Self(frame: frame, safeTop: 30,
            left: CGRect(x: frame.minX, y: frame.maxY - 30, width: halfWidth, height: 30),
            right: CGRect(x: frame.midX + 48, y: frame.maxY - 30, width: halfWidth, height: 30),
            simulated: true, visibleFrame: visibleFrame)
    }
}

// One continuous silhouette grows from the display edge. Hardware avoidance
// belongs to the content layout, not a narrow neck above a separate wide tray.
struct IslandNotchShape: Shape {
    var bottomRadius: CGFloat
    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    // Exact Apple `.continuous` (G2-smooth squircle) corner coefficients normalized to R = 1.
    static let continuousExtent: CGFloat = 1.5286649465560913
    private static let c1Long: CGFloat = 1.0884900093078613
    private static let c2Long: CGFloat = 0.8684070110321045
    private static let p1Short: CGFloat = 0.07491140067577362
    private static let p1Long: CGFloat = 0.6314939856529236
    private static let midShort: CGFloat = 0.16906000673770905
    private static let midLong: CGFloat = 0.3728240132331848

    static func lipWidth(for bottomRadius: CGFloat, in size: CGSize) -> CGFloat {
        min(bottomRadius * 2 / 3, min(IslandBoardLayout.maximumNotchLip, min(size.width / 6, size.height / 3)))
    }

    static func addContinuousCorner(
        to path: inout Path,
        vertex: CGPoint,
        entryDir: CGVector,
        exitDir: CGVector,
        radius: CGFloat
    ) {
        func pt(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
            CGPoint(
                x: vertex.x + (entryDir.dx * v + exitDir.dx * u) * radius,
                y: vertex.y + (entryDir.dy * v + exitDir.dy * u) * radius
            )
        }
        path.addCurve(
            to: pt(p1Short, p1Long),
            control1: pt(0, c1Long),
            control2: pt(0, c2Long)
        )
        path.addCurve(
            to: pt(p1Long, p1Short),
            control1: pt(midShort, midLong),
            control2: pt(midLong, midShort)
        )
        path.addCurve(
            to: pt(continuousExtent, 0),
            control1: pt(c2Long, 0),
            control2: pt(c1Long, 0)
        )
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let k = Self.continuousExtent
        // Scale the concave top ears and G2-continuous bottom squircle corners smoothly on expansion.
        let lip = Self.lipWidth(for: bottomRadius, in: rect.size)
        let lipRadius = lip / k
        let maxBottomRadius = min(max(0, (w - lip * 2) / (2 * k)), max(0, (h - lip) / k))
        let bottom = min(bottomRadius, maxBottomRadius)
        let bottomExtent = bottom * k

        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: w, y: 0))
        // Top-right concave ear: G2-continuous fillet from screen bezel into right wall.
        Self.addContinuousCorner(
            to: &p,
            vertex: CGPoint(x: w - lip, y: 0),
            entryDir: CGVector(dx: 1, dy: 0),
            exitDir: CGVector(dx: 0, dy: 1),
            radius: lipRadius
        )
        p.addLine(to: CGPoint(x: w - lip, y: h - bottomExtent))
        // Bottom-right convex squircle corner.
        Self.addContinuousCorner(
            to: &p,
            vertex: CGPoint(x: w - lip, y: h),
            entryDir: CGVector(dx: 0, dy: -1),
            exitDir: CGVector(dx: -1, dy: 0),
            radius: bottom
        )
        p.addLine(to: CGPoint(x: lip + bottomExtent, y: h))
        // Bottom-left convex squircle corner.
        Self.addContinuousCorner(
            to: &p,
            vertex: CGPoint(x: lip, y: h),
            entryDir: CGVector(dx: 1, dy: 0),
            exitDir: CGVector(dx: 0, dy: -1),
            radius: bottom
        )
        p.addLine(to: CGPoint(x: lip, y: lip))
        // Top-left concave ear: G2-continuous fillet back into screen bezel.
        Self.addContinuousCorner(
            to: &p,
            vertex: CGPoint(x: lip, y: 0),
            entryDir: CGVector(dx: 0, dy: 1),
            exitDir: CGVector(dx: -1, dy: 0),
            radius: lipRadius
        )
        p.closeSubpath()
        return p
    }
}

/// Pure-black G2-continuous concave top notch ears paired with a native
/// `RoundedRectangle(..., style: .continuous)` Liquid Glass body.
struct IslandNotchEarsShape: Shape {
    var bottomRadius: CGFloat
    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let lip = IslandNotchShape.lipWidth(for: bottomRadius, in: rect.size)
        guard lip > 0, w > lip * 2 else { return Path() }
        let lipRadius = lip / IslandNotchShape.continuousExtent
        let overlap: CGFloat = min(1, max(0, (w - lip * 2) / 2))

        var p = Path()
        // Left concave ear
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: lip + overlap, y: 0))
        p.addLine(to: CGPoint(x: lip + overlap, y: lip))
        p.addLine(to: CGPoint(x: lip, y: lip))
        IslandNotchShape.addContinuousCorner(
            to: &p,
            vertex: CGPoint(x: lip, y: 0),
            entryDir: CGVector(dx: 0, dy: 1),
            exitDir: CGVector(dx: -1, dy: 0),
            radius: lipRadius
        )
        p.closeSubpath()

        // Right concave ear
        p.move(to: CGPoint(x: w - lip - overlap, y: 0))
        p.addLine(to: CGPoint(x: w, y: 0))
        IslandNotchShape.addContinuousCorner(
            to: &p,
            vertex: CGPoint(x: w - lip, y: 0),
            entryDir: CGVector(dx: 1, dy: 0),
            exitDir: CGVector(dx: 0, dy: 1),
            radius: lipRadius
        )
        p.addLine(to: CGPoint(x: w - lip - overlap, y: lip))
        p.closeSubpath()
        return p
    }
}

/// Renders the expanded island shell using WindowServer's exact analytical
/// `RoundedRectangle(..., style: .continuous)` Liquid Glass SDF (eliminating
/// custom-path rasterization artifacts and corner specular pinpoints) paired
/// with seamless pure-black top concave ears.
struct IslandLiquidGlassShell: View {
    let size: CGSize
    let bottomRadius: CGFloat
    let degree: Double
    let tint: Double
    var compact: Bool = false

    var body: some View {
        let w = size.width
        let h = size.height
        let lip = IslandNotchShape.lipWidth(for: bottomRadius, in: size)
        let bodyWidth = max(0, w - lip * 2)
        let topOvershoot = max(bottomRadius, lip)
        let bodyShape = RoundedRectangle(cornerRadius: bottomRadius, style: .continuous)
        let stops = AppPreferences.IslandGlassDegree.gradientStops(degree, floorOpacity: tint)

        ZStack(alignment: .top) {
            Color.clear
                .frame(width: bodyWidth, height: h + topOvershoot)
                .modifier(IslandNativeBackdropMaterial(shape: bodyShape))
                .overlay(alignment: .bottom) {
                    VStack(spacing: 0) {
                        Color.black.frame(height: topOvershoot)
                        LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
                            .overlay(alignment: .top) {
                                LinearGradient(
                                    stops: [
                                        .init(color: .black, location: 0),
                                        .init(color: .black, location: 0.60),
                                        .init(color: .clear, location: 1)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .frame(height: lip + 12)
                            }
                            .frame(height: h)
                    }
                    .clipShape(bodyShape)
                }
                .offset(y: -topOvershoot)

            IslandNotchEarsShape(bottomRadius: bottomRadius)
                .fill(.black)
                .frame(width: w, height: h)

            IslandNotchShape(bottomRadius: bottomRadius)
                .fill(.black)
                .opacity(compact ? 1 : 0)
                .frame(width: w, height: h)
        }
        .frame(width: w, height: h, alignment: .top)
    }
}

private enum IslandSurfaceMotion {
    static let duration: Double = 0.38
    static let contentDuration: Double = 0.23
    static var animation: Animation { .timingCurve(0.22, 1, 0.36, 1, duration: duration) }
    static var timingFunction: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
    }
}

// Only this lightweight backdrop tree animates its layout. Task/approval content
// and the native window keep their final frames throughout a transition.
@MainActor
private final class IslandGlassGeometry: ObservableObject {
    struct Value: Equatable {
        var rect: CGRect
        var radius: CGFloat
        var compact: Bool
    }
    @Published private(set) var value: Value
    @Published private(set) var degree: Double
    @Published private(set) var tint: Double
    @Published private(set) var generation = 0
    private var animationDeadline: CFTimeInterval = 0

    init(value: Value, degree: Double, tint: Double = AppPreferences.IslandGlassTint.defaultValue) {
        self.value = value
        self.degree = degree
        self.tint = tint
    }

    func update(value: Value, degree: Double, tint: Double = AppPreferences.IslandGlassTint.defaultValue, animated: Bool) {
        if self.degree != degree { self.degree = degree }
        if self.tint != tint { self.tint = tint }
        if animated {
            guard self.value != value else { return }
            // Stable identity lets SwiftUI retarget from the current interpolated
            // geometry, including an immediate reversal before the first ends.
            animationDeadline = CACurrentMediaTime() + IslandSurfaceMotion.duration
            withAnimation(IslandSurfaceMotion.animation) { self.value = value }
        } else {
            let wasAnimating = animationDeadline > CACurrentMediaTime()
            guard self.value != value || wasAnimating else { return }
            animationDeadline = 0
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                self.value = value
                // Snap only when motion is explicitly disabled or the window
                // geometry changes; normal page changes never reset identity.
                if wasAnimating { generation &+= 1 }
            }
        }
    }

    func stop() {
        guard animationDeadline > CACurrentMediaTime() else { return }
        animationDeadline = 0
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { generation &+= 1 }
    }

}

/// Uses the existing snapshot and session clock; never issues a quota request.
struct IslandFloatingQuotaPeriods {
    static func windows(_ windows: [CodexQuotaWindowPresentation]) -> [CodexQuotaWindowPresentation?] {
        let short = windows.first { $0.windowDurationMinutes == 300 }
        let week = windows.first { $0.windowDurationMinutes == 10080 }
        return short.map { [$0, week] } ?? [week]
    }
}

private struct IslandFloatingUsageCapsule: View {
    @ObservedObject var state: IslandBoardState
    @ObservedObject var geometry: IslandGlassGeometry

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if state.showsFloatingUsage, let quota = state.leadingQuota {
                IslandUsageCapsuleContent(periods: quota.periods, balance: quota.balance, showsRing: quota.showsRing,
                    english: state.english, now: state.floatingUsage.now,
                    glassTint: state.display?.islandGlassTint ?? AppPreferences.IslandGlassTint.defaultValue)
                    .environment(\.appLanguage, state.language)
                .position(x: geometry.value.rect.midX, y: geometry.value.rect.maxY + 24)
            }
        }
        .id(geometry.generation)
        .environment(\.colorScheme, .dark)
        .environment(\.islandGlassColorScheme, .dark)
        .environment(\.islandLiquidGlassEnabled, state.display?.islandMaterial != .classic)
        .allowsHitTesting(false)
    }

}

/// Shared artwork; callers supply either live usage or isolated settings illustration data.
struct IslandUsageCapsuleContent: View {
    @Environment(\.appLanguage) private var appLanguage
    let periods: [IslandLeadingQuota.Period]
    var balance: String? = nil
    var showsRing = true
    let english: Bool
    let now: Date
    var glassTint = AppPreferences.IslandGlassTint.defaultValue
    @Environment(\.colorScheme) private var colorScheme
    private var ink: Color { colorScheme == .light ? .black : .white }
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.islandLiquidGlassEnabled) private var liquidGlassEnabled

    var body: some View {
        HStack(spacing: 12) {
            if let balance { Text(balance).monospacedDigit() }
            else if periods.allSatisfy({ $0.remaining == nil && $0.resetsAt == nil }) {
                if showsRing { IslandQuotaRing(remainingPercent: nil) }
                Text(showsRing ? "— · —" : "—")
            } else {
                ForEach(periods.indices, id: \.self) { index in
                    if index > 0 { Capsule().fill(ink.opacity(0.22)).frame(width: 1, height: 12) }
                    period(periods[index])
                }
            }
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(ink)
        .padding(.horizontal, 12).frame(height: 32).fixedSize()
        .modifier(IslandNativeBackdropMaterial(shape: Capsule(), glassTintOpacity: glassTint))
        .overlay {
            if reduceTransparency || !liquidGlassEnabled {
                Capsule().strokeBorder(.white.opacity(reduceTransparency ? 0.30 : 0.14), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
        }
    }

    private func period(_ window: IslandLeadingQuota.Period) -> some View {
        let percent = window.remaining
        let copy = AppCopy(language: appLanguage ?? (english ? .english : .simplifiedChinese))
        let countdown = copy.quotaCountdown(until: window.resetsAt, now: now)
        let title = window.title
        let value = percent.map { "\(min(100, max(0, $0)))%" } ?? "—"
        return HStack(spacing: 6) {
            IslandQuotaRing(remainingPercent: percent)
            Text(title)
            Text(value).monospacedDigit()
            Text(window.resetsAt != nil ? copy.text("\(countdown)重置", "Resets in \(countdown)") : copy.text("重置时间 —", "Reset —"))
                .foregroundStyle(ink.opacity(0.78)).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(copy.text("\(title)，剩余 \(value)，\(countdown)后重置", "\(title), \(value) remaining, resets in \(countdown)"))
    }
}

private struct IslandExpandedGlassBackdrop: View {
    @ObservedObject var geometry: IslandGlassGeometry

    var body: some View {
        let value = geometry.value
        ZStack(alignment: .topLeading) {
            Color.clear
            IslandLiquidGlassShell(
                size: value.rect.size,
                bottomRadius: value.radius,
                degree: geometry.degree,
                tint: geometry.tint,
                compact: value.compact
            )
            .position(x: value.rect.midX, y: value.rect.midY)
        }
        .id(geometry.generation)
        .environment(\.colorScheme, .dark)
        .environment(\.islandGlassColorScheme, .dark)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Shared material for the island shell, floating capsule and settings preview.
struct IslandNativeBackdropMaterial<Outline: Shape>: ViewModifier {
    var shape: Outline
    var solidTint: Color = .black
    var glassTintOpacity: Double = 0
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.islandLiquidGlassEnabled) private var liquidGlassEnabled

    func body(content: Content) -> some View {
        if reduceTransparency || !liquidGlassEnabled {
            content.background(solidTint, in: shape)
        } else if #available(macOS 26.0, *) {
            content
                .background {
                    if glassTintOpacity > 0 {
                        shape.fill(Color.black.opacity(glassTintOpacity)).allowsHitTesting(false)
                    }
                }
                .glassEffect(.clear, in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .background {
                    if glassTintOpacity > 0 {
                        shape.fill(Color.black.opacity(glassTintOpacity)).allowsHitTesting(false)
                    }
                }
        }
    }
}

/// Fixed window and content frames; a small native backdrop tree owns geometry
/// interpolation, while the classic shell keeps its existing path animation.
@MainActor
final class IslandNotchSurface: NSView {
    override var isFlipped: Bool { true }
    private let state: IslandBoardState
    let confirmationGlow = ActivityIslandCompletionGlowView(frame: .zero)
    private let shell = CAShapeLayer()
    private let clipping = CAShapeLayer()
    private let glassContainer = NSView()
    private var glassMaterial: NSHostingView<IslandExpandedGlassBackdrop>?
    private var glassGeometry: IslandGlassGeometry?
    private let floatingUsageGeometry = IslandGlassGeometry(value: .init(rect: .zero, radius: 0, compact: true), degree: 0)
    private var floatingUsageHost: NSHostingView<IslandFloatingUsageCapsule>?
    private let content = NSView()
    private let compactHost: NSHostingView<IslandBoardView>
    private let expandedHost: NSHostingView<IslandBoardView>
    private let taskScrollLink: IslandTaskScrollLink
    private(set) var targetRect = CGRect.zero
    private var lastCompact: Bool?
    private(set) var transitionCount = 0
    private(set) var layoutCommitCount = 0
    private(set) var reduceTransparency = false


    init(state: IslandBoardState) {
        self.state = state
        taskScrollLink = state.taskScrollLink
        compactHost = NSHostingView(rootView: IslandBoardView(state: state, compactContent: true))
        expandedHost = NSHostingView(rootView: IslandBoardView(state: state, compactContent: false))
        super.init(frame: .zero)
        wantsLayer = true; content.wantsLayer = true
        compactHost.wantsLayer = true; expandedHost.wantsLayer = true
        compactHost.sizingOptions = []; expandedHost.sizingOptions = []
        shell.fillColor = NSColor.black.cgColor
        shell.shadowColor = NSColor.black.cgColor
        shell.shadowOpacity = 0.26; shell.shadowRadius = 10
        shell.shadowOffset = CGSize(width: 0, height: 4)
        // Restore the full reminder fill; attenuate its parent so the pulse
        // cannot animate the original full brightness back in.
        confirmationGlow.drawsOnlyEdge = false
        confirmationGlow.alphaValue = 0.28
        addSubview(confirmationGlow)
        confirmationGlow.layer?.zPosition = -1
        layer?.addSublayer(shell)
        // One native backdrop for the whole expanded island. No snapshots,
        // private filters or display links. Cards own their separate content.
        glassContainer.wantsLayer = true
        addSubview(glassContainer)
        addSubview(content); content.layer?.mask = clipping
        content.addSubview(expandedHost); content.addSubview(compactHost)
        let usageHost = NSHostingView(rootView: IslandFloatingUsageCapsule(state: state, geometry: floatingUsageGeometry))
        usageHost.sizingOptions = []
        floatingUsageHost = usageHost
        addSubview(usageHost)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func synchronizeGlassMaterial(enabled: Bool, rect: CGRect, radius: CGFloat,
                                          compact: Bool, degree: Double, tint: Double, animated: Bool) {
        guard enabled else {
            glassMaterial?.removeFromSuperview()
            glassMaterial = nil
            glassGeometry = nil
            return
        }
        let value = IslandGlassGeometry.Value(rect: rect, radius: radius, compact: compact)
        if let glassMaterial, let glassGeometry {
            if glassMaterial.frame != glassContainer.bounds { glassMaterial.frame = glassContainer.bounds }
            glassGeometry.update(value: value, degree: degree, tint: tint, animated: animated)
        } else {
            let geometry = IslandGlassGeometry(value: value, degree: degree, tint: tint)
            let host = NSHostingView(rootView: IslandExpandedGlassBackdrop(geometry: geometry))
            host.sizingOptions = []
            host.frame = glassContainer.bounds
            glassGeometry = geometry
            glassMaterial = host
            glassContainer.addSubview(host)
            host.layoutSubtreeIfNeeded()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() }
    }

    override func viewWillDraw() {
        // Final pre-display boundary, including a late clamp within the same
        // native layout pass. No frame is drawn at the temporary top position.
        taskScrollLink.finishLayoutChange()
        super.viewWillDraw()
    }

    func update(state: IslandBoardState, animated: Bool) {
        let newRect = CGRect(x: (bounds.width - state.surfaceWidth) / 2, y: 0,
                             width: state.surfaceWidth, height: state.height)
        reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let usesGlass = state.display?.islandMaterial != .classic && !reduceTransparency
        let changed = targetRect != newRect || lastCompact != state.compact || content.frame != bounds
            || glassContainer.isHidden == usesGlass
        let radius: CGFloat = state.compact ? 13 : 26
        let compactFrame = CGRect(x: (bounds.width - state.compactWidth) / 2,
                                  y: bounds.height - state.geometry.bandHeight,
                                  width: state.compactWidth, height: state.geometry.bandHeight)
        // Keep expandedHost at constant full panel height (top-aligned via SwiftUI) so
        // changing page height never shifts unflipped CALayer position.y of top-anchored
        // headers/scrollers and causes animated children to drop in from above.
        let expandedFrame = CGRect(x: (bounds.width - state.expandedWidth) / 2,
                                   y: 0,
                                   width: state.expandedWidth, height: bounds.height)
        // content is unflipped. Its hosted views are laid out once at final size.
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if confirmationGlow.frame != bounds { confirmationGlow.frame = bounds }
        if content.frame != bounds { content.frame = bounds }
        if glassContainer.frame != bounds { glassContainer.frame = bounds }
        glassContainer.isHidden = !usesGlass
        // The native material owns each card's outline. Do not flatten these
        // backdrop-sampling descendants through the whole-island mask either.
        content.layer?.mask = usesGlass ? nil : clipping
        shell.fillColor = usesGlass ? NSColor.clear.cgColor : NSColor.black.cgColor
        if compactHost.frame != compactFrame { compactHost.frame = compactFrame; layoutCommitCount += 1 }
        if expandedHost.frame != expandedFrame { expandedHost.frame = expandedFrame; layoutCommitCount += 1 }
        if taskScrollLink.isChangingLayout { expandedHost.layoutSubtreeIfNeeded() }
        CATransaction.commit()
        if floatingUsageHost?.frame != bounds { floatingUsageHost?.frame = bounds }
        floatingUsageGeometry.update(value: .init(rect: newRect, radius: radius, compact: state.compact), degree: 0, animated: animated)
        if !animated { cancelAnimations() }
        synchronizeGlassMaterial(enabled: usesGlass, rect: newRect, radius: radius,
            compact: state.compact,
            degree: state.display?.islandGlassDegree ?? AppPreferences.IslandGlassDegree.defaultValue,
            tint: state.display?.islandGlassTint ?? AppPreferences.IslandGlassTint.defaultValue,
            animated: animated)
        confirmationGlow.confirmationColor = state.showsResetConfirmationGlow ? .systemRed : nil
        confirmationGlow.update(
            edgeEmphasis: state.showsResetConfirmationGlow || state.tasks.contains { IslandBoardState.needsAttention($0) }
                ? .confirmationReminder : .none,
            reduceMotion: state.reduceMotion || state.display?.playbackEnabled != true,
            playbackVisible: state.display?.visible == true && window != nil)
        confirmationGlow.updateIslandConfirmationPulse(animated: state.playback)
        guard changed else { return }
        let oldPath = shell.presentation()?.path ?? shell.path
        let path = shapePath(rect: newRect, radius: radius)
        // Mask lives on an unflipped content layer; mirror only its geometry.
        var mirror = CGAffineTransform(translationX: 0, y: bounds.height).scaledBy(x: 1, y: -1)
        let maskPath = path.copy(using: &mirror)!
        let oldMask = clipping.presentation()?.path ?? clipping.path
        let duration = IslandSurfaceMotion.duration
        let sourceInset = CodexActivityIslandCompletionGlowGeometry.sourceInset
        let glowPath = shapePath(rect: newRect.insetBy(dx: sourceInset, dy: sourceInset), radius: radius - sourceInset)
        confirmationGlow.setIslandContour(glowPath.copy(using: &mirror)!,
            duration: animated && !confirmationGlow.isHidden ? duration : nil)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shell.path = path; shell.shadowPath = path; clipping.path = maskPath
        // The classic shadowPath paints a full dark silhouette beneath clear glass.
        // Native glass already supplies its own depth; avoid doubling that backing.
        shell.shadowOpacity = usesGlass ? 0 : (state.compact ? 0.10 : 0.26)
        shell.shadowRadius = state.compact ? 5 : 10
        CATransaction.commit()
        if animated, let oldPath, let oldMask {
            transitionCount += 1
            animate(layer: shell, key: "path", from: oldPath, to: path, duration: duration)
            animate(layer: shell, key: "shadowPath", from: oldPath, to: path, duration: duration)
            animate(layer: clipping, key: "path", from: oldMask, to: maskPath, duration: duration)
        }
        if lastCompact != state.compact {
            setContent(compactHost, visible: state.compact, animated: animated)
            setContent(expandedHost, visible: !state.compact, animated: animated)
        }
        targetRect = newRect; lastCompact = state.compact
        compactHost.setAccessibilityHidden(!state.compact)
        expandedHost.setAccessibilityHidden(state.compact)
    }
    private func shapePath(rect: CGRect, radius: CGFloat) -> CGPath {
        var transform = CGAffineTransform(translationX: rect.minX, y: rect.minY)
        return IslandNotchShape(bottomRadius: radius).path(in: CGRect(origin: .zero, size: rect.size)).cgPath.copy(using: &transform)!
    }
    private func animate(layer: CALayer, key: String, from: Any, to: Any, duration: Double) {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from; animation.toValue = to; animation.duration = duration
        animation.timingFunction = IslandSurfaceMotion.timingFunction
        layer.add(animation, forKey: key)
    }
    fileprivate func isInInactiveContent(_ view: NSView) -> Bool {
        view.isDescendant(of: state.compact ? expandedHost : compactHost)
    }

    private func setContent(_ host: NSView, visible: Bool, animated: Bool) {
        // A non-key panel still remembers its responder while Settings is open.
        if !visible, let window, let focused = window.firstResponder as? NSView,
           focused.isDescendant(of: host) {
            window.makeFirstResponder(nil)
        }
        guard let layer = host.layer else { host.isHidden = !visible; return }
        if visible || !animated { host.isHidden = !visible }
        let previous = layer.presentation()?.opacity ?? layer.opacity
        let oldTransform = layer.presentation()?.transform ?? layer.transform
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.opacity = visible ? 1 : 0
        layer.transform = visible ? CATransform3DIdentity : CATransform3DMakeTranslation(0, 5, 0)
        CATransaction.commit()
        if animated {
            // Remove faded controls from keyboard navigation. A rapid reopen
            // may already have replaced or reversed this animation.
            CATransaction.begin()
            if !visible {
                CATransaction.setCompletionBlock { [weak host] in
                    MainActor.assumeIsolated {
                        guard let host, let layer = host.layer, layer.opacity == 0,
                              layer.animation(forKey: "opacity") == nil else { return }
                        host.isHidden = true
                    }
                }
            }
            animate(layer: layer, key: "opacity", from: previous, to: layer.opacity, duration: IslandSurfaceMotion.contentDuration)
            CATransaction.commit()
            animate(layer: layer, key: "transform", from: NSValue(caTransform3D: oldTransform),
                    to: NSValue(caTransform3D: layer.transform), duration: IslandSurfaceMotion.duration)
        }
    }
    func containsSurfacePoint(_ point: CGPoint) -> Bool {
        let geometry = state.geometry
        if geometry.hasCamera && !geometry.isSimulated && point.y >= 0 && point.y < geometry.safeTopInset
            && abs(point.x - bounds.midX) < geometry.cameraWidth / 2 { return false }
        return (shell.presentation()?.path ?? shell.path)?.contains(point) ?? false
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        // AppKit supplies hitTest points in the superview's coordinates. This
        // surface is flipped; using the raw point mirrors the clickable areas.
        let local = convert(point, from: superview)
        guard containsSurfacePoint(local) else { return nil }
        let host: NSView = lastCompact == true ? compactHost : expandedHost
        return host.hitTest(convert(local, to: content))
    }
    var hasActiveAnimations: Bool {
        [shell, clipping, compactHost.layer, expandedHost.layer].compactMap { $0 }
            .contains { !($0.animationKeys() ?? []).isEmpty }
            || (confirmationGlow.layer?.sublayers ?? []).contains { !($0.animationKeys() ?? []).isEmpty }
    }
    func cancelAnimations() {
        [shell, clipping, compactHost.layer, expandedHost.layer].compactMap { $0 }.forEach { $0.removeAllAnimations() }
        confirmationGlow.cancelIslandContourAnimations()
    }
    func stop() {
        cancelAnimations()
        glassGeometry?.stop()
        floatingUsageGeometry.stop()
        confirmationGlow.update(edgeEmphasis: .none, reduceMotion: true, playbackVisible: false)
    }
}

final class IslandNotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    @discardableResult
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        // Reject delayed focus requests even during the outgoing layer's fade.
        if let view = responder as? NSView, let surface = contentView as? IslandNotchSurface,
           surface.isInInactiveContent(view) { return false }
        return super.makeFirstResponder(responder)
    }

    func prepareToOpenSettings(via event: NSEvent.EventType) {
        // Preserve keyboard navigation and text editing when leaving a pinned island.
        guard event == .leftMouseUp || event == .leftMouseDown, !(firstResponder is NSTextView) else { return }
        makeFirstResponder(nil)
    }

    // AppKit compatibility hooks, NOT public SDK API; approved 2026-10-11.
    // Keep only this island's material active, including its first hover open.
    // These appearance hooks do not change key status, focus or event routing.
    // These constant appearance queries are safe off the main thread too.
    @objc(hasKeyAppearance)
    private nonisolated func islandKeyAppearance() -> Bool { true }

    @objc(_hasKeyAppearance)
    private nonisolated func islandInternalKeyAppearance() -> Bool { true }

    @objc(_hasActiveAppearance)
    private nonisolated func islandActiveAppearance() -> Bool { true }

    @objc(_hasActiveAppearanceIgnoringKeyFocus)
    private nonisolated func islandActiveAppearanceIgnoringKeyFocus() -> Bool { true }
}

@MainActor
final class IslandBoardController {
    let state = IslandBoardState()
    private var window: IslandNotchPanel?
    private lazy var surface = IslandNotchSurface(state: state)
    private let presentsWindows: Bool
    private var monitors: [Any] = []
    private var screenObserver: NSObjectProtocol?
    private var hoverOpen: DispatchWorkItem?
    private var hoverClose: DispatchWorkItem?
    private var transitionHitUpdate: DispatchWorkItem?
    private var pointerInside = false
    private var suppressHoverUntilExit = false
    private var lastPresentation: IslandBoardState.Presentation = .resting
    var screen: NSScreen?
    private var simulateHardwareNotch = false
    var onSelect: ((Int) -> Void)?
    var onConfirmation: ((Int, UUID, IslandConfirmationDecision) -> Void)?
    var onClaimConfirmation: ((Int, UUID) -> Void)?
    var onDismissConfirmation: ((Int, UUID) -> Void)?
    private var refreshGeneration: UInt64 = 0
    private var stateObservation: AnyCancellable?
    private var stateChangedSinceUpdate = true
    var isVisible: Bool { window?.isVisible == true }
    var frame: CGRect { window?.frame ?? .zero }
    var blocksPointerScreenSwitch: Bool {
        guard let panel = window, panel.isVisible else { return false }
        if containsPointer() || (panel.isKeyWindow && panel.firstResponder is NSTextView) { return true }
        if case .submitting = state.approval?.request.phase { return true }
        return false
    }
    func move(to destination: NSScreen) {
        guard screen != destination else { return }
        hoverOpen?.cancel(); hoverClose?.cancel(); hoverOpen = nil; hoverClose = nil
        pointerInside = false; suppressHoverUntilExit = false
        screen = destination
        syncGeometry(); refresh()
    }
    init(presentsWindows: Bool = true) {
        self.presentsWindows = presentsWindows
        state.onSelect = { [weak self] id in
            guard let self else { return }
            let before = self.refreshGeneration
            self.onSelect?(id)
            if self.refreshGeneration == before {
                self.refresh()
            }
        }
        state.onConfirmation = { [weak self] id, requestID, decision in self?.onConfirmation?(id, requestID, decision) }
        state.onClaimConfirmation = { [weak self] id, requestID in self?.onClaimConfirmation?(id, requestID) }
        state.onDismissConfirmation = { [weak self] id, requestID in self?.onDismissConfirmation?(id, requestID) }
        state.onChange = { [weak self] in self?.refresh() }
    }

    private func makePanel(frame: CGRect) -> IslandNotchPanel {
        stateObservation = state.objectWillChange.sink { [weak self] in self?.stateChangedSinceUpdate = true }
        let panel = IslandNotchPanel(contentRect: frame,
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window = panel
        panel.isReleasedWhenClosed = false; panel.isFloatingPanel = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.canHide = false
        panel.hidesOnDeactivate = false; panel.level = .init(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary]
        panel.animationBehavior = .none; panel.contentView = surface
        panel.title = (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "QuotaView")
            + " · " + state.text("任务", "Tasks")
        panel.isExcludedFromWindowsMenu = false
        panel.acceptsMouseMovedEvents = true
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown], handler: { [weak self] event in
            guard let self, let panel = window, panel.isVisible else { return event }
            trackPointer()
            if event.type == .keyDown, event.keyCode == 53, panel.isKeyWindow, !(panel.firstResponder is NSTextView) {
                state.escape(); return nil
            }
            if event.type == .leftMouseDown || event.type == .rightMouseDown {
                dismissOutside(at: screenPoint(for: event))
            }
            return event
        }) { monitors.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            guard let self else { return }
            trackPointer()
            if event.type == .leftMouseDown || event.type == .rightMouseDown {
                let point = screenPoint(for: event)
                if event.type == .leftMouseDown && state.compact && containsScreenPoint(point) {
                    state.preview()
                } else {
                    dismissOutside(at: point)
                }
            }
        }) { monitors.append(global) }
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncGeometry(); self?.refresh() }
            }
        return panel
    }
    deinit {
        monitors.forEach(NSEvent.removeMonitor)
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        hoverOpen?.cancel(); hoverClose?.cancel(); transitionHitUpdate?.cancel()
    }
    private func syncGeometry() {
        let target = screen.flatMap { requested in NSScreen.screens.first { $0 == requested } } ?? NSScreen.main
        guard let target else { return }
        if simulateHardwareNotch {
            state.setGeometry(.simulated(in: target.frame, visibleFrame: target.visibleFrame))
            return
        }
        state.setGeometry(IslandNotchGeometry(frame: target.frame, safeTop: target.safeAreaInsets.top,
            left: target.auxiliaryTopLeftArea, right: target.auxiliaryTopRightArea, visibleFrame: target.visibleFrame))
    }
    func update(model: CodexMultitaskDisplay, reduceMotion: Bool, simulateHardwareNotch: Bool = false) {
        self.simulateHardwareNotch = simulateHardwareNotch
        if model.visible || window != nil { syncGeometry() }
        // Identical snapshots still advance the quota clock. Local layout changes, such
        // as resolving a conversation link, can require a pass without a new snapshot.
        state.update(model, reduceMotion: reduceMotion, canReuseLayout: canReuseLayout(for: model.visible))
        stateChangedSinceUpdate = false
    }
    private func canReuseLayout(for visible: Bool) -> Bool {
        guard let panel = window, !stateChangedSinceUpdate, !state.taskScrollLink.isChangingLayout else { return false }
        return (!presentsWindows || panel.isVisible == visible) && panel.frame == targetFrame
            && surface.reduceTransparency == NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }
    private var targetFrame: CGRect {
        let area = state.geometry.screenFrame
        let width = state.maximumExpandedWidth + IslandBoardLayout.outerEffectInset * 2
        let height = min(area.height, state.geometry.maximumExpandedHeight + IslandBoardLayout.screenBottomClearance)
        return CGRect(x: state.geometry.centerX - width / 2, y: area.maxY - height, width: width, height: height)
    }
    private func refresh() {
        guard state.display?.visible == true || window != nil else { return }
        refreshGeneration &+= 1
        if state.presentation == .resting && lastPresentation != .resting {
            suppressHoverUntilExit = pointerInside
            hoverOpen?.cancel(); hoverOpen = nil
        }
        let becamePinned = state.presentation == .pinned && lastPresentation != .pinned
        lastPresentation = state.presentation
        // Reserve the usable display height once, allowing confirmation content
        // to grow without resizing the native window on each request or animation frame.
        // Anchor to the actual display edge, never the menu-bar-excluding visibleFrame.
        let next = targetFrame
        let panel = window ?? makePanel(frame: next)
        let geometryChanged = panel.frame != next
        if geometryChanged { panel.setFrame(next, display: false) }
        surface.update(state: state, animated: panel.isVisible && !geometryChanged && !state.reduceMotion && state.display?.visible == true)
        if state.display?.visible == true && presentsWindows {
            if !panel.isVisible {
                panel.orderFrontRegardless()
                NSApp.addWindowsItem(panel, title: panel.title, filename: false)
            }
            if becamePinned { panel.makeKey() }
        } else {
            hoverOpen?.cancel(); hoverClose?.cancel(); hoverOpen = nil; hoverClose = nil
            pointerInside = false; suppressHoverUntilExit = false
            panel.orderOut(nil)
        }
        // Do not synthesize a hover entry on launch/resize; only real mouse events
        // drive the dwell timer. This also prevents collapse/reopen loops.
        panel.ignoresMouseEvents = pointerHit(at: NSEvent.mouseLocation).ignoresMouseEvents
        transitionHitUpdate?.cancel(); transitionHitUpdate = nil
        if panel.isVisible && !state.reduceMotion {
            // One completion check releases transparent space even when the
            // pointer stays still while the shell shrinks underneath it.
            let work = DispatchWorkItem { [weak self] in
                guard let self, isVisible else { return }
                transitionHitUpdate = nil; trackPointer()
            }
            transitionHitUpdate = work
            DispatchQueue.main.asyncAfter(deadline: .now() + IslandSurfaceMotion.duration + 0.02, execute: work)
        }
    }
    private func screenPoint(for event: NSEvent) -> CGPoint {
        if let eventWindow = event.window {
            return eventWindow.convertPoint(toScreen: event.locationInWindow)
        }
        return NSEvent.mouseLocation
    }
    private func pointerHit(at point: CGPoint) -> (inside: Bool, ignoresMouseEvents: Bool) {
        guard let panel = window else { return (false, true) }
        let local = CGPoint(x: point.x - panel.frame.minX, y: panel.frame.maxY - point.y)
        let inside = surface.containsSurfacePoint(local)
        return (inside, !inside)
    }
    private func containsScreenPoint(_ point: CGPoint) -> Bool {
        pointerHit(at: point).inside
    }
    private func containsPointer() -> Bool {
        containsScreenPoint(NSEvent.mouseLocation)
    }
    private func trackPointer() {
        guard let panel = window, panel.isVisible else { return }
        let (inside, ignoresMouseEvents) = pointerHit(at: NSEvent.mouseLocation)
        panel.ignoresMouseEvents = ignoresMouseEvents
        guard inside != pointerInside else { return }
        pointerInside = inside
        hoverOpen?.cancel(); hoverClose?.cancel(); hoverOpen = nil; hoverClose = nil
        if inside && state.compact && !suppressHoverUntilExit {
            let work = DispatchWorkItem { [weak self] in
                guard let self, pointerInside, isVisible, !suppressHoverUntilExit else { return }
                hoverOpen = nil; state.preview()
            }
            hoverOpen = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        } else if !inside {
            suppressHoverUntilExit = false
            if state.presentation == .preview {
                let work = DispatchWorkItem { [weak self] in
                    guard let self, !pointerInside, !(window?.firstResponder is NSTextView), state.approval?.request.phase.canSubmit != false else { return }
                    hoverClose = nil; state.endPreview()
                }
                hoverClose = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
            }
        }
    }
    private func dismissOutside(at point: CGPoint? = nil) {
        let hit = point.map(containsScreenPoint) ?? containsPointer()
        if isVisible && !hit && !state.compact { state.dismissFromOutside() }
    }
    func stop() {
        guard let panel = window else { return }
        surface.stop()
        transitionHitUpdate?.cancel(); transitionHitUpdate = nil
        hoverOpen?.cancel(); hoverClose?.cancel(); hoverOpen = nil; hoverClose = nil
        if var display = state.display { display.visible = false; state.update(display, reduceMotion: state.reduceMotion) }
        panel.orderOut(nil)
        NSApp.removeWindowsItem(panel)
    }
}
