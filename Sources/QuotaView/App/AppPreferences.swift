import AppKit
import Combine
import Foundation
import QuotaViewCore
import SwiftUI

enum QuotaViewGlassMode: String, CaseIterable, Identifiable {
    case frosted
    case clear

    var id: String { rawValue }
}

@MainActor
final class AppPreferences: ObservableObject {
    enum IslandMaterial: String, CaseIterable, Identifiable {
        case liquidGlass
        case classic
        var id: String { rawValue }
    }

    enum IslandGlassAppearance: String, CaseIterable, Identifiable {
        case light, dark, automatic
        var id: String { rawValue }

        func colorScheme(system: ColorScheme, material: IslandMaterial = .liquidGlass,
                         reduceTransparency: Bool = false) -> ColorScheme {
            guard material == .liquidGlass && !reduceTransparency else { return .dark }
            switch self {
            case .light: return .light
            case .dark: return .dark
            case .automatic: return system
            }
        }

        func title(_ copy: AppCopy) -> String {
            switch self {
            case .light: return copy.text("浅色", "Light")
            case .dark: return copy.text("深色", "Dark")
            case .automatic: return copy.text("自动", "Auto")
            }
        }
    }

    enum IslandGlassDegree {
        static let defaultValue = 0.45
        static func normalized(_ value: Double) -> Double {
            value.isFinite ? min(0.8, max(0.2, value)) : defaultValue
        }
        struct ShadeStop {
            let location: Double
            let opacity: Double
        }
        static func shadeStops(_ value: Double, floorOpacity: Double = 0) -> [ShadeStop] {
            let d = normalized(value)
            let floor = IslandGlassTint.normalized(floorOpacity)
            // u = 0 at max glass (0.8), u = 1 at max black (0.2).
            let u = (0.8 - d) / 0.6
            // Span from a tight 6% notch anchor at max glass up to 70% deep black at max black,
            // always preserving at least a 28% feathered transition band into `floor`.
            let blackEnd = 0.06 + pow(u, 1.35) * 0.64
            let fadeEnd = 0.68 + u * 0.30
            let exponent = 2.0 - u * 0.6
            let steps = 24
            return [.init(location: 0, opacity: 1)] + (0...steps).map { index in
                let t = Double(index) / Double(steps)
                let smooth = t * t * (3 - 2 * t)
                let weight = pow(1 - smooth, exponent)
                let opacity = floor + (1 - floor) * weight
                return .init(location: blackEnd + (fadeEnd - blackEnd) * t, opacity: opacity)
            } + [.init(location: 1, opacity: floor)]
        }
        static func gradientStops(_ value: Double, floorOpacity: Double = 0) -> [Gradient.Stop] {
            shadeStops(value, floorOpacity: floorOpacity).map { .init(color: .black.opacity($0.opacity), location: $0.location) }
        }
    }

    enum IslandGlassTint {
        static let range: ClosedRange<Double> = 0.0...0.55
        static let defaultValue = 0.18
        static func normalized(_ value: Double) -> Double {
            value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : defaultValue
        }
    }

    enum AppearanceMode: String, CaseIterable, Identifiable {
        case light
        case dark

        var id: String { rawValue }

        var colorScheme: ColorScheme {
            switch self {
            case .light: .light
            case .dark: .dark
            }
        }
    }

    enum Language: String, CaseIterable, Identifiable {
        case simplifiedChinese, english, japanese, korean, traditionalChinese, spanish
        var id: String { rawValue }
        var localeIdentifier: String {
            switch self {
            case .simplifiedChinese: "zh-Hans"
            case .english: "en"
            case .japanese: "ja"
            case .korean: "ko"
            case .traditionalChinese: "zh-Hant"
            case .spanish: "es"
            }
        }
        var nativeName: String {
            switch self {
            case .simplifiedChinese: "简体中文"
            case .english: "English"
            case .japanese: "日本語"
            case .korean: "한국어"
            case .traditionalChinese: "繁體中文"
            case .spanish: "Español"
            }
        }
        var usesLatinLayout: Bool { self == .english || self == .spanish }
        static func resolve(preferredLanguages: [String]) -> Language {
            for identifier in preferredLanguages {
                let tag = identifier.replacingOccurrences(of: "_", with: "-").lowercased()
                let parts = tag.split(separator: "-")
                switch parts.first {
                case "ja": return .japanese
                case "ko": return .korean
                case "es": return .spanish
                case "en": return .english
                case "zh":
                    if parts.contains("hans") { return .simplifiedChinese }
                    return parts.contains("hant") || parts.contains("tw") || parts.contains("hk") || parts.contains("mo")
                        ? .traditionalChinese : .simplifiedChinese
                default: continue
                }
            }
            return .english
        }
        static var systemResolved: Language { resolve(preferredLanguages: Locale.preferredLanguages) }
    }

