import CryptoKit
import Foundation
import QuotaViewCore
import SQLite3
#if SWIFT_PACKAGE
import QuotaViewActivityHookSupport
#endif

/// A device-local ledger of provider-reported usage. No conversation text or raw identifiers are stored.
actor AgentTokenHistory {
    typealias Object = [String: Any]
    struct Sample {
        let id: String
        let date: Date
        let count: Int64
        var independent = true
        var executor: IslandAgentProvider? = nil
        var model: String? = nil
        var estimatedCost: Double? = nil
        var modelCost: Double? { estimatedCost ?? TokenHistoryPricing.estimate(count, model: model) }
    }
    static let providers: Set<IslandAgentProvider> = [.kimiCode, .geminiCLI, .dsh, .copilotCLI, .openCode, .devinDesktop, .cursor, .t3Code, .pi, .zCode, .workBuddy, .qoder]
    private let url: URL
    let home: URL
    let environment: [String: String]
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser,
         environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.url = url
        self.home = home
        self.environment = environment
    }

    private func open() -> OpaquePointer? {
        do { try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700]) } catch { return nil }
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            sqlite3_close(db); return nil
        }
        let schema = """
        CREATE TABLE IF NOT EXISTS samples(provider TEXT NOT NULL,id TEXT NOT NULL,day INTEGER NOT NULL,
          tokens INTEGER NOT NULL, included INTEGER NOT NULL DEFAULT 1, cost REAL, executor TEXT, PRIMARY KEY(provider,id)) WITHOUT ROWID;
        CREATE INDEX IF NOT EXISTS days ON samples(provider,day);
        CREATE TABLE IF NOT EXISTS files(path TEXT PRIMARY KEY,stamp TEXT NOT NULL) WITHOUT ROWID;
        """
        sqlite3_busy_timeout(db, 250)
        guard sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK else { sqlite3_close(db); return nil }
        if sqlite3_table_column_metadata(db, nil, "samples", "included", nil, nil, nil, nil, nil) != SQLITE_OK {
            guard sqlite3_exec(db,"ALTER TABLE samples ADD COLUMN included INTEGER NOT NULL DEFAULT 1",nil,nil,nil) == SQLITE_OK else {
                sqlite3_close(db); return nil
            }
        }
        if sqlite3_table_column_metadata(db, nil, "samples", "cost", nil, nil, nil, nil, nil) != SQLITE_OK {
            guard sqlite3_exec(db,"BEGIN; ALTER TABLE samples ADD COLUMN cost REAL; DELETE FROM files; COMMIT",nil,nil,nil) == SQLITE_OK else {
                sqlite3_close(db); return nil
            }
        }
        if sqlite3_table_column_metadata(db, nil, "samples", "executor", nil, nil, nil, nil, nil) != SQLITE_OK {
            guard sqlite3_exec(db,"BEGIN; ALTER TABLE samples ADD COLUMN executor TEXT; DELETE FROM files; COMMIT",nil,nil,nil) == SQLITE_OK else {
                sqlite3_close(db); return nil
            }
        }
        return db
    }

    private func totals(_ provider: IslandAgentProvider, db: OpaquePointer) -> [DailyTokenActivity] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db,"SELECT day,SUM(tokens),CASE WHEN COUNT(*)=COUNT(cost) THEN SUM(cost) END FROM samples WHERE provider=? GROUP BY day ORDER BY day",
                                 -1,&stmt,nil) == SQLITE_OK else { return [] }
        sqlite3_bind_text(stmt,1,provider.rawValue,-1,transient)
        var days: [DailyTokenActivity] = []
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW:
                days.append(.init(date: Date(timeIntervalSince1970: sqlite3_column_double(stmt,0)), tokens: sqlite3_column_int64(stmt,1),
                                  modelPriced: true, estimatedCost: sqlite3_column_type(stmt,2) == SQLITE_NULL ? nil : sqlite3_column_double(stmt,2)))
            case SQLITE_DONE: return days
            default: return []
            }
        }
    }

    func saved(_ provider: IslandAgentProvider) -> [DailyTokenActivity] {
        guard let db = open() else { return [] }
        defer { sqlite3_close(db) }
        return totals(provider, db: db)
    }

    private static let executors: [String: IslandAgentProvider] = ["codex":.codex, "claude":.claudeCode, "claudeCode":.claudeCode,
        "gemini":.geminiCLI, "opencode":.openCode, "copilot":.copilotCLI, "cursor":.cursor, "antigravity":.antigravity,
        "pi":.pi, "kimi":.kimiCode, "devin":.devinDesktop, "dsh":.dsh]

    func scan(_ provider: IslandAgentProvider, additionalRoots: [URL] = []) async -> [DailyTokenActivity] {
        guard let db = open() else { return [] }
        defer { sqlite3_close(db) }
        for file in sources(provider, additionalRoots: additionalRoots) {
            if Task.isCancelled { break }
            _ = ingest(file, provider: provider, db: db)
            await Task.yield()
        }
        return totals(provider, db: db)
    }

    private func ingest(_ file: URL, provider: IslandAgentProvider, db: OpaquePointer) -> Bool {
        guard let stamp = revision(file) else { return false }
        // A pricing or parser revision can enrich old rows without erasing previously recorded calls.
        let path = Self.hash((provider == .t3Code ? "history-v3|" : "history-v2|") + provider.rawValue + "|" + file.path)
        var lookup: OpaquePointer?
        defer { sqlite3_finalize(lookup) }
        guard sqlite3_prepare_v2(db,"SELECT stamp FROM files WHERE path=?",-1,&lookup,nil) == SQLITE_OK else { return false }
        sqlite3_bind_text(lookup,1,path,-1,transient)
        if sqlite3_step(lookup) == SQLITE_ROW, let prior = sqlite3_column_text(lookup,0), String(cString: prior) == stamp { return true }
        sqlite3_reset(lookup)
        guard sqlite3_exec(db,"BEGIN IMMEDIATE",nil,nil,nil) == SQLITE_OK else { return false }
        defer { if sqlite3_get_autocommit(db) == 0 { sqlite3_exec(db,"ROLLBACK",nil,nil,nil) } }
        var insert: OpaquePointer?
        defer { sqlite3_finalize(insert) }
        let sql = "INSERT INTO samples(provider,id,day,tokens,included,cost,executor) VALUES(?,?,?,?,?,?,?) ON CONFLICT(provider,id) DO UPDATE SET tokens=excluded.tokens,cost=excluded.cost,executor=excluded.executor,included=excluded.included WHERE excluded.executor IS NOT samples.executor OR excluded.tokens>samples.tokens OR (excluded.tokens=samples.tokens AND excluded.cost IS NOT NULL AND samples.cost IS NOT excluded.cost)"
        guard sqlite3_prepare_v2(db,sql,-1,&insert,nil) == SQLITE_OK else { return false }
        var ok = true
        var labels = LocalUsageDayLabels(calendar: .current)
        let parsed = read(file, provider: provider) { sample in
            guard ok, !Task.isCancelled, sample.count >= 0, sample.id.utf8.count < 2048,
                  sample.date.timeIntervalSince1970 > 0, sample.date < Date().addingTimeInterval(86_400) else { return }
            sqlite3_reset(insert)
            sqlite3_bind_text(insert,1,provider.rawValue,-1,self.transient)
            sqlite3_bind_text(insert,2,Self.hash(sample.id),-1,self.transient)
            sqlite3_bind_int64(insert,3,Int64(labels.day(for: sample.date).timeIntervalSince1970))
            sqlite3_bind_int64(insert,4,sample.count)
            sqlite3_bind_int(insert,5,sample.independent ? 1 : 0)
            let estimate = sample.modelCost ?? (provider == .dsh && sample.model == nil ? Double(sample.count) / 1_000_000 * TokenHistoryPricing.dshReference : nil)
            if let estimate { sqlite3_bind_double(insert,6,estimate) } else { sqlite3_bind_null(insert,6) }
            if let executor = sample.executor { sqlite3_bind_text(insert,7,executor.rawValue,-1,self.transient) } else { sqlite3_bind_null(insert,7) }
            ok = sqlite3_step(insert) == SQLITE_DONE
        }
        guard parsed, ok, !Task.isCancelled, revision(file) == stamp else { return false }
        var remember: OpaquePointer?
        defer { sqlite3_finalize(remember) }
        guard sqlite3_prepare_v2(db,"INSERT OR REPLACE INTO files VALUES(?,?)",-1,&remember,nil) == SQLITE_OK else { return false }
        sqlite3_bind_text(remember,1,path,-1,transient)
        sqlite3_bind_text(remember,2,stamp,-1,transient)
        return sqlite3_step(remember) == SQLITE_DONE && sqlite3_exec(db,"COMMIT",nil,nil,nil) == SQLITE_OK
    }

    private static func hash(_ value: String) -> String {
        Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
    }

    private func revision(_ file: URL) -> String? {
        guard let stamp = LocalLogFileStamp(file, owned: true) else { return nil }
        var bytes = Data()
        stamp.appendRevisionBytes(to: &bytes)
        if ["db","sqlite"].contains(file.pathExtension), let wal = LocalLogFileStamp(URL(fileURLWithPath: file.path + "-wal"), owned: true) {
            wal.appendRevisionBytes(to: &bytes)
        }
        return bytes.base64EncodedString()
    }

    private func root(_ variable: String, _ fallback: String) -> URL {
        if let path = environment[variable], path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        return home.appendingPathComponent(fallback)
    }

    private func sources(_ provider: IslandAgentProvider, additionalRoots: [URL]) -> [URL] {
        let data = root("XDG_DATA_HOME", ".local/share")
        var roots: [URL] = []
        var databases: [URL] = []
        switch provider {
        case .pi: roots = [root("PI_CODING_AGENT_DIR", ".pi/agent").appendingPathComponent("sessions")]
        case .workBuddy: roots = [home.appendingPathComponent(".workbuddy-ai/projects")]
        case .zCode: databases = [home.appendingPathComponent(".zcode/cli/db/db.sqlite")]
        case .qoder:
            roots = [root("QODER_CONFIG_DIR", ".qoder"), root("QODERCN_CONFIG_DIR", ".qoder-cn")]
                .map { $0.appendingPathComponent("projects") }
            databases = [root("QODER_HOME", "Library/Application Support/Qoder/SharedClientCache"),
                         root("QODER_CN_HOME", "Library/Application Support/QoderCN/SharedClientCache")]
                .map { $0.appendingPathComponent("cache/db/local.db") }
        case .geminiCLI: roots = [root("GEMINI_CLI_HOME","").appendingPathComponent(".gemini/tmp")]
        case .kimiCode: roots = [root("KIMI_CODE_HOME",".kimi-code"),root("KIMI_SHARE_DIR",".kimi")].map { $0.appendingPathComponent("sessions") }
        case .copilotCLI: roots = [root("COPILOT_HOME",".copilot").appendingPathComponent("session-state")]
        case .dsh: roots = ([root("DSH_HOME",".dsh")] + additionalRoots).map { $0.appendingPathComponent("sessions") }
        case .t3Code: databases = [root("T3CODE_HOME",".t3").appendingPathComponent("userdata/statev2.sqlite")]
        case .openCode:
            let base = data.appendingPathComponent("opencode")
            roots = [base.appendingPathComponent("storage/message")]
            databases = [base.appendingPathComponent("opencode.db")]
        case .devinDesktop:
            let base = (environment["DEVIN_SESSIONS_DIR"].map { URL(fileURLWithPath: $0) } ?? data.appendingPathComponent("devin")).appendingPathComponent("cli")
            roots = [base.appendingPathComponent("sessions")]
            databases = [base.appendingPathComponent("sessions.db")]
        default: return []
        }
        var result = databases.filter { LocalLogFileStamp($0, owned: true) != nil }
        for base in Set(roots) {
            guard let enumeration = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isSymbolicLinkKey],
                                                                   options: [.skipsHiddenFiles]) else { continue }
            for case let file as URL in enumeration {
                if Task.isCancelled { break }
                if (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                    enumeration.skipDescendants(); continue
                }
                let name = file.lastPathComponent
                let matches: Bool
                switch provider {
                case .pi, .workBuddy, .qoder: matches = file.pathExtension == "jsonl"
                case .kimiCode: matches = name == "wire.jsonl"
                case .geminiCLI: matches = name.hasPrefix("session-") && ["jsonl","json"].contains(file.pathExtension) && file.deletingLastPathComponent().pathComponents.contains("chats")
                case .copilotCLI: matches = name == "events.jsonl"
                case .devinDesktop: matches = name == "log.jsonl"
                case .openCode: matches = file.pathExtension == "json" && name.hasPrefix("msg_")
                case .dsh: matches = name.hasPrefix("session.") && (name.hasSuffix("jsonl.zstd") || name.hasSuffix("jsonl"))
                default: matches = false
                }
                if matches { result.append(file) }
            }
        }
        return result
    }
}

