import AppKit
import SwiftUI

// Use the system's glass-aware scroll edge treatment. A custom alpha mask on
// this scroll view would flatten every native glass card beneath it.
struct IslandSoftScrollEdges: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .scrollEdgeEffectStyle(.soft, for: .vertical)
                .scrollEdgeEffectHidden(false, for: .vertical)
        } else {
            content
        }
    }
}

enum IslandListElement: Hashable {
    case task(Int)
    case detail(Int)
}

struct IslandListVisibility: Equatable {
    var visible: Set<IslandListElement> = []
    var residentTaskIDs: Set<Int> = []
}

// Exact geometry supplies visibility and a one-shot anchor across structural
// detail changes. Native gestures remain continuous and cancel restoration.
struct IslandTaskListLayout: Equatable {
    struct Slot: Equatable {
        let element: IslandListElement
        let origin: CGFloat
        let height: CGFloat
        var end: CGFloat { origin + height }
    }
    struct Anchor {
        let element: IslandListElement
        let inset: CGFloat
    }

    private let slots: [Slot]
    private let indices: [IslandListElement: Int]
    let contentHeight: CGFloat

    init(taskIDs: [Int], detailID: Int?, detailHeight: CGFloat = IslandBoardLayout.minimumDetailHeight,
         rowHeights: [Int: CGFloat] = [:]) {
        var rows: [Slot] = []
        var indices: [IslandListElement: Int] = [:]
        rows.reserveCapacity(taskIDs.count + 1)
        indices.reserveCapacity(taskIDs.count + 1)
        var cursor = IslandBoardLayout.listVerticalInset
        func append(_ element: IslandListElement, height: CGFloat) {
            indices[element] = rows.count
            rows.append(Slot(element: element, origin: cursor, height: height))
            cursor += height + IslandBoardLayout.rowSpacing
        }
        for id in taskIDs {
            append(.task(id), height: rowHeights[id] ?? IslandBoardLayout.rowHeight)
            if id == detailID { append(.detail(id), height: detailHeight) }
        }
        self.slots = rows
        self.indices = indices
        contentHeight = (rows.last?.end ?? IslandBoardLayout.listVerticalInset + IslandBoardLayout.rowHeight)
            + IslandBoardLayout.listVerticalInset
    }

    func slot(for element: IslandListElement) -> Slot? { indices[element].map { slots[$0] } }

    // The gap following a row belongs to its scroll anchor, but has no visible content.
    private func firstSlot(endingAfter offset: CGFloat, includingGap gap: CGFloat = 0) -> Int {
        var lower = 0, upper = slots.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if slots[middle].end + gap <= offset { lower = middle + 1 } else { upper = middle }
        }
        return lower
    }

    func anchor(at offset: CGFloat) -> Anchor? {
        let index = firstSlot(endingAfter: offset, includingGap: IslandBoardLayout.rowSpacing)
        if index < slots.count {
            let row = slots[index]
            return Anchor(element: row.element, inset: offset - row.origin)
        }
        guard var row = slots.last else { return nil }
        if case .detail(let id) = row.element, let owner = slot(for: .task(id)) { row = owner }
        return Anchor(element: row.element, inset: row.height)
    }

    func offset(for anchor: Anchor) -> CGFloat? {
        switch anchor.element {
        case .task:
            return slot(for: anchor.element).map { $0.origin + min($0.height + IslandBoardLayout.rowSpacing, anchor.inset) }
        case .detail(let id):
            guard let row = slot(for: anchor.element) else { return slot(for: .task(id))?.origin }
            return row.origin + min(row.height, max(0, anchor.inset))
        }
    }

    func edgeFadeDepths(offset: CGFloat, viewport: CGFloat) -> (top: CGFloat, bottom: CGFloat) {
        guard viewport > 0 else { return (0, 0) }
        func depth(at y: CGFloat) -> CGFloat {
            let index = firstSlot(endingAfter: y)
            guard index < slots.count else { return 0 }
            let row = slots[index]
            return max(0, min(IslandBoardLayout.listVerticalInset, row.end - y, y - row.origin))
        }
        return (depth(at: offset), depth(at: offset + viewport))
    }

    func visibleElements(offset: CGFloat, viewport: CGFloat) -> Set<IslandListElement> {
        guard viewport > 0 else { return [] }
        var visible: Set<IslandListElement> = []
        for row in slots[firstSlot(endingAfter: offset)...] {
            if row.origin >= offset + viewport { break }
            visible.insert(row.element)
        }
        return visible
    }

    func residentTaskIDs(offset: CGFloat, viewport: CGFloat) -> Set<Int> {
        guard viewport > 0 else { return [] }
        let margin = IslandBoardLayout.rowPitch * 4
        return Set(visibleElements(offset: offset - margin, viewport: viewport + margin * 2).map {
            switch $0 { case .task(let id), .detail(let id): return id }
        })
    }

}