    enum TokenActivityRange: String, CaseIterable, Identifiable {
        case week
        case month
        case threeMonths
        case sixMonths

        var id: String { rawValue }
    }

    enum CodexActivityIslandStyle: String, CaseIterable, Identifiable {
        case aiOrb
        case progressBar

        var id: String { rawValue }
    }

    enum CodexActivityOrbAnimation: String, CaseIterable, Identifiable {
        case particleOrb
        case rippleGlow

        var id: String { rawValue }
    }

    enum CodexActivityProgressEffect: String, CaseIterable, Identifiable {
        case stateSmoke
        case dropField
        case sloshFlow

        var id: String { rawValue }

        var shaderIndex: Float {
            switch self {
            case .stateSmoke: 0
            case .dropField: 2
            case .sloshFlow: 3
            }
        }

        var displayName: (
            simplifiedChinese: String,
            english: String
        ) {
            switch self {
            case .stateSmoke:
                ("状态烟雾", "State Smoke")
            case .dropField:
                ("量子噪点", "Quantum Noise")
            case .sloshFlow:
                ("液态涌浪", "Liquid Slosh")
            }
        }
    }

    enum CodexActivityScreenPlacement: String, CaseIterable, Identifiable {
        case followHotspot
        case codexScreen

        var id: String { rawValue }
    }

    enum CodexActivityAutomaticPopupTiming {
        static let durationRange = 1...10
        static let defaultDuration = 3

        static func normalizedDuration(_ value: Int) -> Int {
            min(max(value, durationRange.lowerBound), durationRange.upperBound)
        }
    }

    enum IslandExpandedWidth {
        static let range = 560.0...680.0
        static let defaultValue = range.upperBound
        static func normalized(_ value: Double) -> Double {
            value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : defaultValue
        }
    }

    enum CodexActivityTiming {
        static let compactDelayRange = 5...60
        static let hiddenDelayAfterCompactRange = 5...120
        static let step = 5
        static let defaultCompactDelay = 20
        static let defaultHiddenDelayAfterCompact = 100
    }

    private enum Key {
        static let agentSettingsOrder = "preferences.settings.agentOrder"
        static let proxyConfiguration = "preferences.network.proxyConfiguration"
        static let showStatusIcon = "preferences.menuBar.showStatusIcon"
        static let showRemainingQuota = "preferences.menuBar.showRemainingQuota"
        static let showResetCountdown = "preferences.menuBar.showResetCountdown"
        static let showUsageSummary = "preferences.panel.showUsageSummary"
        static let showSparkQuota = "preferences.panel.showSparkQuota"
        static let showCreditBalance = "preferences.panel.showCreditBalance"
        static let showDailyTokens = "preferences.panel.showDailyTokens"
        static let showThirtyDayTokens =
            "preferences.panel.showThirtyDayTokens"
        static let showLifetimeTokens = "preferences.panel.showLifetimeTokens"
        static let showTokenActivity =
            "preferences.panel.showTokenActivity"
        static let showEstimatedCost =
            "preferences.panel.showEstimatedCost"
        static let tokenActivityRange =
            "preferences.panel.tokenActivityRange"
        static let resetCreditUsageDisabled = "preferences.codex.resetCreditUsageDisabled"
        static let showResetAction = "preferences.panel.showResetAction"
        static let codexActivityIslandEnabled =
            "preferences.codexActivity.islandEnabled"
        static let codexActivityMultitaskEnabled = "preferences.codexActivity.multitaskEnabled"
        static let codexActivityAutomaticPopupEnabled = "preferences.codexActivity.automaticPopupEnabled"
        static let codexActivityAutomaticPopupDuration = "preferences.codexActivity.automaticPopupDuration"
        static let codexActivityProgressEffect =
            "preferences.codexActivity.progressEffect"
        static let codexActivityScreenPlacement =
            "preferences.codexActivity.screenPlacement"
        static let codexActivityHoverTransparency =
            "preferences.codexActivity.hoverTransparency"
        static let codexActivityCompactDelay =
            "preferences.codexActivity.compactDelay"
        static let codexActivityHiddenDelayAfterCompact =
            "preferences.codexActivity.hiddenDelayAfterCompact"
        static let followsSystemAppearance = "preferences.appearance.followsSystem"
        static let customAppearance = "preferences.appearance.custom"
        // Keep the previous key so older installations migrate without
        // creating a second preference. Unknown legacy preset names
        // normalize to the current default clear mode.
        static let glassMode = "preferences.appearance.glassPreset"
        static let followsSystemLanguage = "preferences.language.followsSystem"
        static let customLanguage = "preferences.language.custom"
    }

    private let defaults: UserDefaults
    private var localeCancellable: AnyCancellable?