extension AgentTokenHistory {
    static func number(_ value: Any?) -> Int64? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              n.doubleValue >= 0, n.doubleValue <= 1_000_000_000_000_000, Double(n.int64Value) == n.doubleValue else { return nil }
        return n.int64Value
    }

    private static func sum(_ values: [Any?]) -> Int64? {
        let numbers = values.compactMap(number)
        guard !numbers.isEmpty, numbers.count == values.compactMap({ $0 }).count else { return nil }
        return numbers.reduce(0,+)
    }

    static func date(_ value: Any?) -> Date? {
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite {
            let epoch = n.doubleValue
            return epoch > 0 && epoch < 5_000_000_000_000 ? Date(timeIntervalSince1970: epoch > 10_000_000_000 ? epoch/1000 : epoch) : nil
        }
        guard let str = value as? String else { return nil }
        if let ms = Double(str) { return date(NSNumber(value: ms)) }
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(str)) ?? (try? Date.ISO8601FormatStyle().parse(str))
    }

    func read(_ file: URL, provider: IslandAgentProvider, publish: (Sample) -> Void) -> Bool {
        if ["db","sqlite"].contains(file.pathExtension) { return readDatabase(file, provider: provider, publish: publish) }
        if file.pathExtension == "zstd" { return readDSH(file, publish: publish) }
        let folder = file.deletingLastPathComponent().lastPathComponent
        var session = folder, dshModel: String?
        var occurrences: [String: Int] = [:]
        var geminiDates: [String: Date] = [:], geminiModels: [String: String] = [:]
        var callsByType: [String: [String: Sample]] = [:]
        var shutdownTotals: [Date: Int64] = [:]
        var labels = LocalUsageDayLabels(calendar: .current)
        func publishCopilotDays() {
            var days: [Date: Int64] = [:], cost: [Date: Double] = [:]
            // Prefer itemized billing when both event families describe the same calls.
            for kind in ["assistant.usage","session.usage_record"] {
                var totals: [Date: Int64] = [:], prices: [Date: Double] = [:], unknown = Set<Date>()
                for call in (callsByType[kind] ?? [:]).values {
                    let day = labels.day(for: call.date)
                    if let price = call.modelCost { prices[day, default: 0] += price } else { unknown.insert(day) }
                    let sum = totals[day, default: 0].addingReportingOverflow(call.count)
                    totals[day] = sum.overflow ? .max : sum.partialValue
                }
                for (day,count) in totals where count >= days[day, default: 0] {
                    if count != days[day] || !unknown.contains(day) { cost[day] = unknown.contains(day) ? nil : prices[day] }
                    days[day] = count
                }
            }
            for (day,count) in shutdownTotals where count > (days[day] ?? -1) { days[day] = count; cost[day] = nil }
            for (day, count) in days {
                // The date is already a local-day label. Use a representative event instant on that day.
                let components = Calendar(identifier: .iso8601).dateComponents(in: TimeZone(secondsFromGMT: 0)!, from: day)
                var local = DateComponents(); local.year = components.year; local.month = components.month; local.day = components.day; local.hour = 12
                if let date = Calendar.current.date(from: local) {
                    publish(.init(id: folder + ":" + String(Int(day.timeIntervalSince1970)), date: date, count: count, estimatedCost: cost[day]))
                }
            }
        }
        func record(_ row: Object) {
            switch provider {
            case .qoder:
                // Credit-billed messages often report zero tokens. Never convert credits to tokens.
                guard row["type"] as? String == "assistant", let msg = row["message"] as? Object,
                      let usage = msg["usage"] as? Object, let date = Self.date(row["timestamp"]),
                      let id = (msg["id"] ?? row["uuid"]) as? String, !id.isEmpty,
                      let count = Self.number(usage["total_tokens"]) ?? Self.sum([usage["input_tokens"],
                          usage["output_tokens"], usage["cache_creation_input_tokens"],
                          usage["cache_read_input_tokens"] ?? usage["cached_tokens"]]), count > 0 else { return }
                let edition = file.path.hasPrefix(root("QODERCN_CONFIG_DIR", ".qoder-cn").path + "/") ? "cn" : "global"
                let sessionID = (row["sessionId"] ?? row["session_id"]) as? String ?? file.deletingPathExtension().lastPathComponent
                publish(.init(id: edition + ":" + sessionID + ":" + id, date: date, count: count,
                              model: msg["model"] as? String))
            case .pi:
                if row["type"] as? String == "session", let id = row["id"] as? String { session = id }
                guard row["type"] as? String == "message", let msg = row["message"] as? Object,
                      msg["role"] as? String == "assistant", let id = row["id"] as? String,
                      let usage = msg["usage"] as? Object, let date = Self.date(row["timestamp"]),
                      let count = Self.number(usage["totalTokens"]) ??
                        Self.sum([usage["input"], usage["output"], usage["cacheRead"], usage["cacheWrite"]]) else { return }
                let cost = (usage["cost"] as? Object)?["total"] as? Double
                publish(.init(id: session + ":" + id, date: date, count: count,
                              model: msg["model"] as? String, estimatedCost: cost.flatMap { $0 > 0 ? $0 : nil }))
            case .workBuddy:
                guard let msg = row["message"] as? Object, let usage = msg["usage"] as? Object,
                      let meta = row["providerData"] as? Object, let id = meta["messageId"] as? String, !id.isEmpty,
                      let date = Self.date(row["timestamp"]), let count = Self.number(usage["total_tokens"]) else { return }
                publish(.init(id: id, date: date, count: count, model: meta["model"] as? String))
            case .geminiCLI:
                if let messages = (row["messages"] ?? (row["$set"] as? Object)?["messages"]) as? [Object] { messages.forEach(record) }
                if let patch = row["$patch"] as? Object {
                    for update in (patch["updates"] as? [Object] ?? [patch]) {
                        if let id = update["id"] as? String, let time = geminiDates[id],
                           let usage = update["tokens"] as? Object, let count = Self.number(usage["total"]) {
                            publish(.init(id: id, date: time, count: count, model: geminiModels[id]))
                        }
                    }
                }
                guard row["type"] as? String == "gemini", let id = row["id"] as? String, let time = Self.date(row["timestamp"]) else { return }
                geminiDates[id] = time
                if let model = row["model"] as? String { geminiModels[id] = model }
                guard let usage = row["tokens"] as? Object, let count = Self.number(usage["total"]) else { return }
                publish(.init(id: id, date: time, count: count, model: geminiModels[id]))
            case .kimiCode:
                var count: Int64?
                var time: Date?
                if row["type"] as? String == "usage.record", let usage = row["usage"] as? Object {
                    guard usage["output"] != nil, usage["inputOther"] != nil else { return }
                    count = Self.sum([usage["inputOther"],usage["inputCacheRead"],usage["inputCacheCreation"],usage["output"]])
                    time = Self.date(row["time"])
                } else if let msg = row["message"] as? Object, msg["type"] as? String == "StatusUpdate",
                          let payload = msg["payload"] as? Object, let usage = payload["token_usage"] as? Object,
                          usage["input_other"] != nil, usage["output"] != nil {
                    count = Self.sum([usage["input_other"],usage["input_cache_read"],usage["input_cache_creation"],usage["output"]])
                    time = Self.date(row["timestamp"])
                }
                guard let time, let count else { return }
                // Some wire formats provide no call ID. The ordinal within an identical timestamp
                // preserves simultaneous calls and remains stable across append and replay.
                let key = folder + ":" + String(time.timeIntervalSince1970)
                let index = occurrences[key, default: 0]; occurrences[key] = index + 1
                publish(.init(id: key + ":" + String(index), date: time, count: count, model: row["model"] as? String))
            case .copilotCLI:
                guard let data = row["data"] as? Object, let time = Self.date(row["timestamp"]) else { return }
                if row["type"] as? String == "session.usage_record" {
                    let accounting = (data["accounting"] as? Object) ?? data
                    let usage = (data["copilotUsage"] ?? accounting["copilotUsage"]) as? Object
                    guard let id = (accounting["usageId"] ?? data["usageId"] ?? row["id"]) as? String,
                          let items = usage?["tokenDetails"] as? [Object], !items.isEmpty,
                          items.allSatisfy({ Self.number($0["tokenCount"]) != nil }),
                          let count = Self.sum(items.map { $0["tokenCount"] }) else { return }
                    callsByType["session.usage_record",default: [:]][id] = .init(id: id,date: time,count: count, model: data["model"] as? String ?? accounting["model"] as? String)
                } else if row["type"] as? String == "assistant.usage",
                          let id = (data["providerCallId"] ?? row["id"]) as? String,
                          let input = Self.number(data["inputTokens"]), let output = Self.number(data["outputTokens"]) {
                    callsByType["assistant.usage",default: [:]][id] = .init(id: id,date: time,count: input + output, model: data["model"] as? String)
                } else if row["type"] as? String == "session.shutdown", let start = Self.date(data["sessionStartTime"]),
                          Calendar.current.isDate(start, inSameDayAs: time) {
                    let details = data["tokenDetails"] as? Object ?? (data["accountingSnapshot"] as? Object)?["tokenDetails"] as? Object
                    if let details, !details.isEmpty, details.values.allSatisfy({ Self.number(($0 as? Object)?["tokenCount"]) != nil }),
                       let count = Self.sum(details.values.map { ($0 as? Object)?["tokenCount"] }) {
                        let day = labels.day(for: time)
                        shutdownTotals[day] = max(shutdownTotals[day] ?? 0, count)
                    }
                }
            case .openCode:
                guard row["role"] as? String == "assistant", let id = row["id"] as? String,
                      let timing = row["time"] as? Object, let time = Self.date(timing["completed"] ?? timing["created"]),
                      let usage = row["tokens"] as? Object, let count = Self.openCodeCount(usage) else { return }
                publish(.init(id: id, date: time, count: count, model: row["modelID"] as? String))
            case .devinDesktop:
                guard row["kind"] as? String == "node", let node = row["node"] as? Object, let msg = node["message"] as? Object,
                      msg["role"] as? String == "assistant", let meta = msg["metadata"] as? Object,
                      let metrics = meta["metrics"] as? Object, let input = Self.number(metrics["input_tokens"]), let output = Self.number(metrics["output_tokens"]),
                      let time = Self.date(meta["created_at"] ?? node["created_at"]) else { return }
                let id = meta["request_id"] as? String ?? msg["message_id"] as? String ?? Self.number(node["id"]).map(String.init)
                if let id { publish(.init(id: folder + ":" + id, date: time, count: input + output, model: meta["generation_model"] as? String)) }
            case .dsh:
                if row["type"] as? String == "session", let id = row["id"] as? String { session = id }
                if let type = row["type"] as? String, ["request/context","model/selection"].contains(type) { dshModel = (row["data"] as? Object)?["model"] as? String }
                guard row["type"] as? String == "assistant/message", let seq = Self.number(row["seq"]),
                      let time = Self.date(row["time"]), let usage = (row["data"] as? Object)?["usage"] as? Object,
                      let count = Self.number(usage["totalTokens"]) else { return }
                publish(.init(id: session + ":" + String(seq), date: time, count: count, model: dshModel))
            default: break
            }
        }
        if file.pathExtension == "json" {
            guard let stamp = LocalLogFileStamp(file, owned: true), stamp.size <= 128 * 1024 * 1024,
                  let bytes = try? Data(contentsOf: file, options: .mappedIfSafe),
                  let obj = (try? JSONSerialization.jsonObject(with: bytes)) as? Object else { return false }
            record(obj); return true
        }
        guard let stamp = LocalLogFileStamp(file, owned: true) else { return false }
        var tail = VerifiedLocalLogTail(maximumLineBytes: 16 * 1024 * 1024)
        let complete = tail.read(file, revision: stamp, reset: {}, line: { bytes in
            if !Task.isCancelled, let row = (try? JSONSerialization.jsonObject(with: bytes)) as? Object { record(row) }
        })
        if complete, provider == .copilotCLI { publishCopilotDays() }
        return complete
    }

    private static func openCodeCount(_ usage: Object) -> Int64? {
        if let total = number(usage["total"]) { return total }
        guard usage["input"] != nil, usage["output"] != nil else { return nil }
        let cache = usage["cache"] as? Object
        return sum([usage["input"],usage["output"],usage["reasoning"],cache?["read"],cache?["write"]])
    }

    private func readDatabase(_ file: URL, provider: IslandAgentProvider, publish: (Sample) -> Void) -> Bool {
        var source: OpaquePointer?
        defer { sqlite3_close(source) }
        let detached = ["-wal","-shm","-journal"].allSatisfy { !FileManager.default.fileExists(atPath: file.path + $0) }
        // SQLite can require writable sidecars for a checkpointed WAL database. The outer file
        // revision check rejects data if a writer modifies the database during this read.
        let path = detached ? file.absoluteString + "?immutable=1" : file.path
        guard sqlite3_open_v2(path,&source,SQLITE_OPEN_URI | SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX,nil) == SQLITE_OK else { return false }
        sqlite3_busy_timeout(source,150)
        func rows(_ sql: String, _ visit: (Object) -> Void) -> Bool {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(source,sql,-1,&stmt,nil) == SQLITE_OK else { return false }
            while !Task.isCancelled {
                switch sqlite3_step(stmt) {
                case SQLITE_ROW:
                    guard let text = sqlite3_column_text(stmt,0) else { continue }
                    let data = Data(bytes: text, count: Int(sqlite3_column_bytes(stmt,0)))
                    if let row = (try? JSONSerialization.jsonObject(with: data)) as? Object { visit(row) }
                case SQLITE_DONE: return true
                default: return false
                }
            }
            return false
        }
        if provider == .qoder {
            // Select usage metadata only. Cached and reasoning tokens are included in these totals.
            let edition = file.path.hasPrefix(root("QODER_CN_HOME", "Library/Application Support/QoderCN/SharedClientCache").path + "/") ? "cn" : "global"
            return rows("""
                SELECT json_object('id',CAST(id AS TEXT),'session',session_id,'date',gmt_create,
                    'input',json_extract(token_info,'$.prompt_tokens'),'output',json_extract(token_info,'$.completion_tokens'),
                    'model',CASE WHEN json_valid(model_info) THEN coalesce(json_extract(model_info,'$.model_key'),
                      json_extract(model_info,'$.modelKey')) END)
                FROM chat_message WHERE role='assistant' AND json_valid(token_info)
                """) { row in
                    guard let id = row["id"] as? String, !id.isEmpty, let date = Self.date(row["date"]),
                          let session = row["session"] as? String, !session.isEmpty,
                          let count = Self.sum([row["input"], row["output"]]), count > 0 else { return }
                    publish(.init(id: edition + ":" + session + ":" + id, date: date, count: count,
                                  model: row["model"] as? String))
                }
        }
        if provider == .zCode {
            return rows("""
                SELECT json_object('id', id, 'date', coalesce(completed_at,started_at), 'model',model_id,
                  'tokens',coalesce(nullif(provider_total_tokens,0),computed_total_tokens))
                FROM model_usage WHERE status!='running'
                """) { row in
                    guard let id = row["id"] as? String, let date = Self.date(row["date"]),
                          let count = Self.number(row["tokens"]), count > 0 else { return }
                    publish(.init(id: id, date: date, count: count, model: row["model"] as? String))
                }
        }
        if provider == .t3Code {
            return rows("""
                SELECT json_object('turn',t.provider_turn_id,'thread',t.provider_thread_id,'driver',p.provider,'model',json_extract(t.payload_json,'$.model'),'time',t.completed_at,
                  'input',json_extract(t.payload_json,'$.turnTokenUsage.inputTokens'),'output',json_extract(t.payload_json,'$.turnTokenUsage.outputTokens'))
                FROM orchestration_v2_projection_provider_turns t
                JOIN orchestration_v2_projection_provider_threads p ON p.provider_thread_id=t.provider_thread_id
                WHERE t.completed_at IS NOT NULL AND json_extract(t.payload_json,'$.turnTokenUsage.usageStatus')='complete'
                  AND json_extract(t.payload_json,'$.turnTokenUsage.usageScope')='main_agent'
                  AND json_type(t.payload_json,'$.turnTokenUsage.inputTokens')='integer' AND json_type(t.payload_json,'$.turnTokenUsage.outputTokens')='integer'
                """) { row in
                    guard let turn = row["turn"] as? String, let thread = row["thread"] as? String, let date = Self.date(row["time"]),
                          let input = Self.number(row["input"]), let output = Self.number(row["output"]) else { return }
                    // Preserve attribution for other readers of the shared archive.
                    let independent = ["amp","droid","factory","vibe","grok","qwen","hermes"].contains(row["driver"] as? String ?? "")
                    publish(.init(id: thread + ":" + turn, date: date, count: input + output, independent: independent, executor: Self.executors[row["driver"] as? String ?? ""], model: row["model"] as? String))
                }
        }
        if provider == .openCode {
            func receive(_ row: Object) {
                if let id = row["id"] as? String, let time = Self.date(row["time"]), let usage = row["tokens"] as? Object,
                   let tokens = Self.openCodeCount(usage) { publish(.init(id: id, date: time, count: tokens, model: row["model"] as? String)) }
            }
            let projection = "SELECT json_object('id',id,'time',coalesce(json_extract(data,'$.time.completed'),time_created),'tokens',json_extract(data,'$.tokens'),'model',coalesce(json_extract(data,'$.modelID'),json_extract(data,'$.model.id'),json_extract(data,'$.model.modelID')))"
            let legacy = rows(projection + " FROM message WHERE json_valid(data) AND json_extract(data,'$.role')='assistant'", receive)
            let current = rows(projection + " FROM session_message WHERE type='assistant' AND json_valid(data)", receive)
            return legacy || current
        }
        return rows("""
            SELECT json_object('session',session_id,'id',coalesce(json_extract(chat_message,'$.metadata.request_id'),
              json_extract(chat_message,'$.message_id'),CAST(node_id AS TEXT)),'time',coalesce(json_extract(chat_message,'$.metadata.created_at'),created_at),
              'model',json_extract(chat_message,'$.metadata.generation_model'),'input',json_extract(chat_message,'$.metadata.metrics.input_tokens'),'output',json_extract(chat_message,'$.metadata.metrics.output_tokens'))
            FROM message_nodes WHERE json_valid(chat_message) AND json_extract(chat_message,'$.role')='assistant'
              AND json_type(chat_message,'$.metadata.metrics.input_tokens')='integer' AND json_type(chat_message,'$.metadata.metrics.output_tokens')='integer'
            """) { row in
                guard let session = row["session"] as? String, let id = row["id"] as? String, let time = Self.date(row["time"]),
                      let input = Self.number(row["input"]), let output = Self.number(row["output"]) else { return }
                publish(.init(id: session + ":" + id, date: time, count: input + output, model: row["model"] as? String))
            }
    }

    /// DSH's Node runtime can unpack the concatenated zstd frames used by its session store.
    /// Only projected accounting fields cross the process boundary.
    private func readDSH(_ file: URL, publish: (Sample) -> Void) -> Bool {
        let candidates = [home.appendingPathComponent(".local/bin/node").path, "/opt/homebrew/bin/node","/usr/local/bin/node"]
            + (environment["PATH"] ?? "").split(separator: ":").filter { $0.hasPrefix("/") }.map { $0 + "/node" }
        guard let node = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else { return false }
        let script = #"""
        const fs = require('node:fs'), z = require('node:zlib');
        const fd = fs.openSync(process.argv[1], 'r');
        let buffer = Buffer.alloc(0), session, model, pending = '', eof = false;
        while (!eof || buffer.length) {
          if (!eof) {
            const chunk = Buffer.allocUnsafe(256 * 1024), n = fs.readSync(fd, chunk);
            if (!n) eof = true;
            else buffer = Buffer.concat([buffer, chunk.subarray(0,n)]);
          }
          while (buffer.length) {
            const size = frameLength(buffer);
            if (size === null || size > buffer.length) break;
            const frame = z.zstdDecompressSync(buffer.subarray(0,size),{maxOutputLength:32*1024*1024});
            buffer = buffer.subarray(size);
            const lines = (pending + frame.toString('utf8')).split('\n');
            pending = lines.pop();
            if (pending.length > 32*1024*1024) throw Error('oversized row');
            for (const line of lines) {
              if (!line) continue;
              const r = JSON.parse(line);
              if (r.type === 'session') session = r.id;
              if (r.type === 'request/context' || r.type === 'model/selection') model = typeof r.data?.model === 'string' ? r.data.model : null;
              if (session && r.type === 'assistant/message' && Number.isSafeInteger(r.seq) && Number.isSafeInteger(r.data?.usage?.totalTokens))
                console.log(JSON.stringify([session,r.seq,r.time,r.data.usage.totalTokens,model ?? null]));
            }
          }
          if (buffer.length > 32*1024*1024) throw Error('oversized frame');
          if (eof) break; // a recorder can still be appending the final frame
        }
        // RFC 8878 frame and block headers. Decode complete frames independently:
        // Node's zstd stream ends at the first frame in a concatenated session.
        function frameLength(b) {
          if (b.length < 5) return null;
          if (b.readUInt32LE(0) !== 0xfd2fb528) throw Error('invalid frame');
          const flags = b[4], single = (flags & 32) !== 0;
          const content = [single ? 1 : 0,2,4,8][flags >>> 6];
          let pos = 5 + (single ? 0 : 1) + [0,1,2,4][flags & 3] + content;
          for (;;) {
            if (pos + 3 > b.length) return null;
            const block = b.readUIntLE(pos,3), type = (block >>> 1) & 3;
            if (type === 3) throw Error('invalid block');
            pos += 3 + (type === 1 ? 1 : block >>> 3);
            if (block & 1) return pos + ((flags & 4) ? 4 : 0);
          }
        }
        """#
        guard let data = BoundedStatusLineCommand.execute(node, arguments: ["-e",script,file.path],
            timeoutSeconds: 45, maximumOutputBytes: 32 * 1024 * 1024, environmentOverrides: ["NODE_OPTIONS":"","NODE_PATH":""]) else { return false }
        for line in data.split(separator: 10) {
            guard let values = (try? JSONSerialization.jsonObject(with: Data(line))) as? [Any], values.count == 5,
                  let id = values[0] as? String, let seq = Self.number(values[1]), let date = Self.date(values[2]), let count = Self.number(values[3]) else { continue }
            publish(.init(id: id + ":" + String(seq), date: date, count: count, model: values[4] as? String))
        }
        return true
    }
}
