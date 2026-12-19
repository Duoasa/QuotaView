import CryptoKit
import Darwin
import Foundation
import SQLite3
import XCTest
@testable import QuotaView
@testable import QuotaViewCore
@testable import QuotaViewActivityHookSupport

final class ClaudeCodeSupportTests: XCTestCase {
    private var temporary: URL!

    override func setUpWithError() throws {
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("qv-claude-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporary)
    }

    private func makeBridgeSocketURL() throws -> URL {
        let directory = URL(fileURLWithPath: "/private/tmp/qv-cc-" + String(UUID().uuidString.prefix(12)), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("hook.sock")
    }

    private func line(_ object: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }

    func testMissingProjectRootAndAppendAfterEnumeration() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let scanner = ClaudeCodeUsageScanner(projectsURL: root)
        let empty = await scanner.scan()
        XCTAssertTrue(empty.complete)
        XCTAssertTrue(empty.days.isEmpty)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("active.jsonl")
        try Data("one\n".utf8).write(to: file)
        let first = try XCTUnwrap(LocalLogFileStamp(file, owned: true))
        let writer = try FileHandle(forWritingTo: file)
        defer { try? writer.close() }
        try writer.seekToEnd()
        try writer.write(contentsOf: Data("two\n".utf8))
        var tail = ClaudeCodeTranscriptTail(path: file.path)
        var rows: [String] = []
        XCTAssertEqual(tail.read(maximumBytes: 100, expected: first) { rows.append(String(decoding: $0, as: UTF8.self)) }, 4)
        XCTAssertEqual(rows, ["one"])
        let next = try XCTUnwrap(LocalLogFileStamp(file, owned: true))
        XCTAssertEqual(tail.read(maximumBytes: 100, expected: next) { rows.append(String(decoding: $0, as: UTF8.self)) }, 4)
        XCTAssertEqual(rows, ["one", "two"])
    }

    // MARK: Pricing

    func testPricingRecognizesFamiliesVersionsAndUnknownModels() {
        XCTAssertEqual(ClaudeCodePricing.rates(for: "claude-opus-5-5-20260101")?.input, 4)
        XCTAssertEqual(ClaudeCodePricing.rates(for: "claude-opus-5")?.output, 25)
        XCTAssertEqual(ClaudeCodePricing.rates(for: "claude-opus-4-5-20251101")?.cacheRead, 0.5)
        XCTAssertEqual(ClaudeCodePricing.rates(for: "claude-opus-4-1-20250805")?.input, 15)
        XCTAssertEqual(ClaudeCodePricing.rates(for: "claude-sonnet-4-20250514")?.input, 3)
        XCTAssertEqual(ClaudeCodePricing.rates(for: "us.anthropic.claude-sonnet-5-5-v1:0")?.input, 2)
        XCTAssertEqual(ClaudeCodePricing.rates(for: "claude-3-5-haiku-20241022")?.input, 0.8)
        XCTAssertEqual(ClaudeCodePricing.rates(for: "claude-haiku-4-5")?.cacheWrite1h, 2)
        XCTAssertEqual(ClaudeCodePricing.rates(for: "claude-fable-5-1")?.cacheRead, 0.25)
        XCTAssertEqual(ClaudeCodePricing.rates(for: "claude-fable-5")?.cacheRead, 1.0)
        XCTAssertNil(ClaudeCodePricing.rates(for: "claude-3-haiku-20240307"))
        XCTAssertNil(ClaudeCodePricing.rates(for: "gpt-5"))
        XCTAssertEqual(ClaudeCodePricing.displayName(for: "claude-opus-5-5-20260101"), "Opus 5.5")
        XCTAssertEqual(ClaudeCodePricing.displayName(for: "custom-model"), "custom-model")
        let usage = ClaudeCodeTokenUsage(input: 1_000_000, output: 1_000_000, cacheWrite5m: 1_000_000, cacheWrite1h: 1_000_000, cacheRead: 1_000_000)
        XCTAssertEqual(ClaudeCodePricing.cost(model: "claude-sonnet-5", usage: usage)!, 2 + 10 + 2.5 + 4 + 0.2, accuracy: 0.0001)
    }

    func testTokenUsageSplitsCacheWritesAndRejectsNegativeCounters() throws {
        let split = try XCTUnwrap(ClaudeCodeTokenUsage(usage: [
            "input_tokens": 10, "output_tokens": 5, "cache_creation_input_tokens": 30, "cache_read_input_tokens": 7,
            "cache_creation": ["ephemeral_5m_input_tokens": 10, "ephemeral_1h_input_tokens": 20]
        ]))
        XCTAssertEqual(split, ClaudeCodeTokenUsage(input: 10, output: 5, cacheWrite5m: 10, cacheWrite1h: 20, cacheRead: 7))
        XCTAssertEqual(split.total, 52)
        XCTAssertEqual(ClaudeCodeTokenUsage(usage: ["input_tokens": 1, "cache_creation_input_tokens": 4])?.cacheWrite5m, 4)
        XCTAssertNil(ClaudeCodeTokenUsage(usage: ["input_tokens": -1]))
    }

    // MARK: Transcript

    func testTranscriptDecoderProjectsPublicRecordsOnly() {
        XCTAssertEqual(ClaudeCodeTranscriptDecoder.records(line(["type": "custom-title", "customTitle": "Fix login"])), [.customTitle("Fix login")])
        XCTAssertEqual(ClaudeCodeTranscriptDecoder.records(line(["type": "user", "message": ["role": "user", "content": "Add tests"]])),
                       [.userPrompt("Add tests")])
        XCTAssertEqual(ClaudeCodeTranscriptDecoder.records(line(["type": "user", "message": ["role": "user", "content": "[Request interrupted by user]"]])),
                       [.interrupted])
        XCTAssertEqual(ClaudeCodeTranscriptDecoder.records(line(["type": "user", "isMeta": true, "message": ["role": "user", "content": "meta"]])), [])
        XCTAssertEqual(ClaudeCodeTranscriptDecoder.records(line(["type": "user", "message": ["role": "user", "content": "<command-name>/model</command-name>"]])), [])
        XCTAssertEqual(ClaudeCodeTranscriptDecoder.records(line(["type": "user", "isSidechain": true, "message": ["role": "user", "content": "child"]])), [])
        XCTAssertEqual(ClaudeCodeTranscriptDecoder.records(line(["type": "user", "message": ["role": "user", "content": [
            ["type": "tool_result", "tool_use_id": "toolu_1", "content": [["type": "text", "text": "ok"]], "is_error": false]
        ]]])), [.toolResult(toolUseID: "toolu_1", text: "ok", isError: false)])

        let assistant = ClaudeCodeTranscriptDecoder.records(line([
            "type": "assistant", "uuid": "line-1", "requestId": "req_1",
            "message": ["id": "msg_1", "model": "claude-opus-5-5", "content": [
                ["type": "thinking", "thinking": "private"],
                ["type": "text", "text": "Running tests"],
                ["type": "tool_use", "id": "toolu_2", "name": "Bash", "input": ["command": "swift test"]]
            ], "usage": ["input_tokens": 3, "output_tokens": 4]]
        ]))
        XCTAssertEqual(assistant.count, 3)
        XCTAssertEqual(assistant[0], .assistantText(messageID: "line-1", text: "Running tests"))
        XCTAssertEqual(assistant[1], .toolUse(id: "toolu_2", name: "Bash", input: #"{"command":"swift test"}"#))
        guard case let .usage(key, model, usage, _) = assistant[2] else { return XCTFail("missing usage") }
        XCTAssertEqual(key, "msg_1:req_1"); XCTAssertEqual(model, "claude-opus-5-5"); XCTAssertEqual(usage.total, 7)
        XCTAssertFalse(assistant.contains { if case .assistantText(_, let text) = $0 { return text.contains("private") }; return false })
    }

    func testTranscriptTailReadsAppendedCompleteLinesAndRestartsAfterTruncation() throws {
        let url = temporary.appendingPathComponent("t.jsonl")
        try Data("{\"a\":1}\n{\"b\":".utf8).write(to: url)
        var tail = ClaudeCodeTranscriptTail(path: url.path)
        XCTAssertEqual(tail.readLines().map { String(decoding: $0, as: UTF8.self) }, [#"{"a":1}"#])
        let handle = try FileHandle(forWritingTo: url); try handle.seekToEnd(); try handle.write(contentsOf: Data("2}\n".utf8)); try handle.close()
        XCTAssertEqual(tail.readLines().map { String(decoding: $0, as: UTF8.self) }, [#"{"b":2}"#])
        XCTAssertEqual(tail.readLines(), [])
        try Data("{\"c\":3}\n".utf8).write(to: url)
        XCTAssertEqual(tail.readLines().map { String(decoding: $0, as: UTF8.self) }, [#"{"c":3}"#])
    }

    // MARK: Usage

    func testUsageProjectionKeepsEscapedKeysAndAlternateJSONEncodings() throws {
        let note = String(repeating: "ordinary tool output ", count: 45)
        let body = #"{"type":"assistant","uuid":"id","message":{"model":"claude-sonnet-5","padding":"PAD","KEY":{"input_tokens":2,"output_tokens":3}}}"#
            .replacingOccurrences(of: "PAD", with: note)
        for key in ["usage", #"\u0075sage"#, #"us\u0061ge"#, #"usag\u0065"#, #"\u0075\u0073\u0061\u0067\u0065"#] {
            let record = body.replacingOccurrences(of: "KEY", with: key)
            for encoding: String.Encoding in [.utf8, .utf16LittleEndian, .utf16BigEndian, .utf32LittleEndian, .utf32BigEndian] {
                let data = try XCTUnwrap(record.data(using: encoding))
                XCTAssertEqual(ClaudeCodeTranscriptDecoder.usageRecord(data),
                    .usage(key: "id:", model: "claude-sonnet-5", usage: .init(input: 2, output: 3), timestamp: nil))
            }
        }
        let invalid = body.replacingOccurrences(of: "KEY", with: #"us\u0061ge"#)
            .replacingOccurrences(of: #""input_tokens":2"#, with: #""input_tokens":-1"#)
        XCTAssertEqual(ClaudeCodeTranscriptDecoder.usageRecord(Data(invalid.utf8)), .invalidUsage)
        let unrelated = line(["type":"user", "message":["content":note + #" "usage": {"input_tokens":99}"#]])
        XCTAssertNil(ClaudeCodeTranscriptDecoder.usageRecord(unrelated))
    }

    func testUsageScanPreservesFirstResponseAcrossParallelBatchesAndPartialReads() async throws {
        let url = temporary.appendingPathComponent("history.jsonl")
        let padding = String(repeating: "x", count: 180)
        var data = Data()
        for index in 0..<1800 {
            // The first portion owns each ID. Copies later in the file carry different counters.
            let id = index % 600, tokens = index < 600 ? 2 : 99
            data.append(Data(#"{"type":"assistant","timestamp":"2026-11-04T12:00:00Z","message":{"id":"m-\#(id)","model":"claude-sonnet-5","padding":"\#(padding)","usage":{"input_tokens":\#(tokens)}}}"#.utf8))
            data.append(10)
        }
        try data.write(to: url)
        for budget in [200_000, data.count + 1] {
            let scanner = ClaudeCodeUsageScanner(projectsURL: temporary, readBudgetBytes: budget)
            var summary = await scanner.scan()
            for _ in 0..<(1 + data.count / budget) where !summary.complete {
                summary = await scanner.scan()
            }
            XCTAssertTrue(summary.complete)
            XCTAssertEqual(summary.lifetimeTokens, 1200)
            XCTAssertEqual(summary.days.count, 1)
            XCTAssertEqual(try XCTUnwrap(summary.days.first?.estimatedCost), 0.0024, accuracy: 1e-10)
        }
    }

    func testUsageScannerDeduplicatesStreamedResponsesAndMarksUnpricedDays() async throws {
        let project = temporary.appendingPathComponent("projects/demo", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        func assistant(_ id: String, model: String, at timestamp: String, tokens: Int) -> String {
            String(decoding: line(["type": "assistant", "requestId": "r-" + id, "timestamp": timestamp,
                "message": ["id": id, "model": model, "content": [], "usage": ["input_tokens": tokens, "output_tokens": 0]]]), as: UTF8.self)
        }
        let first = [assistant("m1", model: "claude-sonnet-5", at: "2026-10-01T10:00:00Z", tokens: 1_000_000),
                     assistant("m1", model: "claude-sonnet-5", at: "2026-10-01T10:00:01Z", tokens: 1_000_000),
                     assistant("m2", model: "mystery-model", at: "2026-10-02T10:00:00Z", tokens: 5)].joined(separator: "\n") + "\n"
        try Data(first.utf8).write(to: project.appendingPathComponent("a.jsonl"))
        // A resumed session copies an earlier response into another file.
        try Data((assistant("m1", model: "claude-sonnet-5", at: "2026-10-01T10:00:00Z", tokens: 1_000_000) + "\n").utf8)
            .write(to: project.appendingPathComponent("b.jsonl"))
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let scanner = ClaudeCodeUsageScanner(projectsURL: temporary.appendingPathComponent("projects"))
        let summary = await scanner.scan()
        XCTAssertEqual(summary.lifetimeTokens, 1_000_005)
        XCTAssertTrue(summary.complete)
        XCTAssertEqual(summary.days.count, 2)
        XCTAssertEqual(summary.days.first?.estimatedCost ?? -1, 2, accuracy: 0.0001)
        XCTAssertNil(summary.days.last?.estimatedCost)
        for day in summary.days { XCTAssertEqual(utc.startOfDay(for: day.date), day.date) }

        let handle = try FileHandle(forWritingTo: project.appendingPathComponent("b.jsonl")); try handle.seekToEnd()
        try handle.write(contentsOf: Data((assistant("m3", model: "claude-sonnet-5", at: "2026-10-01T11:00:00Z", tokens: 10) + "\n").utf8))
        try handle.close()
        let incremental = await scanner.scan()
        XCTAssertEqual(incremental.lifetimeTokens, 1_000_015)
    }

    func testDailyCostPricesCacheTokensAtTheirOwnRatesAndCorrectsTheArchive() async throws {
        let project = temporary.appendingPathComponent("projects/demo", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let usage: [String: Any] = ["input_tokens": 1_000_000, "output_tokens": 1_000_000, "cache_read_input_tokens": 8_000_000,
                                    "cache_creation_input_tokens": 2_000_000,
                                    "cache_creation": ["ephemeral_5m_input_tokens": 1_000_000, "ephemeral_1h_input_tokens": 1_000_000]]
        try (line(["type": "assistant", "requestId": "r1", "timestamp": "2026-10-01T10:00:00Z",
                   "message": ["id": "m1", "model": "claude-sonnet-5", "usage": usage]]) + Data([10]))
            .write(to: project.appendingPathComponent("a.jsonl"))
        let plain = await ClaudeCodeUsageScanner(projectsURL: temporary.appendingPathComponent("projects")).scan()
        let expected = 2 + 10 + 2.5 + 4 + 8 * 0.2
        XCTAssertEqual(plain.lifetimeTokens, 12_000_000)
        XCTAssertEqual(try XCTUnwrap(plain.days.first?.estimatedCost), expected, accuracy: 1e-9)

        let day = Int64(plain.days[0].date.timeIntervalSince1970)
        let key = Data(SHA256.hash(data: Data("m1:r1".utf8))).base64EncodedString()
        // A row saved by the earlier estimate priced all 12M tokens at the input/output mean.
        let archive = temporary.appendingPathComponent("archive.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(archive.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE usage(id TEXT PRIMARY KEY,day INTEGER,tokens INTEGER,cost REAL) WITHOUT ROWID;"
            + "INSERT INTO usage VALUES('\(key)',\(day),12000000,72.0)", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let archived = await ClaudeCodeUsageScanner(projectsURL: temporary.appendingPathComponent("projects"), archiveURL: archive).scan()
        XCTAssertEqual(archived.lifetimeTokens, 12_000_000)
        XCTAssertEqual(try XCTUnwrap(archived.days.first?.estimatedCost), expected, accuracy: 1e-9)
    }

    func testIncrementalUsageTracksCopiesRewritesAndRemoval() async throws {
        func response(_ id: String, _ tokens: Int, model: String = "claude-sonnet-5") -> Data {
            line(["type": "assistant", "timestamp": "2026-10-12T09:01:05.123Z",
                  "message": ["id": id, "model": model, "usage": ["input_tokens": tokens]]]) + Data([10])
        }
        let a = temporary.appendingPathComponent("a.jsonl"), b = temporary.appendingPathComponent("b.jsonl")
        let scanner = ClaudeCodeUsageScanner(projectsURL: temporary, readBudgetBytes: 150)
        func settled() async -> ClaudeCodeUsageSummary {
            var result = await scanner.scan()
            for _ in 0..<10 where !result.complete { result = await scanner.scan() }
            return result
        }
        try (response("one", 5) + response("two", 7)).write(to: b)
        let partial = await scanner.scan()
        XCTAssertFalse(partial.complete)
        let original = await settled()
        XCTAssertEqual(original.lifetimeTokens, 12)

        // A resumed session copies an ID. Removing its source restores the surviving copy.
        try response("one", 9).write(to: a)
        let copied = await settled()
        XCTAssertEqual(copied.lifetimeTokens, 16)
        try FileManager.default.removeItem(at: a)
        let removed = await settled()
        XCTAssertEqual(removed.lifetimeTokens, 12)

        let before = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: b.path)[.modificationDate] as? Date)
        let h = try FileHandle(forWritingTo: b)
        try h.write(contentsOf: response("one", 3) + response("two", 2))
        try h.close()
        try FileManager.default.setAttributes([.modificationDate: before], ofItemAtPath: b.path)
        let rewritten = await settled()
        XCTAssertEqual(rewritten.lifetimeTokens, 5)

        try (response("new", 4) + response("end", 7)).write(to: b, options: .atomic)
        let rotated = await settled()
        XCTAssertEqual(rotated.lifetimeTokens, 11)
        try response("new", 2, model: "unknown").write(to: b, options: .atomic)
        let unpriced = await settled()
        XCTAssertEqual(unpriced.lifetimeTokens, 2)
        XCTAssertNil(unpriced.days.first?.estimatedCost)
        try Data().write(to: b)
        let empty = await settled()
        XCTAssertEqual(empty.days, [])
        XCTAssertEqual(empty.lifetimeTokens, 0)
    }

    func testUsageDayLabelsMatchCalendarAcrossLocalMidnightAndSkippedDates() throws {
        let anchors = ["2011-12-30T10:00:00Z", "2026-11-01T06:00:00Z", "2019-04-30T15:00:00Z"]
        for zone in ["Pacific/Apia", "America/New_York", "Asia/Tokyo"] {
            for identifier: Calendar.Identifier in [.gregorian, .japanese] {
                var calendar = Calendar(identifier: identifier)
                calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
                var labels = LocalUsageDayLabels(calendar: calendar)
                for stamp in anchors {
                    let anchor = try XCTUnwrap(ISO8601DateFormatter().date(from: stamp))
                    for hours in [-12, 12, 36, -12] {
                        let date = anchor.addingTimeInterval(Double(hours * 3600))
                        XCTAssertEqual(labels.day(for: date), ClaudeCodeUsageScanner.localDay(date, calendar: calendar))
                        let span = try XCTUnwrap(calendar.dateInterval(of: .day, for: date))
                        for edge in [span.start.timeIntervalSinceReferenceDate, span.end.timeIntervalSinceReferenceDate] {
                            for seconds in [edge.nextDown, edge, edge.nextUp] {
                                let boundary = Date(timeIntervalSinceReferenceDate: seconds)
                                XCTAssertEqual(labels.day(for: boundary), ClaudeCodeUsageScanner.localDay(boundary, calendar: calendar))
                            }
                        }
                    }
                }
            }
        }
    }

    func testLogLinesRecoverAfterOversizeForEveryChunkBoundary() {
        let input = Data("ab\n12345\nabcd\n\nx\n".utf8)
        for chunk in 1...input.count {
            var lines = LocalLogLines(limit: 4)
            var result: [String] = []
            for start in stride(from: 0, to: input.count, by: chunk) {
                lines.consume(input[start..<min(input.count, start + chunk)]) { result.append(String(decoding: $0, as: UTF8.self)) }
            }
            XCTAssertEqual(result, ["ab", "abcd", "x"])
        }
    }

    func testLogTimesAgreeWithExistingFormatterForFractionalAndAlternateForms() {
        let sec = ISO8601DateFormatter(), ms = ISO8601DateFormatter()
        ms.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for value in ["2026-10-12T00:01:59Z", "2024-02-29T23:59:59.001Z", "2026-01-01T00:00:00.998Z",
                      "2026-10-12T16:01:02.123456Z", "2026-10-12T09:01:01+08:00", "2026-10-12T12:60:00.100Z", "invalid"] {
            XCTAssertEqual(LocalLogTimestamp.date(value), ms.date(from: value) ?? sec.date(from: value), value)
        }
    }

    func testRateLimitSnapshotDecodesWindowsAndResetTimes() throws {
        let data = line(["capturedAt": 1_791_000_000, "rate_limits": [
            "five_hour": ["used_percentage": 12.4, "resets_at": 1_791_003_600],
            "seven_day": ["used_percentage": 100, "resets_at": "2026-10-10T00:00:00Z"]
        ]])
        let limits = try XCTUnwrap(ClaudeCodeRateLimits.decode(snapshot: data))
        XCTAssertEqual(limits.fiveHour?.remainingPercent, 88)
        XCTAssertEqual(limits.fiveHour?.resetsAt, Date(timeIntervalSince1970: 1_791_003_600))
        XCTAssertEqual(limits.sevenDay?.remainingPercent, 0)
        XCTAssertNotNil(limits.sevenDay?.resetsAt)
        XCTAssertNil(ClaudeCodeRateLimits.decode(snapshot: line(["capturedAt": 1, "rate_limits": [:]])))

        let presentation = try XCTUnwrap(ClaudeCodeRuntime.presentation(rateLimits: limits, usage: nil, now: Date(timeIntervalSince1970: 1_791_000_000)))
        XCTAssertEqual(presentation.quotaState, .available)
        XCTAssertEqual(presentation.presentation.availability, .exhausted)
        XCTAssertEqual(presentation.presentation.quotaWindows.map(\.windowDurationMinutes), [300, 10_080])
        XCTAssertNil(presentation.presentation.sparkQuota)
        XCTAssertNil(presentation.presentation.availableResetCredits)
        XCTAssertNil(ClaudeCodeRuntime.presentation(rateLimits: nil, usage: nil))
    }

    func testDesktopSelectsEachWindowForTheMatchingOrganization() throws {
        let now = Date(timeIntervalSince1970: 100)
        let data = line(["version": 2, "samples": [
            ["org": "A", "t": 99_000, "u": ["fh": 0, "sd": NSNull()]],
            ["org": "B", "t": 100_000, "u": ["fh": 86, "sd": 99]],
            ["org": "A", "t": 98_000, "u": ["fh": 15, "sd": 100]],
            ["org": "A", "t": 100_000, "u": ["fh": true, "sd": -1]],
            ["org": "A", "t": 101_000, "u": ["fh": 99]]
        ]])
        let reports = ClaudeDesktopQuotaHistory.decode(data, organizationID: "a", now: now)
        let view = try XCTUnwrap(ClaudeCodeRuntime.presentation(rateLimits: nil, usage: nil, desktop: reports, now: now))
        XCTAssertEqual(view.fiveHour?.remainingPercent, 100)
        XCTAssertEqual(view.sevenDay?.remainingPercent, 0)
        XCTAssertEqual(view.fiveHourSampledAt, Date(timeIntervalSince1970: 99))
        XCTAssertEqual(view.sevenDaySampledAt, Date(timeIntervalSince1970: 98))
        XCTAssertNil(view.sevenDay?.resetsAt)
        XCTAssertTrue(ClaudeDesktopQuotaHistory.decode(data, organizationID: nil, now: now).isEmpty)
        XCTAssertTrue(ClaudeDesktopQuotaHistory.decode(data, organizationID: "C", now: now).isEmpty)
        XCTAssertTrue(ClaudeDesktopQuotaHistory.decode(Data("{".utf8), organizationID: nil, now: now).isEmpty)
    }

    func testDesktopSkipsAnotherSignedInAccountEvenInTheSameOrg() throws {
        let url = temporary.appendingPathComponent("plan-usage-history.json")
        let config = temporary.appendingPathComponent("config.json")
        try line(["lastKnownAccountUuid": "ACCOUNT-A"]).write(to: config)
        try line(["samples": [["org": "team", "t": 10_000, "u": ["fh": 0]]]]).write(to: url)
        XCTAssertTrue(ClaudeDesktopQuotaHistory.read(from: url, organizationID: "team", accountID: "account-b").isEmpty)
        XCTAssertEqual(ClaudeDesktopQuotaHistory.read(from: url, organizationID: "team", accountID: "account-a").first?.fiveHour?.remainingPercent, 100)
    }

    func testCachedQuotaRequiresTheCurrentlySignedInAccount() throws {
        for cachedID in [nil, "old", "current"] as [String?] {
            var cache: [String:Any] = ["fetchedAtMs": 9_900_000, "utilization": ["five_hour":["utilization": 32]]]
            cache["accountUuid"] = cachedID
            let profile = try XCTUnwrap(ClaudeCodeAccountProfile.decode(line([
                "oauthAccount":["accountUuid":"current","organizationUuid":"org"], "cachedUsageUtilization":cache])))
            XCTAssertEqual(profile.cachedRateLimits?.fiveHour?.remainingPercent, cachedID == "current" ? 68 : nil)
        }
    }

    func testDesktopPercentAndConfirmedResetMergeWithinTheSameWindow() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        let profile = try XCTUnwrap(ClaudeCodeAccountProfile.decode(line([
            "oauthAccount": ["organizationUuid": "org-a", "accountUuid": "user-a"],
            "cachedUsageUtilization": ["accountUuid": "user-a", "fetchedAtMs": 9_910_000, "utilization": [
                "five_hour": ["utilization": 12, "resets_at": 10_500], "seven_day": ["utilization": 56]
            ]]
        ])))
        let official = ClaudeCodeRateLimits(fiveHour: .init(usedPercent: 12, resetsAt: now.addingTimeInterval(500)),
                                            sevenDay: .init(usedPercent: 56, resetsAt: nil), capturedAt: now.addingTimeInterval(-90))
        let history = ClaudeDesktopQuotaHistory.decode(line(["samples": [
            ["org": "org-a", "t": 9_950_000, "u": ["fh": 23]]
        ]]), organizationID: profile.organizationID, now: now)
        let view = try XCTUnwrap(ClaudeCodeRuntime.presentation(rateLimits: official, usage: nil, profile: profile, desktop: history, now: now))
        XCTAssertEqual(view.fiveHour?.remainingPercent, 77)
        XCTAssertEqual(view.fiveHour?.resetsAt, now.addingTimeInterval(500))
        XCTAssertEqual(view.sevenDay?.remainingPercent, 44)
        let later = try XCTUnwrap(ClaudeCodeRuntime.presentation(rateLimits: official, usage: nil, profile: profile, desktop: history,
                                                                  now: now.addingTimeInterval(501)))
        XCTAssertNil(later.fiveHour)
        XCTAssertEqual(later.sevenDay?.remainingPercent, 44)
        let unscoped = try XCTUnwrap(ClaudeCodeRuntime.presentation(rateLimits: official, usage: nil, desktop: history, now: now))
        XCTAssertNil(unscoped.fiveHour?.resetsAt)
        XCTAssertNil(unscoped.sevenDay)
    }

    func testInvalidCLIValuesFallBackPerWindowAndNeverTurnIntoAQuota() throws {
        let now = Date(timeIntervalSince1970: 20_000)
        for invalid: Any in [true as Any, 120, -1] {
            let windows = ["five_hour": ["utilization": invalid], "seven_day": ["utilization": 0]]
            let snapshot = try XCTUnwrap(ClaudeCodeRateLimits.decode(snapshot: line(["capturedAt": 19_999, "rate_limits": windows])))
            XCTAssertNil(snapshot.fiveHour)
            XCTAssertEqual(snapshot.sevenDay?.remainingPercent, 100)
            let profile = try XCTUnwrap(ClaudeCodeAccountProfile.decode(line([
                "oauthAccount": ["organizationUuid": "a", "accountUuid": "user-a"],
                "cachedUsageUtilization": ["accountUuid": "user-a", "fetchedAtMs": 19_999_000, "utilization": windows]
            ])))
            XCTAssertNil(profile.cachedRateLimits?.fiveHour)
            let history = ClaudeDesktopQuotaHistory.decode(line(["samples": [["org": "a", "t": 19_995_000, "u": ["fh": 23]]]]),
                                                          organizationID: "a", now: now)
            let view = try XCTUnwrap(ClaudeCodeRuntime.presentation(rateLimits: snapshot, usage: nil, profile: profile, desktop: history, now: now))
            XCTAssertEqual(view.fiveHour?.remainingPercent, 77)
            XCTAssertEqual(view.sevenDay?.remainingPercent, 100)
        }
    }

    func testStaleDesktopSampleKeepsItsDateAndAllowsAFreshOfficialWindow() throws {
        let now = Date(timeIntervalSince1970: 20_000)
        let observed = now.addingTimeInterval(-ClaudeDesktopQuotaHistory.freshness)
        let history = ClaudeDesktopQuotaHistory.decode(line(["samples": [
            ["org": "A", "t": observed.timeIntervalSince1970 * 1000, "u": ["fh": 23, "sd": 40]]
        ]]), organizationID: nil, now: now)
        let view = try XCTUnwrap(ClaudeCodeRuntime.presentation(rateLimits: nil, usage: nil, desktop: history, now: now))
        XCTAssertEqual(view.quotaState, .waiting)
        XCTAssertTrue(view.presentation.quotaWindows.isEmpty)
        XCTAssertEqual(view.fiveHourSampledAt, observed)
        XCTAssertEqual(view.presentation.lastUpdatedAt, observed)
        let official = ClaudeCodeRateLimits(fiveHour: .init(usedPercent: 50, resetsAt: now.addingTimeInterval(30)),
                                            sevenDay: nil, capturedAt: observed.addingTimeInterval(-30))
        let fallback = try XCTUnwrap(ClaudeCodeRuntime.presentation(rateLimits: official, usage: nil, desktop: history, now: now))
        XCTAssertEqual(fallback.fiveHour?.remainingPercent, 50)
    }

    func testModelPricedDailyCostIsNotReplacedByGenericEstimate() {
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = utc.startOfDay(for: Date())
        let priced = EstimatedCostChartModel(activity: [DailyTokenActivity(date: day, tokens: 100, modelPriced: true, estimatedCost: 1.25)], endingAt: day)
        XCTAssertEqual(priced.latestCost, 1.25)
        let unpriced = EstimatedCostChartModel(activity: [DailyTokenActivity(date: day, tokens: 100, modelPriced: true, estimatedCost: nil)], endingAt: day)
        XCTAssertNil(unpriced.latestCost)
        let legacy = EstimatedCostChartModel(activity: [DailyTokenActivity(date: day, tokens: 1_000_000)], endingAt: day)
        XCTAssertNotNil(legacy.latestCost)
    }

    // MARK: Installer

    private func installer() throws -> ClaudeCodeInstaller {
        let helper = temporary.appendingPathComponent("bundle/QuotaViewActivityHook")
        try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: helper)
        chmod(helper.path, 0o755)
        return ClaudeCodeInstaller(socketURL: temporary.appendingPathComponent("s.sock"), authenticationToken: "token",
            configurationDirectory: temporary.appendingPathComponent("claude", isDirectory: true),
            supportDirectory: temporary.appendingPathComponent("support", isDirectory: true), helperURL: helper, environment: [:])
    }

    private func settings(_ installer: ClaudeCodeInstaller) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: installer.settingsURL)) as? [String: Any])
    }

    func testInstallerAddsOwnedHooksPreservesUserEntriesAndRestoresStatusLine() throws {
        let installer = try installer()
        try FileManager.default.createDirectory(at: installer.configurationDirectory, withIntermediateDirectories: true)
        let original: [String: Any] = [
            "model": "opus",
            "statusLine": ["type": "command", "command": "~/bin/status.sh"],
            "hooks": ["PreToolUse": [["matcher": "Bash", "hooks": [["type": "command", "command": "~/bin/guard.sh"]]]]]
        ]
        try JSONSerialization.data(withJSONObject: original).write(to: installer.settingsURL)

        try installer.install(.init(interactiveApprovals: true, statusLine: true))
        var root = try settings(installer)
        XCTAssertEqual(root["model"] as? String, "opus")
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        XCTAssertEqual(Set(hooks.keys), Set(ClaudeCodeInstaller.eventNames))
        let preTool = try XCTUnwrap(hooks["PreToolUse"] as? [[String: Any]])
        XCTAssertEqual(preTool.count, 2)
        XCTAssertEqual((preTool[0]["hooks"] as? [[String: Any]])?.first?["command"] as? String, "~/bin/guard.sh")
        let permission = try XCTUnwrap((hooks["PermissionRequest"] as? [[String: Any]])?.first)
        XCTAssertEqual(permission["matcher"] as? String, "*")
        XCTAssertEqual((permission["hooks"] as? [[String: Any]])?.first?["timeout"] as? Int, 3_600)
        XCTAssertNil((hooks["Stop"] as? [[String: Any]])?.first?["matcher"])
        XCTAssertEqual((root["statusLine"] as? [String: Any])?["command"] as? String, installer.statusLineCommand)
        XCTAssertTrue(FileManager.default.fileExists(atPath: installer.settingsURL.path + ".quotaview-backup"))
        let state = installer.state()
        XCTAssertTrue(state.hooksInstalled); XCTAssertTrue(state.statusLineInstalled)

        let routeData = try Data(contentsOf: installer.routeURL)
        let route = try XCTUnwrap(JSONSerialization.jsonObject(with: routeData) as? [String: Any])
        XCTAssertEqual(route["statusLineForwardCommand"] as? String, "~/bin/status.sh")
        XCTAssertEqual(route["authenticationToken"] as? String, "token")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: installer.routeURL.path)[.posixPermissions] as? Int, 0o600)

        // Reinstalling is idempotent and never records our own status line as the user's.
        try installer.install(.init(interactiveApprovals: false, statusLine: true))
        root = try settings(installer)
        XCTAssertEqual(((root["hooks"] as? [String: Any])?["PreToolUse"] as? [[String: Any]])?.count, 2)

        try installer.install(.init(interactiveApprovals: false, statusLine: false))
        root = try settings(installer)
        XCTAssertEqual((root["statusLine"] as? [String: Any])?["command"] as? String, "~/bin/status.sh")

        try installer.uninstall()
        root = try settings(installer)
        XCTAssertEqual(Set((root["hooks"] as? [String: Any] ?? [:]).keys), ["PreToolUse"])
        XCTAssertEqual((root["statusLine"] as? [String: Any])?["command"] as? String, "~/bin/status.sh")
        XCTAssertFalse(FileManager.default.fileExists(atPath: installer.routeURL.path))
        XCTAssertFalse(installer.state().hasOwnedHooks)
    }

    func testInstallerRejectsInvalidSettingsWithoutWriting() throws {
        let installer = try installer()
        try FileManager.default.createDirectory(at: installer.configurationDirectory, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: installer.settingsURL)
        XCTAssertThrowsError(try installer.install(.init(interactiveApprovals: true, statusLine: false)))
        XCTAssertEqual(try String(contentsOf: installer.settingsURL, encoding: .utf8), "{not json")
        XCTAssertFalse(installer.owns("'/usr/local/bin/QuotaViewActivityHook' --claude-code --configuration '/x'"))
    }

    // MARK: Approvals

    func testFileApprovalPreservesLongWriteAndEditScope() throws {
        func diff(_ tool: String, _ input: [String: Any]) throws -> String {
            let request = try ClaudeCodeApproval.request(eventID: "e", sessionKey: "s", turnKey: "t",
                toolName: tool, toolInput: input, toolUseID: "u", cwd: nil, hasSuggestions: false)
            return try XCTUnwrap(request.contextItem?["changes"].array.first?["diff"].text)
        }
        let line = String(repeating: "行", count: 400)
        let content = Array(repeating: line, count: 68).joined(separator: "\n") + "\nlast\r\n"
        XCTAssertEqual(try diff("Write", ["file_path": "a", "content": content]),
                       content.components(separatedBy: "\n").map { "+" + $0 }.joined(separator: "\n"))
        let once = ["old_string": "a", "new_string": "b"]
        let all: [String: Any] = ["old_string": "a", "new_string": "b", "replace_all": true]
        XCTAssertEqual(try diff("MultiEdit", ["file_path": "a", "edits": [once, all]]),
                       "-a\n+b\n@@\n@@ replace_all=true @@\n-a\n+b")
        XCTAssertThrowsError(try diff("Edit", ["file_path": "a", "old_string": "b"]))
        XCTAssertThrowsError(try diff("Write", ["_quotaViewTruncated": true]))
        for mode in ["replace", "insert", "delete"] {
            for id in ["first", "second"] {
                let text = try diff("NotebookEdit", ["notebook_path": "a", "edit_mode": mode,
                    "cell_id": id, "cell_type": "code", "new_source": "print(1)"])
                XCTAssertTrue(text.contains("\"cell_id\":\"\(id)\""))
                XCTAssertTrue(text.contains("\"edit_mode\":\"\(mode)\""))
                XCTAssertEqual(text.hasSuffix("\n+print(1)"), mode != "delete")
            }
        }
    }

    func testQuestionOwnerFollowsActiveSettingsSources() throws {
        let project = temporary.appendingPathComponent("project", isDirectory: true)
        let folder = project.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let config = temporary.appendingPathComponent("config")
        let managed = temporary.appendingPathComponent("managed")
        let rule = #"{"permissions":{"ask":["AskUserQuestion"]}}"#
        try Data(rule.utf8).write(to: folder.appendingPathComponent("settings.local.json"))
        func original(_ sources: Set<String>, _ settings: String? = nil) -> Bool {
            ClaudeQuestionPolicy.requiresOriginalQuestion(launch: .init(sources: sources, settings: settings),
                config: config, project: project, managed: managed)
        }
        XCTAssertTrue(original(["local"]))
        XCTAssertFalse(original(["user", "project"]))
        XCTAssertTrue(original([], rule))
        XCTAssertTrue(original([], ".claude/settings.local.json"))
        XCTAssertFalse(original([], #"{"permissions":{"ask":["Edit"],"allow":["AskUserQuestion"]}}"#))
    }

    func testQuestionPolicyReadsFlagsOnlyFromLauncherArguments() throws {
        let args = ["claude", "--setting-sources", "", "--settings=example.json", "--", "--settings", "prompt"]
        var argc = Int32(args.count)
        var buffer = withUnsafeBytes(of: &argc) { Array($0) } + Array("/bin/claude".utf8) + [0, 0]
        for arg in args + ["--settings", "environment"] { buffer += Array(arg.utf8) + [0] }
        let launch = try XCTUnwrap(ClaudeQuestionPolicy.options(in: buffer[...]))
        XCTAssertTrue(launch.sources.isEmpty)
        XCTAssertEqual(launch.settings, "example.json")
    }

    func testApprovalRequestsMapClaudeToolsToTypedKinds() throws {
        let bash = try ClaudeCodeApproval.request(eventID: "e1", sessionKey: "s", turnKey: "t", toolName: "Bash",
            toolInput: ["command": "rm -rf build", "description": "Clean"], toolUseID: "toolu_1", cwd: "/repo", hasSuggestions: true)
        XCTAssertTrue(bash.isClaudeCode)
        XCTAssertEqual(bash.kind, .command)
        XCTAssertEqual(bash.detail, "rm -rf build")
        XCTAssertEqual(bash.actions.map { $0.result["decision"].text }, ["accept", "acceptForSession", "acceptAlways", "decline", "cancel"])
        XCTAssertEqual(ClaudeCodeApproval.eventID(of: bash), "e1")

        let edit = try ClaudeCodeApproval.request(eventID: "e2", sessionKey: "s", turnKey: "t", toolName: "Edit",
            toolInput: ["file_path": "/repo/a.swift", "old_string": "a", "new_string": "b"], toolUseID: "toolu_2", cwd: nil, hasSuggestions: false)
        XCTAssertEqual(edit.kind, .fileChange)
        XCTAssertEqual(edit.detail, "/repo/a.swift\n-a\n+b")
        XCTAssertEqual(edit.actions.map { $0.result["decision"].text }, ["accept", "decline", "cancel"])

        let question = try ClaudeCodeApproval.request(eventID: "e3", sessionKey: "s", turnKey: "t", toolName: "AskUserQuestion",
            toolInput: ["questions": [["question": "Which DB?", "header": "DB", "multiSelect": false,
                                       "options": [["label": "SQLite", "description": "local"], ["label": "Postgres", "description": "server"]]]]],
            toolUseID: "toolu_3", cwd: nil, hasSuggestions: false)
        XCTAssertEqual(question.kind, .questions)
        XCTAssertTrue(question.supportedQuestions)
        XCTAssertEqual(question.questions.first?.title, "Which DB?")

        let other = try ClaudeCodeApproval.request(eventID: "e4", sessionKey: "s", turnKey: "t", toolName: "WebFetch",
            toolInput: ["url": "https://example.com"], toolUseID: "toolu_4", cwd: nil, hasSuggestions: false)
        XCTAssertTrue(other.detail.contains("https://example.com"))
        XCTAssertTrue(other.detail.contains("\"url\""))
    }

    func testApprovalDecisionsMapToClaudeHookOutput() throws {
        let bash = try ClaudeCodeApproval.request(eventID: "e1", sessionKey: "s", turnKey: "t", toolName: "Bash",
            toolInput: ["command": "ls"], toolUseID: "u", cwd: nil, hasSuggestions: true)
        let suggestions: [Any] = [["type": "addRules", "destination": "localSettings", "behavior": "allow",
                                   "rules": [["toolName": "Bash", "ruleContent": "ls"]]]]
        func decide(_ decision: String) -> [String: Any]? {
            ClaudeCodeApproval.decision(for: bash, result: .object(["decision": .string(decision)]), toolInput: ["command": "ls"], suggestions: suggestions)
        }
        XCTAssertEqual(decide("accept")?["behavior"] as? String, "allow")
        XCTAssertEqual(((decide("acceptForSession")?["updatedPermissions"] as? [[String: Any]])?.first)?["destination"] as? String, "session")
        XCTAssertEqual(((decide("acceptAlways")?["updatedPermissions"] as? [[String: Any]])?.first)?["destination"] as? String, "localSettings")
        XCTAssertEqual(decide("decline")?["behavior"] as? String, "deny")
        XCTAssertNil(decide("decline")?["interrupt"])
        XCTAssertEqual(decide("cancel")?["interrupt"] as? Bool, true)
        XCTAssertNil(decide("bogus"))

        let question = try ClaudeCodeApproval.request(eventID: "e3", sessionKey: "s", turnKey: "t", toolName: "AskUserQuestion",
            toolInput: ["questions": [["question": "Which DB?", "options": [["label": "SQLite"]]]]], toolUseID: "q", cwd: nil, hasSuggestions: false)
        let answer = IslandApprovalJSON.object(["answers": .object(["Which DB?": .object(["answers": .array([.string("SQLite")])])])])
        XCTAssertTrue(question.permits(answer))
        let allowed = try XCTUnwrap(ClaudeCodeApproval.decision(for: question, result: answer,
            toolInput: ["questions": [["question": "Which DB?"]]], suggestions: []))
        XCTAssertEqual(allowed["behavior"] as? String, "allow")
        XCTAssertEqual((allowed["updatedInput"] as? [String: Any])?["answers"] as? [String: String], ["Which DB?": "SQLite"])
        XCTAssertNotNil((allowed["updatedInput"] as? [String: Any])?["questions"])
        let skipped = ClaudeCodeApproval.decision(for: question, result: try XCTUnwrap(question.questionSkipResult), toolInput: [:], suggestions: [])
        XCTAssertEqual(skipped?["behavior"] as? String, "deny")
    }

    // MARK: Island

    @MainActor
    func testIslandRoutesClaudeRequestsIndependentlyOfCodexTransport() async throws {
        let store = IslandLiveStore()
        let session = ClaudeCodeRuntime.sessionKey("abc")
        let turn = CodexActivityPrivacy.hashIdentifier("turn-1")
        store.setProvider(.claudeCode, for: session)
        store.receiveLegacy(.init(event: .userPromptSubmit, sessionHash: session, turnHash: turn, workspaceName: "repo", source: .hook))
        var answered: [IslandApprovalJSON] = []
        store.claudeResponseCapability = { $0.isClaudeCode }
        store.claudeRespond = { _, result in answered.append(result) }
        store.responseCapability = { _ in false }
        let wire = try ClaudeCodeApproval.request(eventID: "e1", sessionKey: session, turnKey: turn, toolName: "Bash",
            toolInput: ["command": "ls"], toolUseID: "u1", cwd: nil, hasSuggestions: false)
        store.observeClaudeRequest(wire, sessionKey: session, turnKey: turn,
            callHash: CodexActivityPrivacy.hashIdentifier("claude-tool:u1"), interactive: true)
        // A Codex App Server disconnect must not revoke a Claude Hook's answer capability.
        store.setConnection(.disabled)
        var display = store.display(english: true, remaining: nil, enabled: true, privacy: false)
        let task = try XCTUnwrap(display.state.tasks.first)
        XCTAssertEqual(task.provider, .claudeCode)
        XCTAssertTrue(task.hasPendingRequest)
        XCTAssertEqual(task.renderState.visualState, .awaitingConfirmation)
        let confirmation = try XCTUnwrap(display.taskDetails[task.id]?.confirmation)
        XCTAssertEqual(confirmation.provider, .claudeCode)
        XCTAssertTrue(confirmation.canRespond)

        store.submit(task.id, requestID: confirmation.id, decision: .reply(.object(["decision": .string("accept")])))
        for _ in 0..<20 where answered.isEmpty { await Task.yield() }
        XCTAssertEqual(answered, [.object(["decision": .string("accept")])])

        store.resolveLocalHookRequest(sessionKey: session, rpcID: wire.rpcID)
        display = store.display(english: true, remaining: nil, enabled: true, privacy: true)
        XCTAssertFalse(try XCTUnwrap(display.state.tasks.first).hasPendingRequest)
        XCTAssertEqual(display.state.tasks.first?.title, "Claude Code task")
    }

    @MainActor
    func testReadOnlyClaudeRequestCannotBeAnsweredFromIsland() throws {
        let store = IslandLiveStore()
        let session = ClaudeCodeRuntime.sessionKey("ro"), turn = "turn"
        store.receiveLegacy(.init(event: .preToolUse, sessionHash: session, turnHash: turn, source: .hook))
        store.claudeResponseCapability = { _ in true }
        store.claudeRespond = { _, _ in XCTFail("read-only request answered") }
        let wire = try ClaudeCodeApproval.request(eventID: "e", sessionKey: session, turnKey: turn, toolName: "Bash",
            toolInput: ["command": "ls"], toolUseID: "u", cwd: nil, hasSuggestions: false)
        store.observeClaudeRequest(wire, sessionKey: session, turnKey: turn, callHash: nil, interactive: false)
        let display = store.display(english: false, remaining: nil, enabled: true, privacy: false)
        let task = try XCTUnwrap(display.state.tasks.first)
        let confirmation = try XCTUnwrap(display.taskDetails[task.id]?.confirmation)
        XCTAssertFalse(confirmation.canRespond)
        store.submit(task.id, requestID: confirmation.id, decision: .reply(.object(["decision": .string("accept")])))
    }

    // MARK: Bridge

    func testBridgeAcknowledgesHoldsAndResolvesPermissionConnections() throws {
        let socket = try makeBridgeSocketURL()
        let bridge = ClaudeCodeBridge(socketURL: socket, authenticationToken: "secret")
        let received = expectation(description: "message")
        received.assertForOverFulfill = false
        let disconnected = expectation(description: "disconnect")
        let box = MessageBox()
        try bridge.start(onMessage: { message in box.append(message); received.fulfill() },
                         onDisconnect: { id in
                             if id == "held-2" {
                                 bridge.stop()
                                 disconnected.fulfill()
                             }
                         })
        defer { bridge.stop(); unlink(socket.path + ".lock") }

        func connect() throws -> Int32 {
            let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            XCTAssertGreaterThanOrEqual(descriptor, 0)
            var noSigPipe: Int32 = 1
            XCTAssertEqual(setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe,
                                     socklen_t(MemoryLayout<Int32>.size)), 0)
            var address = sockaddr_un(); address.sun_family = sa_family_t(AF_UNIX)
            _ = withUnsafeMutableBytes(of: &address.sun_path) { buffer in
                socket.path.utf8CString.withUnsafeBytes { buffer.copyMemory(from: $0) }
            }
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            XCTAssertEqual(result, 0)
            var timeout = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            // The helper can be scheduled after accept. It must not be closed
            // just because the first JSON bytes are not immediately available.
            Thread.sleep(forTimeInterval: 0.05)
            return descriptor
        }
        func send(_ descriptor: Int32, _ object: [String: Any]) {
            var data = try! JSONSerialization.data(withJSONObject: object); data.append(0x0A)
            XCTAssertEqual(data.withUnsafeBytes { Darwin.send(descriptor, $0.baseAddress, $0.count, 0) }, data.count)
        }
        func readLine(_ descriptor: Int32) -> [String: Any]? {
            var data = Data(); var byte: UInt8 = 0
            while Darwin.recv(descriptor, &byte, 1, 0) == 1 { if byte == 0x0A { break }; data.append(byte) }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }

        let rejected = try connect()
        send(rejected, ["authenticationToken": "wrong", "eventID": "x", "kind": "hook", "awaitDecision": false, "payload": [:]])
        XCTAssertNil(readLine(rejected)); Darwin.close(rejected)

        let held = try connect()
        send(held, ["authenticationToken": "secret", "eventID": "held-1", "kind": "hook", "awaitDecision": true,
                    "payload": ["hook_event_name": "PermissionRequest", "session_id": "s"]])
        XCTAssertEqual(readLine(held)?["pending"] as? Bool, true)
        wait(for: [received], timeout: 2)
        XCTAssertEqual(box.messages.first?.awaitsDecision, true)
        bridge.resolve(eventID: "held-1", decision: ["behavior": "allow"])
        let decision = readLine(held)
        XCTAssertEqual(decision?["eventID"] as? String, "held-1")
        XCTAssertEqual((decision?["decision"] as? [String: Any])?["behavior"] as? String, "allow")
        Darwin.close(held)

        let abandoned = try connect()
        send(abandoned, ["authenticationToken": "secret", "eventID": "held-2", "kind": "hook", "awaitDecision": true, "payload": [:]])
        XCTAssertEqual(readLine(abandoned)?["pending"] as? Bool, true)
        Darwin.close(abandoned)
        wait(for: [disconnected], timeout: 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: socket.path))
    }
}

extension ClaudeCodeSupportTests {
    @MainActor
    private func runtimeFixture(
        usageRefreshInterval: TimeInterval = 120,
        transcriptReader: @escaping @Sendable (ClaudeCodeTranscriptTail, Bool) -> ClaudeCodeTranscriptBatch = {
            ClaudeCodeTranscriptBatch.read($0, backfilling: $1)
        }
    ) throws -> (AppPreferences, ClaudeCodeRuntime, ClaudeCodeInstaller, URL, IslandSession) {
        let suite = "QuotaView.ClaudeLifecycle.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let preferences = AppPreferences(defaults: defaults)
        preferences.claudeCodeEnabled = true
        let helper = temporary.appendingPathComponent("bundle/QuotaViewActivityHook")
        try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: helper)
        chmod(helper.path, 0o755)
        let socket = try makeBridgeSocketURL()
        let installer = ClaudeCodeInstaller(socketURL: socket, authenticationToken: "tok",
            configurationDirectory: temporary.appendingPathComponent("claude"),
            supportDirectory: temporary.appendingPathComponent("support"), helperURL: helper, environment: [:])
        let island = IslandSession()
        let runtime = ClaudeCodeRuntime(preferences: preferences, island: island, defaults: defaults, installer: installer,
            desktopHistoryURL: temporary.appendingPathComponent("plan-usage-history.json"), usageRefreshInterval: usageRefreshInterval,
            transcriptReader: transcriptReader)
        addTeardownBlock {
            await MainActor.run { runtime.stop(); island.stop() }
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            unlink(socket.path + ".lock")
        }
        return (preferences, runtime, installer, socket, island)
    }

    @MainActor
    private func waitForRuntime(_ condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(condition(), "Claude runtime did not reach the expected state")
    }

    @MainActor
    func testDesktopOnlyRuntimeRefreshesWithoutCLIOrStatusLine() async throws {
        let (prefs, runtime, installer, _, island) = try runtimeFixture()
        prefs.claudeCodeStatusLineEnabled = true
        let url = temporary.appendingPathComponent("plan-usage-history.json")
        func saveSample(_ usage: [String: Int]) throws {
            try line(["version": 2, "samples": [
                ["t": Int(Date().timeIntervalSince1970 * 1000) - 1, "org": "desktop-only", "u": usage]
            ]]).write(to: url, options: .atomic)
        }
        try saveSample(["fh": 23, "sd": 0])
        runtime.start()
        try await waitForRuntime { island.claudeUsage?.fiveHour?.remainingPercent == 77 }
        XCTAssertEqual(island.claudeUsage?.sevenDay?.remainingPercent, 100)
        XCTAssertEqual(island.claudeUsage?.quotaState, .available)
        XCTAssertNil(island.claudeUsage?.fiveHour?.resetsAt)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installer.statusLineSnapshotURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installer.globalConfigURL.path))
        try saveSample(["sd": 85])
        runtime.refreshUsage()
        try await waitForRuntime { island.claudeUsage?.sevenDay?.remainingPercent == 15 }
        XCTAssertNil(island.claudeUsage?.fiveHour)
        try Data("{".utf8).write(to: url, options: .atomic)
        runtime.refreshUsage()
        try await waitForRuntime { island.claudeUsage?.quotaState == .waiting }
        try saveSample(["fh": 100])
        runtime.refreshUsage()
        try await waitForRuntime { island.claudeUsage?.fiveHour?.remainingPercent == 0 }
        prefs.claudeCodeStatusLineEnabled = false
        try await waitForRuntime { island.claudeUsage?.quotaState == .off }
        XCTAssertNil(island.claudeUsage?.fiveHour)
    }

    @MainActor
    func testColdRestartAfterAccountSwitchCannotBorrowOldWindowsOrReset() async throws {
        let (prefs, runtime, installer, _, island) = try runtimeFixture()
        prefs.claudeCodeStatusLineEnabled = true
        let fm = FileManager.default
        try fm.createDirectory(at: installer.configurationDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: installer.statusLineSnapshotURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        func login(_ id: String) throws {
            try line(["oauthAccount": ["accountUuid": id, "organizationUuid": "org-" + id]]).write(to: installer.globalConfigURL, options: .atomic)
        }
        try login("a")
        runtime.start()
        try await waitForRuntime { runtime.profile?.accountID == "a" && runtime.status == .awaitingEvent }
        let stamp = Date().timeIntervalSince1970
        let snapshot = line(["capturedAt": stamp, "rate_limits": [
            "five_hour": ["used_percentage": 7, "resets_at": stamp + 3600],
            "seven_day": ["used_percentage": 64, "resets_at": stamp + 7200]
        ]])
        try snapshot.write(to: installer.statusLineSnapshotURL, options: .atomic)
        runtime.refreshUsage()
        try await waitForRuntime { island.claudeUsage?.sevenDay?.remainingPercent == 36 }
        runtime.stop()
        try login("b")
        let desktop = temporary.appendingPathComponent("plan-usage-history.json")
        try line(["samples": [["org": "org-b", "t": stamp * 1000, "u": ["fh": 23]]]]).write(to: desktop)
        runtime.start()
        try await waitForRuntime { runtime.profile?.accountID == "b" && island.claudeUsage?.fiveHour?.remainingPercent == 77 }
        XCTAssertNil(runtime.rateLimits)
        XCTAssertNil(island.claudeUsage?.sevenDay)
        XCTAssertNil(island.claudeUsage?.fiveHour?.resetsAt)

        // Even a late, unidentified terminal report cannot supplement B's Desktop samples.
        let late = Date().timeIntervalSince1970
        try line(["capturedAt": late, "rate_limits": ["seven_day": ["used_percentage": 64]]])
            .write(to: installer.statusLineSnapshotURL, options: .atomic)
        runtime.refreshUsage()
        try await waitForRuntime { runtime.rateLimits?.sevenDay?.remainingPercent == 36 }
        XCTAssertEqual(island.claudeUsage?.fiveHour?.remainingPercent, 77)
        XCTAssertNil(island.claudeUsage?.sevenDay)
    }

    @MainActor
    func testDesktopRefreshWorksWhileTaskBridgeCannotListen() async throws {
        let (prefs, runtime, _, socket, island) = try runtimeFixture(usageRefreshInterval: 0.2)
        prefs.claudeCodeStatusLineEnabled = true
        let blocker = ClaudeCodeBridge(socketURL: socket, authenticationToken: "fixture")
        try blocker.start(onMessage: { _ in }, onDisconnect: { _ in })
        defer { blocker.stop() }
        let desktop = temporary.appendingPathComponent("plan-usage-history.json")
        func write(_ used: Int) throws {
            try line(["samples": [["org": "a", "t": Date().timeIntervalSince1970 * 1000, "u": ["fh": used]]]])
                .write(to: desktop, options: .atomic)
        }
        try write(23)
        runtime.start()
        try await waitForRuntime { island.claudeUsage?.fiveHour?.remainingPercent == 77 }
        guard case .failed = runtime.status else { return XCTFail("Expected the task bridge to be unavailable") }
        try write(50)
        try await waitForRuntime { island.claudeUsage?.fiveHour?.remainingPercent == 50 }
        try write(60)
        runtime.retry()
        try await waitForRuntime { island.claudeUsage?.fiveHour?.remainingPercent == 40 }
        prefs.claudeCodeStatusLineEnabled = false
        try await waitForRuntime { island.claudeUsage?.quotaState == .off }
        prefs.claudeCodeStatusLineEnabled = true
        try await waitForRuntime { island.claudeUsage?.fiveHour?.remainingPercent == 40 }
    }

    @MainActor
    func testParallelChildHooksPreserveRolesAndParentTurn() async throws {
        let (_, runtime, _, socket, island) = try runtimeFixture()
        runtime.start()
        try await waitForRuntime { runtime.status == .awaitingEvent }

        let sessionID = "parallel-parent"
        func send(_ event: String, agent: String? = nil, role: String? = nil) {
            var payload = ["session_id": sessionID, "hook_event_name": event]
            payload["agent_id"] = agent
            payload["agent_type"] = role
            if event == "PreToolUse" || event == "PostToolUse" { payload["tool_name"] = "Read" }
            _ = Self.send(["authenticationToken": "tok", "eventID": UUID().uuidString, "kind": "hook",
                           "payload": payload], to: socket)
        }

        send("UserPromptSubmit")
        try await waitForRuntime { island.model.tasks.count == 1 }
        let parent = try XCTUnwrap(island.model.tasks.first)
        let parentTurn = try XCTUnwrap(parent.turnKey)
        func rolesUnderParent() -> [String: String] {
            let display = island.model.display(english: true, remaining: nil, enabled: true, privacy: false)
            let rows = display.sessionMetadata[parent.id]?.subagents ?? []
            return Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.title) })
        }

        let children = [("a", "Explore"), ("b", "Plan"), ("c", "general-purpose")]
        var expected: [String: String] = [:]
        for (agent, role) in children {
            expected[CodexActivityPrivacy.hashIdentifier("claude-code-agent:" + agent)] = role
            send("SubagentStart", agent: agent, role: role)
        }
        try await waitForRuntime { rolesUnderParent() == expected }

        for (agent, _) in children { send("PreToolUse", agent: agent) }
        try await waitForRuntime { island.model.subagents.values.filter { $0.status == .working }.count == 3 }
        XCTAssertEqual(rolesUnderParent(), expected)

        // A real role update takes effect; subsequent blank or omitted labels carry no new name.
        let changed = CodexActivityPrivacy.hashIdentifier("claude-code-agent:b")
        expected[changed] = "reviewer"
        send("PostToolUse", agent: "b", role: "reviewer")
        try await waitForRuntime { rolesUnderParent()[changed] == "reviewer" }
        send("PreToolUse", agent: "b", role: "  ")
        try await waitForRuntime { island.model.subagents[changed]?.status == .working }
        XCTAssertEqual(rolesUnderParent(), expected)

        for (agent, _) in children.reversed() {
            send("SubagentStop", agent: agent)
            expected.removeValue(forKey: CodexActivityPrivacy.hashIdentifier("claude-code-agent:" + agent))
            try await waitForRuntime { rolesUnderParent().count == expected.count }
            XCTAssertEqual(rolesUnderParent(), expected)
            XCTAssertEqual(island.model.tasks.map(\.id), [parent.id])
            XCTAssertEqual(island.model.tasks.first?.turnKey, parentTurn)
            XCTAssertEqual(island.model.tasks.first?.status, parent.status)
            XCTAssertEqual(island.model.tasks.first?.terminal, false)
        }
        send("Stop")
        try await waitForRuntime { island.model.tasks.first?.terminal == true }
    }

    @MainActor
    func testBackgroundTranscriptReadPreservesStopAndNextPromptOrder() async throws {
        let reading = expectation(description: "background read suspended")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let (_, runtime, _, socket, island) = try runtimeFixture { tail, backfilling in
            XCTAssertFalse(Thread.isMainThread, "transcript I/O and decoding run off the UI thread")
            let batch = ClaudeCodeTranscriptBatch.read(tail, backfilling: backfilling)
            if batch.records.contains(where: { if case .assistantText(_, "First answer") = $0 { return true }; return false }) {
                reading.fulfill()
                _ = gate.wait(timeout: .now() + 5)
            }
            return batch
        }
        let transcript = temporary.appendingPathComponent("ordered.jsonl")
        try Data().write(to: transcript)
        runtime.start()
        try await waitForRuntime { runtime.status == .awaitingEvent }
        func hook(_ event: String) {
            _ = Self.send(["authenticationToken": "tok", "eventID": UUID().uuidString, "kind": "hook",
                "payload": ["hook_event_name": event, "session_id": "ordered", "transcript_path": transcript.path,
                            "tool_name": "Bash", "tool_use_id": "tool"]], to: socket)
        }
        func append(_ id: String, text: String, tokens: Int) throws {
            var data = line(["type": "assistant", "uuid": id, "requestId": id,
                "message": ["id": id, "model": "claude-opus-5-5", "content": [["type": "text", "text": text]],
                            "usage": ["input_tokens": tokens, "output_tokens": 0]]])
            data.append(10)
            let file = try FileHandle(forWritingTo: transcript)
            try file.seekToEnd(); try file.write(contentsOf: data); try file.close()
        }
        hook("UserPromptSubmit")
        try await waitForRuntime { island.model.tasks.first?.turnKey != nil }
        let firstTurn = island.model.tasks.first?.turnKey
        try append("one", text: "First answer", tokens: 7)
        hook("Stop")
        await fulfillment(of: [reading], timeout: 3)
        // The UI actor is responsive while decoding is deliberately held.
        hook("UserPromptSubmit")
        hook("PreToolUse")
        XCTAssertEqual(island.model.tasks.first?.turnKey, firstTurn)
        gate.signal()
        try await waitForRuntime { island.model.tasks.first?.turnKey != firstTurn && island.model.tasks.first?.activityStatus == .working }
        try append("two", text: "Second answer", tokens: 100)
        hook("Stop")
        try await waitForRuntime { island.model.tasks.first?.activityStatus == .completed }
        let task = try XCTUnwrap(island.model.tasks.first)
        XCTAssertEqual(task.tokens, 100, "previous turn's delayed usage must not be added to the new turn")
        XCTAssertEqual(task.entries.last { $0.kind == .result }?.text.chinese, "Second answer")
    }

    @MainActor
    func testStoppedRuntimeDiscardsInFlightTranscriptResultsAfterRestart() async throws {
        let reading = expectation(description: "old generation reading")
        let returned = expectation(description: "old generation returned")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let (_, runtime, _, socket, island) = try runtimeFixture { tail, backfilling in
            let batch = ClaudeCodeTranscriptBatch.read(tail, backfilling: backfilling)
            if batch.records.contains(where: { if case .assistantText(_, "Stale answer") = $0 { return true }; return false }) {
                reading.fulfill()
                _ = gate.wait(timeout: .now() + 5)
                returned.fulfill()
            }
            return batch
        }
        let transcript = temporary.appendingPathComponent("restart.jsonl")
        try Data().write(to: transcript)
        func hook(_ event: String) {
            _ = Self.send(["authenticationToken": "tok", "eventID": UUID().uuidString, "kind": "hook",
                "payload": ["hook_event_name": event, "session_id": "restart", "transcript_path": transcript.path]], to: socket)
        }
        runtime.start()
        try await waitForRuntime { runtime.status == .awaitingEvent }
        hook("UserPromptSubmit")
        try await waitForRuntime { island.model.tasks.first?.turnKey != nil }
        let oldTurn = island.model.tasks.first?.turnKey
        var data = line(["type": "assistant", "uuid": "stale", "message": ["id": "stale",
            "content": [["type": "text", "text": "Stale answer"]]]]); data.append(10)
        try data.write(to: transcript)
        hook("Stop")
        await fulfillment(of: [reading], timeout: 3)
        runtime.stop()
        runtime.start()
        try await waitForRuntime { runtime.status == .awaitingEvent }
        hook("UserPromptSubmit")
        try await waitForRuntime { island.model.tasks.first?.turnKey != oldTurn }
        gate.signal()
        await fulfillment(of: [returned], timeout: 3)
        hook("Stop")
        try await waitForRuntime { island.model.tasks.first?.activityStatus == .completed }
        XCTAssertFalse(island.model.tasks.first?.entries.contains { $0.text.chinese == "Stale answer" } ?? true)
    }

    @MainActor
    func testRuntimeRestartsConnectionWithUnchangedPreferences() async throws {
        let (_, runtime, _, socket, _) = try runtimeFixture()
        runtime.start()
        try await waitForRuntime { runtime.status == .awaitingEvent }
        runtime.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: socket.path))
        runtime.start()
        XCTAssertTrue(FileManager.default.fileExists(atPath: socket.path), "restart must recreate the listener")
        let reply = Self.send(["authenticationToken": "tok", "eventID": "after-restart", "kind": "hook",
            "payload": ["hook_event_name": "SessionStart", "session_id": "restarted"]], to: socket)
        XCTAssertEqual(reply?["accepted"] as? Bool, true)
        try await waitForRuntime { runtime.status == .connected }
    }

    @MainActor
    func testRuntimeStopCancelsQueuedConfiguration() async throws {
        let (_, runtime, installer, _, _) = try runtimeFixture()
        runtime.start()
        runtime.stop()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installer.settingsURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installer.routeURL.path))
        runtime.start()
        try await waitForRuntime { runtime.status == .awaitingEvent }
        XCTAssertTrue(installer.state().hooksInstalled)
    }

