import Observation
import XCTest
@testable import QuotaView

final class IslandScreenSelectionTests: XCTestCase {
    @MainActor func testObserverAttachedBeforeFirstHiddenSnapshotReceivesIt() {
        let board = IslandBoardState()
        var updates = 0
        let subscription = board.objectWillChange.sink { updates += 1 }
        defer { subscription.cancel() }
        let display = IslandLiveStore().display(english: true, remaining: 44, enabled: false, privacy: false)
        board.update(display, reduceMotion: true)
        XCTAssertGreaterThan(updates, 0)
        XCTAssertEqual(board.display, display)
        XCTAssertNil(board.floatingUsage.quota)
        XCTAssertEqual(board.leadingQuota?.summary?.remaining, 44)
    }

    @MainActor func testQuotaChangeReachesSummaryWithoutRepublishingTheTaskPage() {
        let board = IslandBoardState()
        let model = IslandLiveStore()
        var display = model.display(english: true, remaining: 75, enabled: true, privacy: false)
        board.update(display, reduceMotion: true)
        board.preview()
        let changed = expectation(description: "Quota reader received the new balance")
        withObservationTracking {
            XCTAssertEqual(board.leadingQuota?.summary?.remaining, 75)
        } onChange: { changed.fulfill() }

        var publications = 0
        let subscription = board.objectWillChange.sink { publications += 1 }
        defer { subscription.cancel() }
        display.remainingPercent = 74
        board.update(display, reduceMotion: true, canReuseLayout: true)
        wait(for: [changed], timeout: 0.2)
        XCTAssertEqual(board.leadingQuota?.summary?.remaining, 74)
        XCTAssertEqual(board.display?.remainingPercent, 74)
        XCTAssertEqual(publications, 0)

        display.agentQuotas[.dsh] = .current(.init(provider: "DeepSeek", windows: [], balance: "3 USD", updatedAt: Date()))
        board.update(display, reduceMotion: true, canReuseLayout: true)
        XCTAssertEqual(board.leadingQuota?.provider, .codex)
        XCTAssertEqual(publications, 0)
        board.openUsage()
        XCTAssertEqual(board.display?.agentQuotas[.dsh]?.report?.balance, "3 USD")
        board.closeUsage()
        let afterClose = publications
        display.language = .simplifiedChinese
        board.update(display, reduceMotion: true, canReuseLayout: true)
        XCTAssertGreaterThan(publications, afterClose)
        display.privacyMode = true
        board.update(display, reduceMotion: true, canReuseLayout: true)
        XCTAssertNil(board.leadingQuota)
    }

    @MainActor func testIdenticalSnapshotAdvancesClockAndHonorsPrivacyAndMotionChanges() {
        let state = IslandBoardState()
        let model = IslandLiveStore()
        var display = model.display(english: true, remaining: 45, enabled: true, privacy: false)
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        let next = first.addingTimeInterval(60)
        var layouts = 0
        state.onChange = { layouts += 1 }
        state.update(display, reduceMotion: false, now: first)
        let firstLayouts = layouts
        state.update(display, reduceMotion: false, now: next, canReuseLayout: true)
        XCTAssertEqual(layouts, firstLayouts)
        XCTAssertEqual(state.floatingUsage.now, next)

        state.update(display, reduceMotion: true, now: next, canReuseLayout: true)
        XCTAssertTrue(state.reduceMotion)
        XCTAssertGreaterThan(layouts, firstLayouts)
        display.privacyMode = true
        state.update(display, reduceMotion: true, now: next.addingTimeInterval(60), canReuseLayout: true)
        XCTAssertEqual(state.display?.privacyMode, true)
        XCTAssertEqual(state.floatingUsage.now, next)
    }

    @MainActor func testBoardReusesLayoutUntilLocalPresentationOrQuotaChanges() {
        let board = IslandBoardController(presentsWindows: false)
        defer { board.stop() }
        let model = IslandLiveStore()
        var display = model.display(english: true, remaining: 30, enabled: true, privacy: false)
        board.update(model: display, reduceMotion: true)
        let refresh = board.state.onChange
        var layouts = 0
        board.state.onChange = { layouts += 1; refresh?() }
        board.update(model: display, reduceMotion: true)
        XCTAssertEqual(layouts, 0)

        board.state.openUsage()
        let opened = layouts
        board.update(model: display, reduceMotion: true)
        XCTAssertTrue(board.state.showsUsage)
        XCTAssertGreaterThan(layouts, opened)
        let settled = layouts
        board.update(model: display, reduceMotion: true)
        XCTAssertEqual(layouts, settled)
        display.remainingPercent = 29
        board.update(model: display, reduceMotion: true)
        XCTAssertEqual(board.state.display?.remainingPercent, 29)
        XCTAssertEqual(layouts, settled)
        display.usageState = .current
        board.update(model: display, reduceMotion: true)
        XCTAssertEqual(board.state.display?.usageState, .current)
        XCTAssertGreaterThan(layouts, settled)
    }

