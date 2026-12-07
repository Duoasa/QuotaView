import Foundation
import CoreFoundation

/// Official Claude Code subscription windows captured by the QuotaView status line.
public struct ClaudeCodeRateLimits: Equatable, Sendable {
    public struct Window: Equatable, Sendable {
        public let usedPercent: Double
        public let resetsAt: Date?
        public var remainingPercent: Int { Int((100 - min(100, max(0, usedPercent))).rounded()) }
    }

    public let fiveHour: Window?
    public let sevenDay: Window?
    public let capturedAt: Date

    public init(fiveHour: Window?, sevenDay: Window?, capturedAt: Date) {
        self.fiveHour = fiveHour; self.sevenDay = sevenDay; self.capturedAt = capturedAt
    }

    public static func decode(snapshot data: Data) -> Self? {
        guard data.count <= 65_536, let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let captured = number(object["capturedAt"]), captured > 0,
              let limits = object["rate_limits"] as? [String: Any] else { return nil }
        let value = Self(fiveHour: window(limits["five_hour"]), sevenDay: window(limits["seven_day"]),
                         capturedAt: Date(timeIntervalSince1970: captured))
        return value.fiveHour == nil && value.sevenDay == nil ? nil : value
    }

    static func window(_ value: Any?) -> Window? {
        guard let object = value as? [String: Any] else { return nil }
        let used = ["used_percentage", "used_percent", "utilization"].lazy
            .compactMap { percent(object[$0]) }.first
        guard let used else { return nil }
        return Window(usedPercent: used, resetsAt: date(object["resets_at"] ?? object["reset_at"]))
    }

    fileprivate static func number(_ value: Any?) -> Double? {
        guard let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
              value.doubleValue.isFinite else { return nil }
        return value.doubleValue
    }

    fileprivate static func percent(_ value: Any?) -> Double? {
        guard let used = number(value), (0...100).contains(used) else { return nil }
        return used
    }

    private static func date(_ value: Any?) -> Date? {
        if let raw = number(value) {
            guard raw > 0 else { return nil }
            return Date(timeIntervalSince1970: raw > 100_000_000_000 ? raw / 1_000 : raw)
        }
        return ClaudeCodeTranscriptDecoder.timestamp(value)
    }
}

/// The Desktop app records utilization in percent and sample times in Unix milliseconds.
public enum ClaudeDesktopQuotaHistory {
    public static let fileURL = URL.applicationSupportDirectory
        .appending(path: "Claude/plan-usage-history.json")
    public static let freshness: TimeInterval = 60 * 60
    private static let maximumBytes = 4 * 1024 * 1024

    public static func read(from url: URL, organizationID: String?, accountID: String? = nil,
                            now: Date = Date()) -> [ClaudeCodeRateLimits] {
        struct DesktopConfig: Decodable { let lastKnownAccountUuid: String? }
        if let accountID {
            let config = url.deletingLastPathComponent().appending(path: "config.json")
            if let data = fileData(config),
               let desktopID = (try? JSONDecoder().decode(DesktopConfig.self, from: data))?.lastKnownAccountUuid,
               desktopID.caseInsensitiveCompare(accountID) != .orderedSame { return [] }
        }
        guard let data = fileData(url) else { return [] }
        return decode(data, organizationID: organizationID, now: now)
    }

    private static func fileData(_ url: URL) -> Data? {
        guard let file = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              file.isRegularFile == true, file.isSymbolicLink != true, let size = file.fileSize, size <= maximumBytes,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maximumBytes + 1), data.count <= maximumBytes else { return nil }
        return data
    }

    public static func decode(_ data: Data, organizationID: String?, now: Date) -> [ClaudeCodeRateLimits] {
        guard data.count <= maximumBytes,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              root["version"] == nil || ClaudeCodeRateLimits.number(root["version"]) == 2,
              let rows = root["samples"] as? [Any] else { return [] }
        var selectedOrg = organizationID?.lowercased()
        var fiveHour: ClaudeCodeRateLimits?
        var sevenDay: ClaudeCodeRateLimits?
        for case let row as [String: Any] in rows {
            guard let org = (row["org"] as? String)?.lowercased(), !org.isEmpty else { continue }
            // Without a known organization only a single-organization history is unambiguous.
            if selectedOrg == nil { selectedOrg = org }
            if org != selectedOrg {
                if organizationID == nil { return [] }
                continue
            }
            guard let milliseconds = ClaudeCodeRateLimits.number(row["t"]), milliseconds > 0,
                  let usage = row["u"] as? [String: Any] else { continue }
            let captured = Date(timeIntervalSince1970: milliseconds / 1000)
            guard captured <= now else { continue }
            if let used = ClaudeCodeRateLimits.percent(usage["fh"]), fiveHour.map({ captured >= $0.capturedAt }) ?? true {
                fiveHour = .init(fiveHour: .init(usedPercent: used, resetsAt: nil), sevenDay: nil, capturedAt: captured)
            }
            if let used = ClaudeCodeRateLimits.percent(usage["sd"]), sevenDay.map({ captured >= $0.capturedAt }) ?? true {
                sevenDay = .init(fiveHour: nil, sevenDay: .init(usedPercent: used, resetsAt: nil), capturedAt: captured)
            }
        }
        return [fiveHour, sevenDay].compactMap { $0 }
    }
}

