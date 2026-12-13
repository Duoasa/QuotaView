import Foundation
import SQLite3
import XCTest
@testable import QuotaView
@testable import QuotaViewCore

final class AgentTokenHistoryTests: XCTestCase {
    private let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var database: URL { base.appendingPathComponent("app/archive.sqlite") }
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: base.path) { try FileManager.default.removeItem(at: base) }
    }

    private func file(_ name: String, _ text: String) throws -> URL {
        let url = base.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    func testLocalFormatsRestoreAfterSourceLossAndRespectModelPrices() async throws {
        let fixtures: [(IslandAgentProvider, String, String, Int64, Double?)] = [
            (.kimiCode, ".kimi-code/sessions/s/wire.jsonl",
             #"{"type":"usage.record","time":1760000000000,"model":"moonshot-cn/kimi-k3","usage":{"inputOther":7,"output":4,"inputCacheRead":2,"inputCacheCreation":1}}"#, 14, 9),
            (.geminiCLI, ".gemini/tmp/p/chats/session-1.jsonl",
             #"{"id":"a","type":"gemini","model":"gemini-4-neon","timestamp":"2025-10-09T10:00:00Z"}"# + "\n" + #"{"$patch":{"updates":[{"id":"a","tokens":{"total":11}}]}}"#, 11, 9),
            (.dsh, ".dsh/sessions/a/session.v4.jsonl",
             #"{"type":"session","id":"s"}"# + "\n" + #"{"type":"assistant/message","seq":7,"time":1760000000000,"data":{"usage":{"totalTokens":15}}}"#, 15, 1.695),
            (.openCode, ".local/share/opencode/storage/message/s/msg_1.json",
             #"{"id":"msg_1","role":"assistant","modelID":"gpt-5.4","time":{"created":1760000000000},"tokens":{"input":1,"output":2,"reasoning":3,"cache":{"read":4,"write":5}}}"#, 15, 8.75),
            (.devinDesktop, ".local/share/devin/cli/sessions/session1/log.jsonl",
             #"{"kind":"node","node":{"id":1,"message":{"role":"assistant","metadata":{"request_id":"r","created_at":1760000000,"generation_model":"swe-2-high","metrics":{"input_tokens":20,"output_tokens":3}}}}}"#, 23, 9),
            (.copilotCLI, ".copilot/session-state/s/events.jsonl",
             #"{"id":"1","type":"assistant.usage","timestamp":"2025-10-09T10:00:00Z","data":{"model":"gpt-5.4","providerCallId":"same","inputTokens":4,"outputTokens":2}}"# + "\n" +
             #"{"id":"2","type":"assistant.usage","timestamp":"2025-10-09T10:00:01Z","data":{"model":"gpt-5.4","providerCallId":"same","inputTokens":4,"outputTokens":2}}"#, 6, 8.75)
        ]
        let store = AgentTokenHistory(url: database, home: base, environment: [:])
        for (provider, path, content, count, rate) in fixtures {
            let source = try file(path, content + "\n")
            let first = await store.scan(provider)
            XCTAssertEqual(first.map(\.tokens), [count], provider.rawValue)
            if let rate { XCTAssertEqual(first.first?.estimatedCost ?? -1, Double(count) * rate / 1_000_000, accuracy: 1e-10, provider.rawValue) }
            let repeatRead = await store.scan(provider)
            XCTAssertEqual(repeatRead, first)
            try FileManager.default.removeItem(at: source)
            let afterRestart = await AgentTokenHistory(url: database, home: base, environment: [:]).scan(provider)
            XCTAssertEqual(afterRestart, first)
        }
    }

    func testDSHConcatenatedFramesAndUnfinishedTail() async throws {
        let systemHome = FileManager.default.homeDirectoryForCurrentUser
        let node = [systemHome.appendingPathComponent(".local/bin/node").path,"/opt/homebrew/bin/node","/usr/local/bin/node"]
            .first(where: FileManager.default.isExecutableFile(atPath:))
        guard let node else { throw XCTSkip("DSH zstd playback requires its Node runtime") }
        func frame(_ content: String) -> Data {
            // Single-segment zstd frame using only uncompressed blocks.
            let data = Data(content.utf8)
            var bytes = Data([0x28,0xb5,0x2f,0xfd,0xa0])
            var size = UInt32(data.count).littleEndian
            withUnsafeBytes(of: &size) { bytes.append(contentsOf: $0) }
            var index = 0
            while index < data.count {
                let n = min(64 * 1024,data.count - index)
                let header = (n << 3) | (index + n == data.count ? 1 : 0)
                for shift in [0,8,16] { bytes.append(UInt8(truncatingIfNeeded: header >> shift)) }
                bytes.append(data[index..<index+n]); index += n
            }
            return bytes
        }
        let url = try file(".dsh/sessions/s/session.v4.jsonl.zstd","")
        let large = String(decoding: try JSONSerialization.data(withJSONObject: ["type":"session","id":"fixture","padding":String(repeating: "q",count: 300_000)]), as: UTF8.self) + "\n"
        let record = #"{"type":"assistant/message","seq":9,"time":1760000000,"data":{"usage":{"totalTokens":100}}}"# + "\n"
        let model = #"{"type":"request/context","data":{"model":"deepseek-v4-flash"}}"# + "\n"
        try (frame(large) + frame(model) + frame(record) + Data([0x28,0xb5])).write(to: url)
        let store = AgentTokenHistory(url: database, home: base, environment: ["PATH":URL(fileURLWithPath:node).deletingLastPathComponent().path])
        let days = await store.scan(.dsh)
        XCTAssertEqual(days.map(\.tokens),[100])
        XCTAssertEqual(days.first?.estimatedCost ?? -1, 0.000075, accuracy: 1e-10)
    }

    func testAdditionalAgentsReadReportedUsageAndDeduplicate() async throws {
        let store = AgentTokenHistory(url: database, home: base, environment: [:])
        let pi = #"{"type":"message","id":"one","timestamp":"2026-01-12T00:00:00Z","message":{"role":"assistant","usage":{"totalTokens":17,"cost":{"total":0.03}}}}"#
        _ = try file(".pi/agent/sessions/project/fixture.jsonl", [#"{"type":"session","id":"session"}"#,pi,pi,""].joined(separator:"\n"))
        let work = #"{"type":"function_call","timestamp":1760000000000,"providerData":{"messageId":"only"},"message":{"usage":{"total_tokens":32}}}"#
        _ = try file(".workbuddy-ai/projects/project/fixture.jsonl", work+"\n"+work+"\n")
        let dbURL = try file(".zcode/cli/db/db.sqlite", "")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE model_usage(id,completed_at,started_at,model_id,provider_total_tokens,computed_total_tokens,status);
            INSERT INTO model_usage VALUES ('complete',1760000000000,1760000000000,'foo',31,99,'completed'),
                ('pending',NULL,1760000000000,'foo',33,33,'running');
            """,nil,nil,nil), SQLITE_OK)
        sqlite3_close(db)
        let qoder = #"{"type":"assistant","sessionId":"s1","timestamp":1760000000000,"message":{"id":"m1","usage":{"input_tokens":2,"output_tokens":3,"cache_read_input_tokens":6}}}"#
        _ = try file(".qoder/projects/project/transcript/session.jsonl", qoder+"\n"+qoder+"\n")
        _ = try file(".qoder-cn/projects/cn/session.jsonl", #"{"type":"assistant","sessionId":"s1","timestamp":1760000000000,"message":{"id":"m1","usage":{"credits":15,"input_tokens":0,"output_tokens":0}}}"#+"\n")
        for (agent,total) in [(IslandAgentProvider.pi,17),(.workBuddy,32),(.zCode,31),(.qoder,11)] {
            let once = await store.scan(agent)
            let twice = await store.scan(agent)
            XCTAssertEqual(once.map(\.tokens), [Int64(total)], agent.rawValue)
            XCTAssertEqual(twice.map(\.tokens), once.map(\.tokens))
        }
    }

    func testWorkBuddyRejectsOldAndDeletedSessions() throws {
        let now = Date()
        let ms = Int64(now.timeIntervalSince1970 * 1000)
        let database = try file(".workbuddy-ai/workbuddy.db", "")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path,&db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE sessions(id,custom_title,title,status,created_at,last_activity_at,updated_at,deleted_at,model,thought_level);
            INSERT INTO sessions VALUES ('\(UUID())',NULL,'test','running',\(ms),\(ms),\(ms),NULL,'model','high'),
              ('\(UUID())',NULL,'old','running',1,1,1,NULL,'old',''),
              ('\(UUID())',NULL,'deleted','running',\(ms),\(ms),\(ms),1,'old','');
            """,nil,nil,nil), SQLITE_OK)
        sqlite3_close(db)
        let rows = try DesktopTaskReader.workBuddy(database: database, launched: now.addingTimeInterval(-10), now: now).rows
        XCTAssertEqual(rows.map(\.phase), [.running])
        XCTAssertEqual(rows.first?.executionModel, DesktopAgentModel("model","high"))
        XCTAssertTrue(try DesktopTaskReader.workBuddy(database: database, launched: now.addingTimeInterval(1)).rows.isEmpty)
    }

    func testQoderEditionsShareHistoryWithoutDoubleCountingCachesOrCredits() async throws {
        let store = AgentTokenHistory(url: database, home: base, environment: [:])
        for edition in ["Qoder", "QoderCN"] {
            let path = try file("Library/Application Support/" + edition + "/SharedClientCache/cache/db/local.db", "")
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(path.path, &db), SQLITE_OK)
            XCTAssertEqual(sqlite3_exec(db, """
                CREATE TABLE chat_message(id,session_id,role,token_info,model_info,gmt_create);
                INSERT INTO chat_message VALUES
                    ('one','s','assistant','{"prompt_tokens":12,"cached_tokens":8,"completion_tokens":5}','{"model_key":"auto"}',1760000000000),
                    ('two','s','assistant','{"credits":9}',NULL,1760000000000),
                    ('three','s','user','{"prompt_tokens":12,"completion_tokens":5}',NULL,1760000000000),
                    ('four','s','assistant','invalid',NULL,1760000000000);
                """,nil,nil,nil), SQLITE_OK)
            sqlite3_close(db)
        }
        let row = #"{"type":"assistant","sessionId":"s","timestamp":1760000000000,"message":{"id":"one","usage":{"input_tokens":12,"output_tokens":5}}}"#
        _ = try file(".qoder-cn/projects/project/subagents/session.jsonl", row+"\n")
        let samples = await store.scan(.qoder)
        XCTAssertEqual(samples.map(\.tokens), [34])
    }

    func testT3TurnUsageAndOpenCodeMigratedRowsCountOnce() async throws {
        func sqlite(_ name: String, _ schema: String) throws {
            let url = try file(name,"")
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            XCTAssertEqual(sqlite3_open(url.path,&db), SQLITE_OK)
            XCTAssertEqual(sqlite3_exec(db,schema,nil,nil,nil), SQLITE_OK)
        }
        try sqlite(".t3/userdata/statev2.sqlite","""
        CREATE TABLE orchestration_v2_projection_provider_turns(provider_turn_id,provider_thread_id,completed_at,payload_json);
        CREATE TABLE orchestration_v2_projection_provider_threads(provider_thread_id,provider);
        INSERT INTO orchestration_v2_projection_provider_threads VALUES('a','codex'),('b','pi');
        INSERT INTO orchestration_v2_projection_provider_turns VALUES
        ('1','a',1760000000,'{"model":"gpt-6.2-sol","turnTokenUsage":{"usageStatus":"complete","usageScope":"main_agent","inputTokens":10,"outputTokens":5}}'),
        ('2','b',1760000000,'{"model":"gemini-4-neon","turnTokenUsage":{"usageStatus":"complete","usageScope":"main_agent","inputTokens":20,"outputTokens":5}}'),
        ('3','b',1760000000,'{"tokenUsage":{"usedTokens":999,"maxTokens":9999}}');
        """)
        try sqlite(".local/share/opencode/opencode.db","""
        CREATE TABLE message(id,time_created,data);
        CREATE TABLE session_message(id,time_created,type,data);
        INSERT INTO message VALUES('shared',1760000000000,'{"role":"assistant","tokens":{"total":8}}');
        INSERT INTO session_message VALUES('shared',1760000000000,'assistant','{"tokens":{"total":8}}'),
          ('new',1760000000000,'assistant','{"tokens":{"total":2}}');
        """)
        let store = AgentTokenHistory(url: database, home: base, environment: [:])
        let t3 = await store.scan(.t3Code)
        XCTAssertEqual(t3.map(\.tokens), [40])
        XCTAssertEqual(t3.first?.estimatedCost ?? -1, (15 * 6 + 25 * 9)/1_000_000.0, accuracy: 1e-10)
        let openCode = await store.scan(.openCode)
        XCTAssertEqual(openCode.map(\.tokens), [10])
    }

    func testClaudeAndAntigravityRetainArchivedSessionsWhenAnotherSessionArrives() async throws {
        func claudeRow(_ id: String, _ count: Int) -> String {
            #"{"type":"assistant","timestamp":"2025-10-09T12:00:00Z","message":{"id":"\#(id)","model":"claude-sonnet-5","usage":{"input_tokens":\#(count)}}}"# + "\n"
        }
        let projects = base.appendingPathComponent("projects"), archive = base.appendingPathComponent("claude.sqlite")
        let original = try file("projects/a.jsonl", claudeRow("one",10))
        let scanner = ClaudeCodeUsageScanner(projectsURL: projects, archiveURL: archive)
        let a = await scanner.scan(); XCTAssertEqual(a.lifetimeTokens,10)
        try FileManager.default.removeItem(at: original)
        _ = try file("projects/b.jsonl",claudeRow("two",5))
        let fresh = ClaudeCodeUsageScanner(projectsURL: projects, archiveURL: archive)
        let cold = await fresh.savedUsage(); XCTAssertEqual(cold?.lifetimeTokens,10)
        let b = await fresh.scan(); XCTAssertEqual(b.lifetimeTokens,15)

        let folder = "antigravity/brain/" + UUID().uuidString + "/.system_generated/logs/transcript_full.jsonl"
        let record = #"{"type":"PLANNER_RESPONSE","status":"DONE","step_index":1,"input_tokens":5,"output_tokens":1,"created_at":"2025-10-09T12:00:00Z"}"# + "\n"
        let old = try file(folder,record)
        let archiveDir = base.appendingPathComponent("agy-archive")
        let ag = AntigravityUsageScanner(archiveURL: archiveDir)
        let originalUsage = await ag.scan(root: base); XCTAssertEqual(originalUsage.total,6)
        try FileManager.default.removeItem(at: old)
        let restarted = AntigravityUsageScanner(archiveURL: archiveDir)
        let saved = await restarted.savedUsage(root: base); XCTAssertEqual(saved.total,6)
        _ = try file("antigravity/brain/" + UUID().uuidString + "/.system_generated/logs/transcript_full.jsonl",record)
        let grown = await restarted.scan(root: base); XCTAssertEqual(grown.total,12)
    }
}