    @MainActor
    func testRuntimeReportsFailedDisableAndRetriesCleanup() async throws {
        let (preferences, runtime, installer, _, _) = try runtimeFixture()
        runtime.start()
        try await waitForRuntime { runtime.status == .awaitingEvent }
        let configured = try Data(contentsOf: installer.settingsURL)
        let invalid = Data("{concurrent edit".utf8)
        try invalid.write(to: installer.settingsURL)
        preferences.claudeCodeEnabled = false
        try await waitForRuntime { if case .failed = runtime.status { return true }; return false }
        XCTAssertEqual(try Data(contentsOf: installer.settingsURL), invalid)
        XCTAssertTrue(FileManager.default.fileExists(atPath: installer.routeURL.path))

        try configured.write(to: installer.settingsURL)
        runtime.retry()
        try await waitForRuntime { runtime.status == .disabled }
        XCTAssertFalse(installer.state().hasOwnedHooks)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installer.routeURL.path))
    }

    @MainActor
    func testRuntimeDisablingApprovalsReturnsHeldAndLateRequestsToTerminal() async throws {
        let (preferences, runtime, _, socket, island) = try runtimeFixture()
        preferences.codexActivityIslandEnabled = false
        runtime.start()
        try await waitForRuntime { runtime.status == .awaitingEvent }
        func permission(_ id: String) -> [String: Any] {
            ["authenticationToken": "tok", "eventID": id, "kind": "hook", "awaitDecision": true,
             "payload": ["hook_event_name": "PermissionRequest", "session_id": "approval-session",
                         "tool_name": "Bash", "tool_use_id": id, "tool_input": ["command": "pwd"]]]
        }
        let (held, reply) = try XCTUnwrap(Self.openRequest(permission("held"), to: socket))
        defer { Darwin.close(held) }
        XCTAssertEqual(reply?["pending"] as? Bool, true)
        try await waitForRuntime { island.model.tasks.first?.requests.first?.value.canRespond == true }
        let wire = try XCTUnwrap(island.model.tasks.first?.requests.first?.value.protocolRequest)
        preferences.codexIslandPrivacy = true
        XCTAssertFalse(island.model.claudeResponseCapability?(wire) ?? true)
        try await waitForRuntime { island.model.tasks.first?.requests.first?.value.canRespond == false }
        preferences.codexIslandPrivacy = false
        let (second, _) = try XCTUnwrap(Self.openRequest(permission("second"), to: socket))
        defer { Darwin.close(second) }
        try await waitForRuntime { island.model.tasks.first?.requests.contains { $0.value.canRespond } == true }
        let secondWire = try XCTUnwrap(island.model.tasks.first?.requests.first { $0.value.canRespond }?.value.protocolRequest)
        preferences.claudeCodeInteractiveApprovals = false
        XCTAssertFalse(island.model.claudeResponseCapability?(secondWire) ?? true, "the current preference revokes response immediately")
        try await waitForRuntime { island.model.tasks.first?.requests.allSatisfy { !$0.value.canRespond } == true }
        var byte: UInt8 = 0
        XCTAssertEqual(Darwin.recv(held, &byte, 1, 0), 0, "held helper receives EOF without an allow/deny decision")

        XCTAssertEqual(Darwin.recv(second, &byte, 1, 0), 0)

        // A helper that read the old route before the toggle can still arrive asking to wait.
        let (late, lateReply) = try XCTUnwrap(Self.openRequest(permission("late"), to: socket))
        defer { Darwin.close(late) }
        XCTAssertEqual(lateReply?["pending"] as? Bool, true)
        try await waitForRuntime { island.model.tasks.first?.requests.count == 3 }
        XCTAssertEqual(Darwin.recv(late, &byte, 1, 0), 0)
        XCTAssertTrue(island.model.tasks.first?.requests.allSatisfy { !$0.value.canRespond } == true)
        preferences.claudeCodeInteractiveApprovals = true
        XCTAssertFalse(island.model.claudeResponseCapability?(wire) ?? true, "re-enabling cannot reacquire a returned helper")
        do {
            try await island.model.claudeRespond?(wire, .object(["decision": .string("accept")]))
            XCTFail("a returned request must reject a stale response")
        } catch { }
        for id in ["held", "second", "late"] {
            _ = Self.send(["authenticationToken": "tok", "eventID": "finished-" + id, "kind": "hook",
                "payload": ["hook_event_name": "PostToolUse", "session_id": "approval-session",
                            "tool_name": "Bash", "tool_use_id": id]], to: socket)
        }
        try await waitForRuntime { island.model.tasks.first?.requests.isEmpty == true }
    }

    private static func send(_ object: [String: Any], to socket: URL) -> [String: Any]? {
        guard let (descriptor, reply) = openRequest(object, to: socket) else { return nil }
        Darwin.close(descriptor)
        return reply
    }

    private static func openRequest(_ object: [String: Any], to socket: URL) -> (Int32, [String: Any]?)? {
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        var noSigPipe: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_un(); address.sun_family = sa_family_t(AF_UNIX)
        _ = withUnsafeMutableBytes(of: &address.sun_path) { buffer in socket.path.utf8CString.withUnsafeBytes { buffer.copyMemory(from: $0) } }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { Darwin.close(descriptor); return nil }
        var data = try! JSONSerialization.data(withJSONObject: object); data.append(0x0A)
        guard data.withUnsafeBytes({ Darwin.send(descriptor, $0.baseAddress, $0.count, 0) }) == data.count else {
            Darwin.close(descriptor); return nil
        }
        var reply = Data(); var byte: UInt8 = 0
        while Darwin.recv(descriptor, &byte, 1, 0) == 1, byte != 0x0A { reply.append(byte) }
        return (descriptor, (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any])
    }

    @MainActor
    func testRuntimeProjectsHookEventsAndTranscriptIntoIsland() async throws {
        let suite = "QuotaView.ClaudeRuntime.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.claudeCodeEnabled = true
        let helper = temporary.appendingPathComponent("bundle/QuotaViewActivityHook")
        try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: helper); chmod(helper.path, 0o755)
        let socket = try makeBridgeSocketURL()
        let installer = ClaudeCodeInstaller(socketURL: socket, authenticationToken: "tok",
            configurationDirectory: temporary.appendingPathComponent("claude"), supportDirectory: temporary.appendingPathComponent("support"),
            helperURL: helper, environment: [:])
        let island = IslandSession()
        let runtime = ClaudeCodeRuntime(preferences: preferences, island: island, defaults: defaults, installer: installer,
            desktopHistoryURL: temporary.appendingPathComponent("plan-usage-history.json"))
        runtime.start()
        defer { runtime.stop(); island.stop(); unlink(socket.path + ".lock") }

        // An earlier turn precedes the current one in the transcript backlog.
        let transcript = temporary.appendingPathComponent("session.jsonl")
        func record(_ object: [String: Any]) -> String { String(decoding: line(object), as: UTF8.self) + "\n" }
        var backlog = record(["type": "user", "message": ["role": "user", "content": "Old task"]])
        backlog += record(["type": "assistant", "uuid": "old", "message": ["id": "m0", "content": [["type": "text", "text": "Old answer"]]]])
        backlog += record(["type": "user", "message": ["role": "user", "content": "[Request interrupted by user]"]])
        backlog += record(["type": "custom-title", "customTitle": "Release prep"])
        backlog += record(["type": "user", "message": ["role": "user", "content": "Current task"]])
        try Data(backlog.utf8).write(to: transcript)

        func hook(_ event: String, _ extra: [String: Any] = [:], wait: Bool = false) -> [String: Any]? {
            var payload: [String: Any] = ["hook_event_name": event, "session_id": "sess-1", "cwd": "/tmp/repo", "transcript_path": transcript.path]
            payload.merge(extra) { $1 }
            return Self.send(["authenticationToken": "tok", "eventID": UUID().uuidString, "kind": "hook", "awaitDecision": wait, "payload": payload], to: socket)
        }
        func settle() async { for _ in 0..<20 { try? await Task.sleep(nanoseconds: 20_000_000) } }

        XCTAssertEqual(hook("PreToolUse", ["tool_name": "Bash", "tool_use_id": "toolu_1", "tool_input": ["command": "swift test"]])?["accepted"] as? Bool, true)
        await settle()
        let key = ClaudeCodeRuntime.sessionKey("sess-1")
        var task = try XCTUnwrap(island.model.tasks.first { $0.key == key })
        XCTAssertEqual(task.title, "Release prep")
        XCTAssertEqual(island.model.provider(for: key), .claudeCode)
        XCTAssertFalse(task.entries.contains { $0.text.chinese.contains("Old answer") })
        XCTAssertFalse(task.terminal, "an interrupt marker from an earlier turn must not cancel the current one")

        let handle = try FileHandle(forWritingTo: transcript); try handle.seekToEnd()
        try handle.write(contentsOf: Data((record(["type": "assistant", "uuid": "a1", "requestId": "r1", "message": ["id": "m1", "model": "claude-opus-5-5",
            "content": [["type": "text", "text": "All tests pass."]], "usage": ["input_tokens": 100, "output_tokens": 20]]])).utf8))
        try handle.close()
        _ = hook("Stop")
        await settle()
        task = try XCTUnwrap(island.model.tasks.first { $0.key == key })
        XCTAssertEqual(task.activityStatus, .completed)
        XCTAssertEqual(task.tokens, 120)
        XCTAssertEqual(task.model, "Opus 5.5")
        XCTAssertEqual(task.entries.last { $0.kind == .result }?.text.chinese, "All tests pass.")

        // A held permission prompt is withdrawn when the helper disconnects.
        XCTAssertEqual(hook("UserPromptSubmit")?["accepted"] as? Bool, true)
        let reply = hook("PermissionRequest", ["tool_name": "Bash", "tool_use_id": "toolu_2", "tool_input": ["command": "rm -rf build"]], wait: true)
        XCTAssertEqual(reply?["pending"] as? Bool, true)
        await settle()
        task = try XCTUnwrap(island.model.tasks.first { $0.key == key })
        XCTAssertTrue(task.requests.isEmpty, "closing the helper connection hands the prompt back to the terminal")
        XCTAssertEqual(runtime.status, .connected)
    }
}

private final class MessageBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [ClaudeCodeBridgeMessage] = []
    func append(_ message: ClaudeCodeBridgeMessage) { lock.lock(); storage.append(message); lock.unlock() }
    var messages: [ClaudeCodeBridgeMessage] { lock.lock(); defer { lock.unlock() }; return storage }
}