/// Daily token totals and list-price estimates from local Claude Code transcripts.
public struct ClaudeCodeUsageSummary: Equatable, Sendable {
    public struct Day: Equatable, Sendable {
        /// UTC midnight carrying the local calendar day, matching QuotaView's day charts.
        public let date: Date
        public let tokens: Int64
        /// Nil when any token on that day belongs to a model without a published price.
        public let estimatedCost: Double?
    }

    public let days: [Day]
    public let lifetimeTokens: Int64
    public let complete: Bool
    public let updatedAt: Date
}

public actor ClaudeCodeUsageScanner {
    private struct Entry { let day: Date; let model: String; let usage: ClaudeCodeTokenUsage }
    private struct FileState {
        var size: UInt64
        var modified: Date
        var tail: ClaudeCodeTranscriptTail
        var entries: [String: Entry] = [:]
        var invalidUsage = false
    }

    public static let maximumFiles = 20_000
    private let projectsURL: URL
    private let readBudgetBytes: Int
    private var files: [String: FileState] = [:]

    public init(projectsURL: URL, readBudgetBytes: Int = 67_108_864) {
        self.projectsURL = projectsURL
        self.readBudgetBytes = readBudgetBytes
    }

    public func scan(now: Date = Date()) -> ClaudeCodeUsageSummary {
        var budget = readBudgetBytes
        var seen = Set<String>()
        var complete = true
        for (path, size, modified) in transcriptFiles() {
            seen.insert(path)
            var state = files[path] ?? FileState(size: 0, modified: .distantPast, tail: .init(path: path))
            guard state.size != size || state.modified != modified || state.tail.offset < size else { continue }
            if size < state.tail.offset { state = FileState(size: 0, modified: .distantPast, tail: .init(path: path)) }
            while budget > 0, state.tail.offset < size {
                let before = state.tail.offset
                for line in state.tail.readLines(maximumBytes: min(budget, 8_388_608)) {
                    for record in ClaudeCodeTranscriptDecoder.records(line, includeSidechain: true) {
                        if case .invalidUsage = record { state.invalidUsage = true }
                        guard case let .usage(key, model, usage, timestamp) = record, state.entries[key] == nil else { continue }
                        state.entries[key] = Entry(day: Self.localDay(timestamp ?? modified), model: model, usage: usage)
                    }
                }
                let consumed = Int(state.tail.offset - before)
                guard consumed > 0 else { break }
                budget -= consumed
            }
            if state.tail.offset < size { complete = false }
            state.size = size; state.modified = modified
            files[path] = state
        }
        files = files.filter { seen.contains($0.key) }
        return summarize(complete: complete, now: now)
    }

    private func summarize(complete: Bool, now: Date) -> ClaudeCodeUsageSummary {
        var complete = complete && !files.values.contains { $0.invalidUsage }
        var unique: [String: Entry] = [:]
        for state in files.values {
            for (key, entry) in state.entries where unique[key] == nil { unique[key] = entry }
        }
        var tokens: [Date: Int64] = [:], costs: [Date: Double] = [:], unpriced = Set<Date>()
        var lifetime: Int64 = 0
        for key in unique.keys.sorted() {
            let entry = unique[key]!
            guard let total = entry.usage.total else { complete = false; unpriced.insert(entry.day); continue }
            let daySum = tokens[entry.day, default: 0].addingReportingOverflow(total)
            let lifetimeSum = lifetime.addingReportingOverflow(total)
            guard !daySum.overflow, !lifetimeSum.overflow else {
                complete = false; unpriced.insert(entry.day); continue
            }
            tokens[entry.day] = daySum.partialValue
            lifetime = lifetimeSum.partialValue
            if let cost = ClaudeCodePricing.cost(model: entry.model, usage: entry.usage) { costs[entry.day, default: 0] += cost }
            else if total > 0 { unpriced.insert(entry.day) }
        }
        let days = tokens.keys.sorted().map {
            ClaudeCodeUsageSummary.Day(date: $0, tokens: tokens[$0] ?? 0,
                                       estimatedCost: unpriced.contains($0) ? nil : (costs[$0] ?? 0))
        }
        return .init(days: days, lifetimeTokens: lifetime, complete: complete, updatedAt: now)
    }

    private func transcriptFiles() -> [(String, UInt64, Date)] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(at: projectsURL, includingPropertiesForKeys: keys,
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var result: [(String, UInt64, Date)] = []
        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl",
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize else { continue }
            result.append((url.path, UInt64(size), values.contentModificationDate ?? .distantPast))
            if result.count >= Self.maximumFiles { break }
        }
        return result
    }

    public static func localDay(_ date: Date, calendar: Calendar = .current) -> Date {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        return utc.date(from: parts) ?? date
    }
}

