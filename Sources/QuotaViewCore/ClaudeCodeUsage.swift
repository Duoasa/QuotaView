import Foundation
import CoreFoundation
import CryptoKit
import SQLite3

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
        return LocalLogTimestamp.date(value)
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

/// Projects timestamps onto the UTC labels used by the daily usage charts.
/// Calendar owns the local day boundaries, including short days and skipped dates.
public struct LocalUsageDayLabels: Sendable {
    private struct Day: Sendable {
        let range: DateInterval
        let label: Date
    }
    private let calendar: Calendar
    private var daysByUTCBucket: [Double: [Day]] = [:]

    public init(calendar: Calendar) { self.calendar = calendar }

    public mutating func day(for date: Date) -> Date {
        let bucket = (date.timeIntervalSinceReferenceDate / 86_400).rounded(.down)
        if let cached = daysByUTCBucket[bucket]?.first(where: { $0.range.start <= date && date < $0.range.end }) {
            // Foundation can round a sub-millisecond timestamp onto the adjacent date.
            if date.timeIntervalSince(cached.range.start) < 0.001 || cached.range.end.timeIntervalSince(date) < 0.001 {
                return ClaudeCodeUsageScanner.localDay(date, calendar: calendar)
            }
            return cached.label
        }
        let label = ClaudeCodeUsageScanner.localDay(date, calendar: calendar)
        if label != date, let range = calendar.dateInterval(of: .day, for: date),
           date.timeIntervalSince(range.start) >= 0.001, range.end.timeIntervalSince(date) >= 0.001 {
            daysByUTCBucket[bucket, default: []].append(Day(range: range, label: label))
        }
        return label
    }
}

