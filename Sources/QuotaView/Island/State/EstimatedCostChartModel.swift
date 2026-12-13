import Foundation
import QuotaViewCore

struct EstimatedCostChartModel: Equatable {
    private static let dayCount = 30
    // Gemini 4 Neon, standard USD per million tokens: mean of input and output.
    static let neonAverageUSDPerMillionTokens = TokenHistoryPricing.antigravityReference

    struct Day: Identifiable, Equatable {
        let date: Date
        let tokens: Int64?
        let estimatedCost: Double?

        var id: Date { date }
    }

    let days: [Day]
    let todayCost: Double?
    let latestCost: Double?
    let periodTokens: Int64?
    let periodCost: Double?
    let maximumCost: Double

    init(
        provider: IslandAgentProvider = .codex,
        activity: [DailyTokenActivity],
        endingAt endDate: Date
    ) {
        let endDay = UsageChartUTC.day(containing: endDate)
        let startDay = endDay - Double(Self.dayCount - 1)
        var activityByDay = [DailyTokenActivity?](repeating: nil, count: Self.dayCount)
        for value in activity {
            let day = UsageChartUTC.day(containing: value.date)
            if day >= startDay, day <= endDay {
                activityByDay[Int(day - startDay)] = value
            }
        }

        let resolvedDays = activityByDay.enumerated().map { index, value in
            Day(date: UsageChartUTC.date(for: startDay + Double(index)),
                tokens: value?.tokens,
                estimatedCost: value.flatMap { Self.estimatedCost(for: $0, provider: provider) })
        }
        days = resolvedDays
        todayCost = resolvedDays.last?.estimatedCost
        latestCost = resolvedDays.last(where: {
            $0.tokens != nil
        })?.estimatedCost
        let tokenCounts = resolvedDays.compactMap(\.tokens)
        periodTokens = tokenCounts.isEmpty
            ? nil
            : tokenCounts.reduce(0, +)
        let costs = resolvedDays.compactMap(\.estimatedCost)
        periodCost = costs.isEmpty || costs.count != tokenCounts.count ? nil : costs.reduce(0, +)
        maximumCost = costs.max() ?? 0
    }

    private static func estimatedCost(for day: DailyTokenActivity, provider: IslandAgentProvider) -> Double? {
        guard day.tokens >= 0 else { return nil }
        if provider != .antigravity && day.modelPriced { return day.estimatedCost }
        guard provider == .antigravity || provider == .codex else { return day.tokens == 0 ? 0 : nil }
        let rate = provider == .antigravity ? neonAverageUSDPerMillionTokens : TokenHistoryPricing.codexReference
        return Double(day.tokens) / 1_000_000 * rate
    }
}
