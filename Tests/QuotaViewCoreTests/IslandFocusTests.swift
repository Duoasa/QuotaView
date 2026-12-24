import AppKit
import SwiftUI
import XCTest
@testable import QuotaView

final class IslandFocusTests: XCTestCase {
    @MainActor
    private func makeIsland() -> (IslandBoardState, IslandNotchPanel, IslandNotchSurface) {
        _ = NSApplication.shared
        let state = IslandBoardState()
        state.setGeometry(.init(frame: CGRect(x: 0, y: 0, width: 1440, height: 900)))
        state.update(IslandLiveStore().display(english: true, remaining: 72, enabled: true, privacy: false),
                     reduceMotion: true)
        let panel = IslandNotchPanel(contentRect: state.geometry.screenFrame,
                                     styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let surface = IslandNotchSurface(state: state)
        panel.contentView = surface
        state.onChange = { [weak state, weak surface] in
            if let state { surface?.update(state: state, animated: false) }
        }
        state.pin()
        return (state, panel, surface)
    }

    @MainActor
    private func firstControl(in surface: IslandNotchSurface, compact: Bool) throws -> NSView {
        surface.layoutSubtreeIfNeeded()
        surface.window?.recalculateKeyViewLoop()
        let hosts = surface.subviews.flatMap(\.subviews).compactMap { $0 as? NSHostingView<IslandBoardView> }
        let host = try XCTUnwrap(hosts.first { $0.rootView.compactContent == compact })
        let control = try XCTUnwrap(host.nextKeyView)
        XCTAssertTrue(control.isDescendant(of: host))
        XCTAssertFalse(control.isHiddenOrHasHiddenAncestor)
        return control
    }

    @MainActor
    func testSwitchingPresentationReleasesFocusWhilePanelIsNotKey() throws {
        let (state, panel, surface) = makeIsland()
        defer { surface.stop() }
        // As when Settings owns the keyboard, the panel is not key but remembers its responder.
        let quota = try firstControl(in: surface, compact: false)
        XCTAssertFalse(panel.isKeyWindow)
        XCTAssertTrue(panel.makeFirstResponder(quota))
        XCTAssertTrue(panel.firstResponder === quota)
        state.collapse()
        XCTAssertTrue(panel.firstResponder === panel)
        XCTAssertTrue(quota.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(panel.makeFirstResponder(quota))

        let summary = try firstControl(in: surface, compact: true)
        XCTAssertTrue(panel.makeFirstResponder(summary))
        XCTAssertTrue(panel.firstResponder === summary)
        state.preview()
        XCTAssertTrue(panel.firstResponder === panel)
        XCTAssertTrue(summary.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(quota.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(panel.makeFirstResponder(summary))
    }

    @MainActor
    func testFocusCannotReturnDuringFadeAndRapidReversal() throws {
        let (state, panel, surface) = makeIsland()
        defer { surface.stop() }
        let quota = try firstControl(in: surface, compact: false)
        XCTAssertTrue(panel.makeFirstResponder(quota))
        state.onChange = nil
        state.collapse()
        surface.update(state: state, animated: true)
        XCTAssertTrue(panel.firstResponder === panel)
        XCTAssertFalse(panel.makeFirstResponder(quota))
        state.pin()
        surface.update(state: state, animated: true)
        XCTAssertFalse(quota.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(panel.firstResponder === panel)
        XCTAssertTrue(panel.makeFirstResponder(quota))
    }

    @MainActor
    func testPinnedSettingsClickClearsButtonFocusButPreservesKeyboardAndEditor() throws {
        let (state, panel, surface) = makeIsland()
        defer { surface.stop() }
        let quota = try firstControl(in: surface, compact: false)
        XCTAssertTrue(panel.makeFirstResponder(quota))
        panel.prepareToOpenSettings(via: .keyDown)
        XCTAssertTrue(panel.firstResponder === quota)
        panel.prepareToOpenSettings(via: .leftMouseUp)
        XCTAssertTrue(panel.firstResponder === panel)

        // The panel must not clear an unrelated editor's focus.
        let editor = NSTextView()
        surface.addSubview(editor)
        XCTAssertTrue(panel.makeFirstResponder(editor))
        panel.prepareToOpenSettings(via: .leftMouseUp)
        XCTAssertTrue(panel.firstResponder === editor)
        state.collapse()
        XCTAssertTrue(panel.firstResponder === editor)
    }
}