/// Plan and cached usage from Claude Code's local global config (`.claude.json`).
/// Account and organization identifiers scope Desktop samples to this profile.
public struct ClaudeCodeAccountProfile: Equatable, Sendable {
    public let accountID: String?
    public let organizationID: String?
    public let planName: String?
    public let extraUsageEnabled: Bool?
    /// Claude Code's own persisted usage response, when it has written one.
    public let cachedRateLimits: ClaudeCodeRateLimits?
    public let cacheMatchesAccount: Bool
    public let extraUsagePercent: Double?

    public static let maximumFileBytes = 8_388_608

    public static func read(from url: URL) -> Self? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.intValue, size <= maximumFileBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }

    public static func decode(_ data: Data) -> Self? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let account = root["oauthAccount"] as? [String: Any]
        let tier = account?["userRateLimitTier"] as? String ?? account?["organizationRateLimitTier"] as? String
        let accountID = (account?["accountUuid"] as? String)?.lowercased()
        let cache = root["cachedUsageUtilization"] as? [String: Any]
        let cacheID = (cache?["accountUuid"] as? String)?.lowercased()
        let cacheMatchesAccount = cacheID != nil && cacheID != "" && cacheID == accountID
        var limits: ClaudeCodeRateLimits?
        var extraPercent: Double?
        if let cache,
           let fetched = ClaudeCodeRateLimits.number(cache["fetchedAtMs"]), fetched > 0,
           cache["accountUuid"] == nil || cacheMatchesAccount,
           let utilization = cache["utilization"] as? [String: Any] {
            let value = ClaudeCodeRateLimits(fiveHour: ClaudeCodeRateLimits.window(utilization["five_hour"]),
                sevenDay: ClaudeCodeRateLimits.window(utilization["seven_day"]), capturedAt: Date(timeIntervalSince1970: fetched / 1_000))
            if value.fiveHour != nil || value.sevenDay != nil { limits = value }
            if let extra = utilization["extra_usage"] as? [String: Any], extra["is_enabled"] as? Bool == true,
               let used = ClaudeCodeRateLimits.percent(extra["utilization"]) { extraPercent = used }
        }
        return .init(accountID: accountID, organizationID: (account?["organizationUuid"] as? String)?.lowercased(),
                     planName: planName(organizationType: account?["organizationType"] as? String, rateLimitTier: tier),
                     extraUsageEnabled: account?["hasExtraUsageEnabled"] as? Bool,
                     cachedRateLimits: limits, cacheMatchesAccount: cacheMatchesAccount, extraUsagePercent: extraPercent)
    }

    /// Mirrors Claude Code's current public subscription names.
    public static func planName(organizationType: String?, rateLimitTier: String?) -> String? {
        let tier = rateLimitTier?.lowercased()
        switch organizationType?.lowercased() {
        case "claude_free", "free": return "Claude Free"
        case "claude_pro": return "Claude Pro"
        case "claude_ultra": return "Claude Ultra"
        case "claude_max":
            // Anthropic renamed Max 20x → Ultra and simplified Max 5x → Max.
            if tier?.contains("20x") == true || tier?.contains("ultra") == true { return "Claude Ultra" }
            return "Claude Max"
        case "claude_team": return "Claude Team"
        case "claude_enterprise": return "Claude Enterprise"
        default: return nil
        }
    }
}
