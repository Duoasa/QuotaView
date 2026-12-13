import Combine
import Foundation
import QuotaViewCore

/// Both charts use UTC days. Normalize to whole seconds before division so an
/// instant just before midnight cannot round into the following day.
enum UsageChartUTC {
    private static let secondsPerDay: Double = 86_400

    static func day(containing date: Date) -> Double {
        floor(floor(date.timeIntervalSinceReferenceDate) / secondsPerDay)
    }

    // Usage sources encode a local calendar date as midnight UTC.
    static func localDay(containing date: Date, timeZone: TimeZone) -> Double {
        let offset = timeZone.secondsFromGMT(for: date)
        return day(containing: date.addingTimeInterval(TimeInterval(offset)))
    }

    static func label(_ date: Date, style: Date.FormatStyle, locale: Locale) -> String {
        var format = style.locale(locale)
        format.timeZone = TimeZone(secondsFromGMT: 0)!
        return date.formatted(format)
    }

    static func date(for day: Double) -> Date {
        Date(timeIntervalSinceReferenceDate: day * secondsPerDay)
    }
}

@MainActor
final class IslandUsageChartCache: ObservableObject {
    @MainActor fileprivate final class History {
        let activity: [DailyTokenActivity]
        let utcDay: Double
        let provider: IslandAgentProvider

        init(provider: IslandAgentProvider, activity: [DailyTokenActivity], utcDay: Double) {
            self.provider = provider
            self.activity = activity
            self.utcDay = utcDay
        }

        private var endingAt: Date { UsageChartUTC.date(for: utcDay) }
        lazy var cost = EstimatedCostChartModel(provider: provider, activity: activity, endingAt: endingAt)
        lazy var series = IslandActivityHeatmap.Series(activity: activity, utcDay: utcDay)
        lazy var daily = IslandActivityHeatmap(series: series, mode: .daily)
        lazy var weekly = IslandActivityHeatmap(series: series, mode: .weekly)
    }

    @MainActor final class Models {
        fileprivate let history: History
        fileprivate let lifetimeTokens: Int64?

        fileprivate init(history: History, lifetimeTokens: Int64?) {
            self.history = history
            self.lifetimeTokens = lifetimeTokens
        }

        var cost: EstimatedCostChartModel { history.cost }

        private lazy var cumulative = IslandActivityHeatmap(
            series: history.series, mode: .cumulative, lifetimeTokens: lifetimeTokens
        )

        func activity(mode: IslandActivityHeatmap.Mode) -> IslandActivityHeatmap {
            switch mode {
            case .daily: history.daily
            case .weekly: history.weekly
            case .cumulative: cumulative
            }
        }
    }

    private var generations: [IslandAgentProvider: Models] = [:]

    func models(provider: IslandAgentProvider, activity: [DailyTokenActivity], lifetimeTokens: Int64?, endingAt: Date, timeZone: TimeZone = .current) -> Models {
        let utcDay = UsageChartUTC.localDay(containing: endingAt, timeZone: timeZone)
        let history: History
        if let previous = generations[provider], previous.history.utcDay == utcDay,
           previous.history.activity == activity {
            if previous.lifetimeTokens == lifetimeTokens { return previous }
            history = previous.history
        } else {
            history = History(provider: provider, activity: activity, utcDay: utcDay)
        }
        let models = Models(history: history, lifetimeTokens: lifetimeTokens)
        generations[provider] = models
        return models
    }
}