// The rail is an independent sibling of ScrollView, never its managed scroller.
// Rail and top edge move CALayers directly; only bottom card-mask modifiers observe the fade boundary.
@MainActor
final class IslandTaskScrollLink: ObservableObject {
    struct Metrics: Equatable {
        var offset: CGFloat = 0
        var viewport: CGFloat = 0
        var content: CGFloat = 0
        var visible = false
        var topFade: CGFloat = 0
        var bottomFade: CGFloat = 0
        var maximum: CGFloat { max(0, content - viewport) }
        var fraction: Double { maximum > 0 ? Double(min(1, max(0, offset / maximum))) : 0 }
    }
    private weak var probe: IslandTaskScrollProbe?
    private weak var rail: IslandTaskScrollRail?
    private weak var edges: IslandTaskEdgeView?
    struct BottomFade: Equatable {
        var boundary: CGFloat = 0
        var depth: CGFloat = 0
    }
    @Published private(set) var bottomFade = BottomFade()
    private var metrics = Metrics()
    private var pendingBottomFade: BottomFade?
    // AppKit delivers scroll/detach notifications during SwiftUI layout. Publish
    // only the latest mask on the next main-queue turn, including a final reset.
    private func publishBottomFade(_ value: BottomFade) {
        if pendingBottomFade != nil { pendingBottomFade = value; return }
        guard bottomFade != value else { return }
        pendingBottomFade = value
        DispatchQueue.main.async { [weak self] in
            guard let self, let next = pendingBottomFade else { return }
            pendingBottomFade = nil
            if bottomFade != next { bottomFade = next }
        }
    }

    func attach(_ probe: IslandTaskScrollProbe) { self.probe = probe }
    func attach(_ edges: IslandTaskEdgeView) { self.edges = edges; edges.update(metrics) }
    func detach(_ edges: IslandTaskEdgeView) { if self.edges === edges { self.edges = nil } }
    func attach(_ rail: IslandTaskScrollRail) {
        self.rail = rail; rail.link = self; rail.update(metrics)
    }
    func detach(_ probe: IslandTaskScrollProbe) {
        guard self.probe === probe else { return }
        self.probe = nil; metrics.visible = false; rail?.update(metrics); edges?.update(metrics)
        publishBottomFade(BottomFade())
    }
    func detach(_ rail: IslandTaskScrollRail) {
        if self.rail === rail { self.rail = nil }
    }
    func update(_ metrics: Metrics) {
        guard self.metrics != metrics else { return }
        self.metrics = metrics; rail?.update(metrics); edges?.update(metrics)
        let next = metrics.visible && metrics.bottomFade > 0
            ? BottomFade(boundary: metrics.offset + metrics.viewport, depth: metrics.bottomFade) : BottomFade()
        publishBottomFade(next)
    }
    func move(_ rail: IslandTaskScrollRail) { probe?.scrollFromRail(rail) }
    func revealRailForScroll() { rail?.revealForScroll() }
    func prepareLayoutChange() { probe?.prepareLayoutChange() }
    var isChangingLayout: Bool { probe?.isChangingLayout == true }
    func finishLayoutChange() { probe?.finishLayoutChange() }
    func transitionResidents(layout: IslandTaskListLayout, viewport: CGFloat) -> Set<Int> {
        probe?.transitionResidents(layout: layout, viewport: viewport) ?? []
    }
}