public actor ClaudeCodeUsageScanner {
    // File reads and bounded parallel decoding run outside the cooperative task pool.
    private let queue = DispatchSerialQueue(label: "QuotaView.ClaudeUsage", qos: .utility)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private struct Entry { let date: Date; let model: String; let usage: ClaudeCodeTokenUsage }
    private struct FileState {
        var stamp: LocalLogFileStamp
        var tail: ClaudeCodeTranscriptTail
        var entries: [String: Entry] = [:]
        var invalidUsage = false
    }

    private struct DayTotals {
        var tokens: Int64 = 0
        var usageByModel: [String: ClaudeCodeTokenUsage] = [:]

        var cost: Double? {
            var sum = 0.0
            for model in usageByModel.keys.sorted() {
                guard let usage = usageByModel[model], usage.total != 0 else { continue }
                // Cache reads dominate Claude Code traffic and are billed far below input or output.
                guard let cost = ClaudeCodePricing.cost(model: model, usage: usage) else { return nil }
                sum += cost
            }
            return sum
        }
    }

    // Normal appends touch a single response, model and day. Keep the source entries so
    // deletion, file replacement, conflicting copies and calendar changes can be replayed.
    private struct Totals {
        var owners: [String: String] = [:]
        var days: [Date: DayTotals] = [:]
        var rejected: Set<Date> = []
        var lifetime: Int64 = 0

        mutating func add(_ entry: Entry, labels: inout LocalUsageDayLabels) {
            let day = labels.day(for: entry.date)
            guard let total = entry.usage.total, total <= Int64.max - lifetime else {
                rejected.insert(day)
                return
            }
            let modelUsage = days[day]?.usageByModel[entry.model] ?? .init()
            guard let combined = modelUsage + entry.usage else { rejected.insert(day); return }
            days[day, default: DayTotals()].usageByModel[entry.model] = combined
            days[day, default: DayTotals()].tokens += total
            lifetime += total
        }

        func dailySummary() -> [ClaudeCodeUsageSummary.Day] {
            days.keys.sorted().map { day in
                let row = days[day]!
                return .init(date: day, tokens: row.tokens, estimatedCost: rejected.contains(day) ? nil : row.cost)
            }
        }
    }

    public static let maximumFiles = 20_000
    private let projectsURL: URL
    private let readBudgetBytes: Int
    private var files: [String: FileState] = [:]

    private var totals = Totals()
    private var cachedDays: [ClaudeCodeUsageSummary.Day] = []
    private var cachedCalendar: Calendar?

    private let archiveURL: URL?
    private var archivedSummary: ClaudeCodeUsageSummary?
    public init(projectsURL: URL, readBudgetBytes: Int = 67_108_864, archiveURL: URL? = nil) {
        self.archiveURL = archiveURL
        self.projectsURL = projectsURL
        self.readBudgetBytes = readBudgetBytes
    }

    public func scan(now: Date = Date()) -> ClaudeCodeUsageSummary {
        let archive = archiveURL.flatMap { UsageArchive($0) }
        var savedNewEntries = false
        var budget = readBudgetBytes
        var seen: Set<String> = []
        var complete = true
        let calendar = Calendar.current
        var labels = LocalUsageDayLabels(calendar: calendar)
        var rebuild = cachedCalendar.map { $0 != calendar } ?? false
        var changed = false
        let enumeration = transcriptFiles()
        for (path, stamp) in enumeration.files {
            seen.insert(path)
            if let current = files[path], current.stamp == stamp && current.tail.offset == stamp.size { continue }
            var state = files.removeValue(forKey: path) ?? FileState(stamp: stamp, tail: .init(path: path))
            if !stamp.continues(state.stamp) {
                state = FileState(stamp: stamp, tail: .init(path: path))
                rebuild = true
            }
            state.stamp = stamp
            if state.tail.offset < stamp.size && budget > 0 {
                var fresh: [(String, Entry)] = []
                let consumed = state.tail.readUsage(maximumBytes: budget, expected: stamp) { record in
                    switch record {
                    case .invalidUsage:
                        state.invalidUsage = true
                    case let .usage(key, model, usage, timestamp) where state.entries[key] == nil:
                        let entry = Entry(date: timestamp ?? stamp.modified, model: model, usage: usage)
                        state.entries[key] = entry
                        fresh.append((key, entry))
                        if !rebuild {
                            if let owner = totals.owners[key] {
                                if path < owner { rebuild = true }
                            } else {
                                totals.owners[key] = path
                                totals.add(entry, labels: &labels)
                                changed = true
                                if !totals.rejected.isEmpty { rebuild = true }
                            }
                        }
                    default: break
                    }
                }
                if let archive {
                    for (key, entry) in fresh {
                        if let count = entry.usage.total,
                           archive.insert(key: key, date: labels.day(for: entry.date), tokens: count,
                                          cost: ClaudeCodePricing.cost(model: entry.model, usage: entry.usage)) {
                            savedNewEntries = true
                        }
                    }
                }
                budget -= consumed
            }
            if state.tail.offset < stamp.size { complete = false }
            files[path] = state
        }
        for path in files.keys where (enumeration.complete || enumeration.files.count == Self.maximumFiles) && !seen.contains(path) {
            files.removeValue(forKey: path)
            rebuild = true
        }
        if rebuild {
            rebuildTotals(labels: &labels)
            changed = true
        }
        cachedCalendar = calendar
        if changed { cachedDays = totals.dailySummary() }
        if let archive, archive.commit(), savedNewEntries || archivedSummary == nil {
            archivedSummary = archive.summary(now: now)
        }
        if let archivedSummary {
            return .init(days: archivedSummary.days, lifetimeTokens: archivedSummary.lifetimeTokens,
                         complete: complete && enumeration.complete && totals.rejected.isEmpty, updatedAt: now)
        }
        return .init(days: cachedDays, lifetimeTokens: totals.lifetime,
                     complete: complete && enumeration.complete && totals.rejected.isEmpty && !files.values.contains { $0.invalidUsage },
                     updatedAt: now)
    }

    public func savedUsage() -> ClaudeCodeUsageSummary? {
        guard let archiveURL, FileManager.default.fileExists(atPath: archiveURL.path) else { return nil }
        if archivedSummary == nil { archivedSummary = UsageArchive(archiveURL)?.summary(now: Date()) }
        return archivedSummary
    }

    private final class UsageArchive {
        let db: OpaquePointer
        let statement: OpaquePointer
        init?(_ url: URL) {
            do { try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) } catch { return nil }
            var connection: OpaquePointer?
            guard sqlite3_open_v2(url.path, &connection, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let connection else {
                sqlite3_close(connection); return nil
            }
            sqlite3_busy_timeout(connection, 250)
            let schema = "CREATE TABLE IF NOT EXISTS usage(id TEXT PRIMARY KEY,day INTEGER,tokens INTEGER,cost REAL) WITHOUT ROWID; BEGIN"
            var insert: OpaquePointer?
            guard sqlite3_exec(connection,schema,nil,nil,nil) == SQLITE_OK,
                  sqlite3_prepare_v2(connection,"INSERT INTO usage VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET tokens=excluded.tokens,cost=excluded.cost WHERE excluded.tokens>usage.tokens OR (excluded.tokens=usage.tokens AND excluded.cost IS NOT NULL AND usage.cost IS NOT excluded.cost)",-1,&insert,nil) == SQLITE_OK,
                  let insert else { sqlite3_close(connection); return nil }
            db = connection; statement = insert
        }
        deinit { sqlite3_finalize(statement); sqlite3_close(db) }
        func commit() -> Bool { sqlite3_exec(db,"COMMIT",nil,nil,nil) == SQLITE_OK }
        func insert(key: String, date: Date, tokens: Int64, cost: Double?) -> Bool {
            sqlite3_reset(statement)
            let digest = Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
            sqlite3_bind_text(statement,1,digest,-1,unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_int64(statement,2,Int64(date.timeIntervalSince1970))
            sqlite3_bind_int64(statement,3,tokens)
            if let cost { sqlite3_bind_double(statement,4,cost) } else { sqlite3_bind_null(statement,4) }
            return sqlite3_step(statement) == SQLITE_DONE && sqlite3_changes(db) > 0
        }
        func summary(now: Date) -> ClaudeCodeUsageSummary? {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db,"SELECT day,SUM(tokens),CASE WHEN COUNT(cost)=COUNT(*) THEN SUM(cost) END FROM usage GROUP BY day ORDER BY day",-1,&stmt,nil) == SQLITE_OK else { return nil }
            var days: [ClaudeCodeUsageSummary.Day] = [], total: Int64 = 0
            while true {
                switch sqlite3_step(stmt) {
                case SQLITE_ROW:
                    let tokens = sqlite3_column_int64(stmt,1)
                    let sum = total.addingReportingOverflow(tokens)
                    guard !sum.overflow else { return nil }
                    total = sum.partialValue
                    days.append(.init(date: Date(timeIntervalSince1970: sqlite3_column_double(stmt,0)), tokens: tokens,
                                      estimatedCost: sqlite3_column_type(stmt,2) == SQLITE_NULL ? nil : sqlite3_column_double(stmt,2)))
                case SQLITE_DONE: return days.isEmpty ? nil : .init(days: days, lifetimeTokens: total, complete: true, updatedAt: now)
                default: return nil
                }
            }
        }
    }

    private func rebuildTotals(labels: inout LocalUsageDayLabels) {
        totals = Totals()
        for path in files.keys.sorted() {
            for key in files[path]!.entries.keys where totals.owners[key] == nil { totals.owners[key] = path }
        }
        // Preserve stable inclusion order even when a corrupt transcript exceeds Int64.
        for key in totals.owners.keys.sorted() {
            if let owner = totals.owners[key], let entry = files[owner]?.entries[key] { totals.add(entry, labels: &labels) }
        }
    }

    private func transcriptFiles() -> (files: [(String, LocalLogFileStamp)], complete: Bool) {
        var root = stat()
        if stat(projectsURL.path, &root) != 0 { return ([], errno == ENOENT) }
        var complete = true
        guard let enumerator = FileManager.default.enumerator(at: projectsURL, includingPropertiesForKeys: [],
                options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in complete = false; return true })
        else { return ([], false) }
        var files: [(String, LocalLogFileStamp)] = []
        for case let url as URL in enumerator where url.pathExtension == "jsonl" {
            guard let stamp = LocalLogFileStamp(url, owned: true) else { continue }
            if files.count == Self.maximumFiles { complete = false; break }
            files.append((url.path, stamp))
        }
        return (files, complete)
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
           cacheMatchesAccount,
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