    @Published var showStatusIcon: Bool {
        didSet { defaults.set(showStatusIcon, forKey: Key.showStatusIcon) }
    }

    @Published var showRemainingQuota: Bool {
        didSet { defaults.set(showRemainingQuota, forKey: Key.showRemainingQuota) }
    }

    @Published var showResetCountdown: Bool {
        didSet { defaults.set(showResetCountdown, forKey: Key.showResetCountdown) }
    }

    @Published var showUsageSummary: Bool {
        didSet { defaults.set(showUsageSummary, forKey: Key.showUsageSummary) }
    }

    @Published var showSparkQuota: Bool {
        didSet { defaults.set(showSparkQuota, forKey: Key.showSparkQuota) }
    }

    @Published var showCreditBalance: Bool {
        didSet { defaults.set(showCreditBalance, forKey: Key.showCreditBalance) }
    }

    @Published var showDailyTokens: Bool {
        didSet { defaults.set(showDailyTokens, forKey: Key.showDailyTokens) }
    }

    @Published var showThirtyDayTokens: Bool {
        didSet {
            defaults.set(
                showThirtyDayTokens,
                forKey: Key.showThirtyDayTokens
            )
        }
    }

    @Published var showLifetimeTokens: Bool {
        didSet { defaults.set(showLifetimeTokens, forKey: Key.showLifetimeTokens) }
    }

    @Published var showTokenActivity: Bool {
        didSet {
            defaults.set(
                showTokenActivity,
                forKey: Key.showTokenActivity
            )
        }
    }

    @Published var resetCreditUsageDisabled: Bool {
        didSet { defaults.set(resetCreditUsageDisabled, forKey: Key.resetCreditUsageDisabled) }
    }

    @Published var showEstimatedCost: Bool {
        didSet {
            defaults.set(
                showEstimatedCost,
                forKey: Key.showEstimatedCost
            )
        }
    }

    @Published var tokenActivityRange: TokenActivityRange {
        didSet {
            defaults.set(
                tokenActivityRange.rawValue,
                forKey: Key.tokenActivityRange
            )
        }
    }

    @Published var showResetAction: Bool {
        didSet { defaults.set(showResetAction, forKey: Key.showResetAction) }
    }

    @Published var codexIslandPrivacy: Bool {
        didSet { defaults.set(codexIslandPrivacy, forKey: "island.privacyMode") }
    }

    @Published var codexIslandExpandedWidth: Double {
        didSet { defaults.set(IslandExpandedWidth.normalized(codexIslandExpandedWidth), forKey: "island.expandedWidth") }
    }

    @Published var cardShowsOutputRate: Bool {
        didSet { defaults.set(cardShowsOutputRate, forKey: "island.card.outputRate") }
    }
    @Published var cardShowsTokens: Bool {
        didSet { defaults.set(cardShowsTokens, forKey: "island.card.tokens") }
    }
    @Published var cardShowsDuration: Bool {
        didSet { defaults.set(cardShowsDuration, forKey: "island.card.duration") }
    }
    @Published var cardShowsModel: Bool {
        didSet { defaults.set(cardShowsModel, forKey: "island.card.model") }
    }
    @Published var islandFloatingUsageEnabled: Bool {
        didSet { defaults.set(islandFloatingUsageEnabled, forKey: "island.floatingUsageEnabled") }
    }

    @Published var islandGlassDegree: Double {
        didSet { defaults.set(IslandGlassDegree.normalized(islandGlassDegree), forKey: "island.glassDegree") }
    }
    @Published var islandGlassTint: Double {
        didSet { defaults.set(IslandGlassTint.normalized(islandGlassTint), forKey: "island.glassTint") }
    }
    @Published var islandMaterial: IslandMaterial {
        didSet { defaults.set(islandMaterial.rawValue, forKey: "island.material") }
    }
    @Published var islandGlassAppearance: IslandGlassAppearance {
        didSet { defaults.set(islandGlassAppearance.rawValue, forKey: "island.glassAppearance") }
    }

    // Claude Code writes the user's ~/.claude/settings.json, so it is opt-in.
    @Published private(set) var agentSettingsOrder: [IslandAgentProvider] {
        didSet { defaults.set(agentSettingsOrder.map(\.rawValue), forKey: Key.agentSettingsOrder) }
    }

    func moveAgentInSettings(_ agent: IslandAgentProvider, to target: IslandAgentProvider) {
        guard agent != target, let source = agentSettingsOrder.firstIndex(of: agent),
              let destination = agentSettingsOrder.firstIndex(of: target) else { return }
        var order = agentSettingsOrder
        order.remove(at: source)
        order.insert(agent, at: destination)
        agentSettingsOrder = order
    }

