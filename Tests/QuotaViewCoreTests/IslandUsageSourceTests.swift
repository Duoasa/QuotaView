import XCTest
@testable import QuotaView
import QuotaViewCore

final class IslandUsageSourceTests: XCTestCase {
    @MainActor func testUsageRoutesDirectlyToAnEnabledProvider() {
        let board = IslandBoardState()
        var display = CodexMultitaskDisplay(state: .init(tasks: [], selectedID: 0, allCompleted: false, compact: false),
                                           english: true, effect: .dropField)
        display.visible = true
        display.usageOptions.codexEnabled = false
        display.usageOptions.claudeEnabled = true
        board.update(display, reduceMotion: true)
        board.openUsage()
        XCTAssertEqual(board.usageProvider, .claudeCode)
        board.openReset()
        XCTAssertTrue(board.showsReset)
        display.usageOptions.claudeEnabled = false
        display.agentQuotas[.dsh] = .loading
        board.update(display, reduceMotion: true)
        XCTAssertEqual(board.usageProvider, .dsh)
        XCTAssertFalse(board.needsResetPage)
        display.agentQuotas.removeAll()
        board.update(display, reduceMotion: true)
        XCTAssertNil(board.usageProvider)
        board.openReset()
        XCTAssertFalse(board.showsReset)
    }

    func testConnectedSourcesMatchTheTabOrderAndDropDisabledSources() {
        var options = IslandUsageOptions()
        options.claudeEnabled = true
        let external: [IslandAgentProvider: AgentQuotaState] = [.dsh: .loading, .cursor: .unavailable]
        XCTAssertEqual(options.providers(claude: nil, antigravity: .init(), external: external),
                       [.codex, .claudeCode, .dsh, .cursor, .antigravity])
        options.codexEnabled = false
        options.claudeEnabled = false
        XCTAssertEqual(options.providers(claude: nil, antigravity: nil, external: [:]), [])
    }

    @MainActor func testSharedDevinQuotaUsesFirstEnabledDevinPosition() throws {
        let name = "IslandDevinOrder-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = AppPreferences(defaults: defaults)
        prefs.codexIntegrationEnabled = true
        prefs.claudeCodeEnabled = false
        prefs.devinDesktopEnabled = true
        prefs.devinCLIEnabled = true
        prefs.moveAgentInSettings(.devinCLI, to: .codex)
        let external: [IslandAgentProvider: AgentQuotaState] = [.devinDesktop: .loading]
        XCTAssertEqual(IslandUsageOptions(preferences: prefs).providers(claude: nil, antigravity: nil, external: external),
                       [.devinDesktop, .codex])
        prefs.devinCLIEnabled = false
        XCTAssertEqual(IslandUsageOptions(preferences: prefs).providers(claude: nil, antigravity: nil, external: external),
                       [.codex, .devinDesktop])
    }

}