@MainActor
final class IslandTaskScrollRail: NSScroller {
    weak var link: IslandTaskScrollLink?
    private let track = CALayer()
    private let thumb = CALayer()
    private var hasVisibleOverflow = false
    private var listHovered = false
    private var railHovered = false
    private var dragging = false
    private var hideAfterScroll: DispatchWorkItem?
    var thumbFrame: CGRect { thumb.frame }
    var thumbColor: CGColor? { thumb.backgroundColor }
    override class var isCompatibleWithOverlayScrollers: Bool { false }
    override var wantsUpdateLayer: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; controlSize = .regular; scrollerStyle = .legacy
        target = self; action = #selector(didScroll(_:))
        track.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
        thumb.backgroundColor = NSColor.white.withAlphaComponent(0.42).cgColor
        layer?.addSublayer(track); layer?.addSublayer(thumb)
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(_ metrics: IslandTaskScrollLink.Metrics) {
        hasVisibleOverflow = metrics.visible && metrics.maximum > 0
        if !hasVisibleOverflow {
            hideAfterScroll?.cancel()
            hideAfterScroll = nil
        }
        isEnabled = metrics.maximum > 0
        knobProportion = metrics.content > 0 ? min(1, metrics.viewport / metrics.content) : 1
        doubleValue = metrics.fraction
        refreshLayers()
    }
    override func layout() { super.layout(); refreshLayers() }
    override func updateLayer() { refreshLayers() }
    func setHover(list: Bool, rail: Bool) {
        guard list != listHovered || rail != railHovered else { return }
        listHovered = list
        railHovered = rail
        refreshLayers()
    }
    func revealForScroll() {
        guard hasVisibleOverflow else { return }
        hideAfterScroll?.cancel()
        let hide = DispatchWorkItem { [weak self] in
            self?.hideAfterScroll = nil
            self?.refreshLayers()
        }
        hideAfterScroll = hide
        refreshLayers()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: hide)
    }
    override func mouseDown(with event: NSEvent) {
        dragging = true
        refreshLayers()
        defer { dragging = false; refreshLayers() }
        super.mouseDown(with: event)
    }
    private func refreshLayers() {
        let hidden = !hasVisibleOverflow || !(listHovered || railHovered || dragging || hideAfterScroll != nil)
        if isHidden != hidden { isHidden = hidden }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let width = railHovered || dragging ? QuotaViewScrollerMetrics.activeThickness : IslandBoardLayout.scrollThumbWidth
        track.cornerRadius = width / 2; thumb.cornerRadius = width / 2
        track.frame = CGRect(x: bounds.midX - width / 2, y: 0, width: width, height: bounds.height)
        let knob = rect(for: .knob)
        thumb.frame = CGRect(x: bounds.midX - width / 2, y: knob.minY, width: width, height: knob.height)
        CATransaction.commit()
    }
    @objc private func didScroll(_ sender: IslandTaskScrollRail) { link?.move(sender) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct IslandTaskScrollRailView: NSViewRepresentable {
    let link: IslandTaskScrollLink
    let label: String
    let listHovered: Bool
    let railHovered: Bool
    func makeNSView(context: Context) -> IslandTaskScrollRail {
        let rail = IslandTaskScrollRail(frame: CGRect(x: 0, y: 0, width: IslandBoardLayout.scrollRailWidth, height: 100))
        link.attach(rail)
        return rail
    }
    func updateNSView(_ rail: IslandTaskScrollRail, context: Context) {
        rail.setHover(list: listHovered, rail: railHovered)
        link.attach(rail); rail.setAccessibilityLabel(label)
    }
    static func dismantleNSView(_ rail: IslandTaskScrollRail, coordinator: ()) {
        rail.link?.detach(rail); rail.link = nil
    }
}

// Observe native clip/document geometry for visibility and the independent rail.
// No wheel monitor, gesture state, settling timer or scroll animation is installed.
@MainActor
final class IslandTaskScrollProbe: NSView {
    private weak var scroll: NSScrollView?
    private var observations: [NSObjectProtocol] = []
    private var visibilityWork: DispatchWorkItem?
    private var lastVisibleElements: IslandListVisibility?
    private var scheduledVisibility: IslandListVisibility?
    private var onVisibilityChange: (IslandListVisibility) -> Void = { _ in }
    private weak var scrollLink: IslandTaskScrollLink?
    private var oldPostsFrameChanges = false
    private weak var observedClip: NSClipView?
    private var observedClipSize = CGSize.zero
    private weak var observedDocument: NSView?
    private var oldPostsBoundsChanges = false
    private var listLayout = IslandTaskListLayout(taskIDs: [], detailID: nil)
    private var viewportHeight: CGFloat?
    private var pendingAnchor: IslandTaskListLayout.Anchor?
    private var restorationLayout: IslandTaskListLayout?
    private var restorationWork: DispatchWorkItem?
    private var restorationEpoch: UInt64 = 0
    private var restoringPosition = false
    private var active = false
    var isAttached: Bool { scroll != nil }
    var observationCount: Int { observations.count }
    var isChangingLayout: Bool { pendingAnchor != nil }

    deinit {
        restorationWork?.cancel()
        visibilityWork?.cancel()
        observations.forEach(NotificationCenter.default.removeObserver)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func configure(layout: IslandTaskListLayout, active: Bool,
                   onVisibilityChange: @escaping (IslandListVisibility) -> Void = { _ in },
                   link: IslandTaskScrollLink? = nil, viewportHeight: CGFloat? = nil) {
        self.listLayout = layout; self.active = active
        self.viewportHeight = viewportHeight
        if pendingAnchor != nil { restorationLayout = layout }
        if !active { cancelRestoration() }
        self.onVisibilityChange = onVisibilityChange
        if scrollLink !== link { scrollLink?.detach(self); scrollLink = link }
        scrollLink?.attach(self)
        attachIfNeeded()
        restorePositionIfReady()
        updateRail()
        publishVisibility()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { detach() }
        else { attachIfNeeded() }
    }
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        attachIfNeeded()
    }
    override func layout() { super.layout(); attachIfNeeded(); restorePositionIfReady(); updateRail() }
    private func attachIfNeeded() {
        guard let found = enclosingScrollView else { if scroll != nil { detach() }; return }
        guard found !== scroll || found.contentView !== observedClip || found.documentView !== observedDocument else { return }
        // A SwiftUI document replacement inside the same scroll view belongs to
        // the same layout transaction; only a different scroll owner cancels it.
        let sameScroll = found === scroll
        detach(cancelPending: !sameScroll)
        scroll = found
        observedClip = found.contentView; observedDocument = found.documentView
        observedClipSize = found.contentView.bounds.size
        scrollLink?.attach(self)
        oldPostsBoundsChanges = found.contentView.postsBoundsChangedNotifications
        found.contentView.postsBoundsChangedNotifications = true
        observe(NSView.boundsDidChangeNotification, object: found.contentView) { probe in
            if let clip = probe.observedClip, clip.bounds.size != probe.observedClipSize {
                probe.observedClipSize = clip.bounds.size
                probe.restorePositionIfReady()
            }
            // Legacy wheel input changes origin before didLiveScroll arrives.
            // An origin-only change must never synchronously undo that gesture.
            probe.publishVisibility(); probe.updateRail()
        }
        observe(NSScrollView.willStartLiveScrollNotification, object: found) { $0.userDidScroll() }
        observe(NSScrollView.didLiveScrollNotification, object: found) { $0.userDidScroll() }
        if let document = found.documentView {
            oldPostsFrameChanges = document.postsFrameChangedNotifications
            document.postsFrameChangedNotifications = true
            observe(NSView.frameDidChangeNotification, object: document) {
                $0.restorePositionIfReady(); $0.publishVisibility(); $0.updateRail()
            }
        }
        updateRail()
        publishVisibility()
    }
    private func publishVisibility() {
        // Intermediate native clamps are layout bookkeeping, not a new visible
        // region. Keep mounted rows and effect playback until the anchor commits.
        guard pendingAnchor == nil, let clip = scroll?.contentView else { return }
        // Only row entry/exit publishes SwiftUI state, never every scroll pixel.
        var elements = IslandListVisibility()
        if active {
            elements.visible = listLayout.visibleElements(offset: clip.bounds.minY, viewport: clip.bounds.height)
            // Keep four neighboring rows warm on each side; only viewport rows play.
            elements.residentTaskIDs = listLayout.residentTaskIDs(offset: clip.bounds.minY, viewport: clip.bounds.height)
        }
        guard scheduledVisibility != elements else { return }
        visibilityWork?.cancel()
        visibilityWork = nil; scheduledVisibility = nil
        guard lastVisibleElements != elements else { return }
        scheduledVisibility = elements
        let work = DispatchWorkItem { [weak self] in
            guard let self, pendingAnchor == nil, scheduledVisibility == elements else { return }
            visibilityWork = nil; scheduledVisibility = nil
            lastVisibleElements = elements
            onVisibilityChange(elements)
        }
        visibilityWork = work
        DispatchQueue.main.async(execute: work)
    }
    private func observe(_ name: Notification.Name, object: AnyObject, action: @escaping @MainActor @Sendable (IslandTaskScrollProbe) -> Void) {
        observations.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        })
    }
    private func updateRail() {
        guard pendingAnchor == nil, let scroll, let document = scroll.documentView else { return }
        let offset = scroll.contentView.bounds.minY
        let fades = listLayout.edgeFadeDepths(offset: offset, viewport: scroll.contentView.bounds.height)
        scrollLink?.update(.init(offset: scroll.contentView.bounds.minY,
                                viewport: scroll.contentView.bounds.height, content: document.frame.height,
                                visible: active, topFade: fades.top, bottomFade: fades.bottom))
    }
    func prepareLayoutChange() {
        guard active, let clip = scroll?.contentView else { return }
        // Capture before Published state or the hosting frame changes. Capturing
        // in updateNSView can already see AppKit's transient zero-range clamp.
        if pendingAnchor == nil { pendingAnchor = listLayout.anchor(at: clip.bounds.minY) }
        restorationEpoch &+= 1; restorationWork?.cancel(); restorationWork = nil
        restorationLayout = nil
        visibilityWork?.cancel(); visibilityWork = nil; scheduledVisibility = nil
    }
    private func cancelRestoration() {
        restorationEpoch &+= 1; restorationWork?.cancel(); restorationWork = nil
        pendingAnchor = nil; restorationLayout = nil
    }
    private func userDidScroll() {
        cancelRestoration(); publishVisibility(); updateRail()
        scrollLink?.revealRailForScroll()
    }
    func finishLayoutChange() { restorePositionIfReady(commit: true) }
    func transitionResidents(layout: IslandTaskListLayout, viewport: CGFloat) -> Set<Int> {
        guard let pendingAnchor, let proposed = layout.offset(for: pendingAnchor) else { return [] }
        let offset = min(max(0, layout.contentHeight - viewport), max(0, proposed))
        // The new SwiftUI body can mount target rows before native layout. This
        // does not publish transient visibility or start offscreen playback.
        return layout.residentTaskIDs(offset: offset, viewport: viewport)
    }
    private func restorePositionIfReady(commit: Bool = false) {
        guard !restoringPosition, active, let anchor = pendingAnchor, let target = restorationLayout,
              let viewportHeight, let scroll, let document = scroll.documentView else { return }
        let clip = scroll.contentView
        let documentReady = abs(document.frame.height - target.contentHeight) < 1
            || abs(document.frame.height - max(target.contentHeight, viewportHeight)) < 1
        guard abs(clip.bounds.height - viewportHeight) < 1, documentReady else { return }
        guard let proposed = target.offset(for: anchor) else { cancelRestoration(); return }
        let y = min(max(0, document.frame.height - clip.bounds.height), max(0, proposed))
        // Move inside the native layout pass, before a frame can show the clamp.
        // Retain the checkpoint until commit so later notifications in this same
        // pass can repair another clamp; new user gestures always revoke it.
        restoringPosition = true
        defer { restoringPosition = false }
        if abs(clip.bounds.minY - y) > 0.1 {
            clip.scroll(to: CGPoint(x: clip.bounds.minX, y: y))
            scroll.reflectScrolledClipView(clip)
        }
        if commit {
            cancelRestoration(); publishVisibility(); updateRail()
        } else if restorationWork == nil {
            let epoch = restorationEpoch
            let work = DispatchWorkItem { [weak self] in
                guard let self, restorationEpoch == epoch else { return }
                restorationWork = nil
                finishLayoutChange()
            }
            restorationWork = work
            // Only the transaction's cleanup is queued. Position is already
            // correct, and the surface also commits immediately before drawing.
            DispatchQueue.main.async(execute: work)
        }
    }
    func scrollFromRail(_ rail: IslandTaskScrollRail) {
        guard active, let scroll, let document = scroll.documentView else { return }
        cancelRestoration()
        let clip = scroll.contentView
        let maximum = max(0, document.frame.height - clip.bounds.height)
        let y: CGFloat
        switch rail.hitPart {
        case .incrementLine: y = clip.bounds.minY + IslandBoardLayout.rowPitch
        case .decrementLine: y = clip.bounds.minY - IslandBoardLayout.rowPitch
        case .incrementPage: y = clip.bounds.minY + clip.bounds.height
        case .decrementPage: y = clip.bounds.minY - clip.bounds.height
        default: y = CGFloat(rail.doubleValue) * maximum
        }
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: min(maximum, max(0, y))))
        scroll.reflectScrolledClipView(clip)
    }
    func detach(cancelPending: Bool = true) {
        if cancelPending { cancelRestoration() }
        visibilityWork?.cancel(); visibilityWork = nil; scheduledVisibility = nil; lastVisibleElements = nil
        observations.forEach(NotificationCenter.default.removeObserver); observations.removeAll()
        scrollLink?.detach(self)
        observedClip?.postsBoundsChangedNotifications = oldPostsBoundsChanges
        observedDocument?.postsFrameChangedNotifications = oldPostsFrameChanges
        scroll = nil; observedClip = nil; observedDocument = nil
    }
}