struct IslandActivityHeatmap {
    enum Mode: CaseIterable { case daily, weekly, cumulative }
    struct Cell { let date: Date; let tokens: Int64?; let future: Bool }
    struct Month { let column: Int; let date: Date }
    static let gap: CGFloat = 3
    static func cellSize(width: CGFloat) -> CGFloat { max(1, (width - gap * 52) / 53) }
    static func chartHeight(width: CGFloat) -> CGFloat { cellSize(width: width) * 7 + gap * 6 + 21 }
    let cells: [Cell]
    let months: [Month]
    let maximum: Int64
    let rows = 7
    let mode: Mode
    func cellIndex(column: Int, row: Int) -> Int { mode == .daily ? column * 7 + row : column }
    func cellIndex(at point: CGPoint, size: CGFloat) -> Int? {
        let pitch = size + Self.gap
        guard point.x >= 0, point.y >= 0, point.x < 53 * pitch, point.y < CGFloat(rows) * pitch else { return nil }
        let column = Int(point.x / pitch), row = Int(point.y / pitch)
        guard point.x - CGFloat(column) * pitch < size, point.y - CGFloat(row) * pitch < size else { return nil }
        let index = cellIndex(column: column, row: row)
        return cells[index].future ? nil : index
    }
    func isFilled(column: Int, row: Int) -> Bool {
        guard let value = cells[cellIndex(column: column, row: row)].tokens, value > 0, maximum > 0 else { return false }
        let count = max(1, min(7, Int(ceil(Double(value) / Double(maximum) * 7))))
        return row >= 7 - count
    }
    /// Shared by the three views of the same year. Weekly totals and monthly
    /// labels are built only if a chart needs them.
    fileprivate final class Series {
        let today: Double
        let start: Double
        let values: [Int64?]
        let hasEarlier: Bool
        private let activity: [DailyTokenActivity]
        private let calendar: Calendar

        init(activity: [DailyTokenActivity], utcDay: Double) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            self.calendar = calendar
            today = utcDay
            let weekday = calendar.component(.weekday, from: UsageChartUTC.date(for: utcDay))
            start = utcDay - Double(weekday - 1 + 52 * 7)
            var values = [Int64?](repeating: nil, count: 371)
            var hasEarlier = false
            for item in activity where item.tokens >= 0 {
                let day = UsageChartUTC.day(containing: item.date)
                if day >= start, day <= utcDay {
                    values[Int(day - start)] = item.tokens
                } else if day < start {
                    hasEarlier = true
                }
            }
            self.values = values
            self.hasEarlier = hasEarlier
            self.activity = activity
        }

        lazy var earlierTotal: Int64 = {
            guard hasEarlier else { return 0 }
            var totals: [Double: Int64] = [:]
            for item in activity where item.tokens >= 0 {
                let day = UsageChartUTC.day(containing: item.date)
                if day < start { totals[day] = item.tokens }
            }
            return totals.values.reduce(0, addTokens)
        }()

        lazy var months: [Month] = {
            var labels: [Month] = []
            var previousMonth: Int?
            for column in 0..<53 {
                let date = UsageChartUTC.date(for: start + Double(column * 7))
                let month = calendar.component(.month, from: date)
                if month != previousMonth {
                    if let last = labels.last, column - last.column < 3 { labels.removeLast() }
                    labels.append(.init(column: column, date: date))
                }
                previousMonth = month
            }
            return labels
        }()

        lazy var weeks: [Cell] = (0..<53).map { column in
            let first = column * 7
            var total: Int64?
            for case let value? in values[first..<(first + 7)] {
                total = addTokens(total ?? 0, value)
            }
            return Cell(date: UsageChartUTC.date(for: start + Double(first)), tokens: total, future: false)
        }

        lazy var windowTotal = weeks.compactMap(\.tokens).reduce(0, addTokens)
    }

    init(activity: [DailyTokenActivity], endingAt: Date, mode: Mode, lifetimeTokens: Int64? = nil) {
        self.init(series: Series(activity: activity, utcDay: UsageChartUTC.day(containing: endingAt)),
                  mode: mode, lifetimeTokens: lifetimeTokens)
    }

    fileprivate init(series: Series, mode: Mode, lifetimeTokens: Int64? = nil) {
        self.mode = mode
        switch mode {
        case .daily:
            cells = series.values.enumerated().map { index, tokens in
                let day = series.start + Double(index)
                return Cell(date: UsageChartUTC.date(for: day), tokens: tokens, future: day > series.today)
            }
        case .weekly:
            cells = series.weeks
        case .cumulative:
            var running = lifetimeTokens.map { $0 > series.windowTotal ? $0 - series.windowTotal : 0 }
                ?? series.earlierTotal
            var known = running > 0 || series.hasEarlier
            cells = series.weeks.map { week in
                if let total = week.tokens {
                    running = Self.addTokens(running, total)
                    known = true
                }
                return Cell(date: week.date, tokens: known ? running : nil, future: false)
            }
        }
        maximum = cells.compactMap(\.tokens).max() ?? 0
        months = series.months
    }

    private static func addTokens(_ left: Int64, _ right: Int64) -> Int64 {
        let result = left.addingReportingOverflow(right)
        return result.overflow ? .max : result.partialValue
    }
}
