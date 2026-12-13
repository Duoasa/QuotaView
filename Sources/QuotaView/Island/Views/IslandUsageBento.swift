import AppKit
import SwiftUI
import QuotaViewCore
#if canImport(QuotaViewWidgetContract)
import QuotaViewWidgetContract
#endif

// The badge and the capsule's leading semicircle share the same center.
private struct IslandUsageProviderIcon: View {
    let provider: IslandAgentProvider
    private let diameter = IslandChromeMetrics.providerIconDiameter

    private var usesFullBleedArtwork: Bool {
        [.antigravity, .kimiCode, .geminiCLI, .orca, .t3Code].contains(provider)
    }

    var body: some View {
        ZStack {
            if provider == .claudeCode {
                Circle().fill(Color(red: 217 / 255, green: 119 / 255, blue: 87 / 255))
                if let mark = IslandProviderIcon.usageMark(for: provider) {
                    Image(nsImage: mark).renderingMode(.template).resizable().scaledToFit()
                        .foregroundStyle(Color.white)
                        .frame(width: 11, height: 11)
                }
            } else if provider == .codex {
                Circle().fill(Color.white)
                if let mark = IslandProviderIcon.usageMark(for: provider) {
                    Image(nsImage: mark).renderingMode(.template).resizable().scaledToFit()
                        .foregroundStyle(Color.black)
                        .frame(width: 11, height: 11)
                }
            } else if usesFullBleedArtwork, let icon = IslandProviderIcon.settingsMark(for: provider) {
                let scale: CGFloat = provider.usesApplicationArtwork ? 1.24 : 1.06
                if provider == .antigravity {
                    Circle().fill(Color.white)
                }
                Image(nsImage: icon).renderingMode(.original).resizable().scaledToFill()
                    .frame(width: diameter * scale, height: diameter * scale)
                    .clipShape(Circle())
            } else if let icon = IslandProviderIcon.settingsMark(for: provider) {
                // Render vector brand marks directly in the circular badge without
                // nesting a rounded-square tile inside the circle.
                Circle().fill(Color.white)
                Image(nsImage: icon).renderingMode(.original).resizable().scaledToFit()
                    .frame(width: 11.5, height: 11.5)
            }
        }
        .frame(width: diameter, height: diameter)
        .clipShape(Circle())
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct IslandUsageBrandIcon: View {
    let provider: IslandAgentProvider
    var size: CGFloat = 20

    private var cornerRadius: CGFloat { size * 5.5 / 20 }
    private var usesFullBleedArtwork: Bool {
        provider.usesApplicationArtwork || provider == .kimiCode || provider == .geminiCLI
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            if usesFullBleedArtwork, let icon = IslandProviderIcon.settingsMark(for: provider) {
                let scale: CGFloat = provider.usesApplicationArtwork ? 1.24 : 1.02
                if provider == .antigravity || provider == .codex {
                    Color.white
                }
                Image(nsImage: icon).renderingMode(.original).resizable().scaledToFill()
                    .frame(width: size * scale, height: size * scale)
            } else if let icon = IslandProviderIcon.settingsMark(for: provider) {
                Color.white
                Image(nsImage: icon).renderingMode(.original).resizable().scaledToFit()
                    .frame(width: size * 0.72, height: size * 0.72)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct IslandCostPlotLayout {
    let barWidth: CGFloat
    let count: Int
    private var pitch: CGFloat { barWidth + IslandActivityHeatmap.gap }

    var width: CGFloat { count > 0 ? x(for: count - 1) + barWidth : 0 }
    func x(for index: Int) -> CGFloat { CGFloat(index) * pitch }

    func index(at x: CGFloat) -> Int? {
        guard barWidth > 0, count > 0, x >= 0, x < width else { return nil }
        // Put the division boundary in the gap so fractional bar widths hit both edges consistently.
        let index = Int((x + IslandActivityHeatmap.gap / 2) / pitch)
        let start = self.x(for: index)
        return x >= start && x < start + barWidth ? index : nil
    }

    func barHeight(cost: Double?, maximum: Double, height: CGFloat) -> CGFloat {
        max(3, height * (cost ?? 0) / max(0.001, maximum))
    }
}

private struct IslandChartHoverAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// Tracks horizontal scroll offset and live scrolling state from AppKit's NSScrollView
/// so borderless charts can drive dynamic edge fades and an on-demand slim scrollbar.
@MainActor
private final class IslandChartScrollState: ObservableObject {
    @Published var offset: CGFloat
    @Published var isLiveScrolling = false
    weak var scrollView: NSScrollView?
    private var hideTask: Task<Void, Never>?

    init(initialOffset: CGFloat) {
        self.offset = max(0, initialOffset)
    }

    func sync(offset: CGFloat) {
        let clamped = max(0, offset)
        if abs(self.offset - clamped) > 0.25 {
            self.offset = clamped
        }
    }

    func markLiveScrollActive() {
        hideTask?.cancel()
        hideTask = nil
        if !isLiveScrolling { isLiveScrolling = true }
    }

    func scheduleLiveScrollEnd() {
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(720)) } catch { return }
            self?.isLiveScrolling = false
        }
    }

    func scroll(toFraction fraction: CGFloat, maxOffset: CGFloat) {
        guard let scrollView else { return }
        let documentMax = max(0, (scrollView.documentView?.bounds.width ?? 0) - scrollView.contentView.bounds.width)
        let effectiveMax = documentMax > 0.5 ? documentMax : maxOffset
        guard effectiveMax > 0 else { return }
        let targetX = min(effectiveMax, max(0, fraction * effectiveMax))
        let clipView = scrollView.contentView
        clipView.setBoundsOrigin(NSPoint(x: targetX, y: clipView.bounds.origin.y))
        scrollView.reflectScrolledClipView(clipView)
        sync(offset: targetX)
    }

    deinit {
        hideTask?.cancel()
    }
}

extension EnvironmentValues {
    @Entry var islandUsageWheelEnabled = true
}

@MainActor
final class IslandHorizontalWheelRedirector {
    private var monitor: Any?
    var isEnabled = false

    func accepts(_ point: CGPoint, in scrollView: NSScrollView, extraBottomHitHeight: CGFloat) -> Bool {
        guard isEnabled, !scrollView.isHiddenOrHasHiddenAncestor else { return false }
        let visible = scrollView.visibleRect
        guard !visible.isEmpty else { return false }
        if scrollView.bounds.contains(point) { return visible.contains(point) }

        // The thumb is a sibling directly below the plot. Accept that strip only
        // when the bottom edge and the pointer are inside the enclosing viewport.
        let bottom = scrollView.isFlipped ? scrollView.bounds.maxY : scrollView.bounds.minY
        let visibleBottom = scrollView.isFlipped ? visible.maxY : visible.minY
        guard abs(visibleBottom - bottom) < 0.5 else { return false }
        let strip = CGRect(x: visible.minX, y: scrollView.isFlipped ? bottom : bottom - extraBottomHitHeight,
                          width: visible.width, height: extraBottomHitHeight)
        guard strip.contains(point) else { return false }
        guard let outer = scrollView.superview?.enclosingScrollView else { return true }
        return outer.contentView.visibleRect.contains(outer.contentView.convert(point, from: scrollView))
    }

    func install(
        scrollView: NSScrollView,
        extraBottomHitHeight: CGFloat,
        onScroll: @escaping @MainActor (_ nextX: CGFloat) -> Void
    ) {
        remove()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self, weak scrollView] event in
            // Redirect vertical mouse-wheel scrolling to horizontal; keep trackpad
            // two-finger gestures and explicit horizontal scroll native.
            guard event.phase.isEmpty, event.momentumPhase.isEmpty else { return event }
            let dy = event.scrollingDeltaY
            let dx = event.scrollingDeltaX
            guard abs(dy) > 0.01, abs(dy) > abs(dx) else { return event }
            let location = event.locationInWindow
            let hasPrecise = event.hasPreciseScrollingDeltas
            let eventWindowNumber = event.windowNumber
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, let scrollView,
                      let window = scrollView.window,
                      window.windowNumber == eventWindowNumber else { return false }

                let point = scrollView.convert(location, from: nil)
                guard self.accepts(point, in: scrollView, extraBottomHitHeight: extraBottomHitHeight) else { return false }

                let viewportWidth = scrollView.contentView.bounds.width
                let contentWidth = scrollView.documentView?.bounds.width ?? viewportWidth
                let maxOffset = max(0, contentWidth - viewportWidth)
                guard maxOffset > 0.5 else { return false }

                let currentX = scrollView.contentView.bounds.origin.x
                let step: CGFloat = hasPrecise ? dy : dy * 28
                let nextX = min(maxOffset, max(0, currentX - step))
                guard abs(nextX - currentX) > 0.5 else { return false }

                let origin = NSPoint(x: nextX, y: scrollView.contentView.bounds.origin.y)
                scrollView.contentView.scroll(to: origin)
                scrollView.reflectScrolledClipView(scrollView.contentView)
                onScroll(nextX)
                return true
            }
            return handled ? nil : event
        }
    }

    func remove() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}

private struct IslandChartScrollObserver: NSViewRepresentable {
    let state: IslandChartScrollState