    func allowsIslandInteraction(for provider: IslandAgentProvider) -> Bool {
        guard !codexIslandPrivacy else { return false }
        switch provider {
        case .codex: return codexIntegrationEnabled
        case .claudeCode: return claudeCodeEnabled && claudeCodeInteractiveApprovals
        case .dsh: return dshEnabled && dshInteractiveApprovals
        case .openCode: return openCodeEnabled && openCodeInteractionsEnabled
        case .antigravity: return antigravityEnabled && antigravityInteractiveApprovals
        case .devinDesktop: return devinDesktopEnabled && devinDesktopApprovals
        case .devinCLI: return devinCLIEnabled && devinCLIApprovals
        case .kimiCode, .cursor, .geminiCLI, .copilotCLI, .orca, .t3Code, .zCode, .pi, .workBuddy, .qoder: return false
        }
    }

    @Published var codexIntegrationEnabled: Bool {
        didSet { defaults.set(codexIntegrationEnabled, forKey: "integrations.codex.enabled") }
    }
    @Published var dshInteractiveApprovals: Bool {
        didSet { defaults.set(dshInteractiveApprovals, forKey: "integrations.dsh.interactiveApprovals") }
    }
    @Published var dshEnabled: Bool {
        didSet { defaults.set(dshEnabled, forKey: "integrations.dsh.enabled") }
    }
    @Published var kimiCodeEnabled: Bool {
        didSet { defaults.set(kimiCodeEnabled, forKey: "integrations.kimiCode.enabled") }
    }
    @Published var cursorEnabled: Bool {
        didSet { defaults.set(cursorEnabled, forKey: "integrations.cursor.enabled") }
    }
    @Published var geminiCLIEnabled: Bool {
        didSet { defaults.set(geminiCLIEnabled, forKey: "integrations.geminiCLI.enabled") }
    }
    @Published var antigravityInteractiveApprovals: Bool {
        didSet { defaults.set(antigravityInteractiveApprovals, forKey: "integrations.antigravity.interactiveApprovals") }
    }
    @Published var antigravityEnabled: Bool {
        didSet { defaults.set(antigravityEnabled, forKey: "integrations.antigravity.enabled") }
    }
    @Published var openCodeInteractionsEnabled: Bool {
        didSet { defaults.set(openCodeInteractionsEnabled, forKey: "integrations.openCode.interactions") }
    }
    @Published var openCodeEnabled: Bool {
        didSet { defaults.set(openCodeEnabled, forKey: "integrations.openCode.enabled") }
    }
    @Published var devinDesktopApprovals: Bool {
        didSet { defaults.set(devinDesktopApprovals, forKey: "integrations.devinDesktop.approvals") }
    }
    @Published var devinCLIApprovals: Bool {
        didSet { defaults.set(devinCLIApprovals, forKey: "integrations.devinCLI.approvals") }
    }
    @Published var devinDesktopEnabled: Bool {
        didSet { defaults.set(devinDesktopEnabled, forKey: "integrations.devinDesktop.enabled") }
    }
    @Published var orcaEnabled: Bool { didSet { defaults.set(orcaEnabled, forKey: "integrations.orca.enabled") } }
    @Published var zCodeEnabled: Bool { didSet { defaults.set(zCodeEnabled, forKey: "integrations.zCode.enabled") } }
    @Published var piEnabled: Bool { didSet { defaults.set(piEnabled, forKey: "integrations.pi.enabled") } }
    @Published var workBuddyEnabled: Bool { didSet { defaults.set(workBuddyEnabled, forKey: "integrations.workBuddy.enabled") } }
    @Published var qoderEnabled: Bool { didSet { defaults.set(qoderEnabled, forKey: "integrations.qoder.enabled") } }
    @Published var t3CodeEnabled: Bool { didSet { defaults.set(t3CodeEnabled, forKey: "integrations.t3Code.enabled") } }
    @Published var devinCLIEnabled: Bool {
        didSet { defaults.set(devinCLIEnabled, forKey: "integrations.devinCLI.enabled") }
    }
    @Published var copilotCLIEnabled: Bool {
        didSet { defaults.set(copilotCLIEnabled, forKey: "integrations.copilotCLI.enabled") }
    }
    @Published var claudeCodeEnabled: Bool {
        didSet { defaults.set(claudeCodeEnabled, forKey: "claudeCode.enabled") }
    }
    @Published var claudeCodeInteractiveApprovals: Bool {
        didSet { defaults.set(claudeCodeInteractiveApprovals, forKey: "claudeCode.interactiveApprovals") }
    }
    @Published var claudeCodeStatusLineEnabled: Bool {
        didSet { defaults.set(claudeCodeStatusLineEnabled, forKey: "claudeCode.statusLineEnabled") }
    }

    @Published var codexActivityIslandEnabled: Bool {
        didSet {
            defaults.set(
                codexActivityIslandEnabled,
                forKey: Key.codexActivityIslandEnabled
            )
        }
    }