struct IslandTaskScrollConfiguration: NSViewRepresentable {
    let layout: IslandTaskListLayout
    let active: Bool
    let onVisibilityChange: (IslandListVisibility) -> Void
    let link: IslandTaskScrollLink
    var viewportHeight: CGFloat? = nil
    func makeNSView(context: Context) -> IslandTaskScrollProbe { .init(frame: .zero) }
    func updateNSView(_ view: IslandTaskScrollProbe, context: Context) {
        view.configure(layout: layout, active: active, onVisibilityChange: onVisibilityChange, link: link, viewportHeight: viewportHeight)
    }
    static func dismantleNSView(_ view: IslandTaskScrollProbe, coordinator: ()) { view.detach() }
}

// An independent overlay preserves the native glass sampling of all card hosts.
// Only the narrow, already-clipped card fragment is shaded; no ancestor alpha mask.
@MainActor
final class IslandTaskEdgeView: NSView {
    private let topEdge = CAGradientLayer()
    private var metrics = IslandTaskScrollLink.Metrics()
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for edge in [topEdge] {
            edge.locations = [0, 0.25, 1]
            edge.startPoint = CGPoint(x: 0.5, y: 0)
            edge.endPoint = CGPoint(x: 0.5, y: 1)
            layer?.addSublayer(edge)
        }
        topEdge.colors = [NSColor.black.cgColor, NSColor.black.withAlphaComponent(0.8).cgColor, NSColor.clear.cgColor]
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func update(_ metrics: IslandTaskScrollLink.Metrics) { self.metrics = metrics; needsLayout = true }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        topEdge.isHidden = !metrics.visible || metrics.topFade <= 0
        topEdge.frame = CGRect(x: 0, y: 0, width: bounds.width, height: metrics.topFade)
        CATransaction.commit()
    }
}