    final class Probe: NSView {
        weak var state: IslandChartScrollState?
        private weak var scroll: NSScrollView?
        private var observers: [NSObjectProtocol] = []
        let wheelRedirector = IslandHorizontalWheelRedirector()

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { detach() }
            super.viewWillMove(toWindow: newWindow)
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); attach() }
        override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); attach() }
        override func layout() {
            super.layout()
            attach()
            syncCurrentOffset()
        }

        func attach() {
            guard let found = enclosingScrollView else { return }
            if found === scroll {
                state?.scrollView = found
                return
            }
            detach()
            scroll = found
            found.hasHorizontalScroller = false
            found.hasVerticalScroller = false
            found.contentView.postsBoundsChangedNotifications = true
            state?.scrollView = found

            let center = NotificationCenter.default
            observers.append(center.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: found.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleOffsetSync() }
            })
            observers.append(center.addObserver(
                forName: NSScrollView.willStartLiveScrollNotification,
                object: found,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.state?.markLiveScrollActive() }
            })
            observers.append(center.addObserver(
                forName: NSScrollView.didLiveScrollNotification,
                object: found,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.state?.markLiveScrollActive()
                    self?.syncCurrentOffset()
                }
            })
            observers.append(center.addObserver(
                forName: NSScrollView.didEndLiveScrollNotification,
                object: found,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.syncCurrentOffset()
                    self?.state?.scheduleLiveScrollEnd()
                }
            })
            wheelRedirector.install(scrollView: found, extraBottomHitHeight: 20) { [weak self] nextX in
                self?.state?.markLiveScrollActive()
                self?.state?.sync(offset: nextX)
                self?.state?.scheduleLiveScrollEnd()
            }
            syncCurrentOffset()
        }

        private var offsetSyncPending = false
        private func scheduleOffsetSync() {
            guard !offsetSyncPending else { return }
            offsetSyncPending = true
            DispatchQueue.main.async { [weak self] in
                self?.offsetSyncPending = false
                self?.syncCurrentOffset()
            }
        }

        private func syncCurrentOffset() {
            guard let scroll else { return }
            state?.sync(offset: scroll.contentView.bounds.origin.x)
        }

        func detach() {
            wheelRedirector.remove()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
            if state?.scrollView === scroll { state?.scrollView = nil }
            scroll = nil
        }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.state = state
        probe.wheelRedirector.isEnabled = context.environment.islandUsageWheelEnabled
        return probe
    }

    func updateNSView(_ view: Probe, context: Context) {
        view.state = state
        view.wheelRedirector.isEnabled = context.environment.islandUsageWheelEnabled
        view.attach()
    }

    static func dismantleNSView(_ view: Probe, coordinator: ()) {
        view.detach()
    }
}

private struct IslandOnDemandHorizontalScroller: View {
    let viewportWidth: CGFloat
    let contentWidth: CGFloat
    let offset: CGFloat
    let maxOffset: CGFloat
    let scrollToFraction: (CGFloat) -> Void
    let visible: Bool
    @Binding var isDragging: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrollerHovered = false
    @State private var dragStartOffset: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            let trackWidth = max(1, proxy.size.width)
            let ratio = min(1, max(0.14, viewportWidth / max(1, contentWidth)))
            let thumbWidth = min(trackWidth, max(QuotaViewScrollerMetrics.minimumThumbLength, trackWidth * ratio))
            let travel = max(0, trackWidth - thumbWidth)
            let progress = maxOffset > 0 ? min(1, max(0, offset / maxOffset)) : 1
            let thumbX = travel * progress
            let active = isDragging || scrollerHovered
            let barHeight = active ? QuotaViewScrollerMetrics.activeThickness : QuotaViewScrollerMetrics.restingThickness

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(QuotaViewScrollerMetrics.trackColor(darkSurface: true, active: active))
                    .frame(height: barHeight)
                Capsule()
                    .fill(QuotaViewScrollerMetrics.thumbColor(darkSurface: true, dragging: isDragging, hovered: scrollerHovered))
                    .frame(width: thumbWidth, height: barHeight)
                    .offset(x: thumbX)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .onHover { scrollerHovered = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard travel > 0, maxOffset > 0 else { return }
                        if dragStartOffset == nil {
                            isDragging = true
                            let startX = value.startLocation.x
                            if startX >= thumbX && startX <= thumbX + thumbWidth {
                                dragStartOffset = offset
                            } else {
                                let jumped = min(1, max(0, (startX - thumbWidth / 2) / travel))
                                scrollToFraction(jumped)
                                dragStartOffset = jumped * maxOffset
                            }
                        }
                        if let base = dragStartOffset {
                            let deltaFraction = value.translation.width / travel
                            let nextFraction = min(1, max(0, base / maxOffset + deltaFraction))
                            scrollToFraction(nextFraction)
                        }
                    }
                    .onEnded { _ in
                        dragStartOffset = nil
                        isDragging = false
                    }
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: active)
        }
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .animation(reduceMotion ? nil : .easeOut(duration: visible ? 0.16 : 0.30), value: visible)
        .accessibilityHidden(true)
    }
}

/// Preserve readable marks and put the newest column at the trailing edge.
/// Data-value refreshes do not disturb a user who is browsing older history.
private struct IslandRecentChartScroll<Content: View>: View {
    let plotWidth: CGFloat
    let viewportWidth: CGFloat
    let plotHeight: CGFloat
    let resetID: String
    var edgeFadeWidth: CGFloat = 42
    @ViewBuilder let content: () -> Content
    @StateObject private var scrollState: IslandChartScrollState
    @State private var chartHovered = false
    @State private var draggingScroller = false
    private var overflows: Bool { plotWidth > viewportWidth + 0.5 }
    private var maxOffset: CGFloat { max(0, plotWidth - viewportWidth) }

    init(plotWidth: CGFloat, viewportWidth: CGFloat, plotHeight: CGFloat, resetID: String,
         edgeFadeWidth: CGFloat = 42, @ViewBuilder content: @escaping () -> Content) {
        self.plotWidth = plotWidth
        self.viewportWidth = viewportWidth
        self.plotHeight = plotHeight
        self.resetID = resetID
        self.edgeFadeWidth = edgeFadeWidth
        self.content = content
        _scrollState = StateObject(wrappedValue: IslandChartScrollState(initialOffset: max(0, plotWidth - viewportWidth)))
    }

    private var edgeFadeMask: some View {
        let clampedOffset = min(maxOffset, max(0, scrollState.offset))
        let leadingRemaining = max(0, clampedOffset)
        let trailingRemaining = max(0, maxOffset - clampedOffset)
        let ramp: CGFloat = 20
        let leadingStrength = overflows && edgeFadeWidth > 0 ? min(1, leadingRemaining / ramp) : 0
        let trailingStrength = overflows && edgeFadeWidth > 0 ? min(1, trailingRemaining / ramp) : 0
        let f = min(0.34, edgeFadeWidth / max(1, viewportWidth))
        return LinearGradient(
            stops: [
                .init(color: .black.opacity(1 - leadingStrength), location: 0),
                .init(color: .black.opacity(1 - leadingStrength * 0.78), location: f * 0.34),
                .init(color: .black.opacity(1 - leadingStrength * 0.36), location: f * 0.68),
                .init(color: .black, location: f),
                .init(color: .black, location: 1 - f),
                .init(color: .black.opacity(1 - trailingStrength * 0.36), location: 1 - f * 0.68),
                .init(color: .black.opacity(1 - trailingStrength * 0.78), location: 1 - f * 0.34),
                .init(color: .black.opacity(1 - trailingStrength), location: 1)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if overflows {
                    ScrollViewReader { scroll in
                        ScrollView(.horizontal) {
                            content().frame(width: plotWidth, height: plotHeight)
                                .background(IslandChartScrollObserver(state: scrollState))
                                .id("recent-chart")
                        }
                        .scrollIndicators(.never)
                        .mask { edgeFadeMask }
                        .onAppear {
                            scroll.scrollTo("recent-chart", anchor: .trailing)
                            scrollState.sync(offset: maxOffset)
                        }
                        .onChange(of: resetID) { _, _ in
                            scroll.scrollTo("recent-chart", anchor: .trailing)
                            scrollState.sync(offset: maxOffset)
                        }
                        .onChange(of: viewportWidth) { oldWidth, newWidth in
                            // A wider readout can narrow the plot. Keep the end pinned only if it was already visible.
                            let previousEnd = max(0, plotWidth - oldWidth)
                            if newWidth < oldWidth && abs(scrollState.offset - previousEnd) <= 0.5 {
                                scroll.scrollTo("recent-chart", anchor: .trailing)
                            }
                        }
                    }
                } else {
                    content().frame(width: plotWidth, height: plotHeight)
                }
            }
            .frame(width: viewportWidth, height: plotHeight, alignment: .trailing)

            if overflows {
                IslandOnDemandHorizontalScroller(
                    viewportWidth: viewportWidth,
                    contentWidth: plotWidth, offset: scrollState.offset, maxOffset: maxOffset,
                    scrollToFraction: { scrollState.scroll(toFraction: $0, maxOffset: maxOffset) },
                    visible: chartHovered || scrollState.isLiveScrolling || draggingScroller,
                    isDragging: $draggingScroller
                )
                .frame(width: viewportWidth, height: 16)
            }
        }
        .frame(width: viewportWidth, height: plotHeight + (overflows ? 20 : 0), alignment: .topTrailing)
        .onHover { chartHovered = $0 }
        .onDisappear { chartHovered = false; draggingScroller = false }
    }
}

@MainActor
private final class IslandHorizontalScrollEdgeState: ObservableObject {
    @Published private(set) var offset: CGFloat = 0
    @Published private(set) var maxOffset: CGFloat = 0
    @Published private(set) var contentWidth: CGFloat = 0
    @Published private(set) var isLiveScrolling = false
    weak var scrollView: NSScrollView?
    private var hideTask: Task<Void, Never>?

    func sync(offset: CGFloat, maxOffset: CGFloat, contentWidth: CGFloat) {
        let clampedMax = max(0, maxOffset)
        let clampedOffset = min(clampedMax, max(0, offset))
        let clampedContent = max(0, contentWidth)
        if abs(self.offset - clampedOffset) > 0.5 {
            self.offset = clampedOffset
        }
        if abs(self.maxOffset - clampedMax) > 0.5 {
            self.maxOffset = clampedMax
        }
        if abs(self.contentWidth - clampedContent) > 0.5 {
            self.contentWidth = clampedContent
        }
    }

