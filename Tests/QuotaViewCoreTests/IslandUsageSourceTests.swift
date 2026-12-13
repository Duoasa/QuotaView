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

    @MainActor func testHistoryRefreshFollowsSelectionWhileCapsulesStayOnQuota() async throws {
        let name = "IslandHistorySource-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = AppPreferences(defaults: defaults)
        prefs.codexIntegrationEnabled = true
        prefs.piEnabled = true
        prefs.moveAgentInSettings(.pi, to: .codex)
        let board = IslandBoardState()
        var refreshed: [IslandAgentProvider] = []
        board.onRefreshUsage = { refreshed.append($0) }
        var display = CodexMultitaskDisplay(state: .init(tasks: [], selectedID: 0, allCompleted: false, compact: false),
                                           english: true, effect: .dropField)
        display.islandFloatingUsageEnabled = true
        display.usageOptions = IslandUsageOptions(preferences: prefs)
        display.agentTokenDays[.pi] = [.init(date: Date(), tokens: 123)]
        board.update(display, reduceMotion: true)
        board.openUsage()
        XCTAssertEqual(board.usageProvider, .pi)
        XCTAssertEqual(board.leadingQuota?.provider, .codex)
        board.openReset()
        XCTAssertFalse(board.showsReset)
        await board.refreshUsage()
        XCTAssertEqual(refreshed, [.pi])

        display.agentTokenDays.removeAll()
        board.update(display, reduceMotion: true)
        XCTAssertEqual(board.usageProvider, .codex)
        await board.refreshUsage()
        display.privacyMode = true
        board.update(display, reduceMotion: true)
        await board.refreshUsage()
        XCTAssertEqual(refreshed, [.pi, .codex])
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

    @MainActor func testCapsulesFollowSettingsOrderIndependentOfDetailSelection() throws {
        let name = "IslandCapsuleOrder-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = AppPreferences(defaults: defaults)
        prefs.codexIntegrationEnabled = true
        prefs.claudeCodeEnabled = true
        prefs.moveAgentInSettings(.claudeCode, to: .codex)
        let board = IslandBoardState()
        var display = CodexMultitaskDisplay(state: .init(tasks: [], selectedID: 0, allCompleted: false, compact: true),
                                           english: true, effect: .dropField)
        display.islandFloatingUsageEnabled = true
        display.remainingPercent = 91
        display.usageOptions = IslandUsageOptions(preferences: prefs)
        board.update(display, reduceMotion: true)
        XCTAssertEqual(board.leadingQuota?.provider, .claudeCode)
        XCTAssertTrue(board.showsFloatingUsage)
        XCTAssertEqual(board.quotaSummary(includesReset: true), "—")

        let now = Date()
        let history = ClaudeDesktopQuotaHistory.decode(Data("""
            {"samples":[{"org":"test","t":\(Int(now.timeIntervalSince1970 * 1000)),"u":{"fh":23,"sd":100}}]}
            """.utf8), organizationID: nil, now: now)
        display.claudeUsage = ClaudeCodeRuntime.presentation(rateLimits: nil, usage: nil, desktop: history, now: now)
        board.update(display, reduceMotion: true)
        board.usageProvider = .codex
        XCTAssertEqual(board.quotaSummary(includesReset: true), "77%")
        XCTAssertEqual(board.leadingQuota?.periods.map(\.remaining), [77, 0])

        prefs.moveAgentInSettings(.dsh, to: .claudeCode)
        display.usageOptions = IslandUsageOptions(preferences: prefs)
        display.agentQuotas[.dsh] = .loading
        board.update(display, reduceMotion: true)
        XCTAssertEqual(board.leadingQuota?.provider, .dsh)
        XCTAssertEqual(board.leadingQuota?.showsRing, false)
        XCTAssertEqual(board.quotaSummary(includesReset: false), "—")
        display.agentQuotas[.dsh] = .current(.init(provider: "deepseek", windows: [], balance: "18.50 CNY", updatedAt: now))
        board.update(display, reduceMotion: true)
        XCTAssertEqual(board.quotaSummary(includesReset: false), "18.50 CNY")
        XCTAssertEqual(board.leadingQuota?.balance, "18.50 CNY")
        display.privacyMode = true
        board.update(display, reduceMotion: true)
        XCTAssertNil(board.leadingQuota)
        XCTAssertFalse(board.showsFloatingUsage)
    }

    @MainActor func testCapsulesUseOnlyGeminiForAntigravityAndKeepUnavailableSource() throws {
        let name = "IslandGeminiCapsule-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = AppPreferences(defaults: defaults)
        prefs.moveAgentInSettings(.antigravity, to: .codex)
        var display = CodexMultitaskDisplay(state: .init(tasks: [], selectedID: 0, allCompleted: false, compact: false),
                                           english: true, effect: .dropField)
        display.usageOptions = IslandUsageOptions(preferences: prefs)
        display.remainingPercent = 99
        func quota(_ windows: [AntigravityAccount.Window]) -> IslandLeadingQuota? {
            var usage = AntigravityUsage()
            usage.account = .init(plan: nil, windows: windows, updatedAt: Date())
            display.antigravityUsage = usage
            return IslandLeadingQuota(display: display, copy: AppCopy(language: .english))
        }
        let other = AntigravityAccount.Window(title: "Claude/GPT weekly", remaining: 65, resetsAt: nil)
        XCTAssertNil(quota([other])?.summary)
        let value = try XCTUnwrap(quota([other, .init(title: "Gemini weekly", remaining: 10, resetsAt: nil),
                                         .init(title: "Gemini 5-hour", remaining: 38, resetsAt: nil)]))
        XCTAssertEqual(value.provider, .antigravity)
        XCTAssertEqual(value.periods.map(\.remaining), [38, 10])
        XCTAssertEqual(value.periods.map(\.title), ["5h", "Weekly"])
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