    @Published var codexActivityMultitaskEnabled: Bool {
        didSet { defaults.set(codexActivityMultitaskEnabled, forKey: Key.codexActivityMultitaskEnabled) }
    }

    @Published var codexActivityAutomaticPopupEnabled: Bool {
        didSet {
            defaults.set(codexActivityAutomaticPopupEnabled, forKey: Key.codexActivityAutomaticPopupEnabled)
        }
    }

    @Published var codexActivityAutomaticPopupDuration: Int {
        didSet {
            let normalized = CodexActivityAutomaticPopupTiming.normalizedDuration(codexActivityAutomaticPopupDuration)
            if normalized != codexActivityAutomaticPopupDuration {
                codexActivityAutomaticPopupDuration = normalized
            }
            defaults.set(normalized, forKey: Key.codexActivityAutomaticPopupDuration)
        }
    }

    @Published var codexActivityProgressEffect:
        CodexActivityProgressEffect {
        didSet {
            defaults.set(
                codexActivityProgressEffect.rawValue,
                forKey: Key.codexActivityProgressEffect
            )
        }
    }

    @Published var islandFollowsFocus: Bool {
        didSet {
            defaults.set(islandFollowsFocus, forKey: "preferences.island.followsFocus")
            if islandFollowsFocus && islandFollowsPointer { islandFollowsPointer = false }
        }
    }
    @Published var islandFollowsPointer: Bool {
        didSet {
            defaults.set(islandFollowsPointer, forKey: "preferences.island.followsPointer")
            if islandFollowsPointer && islandFollowsFocus { islandFollowsFocus = false }
        }
    }
    @Published var islandFixedScreenID: String {
        didSet { defaults.set(islandFixedScreenID, forKey: "preferences.island.fixedScreenID") }
    }

    @Published var codexActivityScreenPlacement:
        CodexActivityScreenPlacement {
        didSet {
            defaults.set(
                codexActivityScreenPlacement.rawValue,
                forKey: Key.codexActivityScreenPlacement
            )
        }
    }

    @Published var codexActivityHoverTransparency: Int {
        didSet {
            let normalized = CodexActivityIslandHoverTransparencyContract
                .normalizedTransparencyPercent(codexActivityHoverTransparency)
            if normalized != codexActivityHoverTransparency {
                codexActivityHoverTransparency = normalized
            }
            defaults.set(normalized, forKey: Key.codexActivityHoverTransparency)
        }
    }

    var codexActivityHoverVisibility: Int {
        get { 100 - codexActivityHoverTransparency }
        set { codexActivityHoverTransparency = 100 - min(max(newValue, 0), 100) }
    }

    func restoreCodexActivityHoverVisibilityDefault() {
        codexActivityHoverVisibility = CodexActivityIslandHoverTransparencyContract.defaultVisibilityPercent
    }

    @Published var codexActivityCompactDelay: Int {
        didSet {
            let normalized = Self.normalizedTimingValue(
                codexActivityCompactDelay,
                in: CodexActivityTiming.compactDelayRange
            )
            if normalized != codexActivityCompactDelay {
                codexActivityCompactDelay = normalized
                return
            }
            defaults.set(
                normalized,
                forKey: Key.codexActivityCompactDelay
            )
        }
    }

    @Published var codexActivityHiddenDelayAfterCompact: Int {
        didSet {
            let normalized = Self.normalizedTimingValue(
                codexActivityHiddenDelayAfterCompact,
                in: CodexActivityTiming.hiddenDelayAfterCompactRange
            )
            if normalized != codexActivityHiddenDelayAfterCompact {
                codexActivityHiddenDelayAfterCompact = normalized
                return
            }
            defaults.set(
                normalized,
                forKey: Key.codexActivityHiddenDelayAfterCompact
            )
        }
    }

    @Published var followsSystemAppearance: Bool {
        didSet {
            defaults.set(
                followsSystemAppearance,
                forKey: Key.followsSystemAppearance
            )
            synchronizeApplicationAppearance()
        }
    }

    @Published var customAppearance: AppearanceMode {
        didSet {
            defaults.set(
                customAppearance.rawValue,
                forKey: Key.customAppearance
            )
            synchronizeApplicationAppearance()
        }
    }

    @Published var glassMode: QuotaViewGlassMode {
        didSet {
            defaults.set(
                glassMode.rawValue,
                forKey: Key.glassMode
            )
        }
    }

    @Published var followsSystemLanguage: Bool {
        didSet {
            defaults.set(
                followsSystemLanguage,
                forKey: Key.followsSystemLanguage
            )
        }
    }

    @Published var customLanguage: Language {
        didSet {
            defaults.set(
                customLanguage.rawValue,
                forKey: Key.customLanguage
            )
        }
    }