    func markLiveScrollActive() {
        hideTask?.cancel()
        if !isLiveScrolling { isLiveScrolling = true }
    }

    func scheduleLiveScrollEnd() {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            self?.isLiveScrolling = false
        }
    }

    func scroll(toFraction fraction: CGFloat) {
        guard let scrollView, maxOffset > 0 else { return }
        let clamped = min(1, max(0, fraction))
        let targetX = clamped * maxOffset
        let origin = NSPoint(x: targetX, y: scrollView.contentView.bounds.origin.y)
        scrollView.contentView.scroll(to: origin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        if abs(self.offset - targetX) > 0.5 {
            self.offset = targetX
        }
    }

    deinit {
        hideTask?.cancel()
    }
}

private struct IslandHorizontalScrollEdgeObserver: NSViewRepresentable {
    let state: IslandHorizontalScrollEdgeState

    final class Probe: NSView {
        weak var state: IslandHorizontalScrollEdgeState?
        private weak var scroll: NSScrollView?
        private var observers: [NSObjectProtocol] = []
        let wheelRedirector = IslandHorizontalWheelRedirector()

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { detach() }
            super.viewWillMove(toWindow: newWindow)
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); attach() }
        override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); attach() }
        override func layout() {
            super.layout()
            attach()
            scheduleSync()
        }

        func attach() {
            guard let found = enclosingScrollView else { return }
            if found === scroll {
                state?.scrollView = found
                if found.hasHorizontalScroller { found.hasHorizontalScroller = false }
                if found.hasVerticalScroller { found.hasVerticalScroller = false }
                return
            }
            detach()
            scroll = found
            found.hasHorizontalScroller = false
            found.hasVerticalScroller = false
            found.contentView.postsBoundsChangedNotifications = true
            found.contentView.postsFrameChangedNotifications = true
            found.documentView?.postsFrameChangedNotifications = true
            state?.scrollView = found

            let center = NotificationCenter.default
            observers.append(center.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: found.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleSync() }
            })
            observers.append(center.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: found.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleSync() }
            })
            if let documentView = found.documentView {
                observers.append(center.addObserver(
                    forName: NSView.frameDidChangeNotification,
                    object: documentView,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.scheduleSync() }
                })
            }
            observers.append(center.addObserver(
                forName: NSScrollView.willStartLiveScrollNotification,
                object: found,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.state?.markLiveScrollActive() }
            })
            observers.append(center.addObserver(
                forName: NSScrollView.didLiveScrollNotification,
                object: found,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.state?.markLiveScrollActive()
                    self?.syncNow()
                }
            })
            observers.append(center.addObserver(
                forName: NSScrollView.didEndLiveScrollNotification,
                object: found,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.syncNow()
                    self?.state?.scheduleLiveScrollEnd()
                }
            })
            wheelRedirector.install(scrollView: found, extraBottomHitHeight: 12) { [weak self] _ in
                self?.state?.markLiveScrollActive()
                self?.syncNow()
                self?.state?.scheduleLiveScrollEnd()
            }
            scheduleSync()
        }

        private var syncPending = false
        func scheduleSync() {
            guard !syncPending else { return }
            syncPending = true
            DispatchQueue.main.async { [weak self] in
                self?.syncPending = false
                self?.syncNow()
            }
        }

        @MainActor
        private func syncNow() {
            guard let scroll else { return }
            let viewportWidth = scroll.contentView.bounds.width
            let contentWidth = scroll.documentView?.bounds.width ?? viewportWidth
            state?.sync(
                offset: scroll.contentView.bounds.origin.x,
                maxOffset: contentWidth - viewportWidth,
                contentWidth: contentWidth
            )
        }

        func detach() {
            wheelRedirector.remove()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
            if state?.scrollView === scroll { state?.scrollView = nil }
            scroll = nil
        }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.state = state
        probe.wheelRedirector.isEnabled = context.environment.islandUsageWheelEnabled
        return probe
    }

    func updateNSView(_ view: Probe, context: Context) {
        view.state = state
        view.wheelRedirector.isEnabled = context.environment.islandUsageWheelEnabled
        view.attach()
        view.scheduleSync()
    }

    static func dismantleNSView(_ view: Probe, coordinator: ()) {
        view.detach()
    }
}

private struct IslandSourceTabsScroll<Content: View>: View {
    let viewportWidth: CGFloat
    let selected: IslandAgentProvider?
    let providers: [IslandAgentProvider]
    var edgeFadeWidth: CGFloat = 34
    @ViewBuilder let content: () -> Content
    @StateObject private var scrollState = IslandHorizontalScrollEdgeState()
    @State private var tabsHovered = false
    @State private var draggingScroller = false

    private var overflows: Bool { scrollState.maxOffset > 0.5 }