struct IslandTaskEdgeOverlay: NSViewRepresentable {
    let link: IslandTaskScrollLink
    func makeNSView(context: Context) -> IslandTaskEdgeView {
        let view = IslandTaskEdgeView(frame: .zero); link.attach(view); return view
    }
    func updateNSView(_ view: IslandTaskEdgeView, context: Context) { link.attach(view) }
}

// Only the card crossing the bottom edge enters a compositing mask. Complete
// cards keep their original native glass hierarchy, and the island backdrop
// remains outside this mask so it shows through the transparent fragment.
struct IslandCardBottomFade: ViewModifier {
    @ObservedObject var link: IslandTaskScrollLink
    let origin: CGFloat
    let height: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        let edge = link.bottomFade
        let localBoundary = edge.boundary - origin
        if edge.depth > 0 && localBoundary > 0 && localBoundary < height {
            let end = min(1, localBoundary / height)
            let start = max(0, (localBoundary - edge.depth) / height)
            content.mask {
                LinearGradient(stops: [
                    .init(color: .white, location: 0),
                    .init(color: .white, location: start),
                    .init(color: .clear, location: end),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
        } else {
            content
        }
    }
}

private struct IslandApprovalScrollLinkKey: EnvironmentKey {
    static let defaultValue: IslandTaskScrollLink? = nil
}
extension EnvironmentValues {
    var approvalScrollLink: IslandTaskScrollLink? {
        get { self[IslandApprovalScrollLinkKey.self] }
        set { self[IslandApprovalScrollLinkKey.self] = newValue }
    }
}
// Measure in stationary document coordinates; only the crossing element receives a mask.
struct IslandApprovalElementFade: ViewModifier {
    @Environment(\.approvalScrollLink) private var link
    @State private var rect = CGRect.zero
    func body(content: Content) -> some View {
        Group {
            if let link {
                content.modifier(IslandCardBottomFade(link: link, origin: rect.minY, height: rect.height))
                    .background {
                        GeometryReader { proxy in
                            let next = proxy.frame(in: .named("approvalDocument"))
                            Color.clear.onAppear { rect = next }.onChange(of: next) { _, value in rect = value }
                        }
                    }
            } else { content }
        }
    }
}