    @Published private(set) var proxyConfiguration: ProxyConfiguration

    func saveProxyConfiguration(_ value: ProxyConfiguration) throws {
        let validated = try value.validated()
        defaults.set(try JSONEncoder().encode(validated), forKey: Key.proxyConfiguration)
        proxyConfiguration = validated
    }

    func restoreProxyDefaults() {
        defaults.removeObject(forKey: Key.proxyConfiguration)
        proxyConfiguration = .default
    }

    @Published private(set) var systemLocaleRevision = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let savedAgents = (defaults.stringArray(forKey: Key.agentSettingsOrder) ?? [])
            .compactMap(IslandAgentProvider.init(rawValue:))
        var seen = Set<IslandAgentProvider>()
        agentSettingsOrder = (savedAgents + IslandAgentProvider.allCases).filter { seen.insert($0).inserted }
        proxyConfiguration = defaults.data(forKey: Key.proxyConfiguration)
            .flatMap { try? JSONDecoder().decode(ProxyConfiguration.self, from: $0) }
            ?? .default
        showStatusIcon = defaults.storedBool(
            forKey: Key.showStatusIcon,
            defaultValue: true
        )
        showRemainingQuota = defaults.storedBool(
            forKey: Key.showRemainingQuota,
            defaultValue: true
        )
        showResetCountdown = defaults.storedBool(
            forKey: Key.showResetCountdown,
            defaultValue: false
        )
        showUsageSummary = defaults.storedBool(
            forKey: Key.showUsageSummary,
            defaultValue: true
        )
        showSparkQuota = defaults.storedBool(
            forKey: Key.showSparkQuota,
            defaultValue: true
        )
        showCreditBalance = defaults.storedBool(
            forKey: Key.showCreditBalance,
            defaultValue: true
        )
        showDailyTokens = defaults.storedBool(
            forKey: Key.showDailyTokens,
            defaultValue: true
        )
        showThirtyDayTokens = defaults.storedBool(
            forKey: Key.showThirtyDayTokens,
            defaultValue: true
        )
        showLifetimeTokens = defaults.storedBool(
            forKey: Key.showLifetimeTokens,
            defaultValue: true
        )
        showTokenActivity = defaults.storedBool(
            forKey: Key.showTokenActivity,
            defaultValue: true
        )
        resetCreditUsageDisabled = defaults.storedBool(forKey: Key.resetCreditUsageDisabled, defaultValue: false)
        showEstimatedCost = defaults.storedBool(
            forKey: Key.showEstimatedCost,
            defaultValue: true
        )
        let storedTokenActivityRange = defaults.string(
            forKey: Key.tokenActivityRange
        ) ?? ""
        let resolvedTokenActivityRange: TokenActivityRange
        if storedTokenActivityRange == "total" {
            resolvedTokenActivityRange = .sixMonths
        } else {
            resolvedTokenActivityRange = TokenActivityRange(
                rawValue: storedTokenActivityRange
            ) ?? .month
        }
        tokenActivityRange = resolvedTokenActivityRange
        defaults.set(
            resolvedTokenActivityRange.rawValue,
            forKey: Key.tokenActivityRange
        )
        showResetAction = defaults.storedBool(
            forKey: Key.showResetAction,
            defaultValue: true
        )
        cardShowsOutputRate = defaults.storedBool(forKey: "island.card.outputRate", defaultValue: true)
        cardShowsTokens = defaults.storedBool(forKey: "island.card.tokens", defaultValue: true)
        cardShowsDuration = defaults.storedBool(forKey: "island.card.duration", defaultValue: true)
        cardShowsModel = defaults.storedBool(forKey: "island.card.model", defaultValue: true)
        codexIslandPrivacy = defaults.bool(forKey: "island.privacyMode")
        islandFloatingUsageEnabled = defaults.object(forKey: "island.floatingUsageEnabled") as? Bool ?? true
        islandGlassDegree = IslandGlassDegree.normalized((defaults.object(forKey: "island.glassDegree") as? Double) ?? IslandGlassDegree.defaultValue)
        islandGlassTint = IslandGlassTint.normalized((defaults.object(forKey: "island.glassTint") as? Double) ?? IslandGlassTint.defaultValue)
        islandMaterial = IslandMaterial(rawValue: defaults.string(forKey: "island.material") ?? "") ?? .liquidGlass
        islandGlassAppearance = IslandGlassAppearance(rawValue: defaults.string(forKey: "island.glassAppearance") ?? "") ?? .dark
        codexIslandExpandedWidth = IslandExpandedWidth.normalized(
            (defaults.object(forKey: "island.expandedWidth") as? NSNumber)?.doubleValue ?? IslandExpandedWidth.defaultValue)
        codexIntegrationEnabled = defaults.storedBool(forKey: "integrations.codex.enabled", defaultValue: true)
        dshEnabled = defaults.bool(forKey: "integrations.dsh.enabled")
        dshInteractiveApprovals = defaults.storedBool(forKey: "integrations.dsh.interactiveApprovals", defaultValue: true)
        kimiCodeEnabled = defaults.bool(forKey: "integrations.kimiCode.enabled")
        cursorEnabled = defaults.bool(forKey: "integrations.cursor.enabled")
        geminiCLIEnabled = defaults.bool(forKey: "integrations.geminiCLI.enabled")
        antigravityInteractiveApprovals = defaults.storedBool(forKey: "integrations.antigravity.interactiveApprovals", defaultValue: true)
        antigravityEnabled = defaults.bool(forKey: "integrations.antigravity.enabled")
        openCodeInteractionsEnabled = defaults.bool(forKey: "integrations.openCode.interactions")
        openCodeEnabled = defaults.bool(forKey: "integrations.openCode.enabled")
        devinDesktopApprovals = defaults.bool(forKey: "integrations.devinDesktop.approvals")
        devinCLIApprovals = defaults.bool(forKey: "integrations.devinCLI.approvals")
        devinDesktopEnabled = defaults.bool(forKey: "integrations.devinDesktop.enabled")
        orcaEnabled = defaults.bool(forKey: "integrations.orca.enabled")
        zCodeEnabled = defaults.bool(forKey: "integrations.zCode.enabled")
        piEnabled = defaults.bool(forKey: "integrations.pi.enabled")
        workBuddyEnabled = defaults.bool(forKey: "integrations.workBuddy.enabled")
        qoderEnabled = defaults.bool(forKey: "integrations.qoder.enabled")
        t3CodeEnabled = defaults.bool(forKey: "integrations.t3Code.enabled")
        devinCLIEnabled = defaults.bool(forKey: "integrations.devinCLI.enabled")
        copilotCLIEnabled = defaults.bool(forKey: "integrations.copilotCLI.enabled")
        claudeCodeEnabled = defaults.bool(forKey: "claudeCode.enabled")
        claudeCodeInteractiveApprovals = defaults.storedBool(forKey: "claudeCode.interactiveApprovals", defaultValue: true)
        claudeCodeStatusLineEnabled = defaults.bool(forKey: "claudeCode.statusLineEnabled")
        codexActivityIslandEnabled = defaults.storedBool(
            forKey: Key.codexActivityIslandEnabled,
            defaultValue: true
        )
        codexActivityMultitaskEnabled = defaults.storedBool(
            forKey: Key.codexActivityMultitaskEnabled, defaultValue: false
        )
        codexActivityAutomaticPopupEnabled = defaults.storedBool(
            forKey: Key.codexActivityAutomaticPopupEnabled, defaultValue: true
        )
        codexActivityAutomaticPopupDuration = CodexActivityAutomaticPopupTiming.normalizedDuration(
            defaults.storedInt(forKey: Key.codexActivityAutomaticPopupDuration,
                defaultValue: CodexActivityAutomaticPopupTiming.defaultDuration)
        )
        // Retired effect values (including diamondFront) use the current default
        // and are persisted below, so the removed effect cannot remain active.
        codexActivityProgressEffect = CodexActivityProgressEffect(
            rawValue: defaults.string(
                forKey: Key.codexActivityProgressEffect
            ) ?? ""
        ) ?? .dropField
        let followsPointer = defaults.bool(forKey: "preferences.island.followsPointer")
        islandFollowsPointer = followsPointer
        islandFollowsFocus = defaults.bool(forKey: "preferences.island.followsFocus") && !followsPointer
        islandFixedScreenID = defaults.string(forKey: "preferences.island.fixedScreenID") ?? ""
        codexActivityScreenPlacement = CodexActivityScreenPlacement(
            rawValue: defaults.string(
                forKey: Key.codexActivityScreenPlacement
            ) ?? ""
        ) ?? .followHotspot
        codexActivityHoverTransparency = CodexActivityIslandHoverTransparencyContract
            .normalizedTransparencyPercent(defaults.storedInt(
                forKey: Key.codexActivityHoverTransparency,
                defaultValue: CodexActivityIslandHoverTransparencyContract.defaultTransparencyPercent
            ))
        codexActivityCompactDelay = Self.normalizedTimingValue(
            defaults.storedInt(
                forKey: Key.codexActivityCompactDelay,
                defaultValue:
                    CodexActivityTiming.defaultCompactDelay
            ),
            in: CodexActivityTiming.compactDelayRange
        )
        codexActivityHiddenDelayAfterCompact = Self.normalizedTimingValue(
            defaults.storedInt(
                forKey: Key.codexActivityHiddenDelayAfterCompact,
                defaultValue:
                    CodexActivityTiming.defaultHiddenDelayAfterCompact
            ),
            in: CodexActivityTiming.hiddenDelayAfterCompactRange
        )
        followsSystemAppearance = defaults.storedBool(
            forKey: Key.followsSystemAppearance,
            defaultValue: true
        )
        customAppearance = AppearanceMode(
            rawValue: defaults.string(forKey: Key.customAppearance) ?? ""
        ) ?? .dark
        glassMode = QuotaViewGlassMode(
            rawValue: defaults.string(forKey: Key.glassMode) ?? ""
        ) ?? .clear
        followsSystemLanguage = defaults.storedBool(
            forKey: Key.followsSystemLanguage,
            defaultValue: true
        )
        customLanguage = Language(
            rawValue: defaults.string(forKey: Key.customLanguage) ?? ""
        ) ?? .simplifiedChinese
        defaults.set(glassMode.rawValue, forKey: Key.glassMode)
        defaults.set(codexActivityAutomaticPopupEnabled, forKey: Key.codexActivityAutomaticPopupEnabled)
        defaults.set(codexActivityAutomaticPopupDuration, forKey: Key.codexActivityAutomaticPopupDuration)
        defaults.set(
            codexActivityProgressEffect.rawValue,
            forKey: Key.codexActivityProgressEffect
        )
        defaults.set(
            codexActivityScreenPlacement.rawValue,
            forKey: Key.codexActivityScreenPlacement
        )
        defaults.set(
            codexActivityHoverTransparency,
            forKey: Key.codexActivityHoverTransparency
        )
        defaults.set(
            codexActivityCompactDelay,
            forKey: Key.codexActivityCompactDelay
        )
        defaults.set(
            codexActivityHiddenDelayAfterCompact,
            forKey: Key.codexActivityHiddenDelayAfterCompact
        )