    private var edgeFadeMask: some View {
        let maxOffset = scrollState.maxOffset
        let clampedOffset = min(maxOffset, max(0, scrollState.offset))
        let leadingRemaining = max(0, clampedOffset)
        let trailingRemaining = max(0, maxOffset - clampedOffset)
        let ramp: CGFloat = 18
        let leadingStrength = overflows && edgeFadeWidth > 0 ? min(1, leadingRemaining / ramp) : 0
        let trailingStrength = overflows && edgeFadeWidth > 0 ? min(1, trailingRemaining / ramp) : 0
        let f = min(0.28, edgeFadeWidth / max(1, viewportWidth))
        return LinearGradient(
            stops: [
                .init(color: .black.opacity(1 - leadingStrength), location: 0),
                .init(color: .black.opacity(1 - leadingStrength * 0.78), location: f * 0.34),
                .init(color: .black.opacity(1 - leadingStrength * 0.36), location: f * 0.68),
                .init(color: .black, location: f),
                .init(color: .black, location: 1 - f),
                .init(color: .black.opacity(1 - trailingStrength * 0.36), location: 1 - f * 0.68),
                .init(color: .black.opacity(1 - trailingStrength * 0.78), location: 1 - f * 0.34),
                .init(color: .black.opacity(1 - trailingStrength), location: 1)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    var body: some View {
        VStack(spacing: 2) {
            ScrollViewReader { tabScroll in
                ScrollView(.horizontal) {
                    content()
                        .frame(minWidth: viewportWidth, alignment: .trailing)
                        .background(IslandHorizontalScrollEdgeObserver(state: scrollState))
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .scrollIndicators(.never)
                .frame(height: IslandChromeMetrics.buttonSize)
                .mask { edgeFadeMask }
                .onChange(of: selected, initial: true) { _, next in
                    if let next { tabScroll.scrollTo(next) }
                }
                .onChange(of: providers) { _, available in
                    if let selected, available.contains(selected) { tabScroll.scrollTo(selected) }
                }
                .onChange(of: viewportWidth) { _, _ in
                    if let selected { tabScroll.scrollTo(selected) }
                }
            }

            IslandOnDemandHorizontalScroller(
                viewportWidth: viewportWidth,
                contentWidth: max(viewportWidth, scrollState.contentWidth), offset: scrollState.offset,
                maxOffset: scrollState.maxOffset, scrollToFraction: scrollState.scroll(toFraction:),
                visible: overflows && (tabsHovered || scrollState.isLiveScrolling || draggingScroller),
                isDragging: $draggingScroller
            )
            .frame(width: viewportWidth, height: 8)
        }
        .onHover { tabsHovered = $0 }
        .onDisappear { tabsHovered = false; draggingScroller = false }
    }
}

struct IslandUsageBento: View {
    @Environment(\.appLanguage) private var appLanguage
    let snapshot: CurrentCodexPresentation?
    var savedCodexStatistics: CodexTokenStatistics? = nil
    let usageState: IslandUsagePresentation.State
    let english: Bool
    let contentWidth: CGFloat
    let options: IslandUsageOptions
    let privacy: Bool
    let playbackEnabled: Bool
    let hidesTicket: Bool
    let onReset: () -> Void
    let utilities: IslandUtilityActions
    var maximumHeight: CGFloat? = nil
    let onHeightChange: (CGFloat) -> Void
    var claudeUsage: IslandClaudeUsage? = nil
    var antigravityUsage: AntigravityUsage? = nil
    var agentQuotas: [IslandAgentProvider: AgentQuotaState] = [:]
    var extraTokenActivities: [IslandAgentProvider: [DailyTokenActivity]] = [:]
    private var externalQuota: AgentQuotaState? { provider.flatMap { agentQuotas[$0] } }
    private var providers: [IslandAgentProvider] {
        options.providers(claude: claudeUsage, antigravity: antigravityUsage, external: agentQuotas, history: extraTokenActivities)
    }
    private var showsAntigravity: Bool { provider == .antigravity && antigravityUsage != nil }
    /// Both the usage and reset pages read the board's current source.
    let provider: IslandAgentProvider?
    var displayedResetCredits: Int? { IslandResetPageData(snapshot: current).credits }
    var resetCardIsEmpty: Bool { displayedResetCredits == 0 }
    private var showsClaude: Bool { provider == .claudeCode }
    private var current: CurrentCodexPresentation? {
        if let provider, AgentTokenHistory.providers.contains(provider) || provider == .antigravity { return nil }
        return showsClaude ? claudeUsage?.presentation : snapshot
    }
    private var activeUsageState: IslandUsagePresentation.State { showsClaude ? (claudeUsage == nil ? .loading : .current) : usageState }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.islandLiquidGlassEnabled) private var liquidGlassEnabled
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var resetHovered = false
    @State private var selectedDay: Date?
    @Observable fileprivate final class ChartHover {
        var cost: Date?
        var activity: Int?
    }
    @State private var chartHover = ChartHover()

    @State private var selectedActivity: Date?
    @State private var costLeftWidth: CGFloat = 104
    @State private var costRightWidth: CGFloat = 56
    @State private var activityMode: IslandActivityHeatmap.Mode = .daily
    @StateObject private var chartCache = IslandUsageChartCache()
    private func text(_ zh: LocalizedCopy, _ en: LocalizedCopy) -> String { AppCopy(language: appLanguage ?? (english ? .english : .simplifiedChinese)).text(zh, en) }
    private func tokens(_ value: Int64?) -> String { value.map { CodexActivityTokenUsageFormatter.string(for: $0) } ?? "—" }
    private func money(_ value: Double?) -> String {
        value.map { amount in
            let sign = amount < 0 ? "-" : ""
            let magnitude = abs(amount)
            let fractionLength = magnitude.rounded() >= 1000 ? 0 : 2
            let formatted = magnitude.formatted(.number.precision(.fractionLength(fractionLength)).grouping(.automatic).locale(Locale(identifier: "en_US")))
            return "\(sign)$\(formatted)"
        } ?? "—"
    }
    private var copy: AppCopy { .init(language: appLanguage ?? (english ? .english : .simplifiedChinese)) }
    private var codexStatistics: CodexTokenStatistics? { savedCodexStatistics ?? snapshot?.statistics }
    private var detailStatistics: CodexTokenStatistics? {
        if let provider, AgentTokenHistory.providers.contains(provider) {
            guard let days = extraTokenActivities[provider], !days.isEmpty else { return nil }
            let total = days.reduce(Int64(0)) { total, day in
                let sum = total.addingReportingOverflow(day.tokens)
                return sum.overflow ? .max : sum.partialValue
            }
            return .init(lifetime: total, days: days)
        }
        return showsClaude ? claudeUsage?.presentation.statistics : codexStatistics
    }

    private var charts: IslandUsageChartCache.Models {
        chartCache.models(provider: provider ?? .codex, activity: showsAntigravity ? antigravityUsage?.days ?? [] : detailStatistics?.days ?? [],
                          lifetimeTokens: showsAntigravity ? antigravityUsage?.total : detailStatistics?.lifetime, endingAt: Date())
    }
    private var chart: EstimatedCostChartModel { charts.cost }
    private var flatSectionTitleColor: Color { Color.white.opacity(0.88) }
    private var flatLabelColor: Color { Color.white.opacity(0.60) }
    private var flatCaptionColor: Color { Color.white.opacity(0.46) }

    private func flatSectionHeading(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(flatSectionTitleColor)
    }

    private func providerBrandHeader(_ provider: IslandAgentProvider, trailingStatus: String? = nil) -> some View {
        HStack(alignment: .center, spacing: 8) {
            HStack(spacing: 8) {
                IslandUsageBrandIcon(provider: provider, size: 20)
                Text(provider.quotaName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityAddTraits(.isHeader)
            if let trailingStatus {
                Spacer(minLength: 8)
                Text(trailingStatus)
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(flatLabelColor)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Unified outer horizontal inset (14 pt inside listInset = 26 pt from visible island wall).
    private static let pageHorizontalInset: CGFloat = 14

    private func flatStatusBlock(title: String, provider: IslandAgentProvider? = nil, primary: String, secondary: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: provider == nil ? 8 : 16) {
            if let provider {
                providerBrandHeader(provider)
            } else {
                flatSectionHeading(title)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(primary)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
                if let secondary {
                    Text(secondary)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(flatLabelColor)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Self.pageHorizontalInset)
        .padding(.top, 22)
        .padding(.bottom, 18)
    }
    private func quotaCountdown(_ date: Date?, detailed: Bool = false) -> String {
        detailed ? copy.detailedResetCountdown(until: date) : copy.resetCountdown(until: date)
    }
    private static let pinnedHeaderHeight: CGFloat = IslandChromeMetrics.buttonSize + 20

    private var effectiveMaximumHeight: CGFloat? { maximumHeight }

    var body: some View {
        let pageID: AnyHashable = privacy
            ? AnyHashable("privacy")
            : AnyHashable(provider?.rawValue ?? "empty")
        ScrollViewReader { pageScroll in
            IslandPageLayout(
                maximumHeight: effectiveMaximumHeight,
                onHeightChange: onHeightChange,
                verticalEdgeFadeHeight: 24,
                fixedHeaderHeight: privacy ? 0 : Self.pinnedHeaderHeight,
                contentID: pageID
            ) {
                if !privacy {
                    providerSwitch
                        .padding(.horizontal, IslandBoardLayout.listInset)
                        .padding(.top, 10)
                        .frame(height: Self.pinnedHeaderHeight, alignment: .top)
                }
            } content: {
                pageContent.id("usage-page-top")
            } footer: {
                IslandChromeFooter {
                    Group {
                        if let date = externalQuota != nil ? externalQuota?.report?.updatedAt : showsAntigravity ? antigravityUsage?.account?.updatedAt ?? antigravityUsage?.updatedAt : current?.lastUpdatedAt {
                            Text(text("更新于 ", "Updated ") + date.formatted(date: .omitted, time: .shortened))
                        } else { Text(text("等待数据", "Waiting for data")) }
                    }
                } trailing: { utilities }
            }
            .onChange(of: provider) { _, _ in
                pageScroll.scrollTo("usage-page-top", anchor: .top)
            }
        }.foregroundStyle(.white)
            .onChange(of: options.cost) { _, visible in if !visible { selectedDay = nil; chartHover.cost = nil } }
            .onChange(of: options.activity) { _, visible in if !visible { selectedActivity = nil; chartHover.activity = nil } }
            .onChange(of: contentWidth) { _, _ in chartHover.cost = nil; chartHover.activity = nil }
            .onDisappear { chartHover.cost = nil; chartHover.activity = nil }
    }
    // Only the selected provider needs its layout type on first entry. Keep
    // the page identity, scroll container and selection state outside the route.
    var pageContent: some View {
        Group {
            if !privacy, provider == nil {
                flatStatusBlock(title: text("用量数据", "Usage data"), provider: nil,
                    primary: text("等待数据", "Waiting for data"), secondary: text("稍后刷新重试。", "Refresh to retry."))
            } else if !privacy, let source = provider, AgentTokenHistory.providers.contains(source) {
                AnyView(VStack(alignment: .leading, spacing: Self.sectionGap) {
                    if let externalQuota { externalQuotaContent(source: source, state: externalQuota) }
                    else { providerBrandHeader(source).padding(.horizontal, Self.pageHorizontalInset) }
                    VStack(alignment: .leading, spacing: Self.sectionGap) {
                        summaryMetrics
                        if options.cost { costChart }
                        if options.activity { activityChart }
                    }.padding(.horizontal, Self.pageHorizontalInset)
                })
            } else if !privacy, showsAntigravity, let usage = antigravityUsage {
                AnyView(antigravityContent(usage))
            } else if privacy || (current == nil && detailStatistics == nil) {
                flatStatusBlock(
                    title: text("用量数据", "Usage data"),
                    provider: privacy ? nil : provider,
                    primary: privacy ? text("隐私模式已开启", "Privacy mode is on") : activeUsageState.message(copy: copy),
                    secondary: privacy ? text("可在设置中关闭。", "Turn off in Settings.") : text("稍后刷新重试。", "Refresh to retry.")
                )
            } else {
                AnyView(detailContent)
            }
        }
        .padding(.horizontal, IslandBoardLayout.listInset)
        .padding(.top, privacy ? 10 : 0)
    }

    // Pure whitespace rhythm (32 pt) separating macro sections across all cardless usage pages.
    private static let sectionGap: CGFloat = 32
    // Keep Agent brand header -> first quota title distance identical across pages with
    // and without the right-hand account/reset card (18 + 10 = 28 pt).
    private static let headerToCardGap: CGFloat = 18
    private static let summaryVerticalInset: CGFloat = 10
    private static let headerToQuotaGap: CGFloat = headerToCardGap + summaryVerticalInset

    @ViewBuilder
    private func externalQuotaContent(source: IslandAgentProvider, state: AgentQuotaState) -> some View {
        if let report = state.report {
            let windows = report.windows
            VStack(alignment: .leading, spacing: Self.headerToQuotaGap) {
                providerBrandHeader(source)

                VStack(alignment: .leading, spacing: 20) {
                    if let balance = report.balance {
                        externalBalanceView(balance)
                    }

                    if !windows.isEmpty {
                        VStack(alignment: .leading, spacing: 18) {
                            if windows.count == 1 {
                                quotaContent(
                                    title: IslandUsageQuotaLabels.accountTitle(windows[0].title, copy: copy, compact: false),
                                    percent: windows[0].remaining,
                                    status: quotaCountdown(windows[0].resetsAt, detailed: true),
                                    heroSize: 28
                                )
                            } else {
                                ForEach(0..<((windows.count + 1) / 2), id: \.self) { row in
                                    quotaRow {
                                        let left = windows[row * 2]
                                        quotaContent(
                                            title: IslandUsageQuotaLabels.accountTitle(left.title, copy: copy, compact: true),
                                            percent: left.remaining,
                                            status: quotaCountdown(left.resetsAt),
                                            heroSize: 24
                                        )
                                        if row * 2 + 1 < windows.count {
                                            let right = windows[row * 2 + 1]
                                            quotaContent(
                                                title: IslandUsageQuotaLabels.accountTitle(right.title, copy: copy, compact: true),
                                                percent: right.remaining,
                                                status: quotaCountdown(right.resetsAt),
                                                heroSize: 24
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Self.pageHorizontalInset)
            .padding(.top, 22)
            .padding(.bottom, 18)
        } else {
            flatStatusBlock(
                title: source.quotaName,
                provider: source,
                primary: state == .loading
                    ? text("等待数据", "Waiting for data")
                    : text("额度暂不可用", "Quota unavailable"),
                secondary: state == .loading
                    ? nil
                    : text("请检查 Agent 接入设置。", "Check Agent integration settings.")
            )
        }
    }

    @ViewBuilder
    private func externalBalanceView(_ raw: String) -> some View {
        let parts = raw.split(separator: " ", omittingEmptySubsequences: true)
        if parts.count == 2,
           parts[1].count >= 2, parts[1].count <= 5,
           parts[1].allSatisfy(\.isLetter) {
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(String(parts[0]))
                    .font(AstaSans.semiBold(28))
                    .tracking(-0.5)
                    .monospacedDigit()
                    .foregroundStyle(.white)
                Text(String(parts[1]))
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(flatLabelColor)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text(raw)
                .font(AstaSans.semiBold(28))
                .tracking(-0.5)
                .monospacedDigit()
                .foregroundStyle(.white)
        }
    }

    @ViewBuilder
    private func antigravityContent(_ usage: AntigravityUsage) -> some View {
        if usage.days.isEmpty && usage.account == nil {
            flatStatusBlock(
                title: IslandAgentProvider.antigravity.quotaName,
                provider: .antigravity,
                primary: IslandUsageQuotaLabels.antigravityEmptyStatus(usage, copy: copy)
            )
        } else {
            VStack(alignment: .leading, spacing: Self.sectionGap) {
                VStack(alignment: .leading, spacing: Self.headerToQuotaGap) {
                    providerBrandHeader(.antigravity)
                    if options.quota { quotaWindows }
            if !showsClaude, options.spark, let spark = current?.sparkQuota {
                metric(text("Spark 每周", "Spark Weekly"), value: "\(spark.remainingPercent)%")
            }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

                summaryMetrics
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)

                if options.cost && !usage.days.isEmpty {
                    costChart
                }

                if options.activity && !usage.days.isEmpty {
                    activityChart
                }
            }
            .padding(.horizontal, Self.pageHorizontalInset)
            .padding(.top, 22)
            .padding(.bottom, (options.activity && !usage.days.isEmpty) ? 6 : 14)
        }
    }

    private struct ChartSection<Content: View>: View {
        @ViewBuilder let content: () -> Content
        var body: some View { content() }
    }

    private var costChart: some View {
        ChartSection { costSection.zIndex(chartHover.cost == nil ? 0 : 1) }
    }

    private var activityChart: some View {
        ChartSection { activitySection.zIndex(chartHover.activity == nil ? 0 : 1) }
    }

    private var detailContent: some View {
        let activeProvider = provider ?? .codex
        let staleStatus = activeUsageState.isStale
            ? (copy.text("上次数据", "Previous data") + " · " + activeUsageState.message(copy: copy))
            : nil
        return VStack(alignment: .leading, spacing: Self.sectionGap) {
            VStack(alignment: .leading, spacing: Self.headerToCardGap) {
                providerBrandHeader(activeProvider, trailingStatus: staleStatus)
                accountSummary
            }
            if options.cost {
                costChart
            }
            if options.activity {
                activityChart
            }
        }
        .padding(.horizontal, Self.pageHorizontalInset)
        .padding(.top, 22)
        .padding(.bottom, options.activity ? 6 : 14)
    }

    @ViewBuilder private var accountSummary: some View {
        if options.quota || options.hasTokenMetrics {
            HStack(alignment: .top, spacing: Self.sectionGap) {
                summarySection
                    .padding(.vertical, Self.summaryVerticalInset)
                accountSection
                    .frame(width: min(204, max(168, chartAvailableWidth * 0.34)))
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            accountSection
        }
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 18) {
            if options.quota { quotaWindows }
            if !showsClaude, options.spark, let spark = current?.sparkQuota {
                metric(text("Spark 每周", "Spark Weekly"), value: "\(spark.remainingPercent)%")
            }
            if options.hasTokenMetrics {
                summaryMetrics
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var accountSection: some View {
        let hovered = options.reset && resetHovered && !hidesTicket
        let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let planTitle = showsClaude
            ? (claudeUsage?.planName ?? "Claude Code")
            : (current.flatMap { OpenAIPlanDisplayName.resolve($0.planType) } ?? "—")
        let cardBody = VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                flatSectionHeading(text("账户", "Account"))
                Text(planTitle)
                    .font(.system(size: 17, weight: .semibold))
                    .tracking(-0.2)
                    .foregroundStyle(.white)
                Spacer(minLength: 10)
                if options.credits {
                    HStack(alignment: .firstTextBaseline) {
                        Text(showsClaude ? text("额外用量", "Extra usage") : text("积分", "Credits"))
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(flatLabelColor)
                        Spacer()
                        Text(showsClaude ? claudeExtraUsage : (current?.creditBalance ?? "—"))
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.92))
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, options.reset ? 12 : 14)

            if options.reset {
                HStack(spacing: 8) {
                    IslandResetTicket(
                        playbackEnabled: playbackEnabled,
                        provider: showsClaude ? .claudeCode : .codex,
                        isEmpty: resetCardIsEmpty
                    )
                    .opacity(hidesTicket ? 0 : 1)
                    .anchorPreference(key: IslandResetTicketAnchors.self, value: .bounds) { [.usage: $0] }
                    .scaleEffect(hovered && !reduceMotion ? 1.04 : 1)
                    .offset(y: hovered && !reduceMotion ? -1.5 : 0)
                    .shadow(color: .black.opacity(hovered ? 0.38 : 0), radius: hovered ? 6 : 0, y: hovered ? 3 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
                    .accessibilityHidden(true)
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(text("额度重置", "Quota reset"))
                            .font(.system(size: 10.5, weight: .regular))
                            .foregroundStyle(hovered ? .white.opacity(0.92) : flatLabelColor)
                            .lineLimit(1)
                            .fixedSize()
                        if showsClaude {
                            Text(text("复制命令", "Copy"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .fixedSize()
                        } else {
                            Text(displayedResetCredits.map {
                                copy.text("\($0)次", "\($0) left")
                            } ?? "—")
                            .font(AstaSans.semiBold(13))
                            .monospacedDigit()
                            .foregroundStyle(displayedResetCredits == 0 ? Color.white.opacity(0.55) : .white)
                            .lineLimit(1)
                            .fixedSize()
                        }
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
                }
                .padding(.horizontal, 14)
                .padding(.top, 2)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipShape(cardShape)
        .islandCardSurface(
            cardShape,
            fill: Color(white: hovered ? 0.22 : 0.075).opacity(hovered ? 0.86 : 0.76),
            solid: Color(white: hovered ? 0.20 : 0.075),
            topHighlight: hovered ? 0.36 : 0.12,
            glassBacking: true
        )
        .overlay {
            if hovered {
                cardShape
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.30), .white.opacity(0.10)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            }
        }
        .scaleEffect(hovered && !reduceMotion ? 1.012 : 1)
        .shadow(color: .black.opacity(hovered ? 0.28 : 0), radius: hovered ? 10 : 0, y: hovered ? 3 : 0)
        .contentShape(cardShape)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)

        return Group {
            if options.reset {
                Button(action: onReset) { cardBody }
                    .buttonStyle(IslandAccountResetButtonStyle(hovered: hovered))
                    .onHover { resetHovered = $0 && !hidesTicket }
                    .accessibilityLabel(showsClaude
                        ? copy.text("打开 Claude 额度重置说明", "Open Claude quota reset")
                        : copy.text("打开额度重置", "Open quota reset"))
                    .accessibilityHint(showsClaude
                        ? copy.text("在 Claude Code 中运行 /limit-reset 使用重置", "Run /limit-reset in Claude Code to use a reset")
                        : displayedResetCredits == 0
                        ? copy.text("无可用重置卡，点击查看", "No reset credits; open for details")
                        : copy.text("额度重置演示", "Quota reset preview"))
            } else {
                cardBody
            }
        }
        .onChange(of: hidesTicket) { _, hidden in if hidden { resetHovered = false } }
        .onDisappear { resetHovered = false }
    }

    private var costSection: some View {
        let chart = self.chart
        let selectedCost = chart.days.first { $0.date == selectedDay }
        let sideGap: CGFloat = 20
        let rowHeight: CGFloat = 58
        let leftWidth = min(132, max(64, ceil(costLeftWidth)))
        let rightWidth = min(108, max(44, ceil(costRightWidth)))
        let availablePlotWidth = max(104, chartAvailableWidth - leftWidth - rightWidth - sideGap * 2)
        let plot = IslandCostPlotLayout(barWidth: chartCellWidth, count: chart.days.count)
        let viewportWidth = min(plot.width, availablePlotWidth)
        return HStack(alignment: .top, spacing: sideGap) {
            VStack(alignment: .leading, spacing: 0) {
                flatSectionHeading(text("成本估算", "Cost estimate"))
                    .frame(height: 15, alignment: .leading)
                Spacer(minLength: 0)
                Text(money(chart.periodCost))
                    .font(AstaSans.semiBold(17)).tracking(-0.25).monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Text(text("近 30 天", "30 days"))
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(flatCaptionColor)
                    .frame(height: 12, alignment: .leading)
            }
            .frame(height: rowHeight)
            .fixedSize(horizontal: true, vertical: false)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                if width > 0 && abs(costLeftWidth - width) > 0.5 { costLeftWidth = width }
            }

            IslandRecentChartScroll(
                plotWidth: plot.width,
                viewportWidth: viewportWidth,
                plotHeight: rowHeight,
                resetID: recentChartID,
                edgeFadeWidth: 42
            ) {
                costChart(chart, plot: plot, height: rowHeight)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .overlayPreferenceValue(IslandChartHoverAnchor.self) { anchor in
                if let day = chart.days.first(where: { $0.date == chartHover.cost }) {
                    chartTooltip(anchor: anchor, height: 78) {
                        Text(UsageChartUTC.label(day.date, style: .dateTime.year().month().day(), locale: Locale(identifier: copy.language.localeIdentifier)))
                        Text(money(day.estimatedCost) + text(" · 估算值", " · estimated"))
                        Text(tokens(day.tokens) + " Tokens")
                    }
                }
            }
            .zIndex(10)

            VStack(alignment: .trailing, spacing: 0) {
                Text(selectedCost.map { UsageChartUTC.label($0.date, style: .dateTime.month().day(), locale: Locale(identifier: copy.language.localeIdentifier)) } ?? text("近 1 天", "Latest"))
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(flatLabelColor)
                    .frame(height: 15, alignment: .trailing)
                Spacer(minLength: 0)
                Text(money(selectedCost != nil ? selectedCost?.estimatedCost : chart.latestCost))
                    .font(AstaSans.semiBold(17)).tracking(-0.25).monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Text(text("估算值", "Estimated"))
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(flatCaptionColor)
                    .frame(height: 12, alignment: .trailing)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .help(showsAntigravity
                        ? text("按 Gemini 4 Neon 输入与输出的平均价估算，每百万 Token \(money(EstimatedCostChartModel.neonAverageUSDPerMillionTokens))。",
                               "Estimated using the average Gemini 4 Neon input and output price of \(money(EstimatedCostChartModel.neonAverageUSDPerMillionTokens)) per million tokens.")
                        : (provider == .codex ? text("按 GPT-6.2 Sol 的标准输入与输出均价估算。", "Estimated at the average standard input and output price of GPT-6.2 Sol.")
                           : provider == .dsh ? text("无模型记录时取 DeepSeek Flash 与 V4 Pro 的标准均价。", "When the model is missing, the estimate averages the standard DeepSeek Flash and V4 Pro rates.")
                           : text("按记录模型的标准输入与输出均价估算。", "Estimated at the average standard input and output price of the recorded model.")))
            }
            .frame(height: rowHeight)
            .fixedSize(horizontal: true, vertical: false)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                if width > 0 && abs(costRightWidth - width) > 0.5 { costRightWidth = width }
            }
        }
        .frame(width: chartAvailableWidth)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var activitySection: some View {
        activityHeatmapSection(grid: charts.activity(mode: activityMode), resetID: recentChartID)
    }

    private func activityHeatmapSection(
        grid: IslandActivityHeatmap,
        resetID: String,
        subSectionHeading: Bool = false
    ) -> some View {
        return VStack(alignment: .leading, spacing: subSectionHeading ? 12 : 10) {
            HStack(spacing: 6) {
                if subSectionHeading {
                    Text(text("Token 活动", "Token activity"))
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.60))
                } else {
                    flatSectionHeading(text("Token 活动", "Token activity"))
                }
                if let cell = grid.cells.first(where: { $0.date == selectedActivity }) {
                    Text(UsageChartUTC.label(cell.date, style: .dateTime.month().day(), locale: Locale(identifier: copy.language.localeIdentifier)) + " · " + tokens(cell.tokens))
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(flatLabelColor).lineLimit(1)
                }
                Spacer(minLength: 8)
                ForEach(IslandActivityHeatmap.Mode.allCases, id: \.self) { mode in
                    Button { activityMode = mode; selectedActivity = nil; chartHover.activity = nil } label: {
                        Text(activityLabel(mode)).font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(IslandUsageTabButtonStyle(selected: activityMode == mode))
                }
            }
            IslandRecentChartScroll(
                plotWidth: activityPlotWidth,
                viewportWidth: chartAvailableWidth,
                plotHeight: IslandActivityHeatmap.chartHeight(width: activityPlotWidth),
                resetID: resetID + "-\(activityMode)",
                edgeFadeWidth: 56
            ) {
                let size = IslandActivityHeatmap.cellSize(width: activityPlotWidth)
                let gap = IslandActivityHeatmap.gap
                let pitch = size + gap
                VStack(alignment: .leading, spacing: 8) {
                    if voiceOverEnabled || NSApp?.isFullKeyboardAccessEnabled == true {
                        activityButtons(grid, size: size)
                    } else {
                        activityCanvas(grid, size: size)
                            .accessibilityRepresentation { activityButtons(grid, size: size) }
                    }
                    ZStack(alignment: .topLeading) {
                        ForEach(grid.months, id: \.column) { month in
                            Text(UsageChartUTC.label(month.date, style: .dateTime.month(.abbreviated), locale: Locale(identifier: copy.language.localeIdentifier)))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(flatCaptionColor)
                                .fixedSize().offset(x: min(CGFloat(month.column) * pitch, max(0, activityPlotWidth - 25)))
                        }
                    }.frame(height: 13)
                }
            }
            .overlayPreferenceValue(IslandChartHoverAnchor.self) { anchor in
                if let index = chartHover.activity, grid.cells.indices.contains(index) {
                    let cell = grid.cells[index]
                    chartTooltip(anchor: anchor, height: 58) {
                        Text(activityDate(cell.date))
                        Text(activityTokens(cell.tokens))
                    }
                }
            }
            .zIndex(10)
        }
    }

    private func quotaRow<Content: View>(alignment: VerticalAlignment = .top, spacing: CGFloat = Self.sectionGap, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: alignment, spacing: spacing, content: content)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func antigravityQuota(_ window: AntigravityAccount.Window, heroSize: CGFloat, compact: Bool) -> some View {
        quotaContent(title: IslandUsageQuotaLabels.accountTitle(window.title, copy: copy, compact: compact),
                     percent: window.remaining,
                     status: quotaCountdown(window.resetsAt, detailed: !compact), heroSize: heroSize)
    }

    @ViewBuilder private var quotaWindows: some View {
        if showsAntigravity {
            if let rawWindows = antigravityUsage?.account?.windows, !rawWindows.isEmpty {
                let windows = IslandUsageQuotaLabels.orderedAccountWindows(rawWindows)
                let multi = windows.count > 1
                let heroSize: CGFloat = multi ? 24 : 28
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(0..<((windows.count + 1) / 2), id: \.self) { row in
                        quotaRow {
                            antigravityQuota(windows[row * 2], heroSize: heroSize, compact: multi)
                            if row * 2 + 1 < windows.count {
                                antigravityQuota(windows[row * 2 + 1], heroSize: heroSize, compact: multi)
                            }
                        }
                    }
                }
            } else {
                let status = IslandUsageQuotaLabels.antigravityEmptyStatus(antigravityUsage, copy: copy)
                quotaContent(title: text("额度剩余", "Quota remaining"), percent: nil, status: status, heroSize: 28)
            }
        } else if showsClaude, let claude = claudeUsage {
            quotaRow(spacing: 20) {
                claudeQuotaCard(claude.fiveHour, sampledAt: claude.fiveHourSampledAt, title: IslandUsageQuotaLabels.title(minutes: 300, copy: copy, compact: true), state: claude.quotaState, heroSize: 24, showsUsed: true)
                claudeQuotaCard(claude.sevenDay, sampledAt: claude.sevenDaySampledAt, title: IslandUsageQuotaLabels.title(minutes: 10_080, copy: copy, compact: true), state: claude.quotaState, heroSize: 24, showsUsed: true)
            }
        } else if let windows = current?.displayQuotaWindows {
            let multi = windows.count > 1
            let heroSize: CGFloat = multi ? 24 : 28
            quotaRow(spacing: 20) {
                ForEach(windows) { window in
                    quotaCard(window, heroSize: heroSize, compact: multi)
                }
            }
        } else {
            quotaCard(nil, heroSize: 28, compact: false)
        }
    }

    private var summaryMetrics: some View {
        HStack(alignment: .top, spacing: showsAntigravity ? 24 : 18) {
            if options.dailyTokens {
                metric(text("近 1 天 Tokens", "Latest tokens"),
                       value: tokens(showsAntigravity ? antigravityUsage?.days.last?.tokens : (showsClaude ? current?.recentDailyTokens : chart.days.last?.tokens)))
            }
            if options.monthlyTokens {
                metric(text("30 天 Tokens", "30-day tokens"), value: tokens(chart.periodTokens))
            }
            if options.lifetimeTokens {
                metric(text("累计 Tokens", "Total tokens"),
                       value: tokens(showsAntigravity ? antigravityUsage?.total : detailStatistics?.lifetime))
            }
            if showsAntigravity {
                metric(text("套餐", "Plan"), value: antigravityUsage?.account?.displayPlan ?? "—")
                    .accessibilityElement(children: .combine)
                    .help(text("仅在额度来源提供套餐名称时显示。", "Shown when the quota source reports a plan name."))
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func selectUsageTab(_ value: IslandAgentProvider) {
        utilities.state.usageProvider = value
        selectedDay = nil
        chartHover.cost = nil
        selectedActivity = nil
        chartHover.activity = nil
    }

    private func usageTab(_ value: IslandAgentProvider) -> some View {
        let title = value.quotaName
        let selected = provider == value
        return Button { selectUsageTab(value) } label: {
            HStack(spacing: 6) {
                IslandUsageProviderIcon(provider: value)
                Text(title).font(IslandChromeMetrics.navigationFont).lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.leading, IslandChromeMetrics.providerLeadingInset)
            .padding(.trailing, IslandChromeMetrics.providerTrailingInset)
            .frame(height: IslandChromeMetrics.buttonSize)
        }
        .buttonStyle(IslandUsageTabButtonStyle(selected: selected))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var sourceTabs: some View {
        HStack(spacing: 6) { ForEach(providers, id: \.self) { usageTab($0).id($0) } }
            .fixedSize(horizontal: true, vertical: false)
    }

    private var providerSwitch: some View {
        HStack(alignment: .top, spacing: 10) {
            GeometryReader { bounds in
                ViewThatFits(in: .horizontal) {
                    sourceTabs
                    IslandSourceTabsScroll(viewportWidth: bounds.size.width,
                        selected: provider, providers: providers) { sourceTabs }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            .frame(height: IslandChromeMetrics.buttonSize + 10)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("用量来源", "Usage source"))
    }

    private func quotaCard(_ window: CodexQuotaWindowPresentation?, heroSize: CGFloat = 28, compact: Bool = false) -> some View {
        let title = window?.windowDurationMinutes == nil ? text("额度剩余", "Quota remaining")
            : IslandUsageQuotaLabels.title(minutes: window?.windowDurationMinutes, copy: copy, compact: compact)
        return quotaContent(title: title, percent: window?.remainingPercent,
                            status: quotaCountdown(window?.resetsAt, detailed: !compact),
                            heroSize: heroSize, showsUsed: compact)
    }
    /// Unknown Claude windows keep the block and say why the value is missing.
    private func claudeQuotaCard(_ window: CodexQuotaWindowPresentation?, sampledAt: Date?, title: String,
                                 state: IslandClaudeUsage.QuotaState, heroSize: CGFloat = 24, showsUsed: Bool = false) -> some View {
        let status: String
        let help: String?
        switch (window, state) {
        case (.some(let window), _):
            if let reset = window.resetsAt { status = quotaCountdown(reset) }
            else if let sampledAt { status = text("更新于 ", "Updated ") + sampledAt.formatted(date: .omitted, time: .shortened) }
            else { status = "—" }
            help = nil
        case (nil, .off):
            status = text("未开启", "Off")
            help = text("在设置 › 连接 › Claude Code 中开启“读取官方用量窗口”。", "Turn on “Read official usage windows” in Settings › Connections › Claude Code.")
        case (nil, _):
            status = sampledAt.map { text("上次记录 ", "Last sample ") + $0.formatted(date: .abbreviated, time: .shortened) }
                ?? text("等待额度数据", "Awaiting quota data")
            help = text("打开 Claude Desktop 的用量面板，或在 Claude Code 终端会话中查看用量。", "Open usage in Claude Desktop or check usage in a Claude Code terminal session.")
        }
        return quotaContent(title: title, percent: window?.remainingPercent, status: status, heroSize: heroSize, showsUsed: showsUsed)
            .help(help ?? "")
            .accessibilityElement(children: .combine)
            .accessibilityHint(help ?? "")
    }
    @ViewBuilder
    private func quotaHeader(title: String, status: String) -> some View {
        let titleView = flatSectionHeading(title)
        let statusFont: Font = .system(size: 11, weight: .regular)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                titleView.fixedSize()
                Spacer(minLength: 4)
                Text(status).font(statusFont).foregroundStyle(flatLabelColor).fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) {
                titleView
                Text(status).font(statusFont).foregroundStyle(flatLabelColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func quotaContent(title: String, percent: Int?, status: String, heroSize: CGFloat = 28, showsUsed: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            quotaHeader(title: title, status: status)
            Spacer(minLength: 0)
            VStack(spacing: 8) {
                if showsUsed {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .lastTextBaseline) {
                            quotaPercent(percent, size: heroSize)
                            Spacer(minLength: 4)
                            quotaUsed(percent)
                        }
                        VStack(alignment: .leading, spacing: 4) { quotaPercent(percent, size: heroSize); quotaUsed(percent) }
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .lastTextBaseline, spacing: 5) {
                            quotaPercent(percent, size: heroSize)
                            if percent != nil {
                                Text(text("剩余", "left"))
                                    .font(.system(size: 11, weight: .regular))
                                    .foregroundStyle(flatLabelColor)
                                    .fixedSize()
                            }
                            Spacer(minLength: 4)
                            quotaUsed(percent)
                        }
                        HStack(alignment: .lastTextBaseline) {
                            quotaPercent(percent, size: heroSize)
                            Spacer(minLength: 4)
                            quotaUsed(percent)
                        }
                        VStack(alignment: .leading, spacing: 4) { quotaPercent(percent, size: heroSize); quotaUsed(percent) }
                    }
                }
                IslandQuotaProgressBar(percent: percent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    private func quotaPercent(_ percent: Int?, size: CGFloat = 28) -> some View {
        Text(percent.map { "\($0)%" } ?? "—")
            .font(AstaSans.semiBold(size))
            .tracking(size >= 26 ? -0.5 : -0.35)
            .monospacedDigit()
            .fixedSize()
    }
    private func quotaUsed(_ percent: Int?) -> some View {
        Text(percent.map { text("已用 \(100 - min(100, max(0, $0)))%", "\(100 - min(100, max(0, $0)))% used") } ?? "—")
            .font(.system(size: 11, weight: .regular))
            .foregroundStyle(flatLabelColor)
            .fixedSize()
    }
    private var claudeExtraUsage: String {
        switch claudeUsage?.extraUsageEnabled {
        case true?: return claudeUsage?.extraUsagePercent.map { text("已用 \($0)%", "\($0)% used") } ?? text("已开启", "On")
        case false?: return text("未开启", "Off")
        case nil: return "—"
        }
    }
    private func metric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(flatLabelColor)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(value)
                .font(AstaSans.semiBold(17))
                .tracking(-0.25)
                .foregroundStyle(Color.white.opacity(0.95))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var chartAvailableWidth: CGFloat { contentWidth - Self.pageHorizontalInset * 2 }
    private var chartCellWidth: CGFloat {
        max(10, IslandActivityHeatmap.cellSize(width: chartAvailableWidth))
    }
    private var activityPlotWidth: CGFloat { max(chartAvailableWidth, 53 * 10 + 52 * IslandActivityHeatmap.gap) }
    // Reset on an actual island resize. Selecting a day can resize the labels inside the same island.
    private var recentChartID: String { "\((provider ?? .codex).rawValue)-\(chart.days.last?.date.timeIntervalSinceReferenceDate ?? 0)-\(contentWidth)" }
    @ViewBuilder private func costChart(_ chart: EstimatedCostChartModel, plot: IslandCostPlotLayout, height: CGFloat) -> some View {
        if voiceOverEnabled || NSApp?.isFullKeyboardAccessEnabled == true || layoutDirection == .rightToLeft {
            costButtons(chart, plot: plot, height: height)
        } else {
            let shape = RoundedRectangle(cornerRadius: min(2, plot.barWidth / 4))
            let selected = selectedDay
            let hovered = chartHover.cost
            Canvas { context, _ in
                for (index, day) in chart.days.enumerated() {
                    let barHeight = plot.barHeight(cost: day.estimatedCost, maximum: chart.maximumCost, height: height)
                    let rect = CGRect(x: plot.x(for: index), y: height - barHeight, width: plot.barWidth, height: barHeight)
                    let highlighted = selected == day.date || hovered == day.date
                    let color = highlighted ? Color.white : costBarColor(day.estimatedCost, maximum: chart.maximumCost)
                    context.fill(shape.path(in: rect), with: .color(color))
                    if highlighted {
                        context.stroke(shape.inset(by: 0.5).path(in: rect), with: .color(.white), lineWidth: 1)
                    }
                }
            }
            .frame(width: plot.width, height: height)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                let date: Date?
                switch phase {
                case .active(let point): date = plot.index(at: point.x).map { chart.days[$0].date }
                case .ended: date = nil
                }
                if chartHover.cost != date { chartHover.cost = date }
            }
            .onTapGesture { point in
                if let index = plot.index(at: point.x) { toggleCostDay(chart.days[index].date) }
            }
            .overlay(alignment: .topLeading) {
                if let hovered, let index = chart.days.firstIndex(where: { $0.date == hovered }) {
                    Color.clear.frame(width: plot.barWidth, height: height)
                        .anchorPreference(key: IslandChartHoverAnchor.self, value: .bounds) { $0 }
                        .offset(x: plot.x(for: index))
                        .allowsHitTesting(false)
                }
            }
            .accessibilityRepresentation { costButtons(chart, plot: plot, height: height) }
        }
    }

    private func toggleCostDay(_ date: Date) { selectedDay = selectedDay == date ? nil : date }

    private func costButtons(_ chart: EstimatedCostChartModel, plot: IslandCostPlotLayout, height: CGFloat) -> some View {
        HStack(alignment: .bottom, spacing: IslandActivityHeatmap.gap) {
            ForEach(chart.days) { day in
                let highlighted = selectedDay == day.date || chartHover.cost == day.date
                let shape = RoundedRectangle(cornerRadius: min(2, plot.barWidth / 4))
                Button { toggleCostDay(day.date) } label: {
                    shape.fill(highlighted ? Color.white : costBarColor(day.estimatedCost, maximum: chart.maximumCost))
                        .overlay { if highlighted { shape.strokeBorder(.white, lineWidth: 1) } }
                        .frame(width: plot.barWidth, height: plot.barHeight(cost: day.estimatedCost, maximum: chart.maximumCost, height: height))
                        .frame(height: height, alignment: .bottom).contentShape(Rectangle())
                }.buttonStyle(.plain).onHover { inside in
                    if inside {
                        if chartHover.cost != day.date { chartHover.cost = day.date }
                    } else if chartHover.cost == day.date { chartHover.cost = nil }
                }.accessibilityLabel(day.date.formatted(date: .abbreviated, time: .omitted) + ": " + money(day.estimatedCost))
                .anchorPreference(key: IslandChartHoverAnchor.self, value: .bounds) { chartHover.cost == day.date ? $0 : nil }
            }
        }
    }
    private func activityCanvas(_ grid: IslandActivityHeatmap, size: CGFloat) -> some View {
        let pitch = size + IslandActivityHeatmap.gap
        let height = CGFloat(grid.rows) * pitch - IslandActivityHeatmap.gap
        let hovered = chartHover.activity
        let selected = selectedActivity
        return Canvas { context, _ in
            for column in 0..<53 {
                for row in 0..<grid.rows {
                    let index = grid.cellIndex(column: column, row: row)
                    let cell = grid.cells[index]
                    guard !cell.future else { continue }
                    let highlighted = hovered == index || selected == cell.date
                    let rect = CGRect(x: CGFloat(column) * pitch, y: CGFloat(row) * pitch, width: size, height: size)
                    let path = Path(roundedRect: rect, cornerRadius: min(2, size / 4))
                    context.fill(path, with: .color(activityColor(grid, column: column, row: row, highlighted: highlighted)))
                    if grid.mode == .daily && highlighted {
                        context.stroke(Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 1.5),
                                       with: .color(.white), lineWidth: 1)
                    }
                }
            }
        }
        .frame(width: activityPlotWidth, height: height)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            let index: Int?
            switch phase {
            case .active(let point): index = grid.cellIndex(at: point, size: size)
            case .ended: index = nil
            }
            if index != chartHover.activity { chartHover.activity = index }
        }
        .onTapGesture { point in
            if let index = grid.cellIndex(at: point, size: size) { selectedActivity = grid.cells[index].date }
        }
        .overlay(alignment: .topLeading) {
            if let index = chartHover.activity, grid.cells.indices.contains(index) {
                let column = grid.mode == .daily ? index / grid.rows : index
                let row = grid.mode == .daily ? index % grid.rows : 0
                Color.clear.frame(width: size, height: size)
                    .anchorPreference(key: IslandChartHoverAnchor.self, value: .bounds) { $0 }
                    .offset(x: CGFloat(column) * pitch, y: CGFloat(row) * pitch)
                    .allowsHitTesting(false)
            }
        }
    }

    private var usesTranslucentChartEmptyTone: Bool {
        liquidGlassEnabled && !reduceTransparency
    }

    private func activityColor(_ grid: IslandActivityHeatmap, column: Int, row: Int, highlighted: Bool) -> Color {
        if grid.mode == .daily { return heatColor(grid.cells[grid.cellIndex(column: column, row: row)].tokens, maximum: grid.maximum) }
        guard grid.isFilled(column: column, row: row) else {
            return usesTranslucentChartEmptyTone ? Color.white.opacity(0.06) : Color(white: 0.11)
        }
        if highlighted { return .white }
        return usesTranslucentChartEmptyTone ? Color.white.opacity(0.66) : Color(white: 0.68)
    }

    private func activityButtons(_ grid: IslandActivityHeatmap, size: CGFloat) -> some View {
        HStack(alignment: .top, spacing: IslandActivityHeatmap.gap) {
            ForEach(0..<53, id: \.self) { column in
                VStack(spacing: IslandActivityHeatmap.gap) {
                    ForEach(0..<grid.rows, id: \.self) { row in
                        let index = grid.cellIndex(column: column, row: row)
                        let cell = grid.cells[index]
                        Button { selectedActivity = cell.date } label: {
                            RoundedRectangle(cornerRadius: min(2, size / 4))
                                .fill(activityColor(grid, column: column, row: row, highlighted: chartHover.activity == index || cell.date == selectedActivity))
                                .frame(width: size, height: size)
                                .overlay { if activityMode == .daily && (cell.date == selectedActivity || chartHover.activity == index) { RoundedRectangle(cornerRadius: 2).strokeBorder(.white, lineWidth: 1) } }
                        }.buttonStyle(.plain).disabled(cell.future)
                            .onHover { inside in
                                if inside && !cell.future {
                                    if chartHover.activity != index { chartHover.activity = index }
                                } else if chartHover.activity == index { chartHover.activity = nil }
                            }
                            .opacity(cell.future ? 0 : 1)
                            .accessibilityLabel(cell.date.formatted(date: .abbreviated, time: .omitted) + ": " + tokens(cell.tokens))
                            .anchorPreference(key: IslandChartHoverAnchor.self, value: .bounds) {
                                chartHover.activity == index && (activityMode == .daily || row == 0) ? $0 : nil
                            }
                    }
                }
            }
        }
    }

    private func chartTooltip<Content: View>(anchor: Anchor<CGRect>?, height: CGFloat,
                                            @ViewBuilder content: @escaping () -> Content) -> some View {
        GeometryReader { proxy in
            if let anchor {
                let rect = proxy[anchor]
                let width = min(214, proxy.size.width)
                // Resolve after the scroll view: the tooltip stays in the visible
                // viewport and cannot be cut off by the plot's clipping layer.
                if rect.maxX > 0 && rect.minX < proxy.size.width {
                    VStack(alignment: .leading, spacing: 3, content: content)
                        .font(.system(size: 11)).foregroundStyle(.white)
                        .padding(.horizontal, 11).padding(.vertical, 8)
                        .frame(width: width, alignment: .leading)
                        .background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color(white: 0.23), lineWidth: 1) }
                        .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
                        .offset(x: min(max(0, rect.midX - width / 2), max(0, proxy.size.width - width)),
                                y: rect.minY - height)
                }
            }
        }.allowsHitTesting(false)
    }
    private func activityDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: copy.language.localeIdentifier)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.setLocalizedDateFormatFromTemplate("yMMMd")
        let label = formatter.string(from: date)
        switch activityMode {
        case .daily: return label
        case .weekly: return label + text(" 起的一周", " · week starting")
        case .cumulative: return text("累计至 ", "Total through ") + label + text(" 起的一周", " · week starting")
        }
    }
    private func activityTokens(_ value: Int64?) -> String {
        guard let value else { return text("暂无数据", "No data") }
        let label: String
        if [.simplifiedChinese, .traditionalChinese].contains(copy.language) && value >= 100_000_000 { label = String(format: "%.1f亿", Double(value) / 100_000_000) }
        else if [.simplifiedChinese, .traditionalChinese].contains(copy.language) && value >= 10_000 { label = String(format: "%.1f万", Double(value) / 10_000) }
        else { label = value.formatted() }
        return label + text(" 个 Token", " tokens")
    }
    private func monochromeChartTone(level: Double) -> Color {
        if usesTranslucentChartEmptyTone {
            if level < 0.25 { return Color.white.opacity(0.24) }
            if level < 0.50 { return Color.white.opacity(0.44) }
            if level < 0.75 { return Color.white.opacity(0.68) }
            return Color.white.opacity(0.92)
        } else {
            if level < 0.25 { return Color(white: 0.28) }
            if level < 0.50 { return Color(white: 0.48) }
            if level < 0.75 { return Color(white: 0.70) }
            return Color(white: 0.90)
        }
    }

    private func costBarColor(_ value: Double?, maximum: Double) -> Color {
        guard let value, value > 0 else {
            return usesTranslucentChartEmptyTone ? Color.white.opacity(0.09) : Color(white: 0.14)
        }
        return monochromeChartTone(level: value / max(0.001, maximum))
    }

    private func heatColor(_ value: Int64?, maximum: Int64) -> Color {
        guard let value, value > 0 else {
            return usesTranslucentChartEmptyTone ? Color.white.opacity(0.09) : Color(white: 0.14)
        }
        return monochromeChartTone(level: Double(value) / Double(max(1, maximum)))
    }
    private func activityLabel(_ mode: IslandActivityHeatmap.Mode) -> String {
        switch mode {
        case .daily: text("每天", "Daily")
        case .weekly: text("每周", "Weekly")
        case .cumulative: text("累计", "Cumulative")
        }
    }
}

private struct IslandQuotaProgressBar: View {
    let percent: Int?

    var body: some View {
        GeometryReader { proxy in
            let fraction = CGFloat(min(100, max(0, percent ?? 0))) / 100
            HStack(spacing: fraction > 0 && fraction < 1 ? 1 : 0) {
                if fraction > 0 {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color(nsColor: CodexActivityQuotaRingContract.color(for: percent)))
                        .frame(width: max(0, proxy.size.width * fraction - (fraction < 1 ? 0.5 : 0)))
                }
                if fraction < 1 {
                    RoundedRectangle(cornerRadius: 1.5).fill(Color(white: 0.32))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 3))
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

private struct IslandUsageTabButtonStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let fill: Color = if reduceTransparency {
            if selected {
                Color(white: pressed ? 0.18 : 0.22)
            } else {
                Color(white: pressed ? 0.20 : hovered ? 0.17 : 0.09)
            }
        } else if selected {
            .white.opacity(pressed ? 0.18 : 0.22)
        } else {
            .white.opacity(pressed ? 0.20 : hovered ? 0.16 : 0.07)
        }
        let foreground: Color = (selected || hovered) ? .white : Color(white: 0.74)

        configuration.label
            .foregroundStyle(foreground)
            .background(fill, in: Capsule())
            .overlay {
                if contrast == .increased {
                    Capsule()
                        .strokeBorder(.white.opacity(selected ? 0.50 : 0.26), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Capsule())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: pressed)
            .onHover { hovered = $0 }
            .onDisappear { hovered = false }
    }
}

private struct IslandAccountResetButtonStyle: ButtonStyle {
    let hovered: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .scaleEffect(reduceMotion || !pressed ? 1 : 0.985)
            .opacity(pressed ? 0.92 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: pressed)
    }
}