    @MainActor func testDisabledIslandWaitsForFirstVisibleDisplayBeforeCreatingWindow() {
        let board = IslandBoardController(presentsWindows: false)
        let model = IslandLiveStore()
        let hidden = model.display(english: true, remaining: nil, enabled: false, privacy: false)
        board.update(model: hidden, reduceMotion: true)
        board.stop()
        XCTAssertEqual(board.frame, .zero)
        XCTAssertFalse(board.blocksPointerScreenSwitch)
        XCTAssertNil(board.state.floatingUsage.quota)

        let enabled = model.display(english: true, remaining: 30, enabled: true, privacy: false)
        board.update(model: enabled, reduceMotion: true)
        XCTAssertGreaterThan(board.frame.width, 0)
        XCTAssertEqual(board.state.display?.visible, true)
        board.update(model: hidden, reduceMotion: true)
        XCTAssertEqual(board.state.display?.visible, false)
        XCTAssertNil(board.state.floatingUsage.quota)
        var hiddenWithQuota = hidden
        hiddenWithQuota.remainingPercent = 44
        board.update(model: hiddenWithQuota, reduceMotion: true)
        XCTAssertEqual(board.state.leadingQuota?.summary?.remaining, 44)
        XCTAssertNil(board.state.floatingUsage.quota)
        board.update(model: enabled, reduceMotion: true)
        XCTAssertEqual(board.state.display?.visible, true)
        XCTAssertEqual(board.state.leadingQuota?.summary?.remaining, 30)
        board.stop()
    }

    @MainActor func testFixedDisplayDisconnectAndReconnect() {
        XCTAssertEqual(IslandScreenSelection.resolvedID(followsFocus: false, fixedID: "external", focusedID: "main", available: ["main", "external"]), "external")
        XCTAssertEqual(IslandScreenSelection.resolvedID(followsFocus: false, fixedID: "external", focusedID: nil, available: ["main"]), "main")
        XCTAssertEqual(IslandScreenSelection.resolvedID(followsFocus: false, fixedID: "external", focusedID: nil, available: ["main", "external"]), "external")
    }
    @MainActor func testFocusOverridesFixedSelectionAndHandlesNoDisplays() {
        XCTAssertEqual(IslandScreenSelection.resolvedID(followsFocus: true, fixedID: "main", focusedID: "external", available: ["main", "external"]), "external")
        XCTAssertNil(IslandScreenSelection.resolvedID(followsFocus: true, fixedID: "main", focusedID: "external", available: []))
    }
    @MainActor func testPreferenceSurvivesRestart() {
        let suite = "IslandScreenSelectionTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertFalse(preferences.islandFollowsFocus)
        preferences.islandFollowsFocus = true
        preferences.islandFixedScreenID = "external-uuid"
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertTrue(reloaded.islandFollowsFocus)
        XCTAssertEqual(reloaded.islandFixedScreenID, "external-uuid")
    }
    func testPointerDwellRejectsBoundaryPassThroughAndInteraction() {
        var dwell = IslandPointerScreenDwell()
        XCTAssertNil(dwell.destination(pointer: "external", current: "main", blocked: false, now: 0))
        XCTAssertNil(dwell.destination(pointer: "main", current: "main", blocked: false, now: 0.1))
        XCTAssertNil(dwell.destination(pointer: "external", current: "main", blocked: false, now: 0.2))
        XCTAssertNil(dwell.destination(pointer: "external", current: "main", blocked: true, now: 0.4))
        XCTAssertNil(dwell.destination(pointer: "external", current: "main", blocked: false, now: 0.5))
        XCTAssertEqual(dwell.destination(pointer: "external", current: "main", blocked: false, now: 0.66), "external")
        XCTAssertNil(dwell.destination(pointer: "external", current: "external", blocked: false, now: 0.9))
    }
    func testPointerDwellRestartsAfterMissingScreenOrModeChange() {
        var dwell = IslandPointerScreenDwell()
        XCTAssertNil(dwell.destination(pointer: "external", current: "main", blocked: false, now: 0))
        XCTAssertNil(dwell.destination(pointer: nil, current: "main", blocked: false, now: 0.2))
        XCTAssertNil(dwell.destination(pointer: "external", current: "main", blocked: false, now: 0.3))
        dwell.reset()
        XCTAssertNil(dwell.destination(pointer: "external", current: "main", blocked: false, now: 0.5))
        XCTAssertEqual(dwell.destination(pointer: "external", current: "main", blocked: false, now: 0.7), "external")
    }
    @MainActor func testFollowModesAreExclusiveAndPreserveFixedDisplay() {
        let suite = "IslandScreenSelectionTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertFalse(preferences.islandFollowsPointer)
        preferences.islandFixedScreenID = "external"
        preferences.islandFollowsFocus = true
        preferences.islandFollowsPointer = true
        XCTAssertFalse(preferences.islandFollowsFocus)
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertTrue(reloaded.islandFollowsPointer)
        XCTAssertFalse(reloaded.islandFollowsFocus)
        reloaded.islandFollowsFocus = true
        XCTAssertFalse(reloaded.islandFollowsPointer)
        reloaded.islandFollowsFocus = false
        XCTAssertEqual(reloaded.islandFixedScreenID, "external")
    }
}