        localeCancellable = NotificationCenter.default.publisher(
            for: NSLocale.currentLocaleDidChangeNotification
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            self?.systemLocaleRevision += 1
        }

        synchronizeApplicationAppearance()
    }

    var resolvedLanguage: Language {
        _ = systemLocaleRevision
        return followsSystemLanguage ? .systemResolved : customLanguage
    }

    var locale: Locale {
        Locale(identifier: resolvedLanguage.localeIdentifier)
    }

    var copy: AppCopy {
        AppCopy(language: resolvedLanguage)
    }

    private static func normalizedTimingValue(
        _ value: Int,
        in range: ClosedRange<Int>
    ) -> Int {
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        let offset = clamped - range.lowerBound
        let stepped = Int(
            (Double(offset) / Double(CodexActivityTiming.step)).rounded()
        ) * CodexActivityTiming.step
        return min(range.lowerBound + stepped, range.upperBound)
    }

    private func synchronizeApplicationAppearance() {
        // Keep AppKit as the single appearance authority. Layering a
        // SwiftUI preferredColorScheme on top can leave semantic foreground
        // colors stale when a fixed appearance is changed back to system.
        guard !followsSystemAppearance else {
            NSApplication.shared.appearance = nil
            return
        }

        let appearanceName: NSAppearance.Name = switch customAppearance {
        case .light: .aqua
        case .dark: .darkAqua
        }
        NSApplication.shared.appearance = NSAppearance(named: appearanceName)
    }
}

struct AppCopy {
    let language: AppPreferences.Language
    var islandArchiveTask: String { text("清理卡片", "Clear card") }
    var islandArchiveTaskHint: String { text("从灵动岛移除，Codex 任务与聊天保留", "Remove from the Island; keep the Codex task and chat") }

    /// For predefined labels already stored as strings; interpolated copy uses text(_:_:).
    func named(_ simplifiedChinese: String, _ english: String) -> String {
        text(LocalizedCopy(simplifiedChinese), LocalizedCopy(english))
    }
    func text(_ simplifiedChinese: LocalizedCopy, _ english: LocalizedCopy) -> String {
        AppLocalization.text(chinese: simplifiedChinese, english: english, language: language.localeIdentifier)
    }

}

private extension UserDefaults {
    func storedBool(forKey key: String, defaultValue: Bool) -> Bool {
        guard object(forKey: key) != nil else { return defaultValue }
        return bool(forKey: key)
    }

    func storedInt(forKey key: String, defaultValue: Int) -> Int {
        guard object(forKey: key) != nil else { return defaultValue }
        return integer(forKey: key)
    }
}

private struct AppLanguageKey: EnvironmentKey {
    static let defaultValue: AppPreferences.Language? = nil
}
extension EnvironmentValues {
    var appLanguage: AppPreferences.Language? {
        get { self[AppLanguageKey.self] }
        set { self[AppLanguageKey.self] = newValue }
    }
}
