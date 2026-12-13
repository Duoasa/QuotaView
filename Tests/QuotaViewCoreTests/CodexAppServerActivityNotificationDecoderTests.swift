import Foundation
import XCTest
@testable import QuotaViewCore

final class CodexAppServerActivityNotificationDecoderTests: XCTestCase {
    func testLocalRolloutKeepsOnlyLifecycleAndTokenFields() throws {
        let sessionHash = CodexActivityPrivacy.hashIdentifier(
            "private-session"
        )
        let turnHash = CodexActivityPrivacy.hashIdentifier("private-turn")
        var decoder = CodexLocalRolloutLineDecoder(
            sessionHash: sessionHash,
            workspaceName: "widget"
        )

        let started = try XCTUnwrap(
            decoder.decode(line: Data(
                #"{"timestamp":"2026-09-04T00:00:00.000Z","type":"event_msg","ordinal":1,"payload":{"type":"task_started","turn_id":"private-turn","private_prompt":"do not retain"}}"#.utf8
            ))
        )
        guard case .activity(let startedEvent) = started.update else {
            return XCTFail("Expected task start")
        }
        XCTAssertEqual(startedEvent.event, .userPromptSubmit)
        XCTAssertEqual(startedEvent.source, .localRollout)
        XCTAssertEqual(startedEvent.sessionHash, sessionHash)
        XCTAssertEqual(startedEvent.turnHash, turnHash)
        XCTAssertEqual(startedEvent.workspaceName, "widget")

        let tokens = try XCTUnwrap(
            decoder.decode(line: Data(
                #"{"timestamp":"2026-09-04T00:00:01.000Z","type":"event_msg","ordinal":2,"payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":90,"output_tokens":10,"total_tokens":100},"last_token_usage":{"input_tokens":18,"output_tokens":2,"total_tokens":20}},"rate_limits":{"private":"ignored"}}}"#.utf8
            ))
        )
        guard case .tokenUsage(let tokenUpdate) = tokens.update else {
            return XCTFail("Expected token usage")
        }
        XCTAssertEqual(tokenUpdate.sessionHash, sessionHash)
        XCTAssertEqual(tokenUpdate.turnHash, turnHash)
        XCTAssertEqual(tokenUpdate.cumulativeTotalTokens, 100)
        XCTAssertEqual(tokenUpdate.lastReportedTotalTokens, 20)

        let completed = try XCTUnwrap(
            decoder.decode(line: Data(
                #"{"timestamp":"2026-09-04T00:00:02.000Z","type":"event_msg","ordinal":3,"payload":{"type":"task_complete","turn_id":"private-turn","last_agent_message":"do not retain"}}"#.utf8
            ))
        )
        guard case .activity(let completedEvent) = completed.update else {
            return XCTFail("Expected task completion")
        }
        XCTAssertEqual(completedEvent.event, .stop)
        XCTAssertEqual(
            completedEvent.turnCompletionStatus,
            .completed
        )
        XCTAssertFalse(String(reflecting: started).contains("private-turn"))
        XCTAssertFalse(String(reflecting: completed).contains("do not retain"))
    }

    func testLocalRolloutParsesDirectAndWrappedPlansAsCountsOnly()
        throws {
        let sessionHash = CodexActivityPrivacy.hashIdentifier("session")
        var decoder = CodexLocalRolloutLineDecoder(
            sessionHash: sessionHash
        )
        _ = decoder.decode(line: Data(
            #"{"type":"event_msg","ordinal":1,"payload":{"type":"task_started","turn_id":"turn"}}"#.utf8
        ))

        let direct = try XCTUnwrap(
            decoder.decode(line: Data(
                #"{"type":"response_item","ordinal":2,"payload":{"type":"function_call","name":"update_plan","arguments":"{\"explanation\":\"private\",\"plan\":[{\"step\":\"private first\",\"status\":\"completed\"},{\"step\":\"private second\",\"status\":\"in_progress\"}] }"}}"#.utf8
            ))
        )
        guard case .activity(let directEvent) = direct.update else {
            return XCTFail("Expected direct plan")
        }
        XCTAssertEqual(
            directEvent.planProgress,
            CodexActivityPlanProgress(
                completedSteps: 1,
                inProgressSteps: 1,
                pendingSteps: 0
            )
        )
        XCTAssertEqual(directEvent.planSource, .localRollout)

        let wrappedObject: [String: Any] = [
            "type": "response_item",
            "ordinal": 3,
            "payload": [
                "type": "custom_tool_call",
                "name": "exec",
                "input": """
                // tools.update_plan({plan:[{status:'completed'}]})
                const privateText = "tools.update_plan({plan:[{status:'completed'}]})";
                await tools.update_plan({plan:[
                  {step:'private first',status:'completed'},
                  {step:'private second',status:'in_progress'},
                  {step:'private third',status:'pending'}
                ]});
                """
            ]
        ]
        let wrappedLine = try JSONSerialization.data(
            withJSONObject: wrappedObject
        )
        let wrapped = try XCTUnwrap(decoder.decode(line: wrappedLine))
        guard case .activity(let wrappedEvent) = wrapped.update else {
            return XCTFail("Expected wrapped plan")
        }
        XCTAssertEqual(
            wrappedEvent.planProgress,
            CodexActivityPlanProgress(
                completedSteps: 1,
                inProgressSteps: 1,
                pendingSteps: 1
            )
        )
        XCTAssertFalse(String(reflecting: wrapped).contains("private first"))
        XCTAssertFalse(String(reflecting: wrapped).contains("privateText"))
    }

    func testLocalRolloutIgnoresContentRecordsAndMalformedCounts() {
        var decoder = CodexLocalRolloutLineDecoder(
            sessionHash: CodexActivityPrivacy.hashIdentifier("session")
        )
        XCTAssertNil(decoder.decode(line: Data(
            #"{"type":"response_item","payload":{"type":"message","content":[{"text":"private response"}]}}"#.utf8
        )))
        XCTAssertNil(decoder.decode(line: Data(
            #"{"type":"response_item","payload":{"type":"reasoning","summary":["private reasoning"]}}"#.utf8
        )))
        _ = decoder.decode(line: Data(
            #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"turn"}}"#.utf8
        ))
        XCTAssertNil(decoder.decode(line: Data(
            #"{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":20.5},"last_token_usage":{"total_tokens":10}}}}"#.utf8
        )))
        XCTAssertNil(decoder.decode(line: Data(repeating: 0x20, count:
            CodexLocalRolloutLineDecoder.maximumLineBytes + 1
        )))
    }

    func testLocalRolloutClientReplaysOnlyActiveTurnThenTailsCompletion()
        async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sessions = root
            .appendingPathComponent("sessions/2026/09/04", isDirectory: true)
        try FileManager.default.createDirectory(
            at: sessions,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }

        let rollout = sessions.appendingPathComponent("active.jsonl")
        let initial = """
        {"type":"session_meta","payload":{"id":"private-session","cwd":"/private/widget"}}
        {"type":"event_msg","ordinal":1,"payload":{"type":"task_started","turn_id":"private-turn"}}
        {"type":"event_msg","ordinal":2,"payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":100},"last_token_usage":{"total_tokens":20}}}}

        """
        try Data(initial.utf8).write(to: rollout)

        let sink = LocalRolloutSink()
        let client = CodexLocalRolloutActivityClient(
            configuration: .init(
                isEnabled: true,
                codexHomeURL: root,
                pollIntervalSeconds: 0.1,
                candidateRefreshSeconds: 0.1,
                maximumCandidateCount: 2,
                startupTailBytes: 1_048_576
            )
        )
        await client.start(
            handler: { record, replay in
                await sink.append(record: record, replay: replay)
            },
            connectionStateHandler: { state in
                await sink.append(state: state)
            }
        )
        try await Task.sleep(nanoseconds: 300_000_000)

        let handle = try FileHandle(forWritingTo: rollout)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(
            "{\"type\":\"event_msg\",\"ordinal\":3,\"payload\":{\"type\":\"task_complete\",\"turn_id\":\"private-turn\"}}\n".utf8
        ))
        try handle.close()
        try await Task.sleep(nanoseconds: 300_000_000)
        await client.stop()

        let result = await sink.snapshot()
        XCTAssertTrue(result.states.contains(.connected))
        XCTAssertEqual(result.records.filter(\.replay).count, 2)
        XCTAssertEqual(result.records.filter { !$0.replay }.count, 1)
        guard case .activity(let completion) = result.records.last?.record.update
        else {
            return XCTFail("Expected tailed completion")
        }
        XCTAssertEqual(completion.event, .stop)
    }

    func testFileNotificationDeliversCompletedLineBeforeNextScheduledPoll() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sessions = root.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = sessions.appendingPathComponent("watched.jsonl")
        try Data((#"{"type":"session_meta","payload":{"id":"fixture","source":"cli"}}"# + "\n").utf8).write(to: file)
        let client = CodexLocalRolloutActivityClient(configuration: .init(isEnabled: true, codexHomeURL: root,
            pollIntervalSeconds: 120, candidateRefreshSeconds: 120))
        let ready = expectation(description: "Finished first directory scan")
        let start = expectation(description: "Received appended turn without a periodic poll")
        let sink = LocalRolloutSink()
        await client.start(handler: { record, replay in
            await sink.append(record: record, replay: replay)
            if case .activity(let event) = record.update, event.event == .userPromptSubmit { start.fulfill() }
        }, connectionStateHandler: { _ in }, healthHandler: { if $0 == .ready { ready.fulfill() } })
        await fulfillment(of: [ready], timeout: 3)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"type":"event_msg","payload":{"type":"task_started","#.utf8))
        try await Task.sleep(for: .milliseconds(30))
        let incomplete = await sink.snapshot()
        XCTAssertTrue(incomplete.records.isEmpty)
        try handle.write(contentsOf: Data((#""turn_id":"next"}}"# + "\n").utf8))
        await fulfillment(of: [start], timeout: 3)
        await client.stop()
        let delivered = await sink.snapshot().records
        XCTAssertEqual(delivered.count, 1)
        XCTAssertEqual(delivered.first?.replay, false)
    }

    func testNewDateDirectoryAndPartialHeaderWakeDiscoveryBeforeScheduledPoll() async throws {
        let manager = FileManager.default
        let home = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: home) }
        let client = CodexLocalRolloutActivityClient(configuration: .init(isEnabled: true, codexHomeURL: home,
            pollIntervalSeconds: 120, candidateRefreshSeconds: 120))
        let initial = expectation(description: "Started before the sessions tree exists")
        let first = expectation(description: "First session in a new date directory")
        let second = expectation(description: "Another session in the same directory")
        let sink = LocalRolloutSink()
        await client.start(handler: { record, replay in
            await sink.append(record: record, replay: replay)
            guard case .activity(let event) = record.update, event.event == .userPromptSubmit else { return }
            switch record.threadIdentity?.threadID {
            case "first": first.fulfill()
            case "second": second.fulfill()
            default: break
            }
        }, connectionStateHandler: { _ in }, healthHandler: { if $0 == .waitingForRecords { initial.fulfill() } })
        await fulfillment(of: [initial], timeout: 3)
        let utc = ISO8601DateFormatter()
        let day = utc.string(from: Date()).prefix(10).replacingOccurrences(of: "-", with: "/")
        let directory = home.appendingPathComponent("sessions/" + day, isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("first.jsonl")
        let prefix = #"{"type":"session_meta","payload":{"id":""#
        try Data(prefix.utf8).write(to: file)
        try await Task.sleep(for: .milliseconds(100))
        let partial = await sink.snapshot()
        XCTAssertTrue(partial.records.isEmpty)
        func suffix(_ id: String) -> Data {
            let headerEnd = id + "\",\"source\":\"cli\"}}\n"
            let started = #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"turn"}}"#
            return Data((headerEnd + started + "\n").utf8)
        }
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: suffix("first"))
        try handle.close()
        await fulfillment(of: [first], timeout: 3)
        try (Data(prefix.utf8) + suffix("second")).write(to: directory.appendingPathComponent("second.jsonl"), options: .atomic)
        await fulfillment(of: [second], timeout: 3)
        await client.stop()
        let records = await sink.snapshot().records
        XCTAssertEqual(records.compactMap { $0.record.threadIdentity?.threadID }, ["first", "second"])
    }

    func testDirectoryRecheckDuringDeliveryDiscoversAnotherConversation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sessions = root.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func rollout(_ id: String) -> Data {
            Data(("""
            {"type":"session_meta","payload":{"id":"\(id)","source":"cli"}}
            {"type":"event_msg","payload":{"type":"task_started","turn_id":"turn"}}
            """ + "\n").utf8)
        }
        try rollout("first").write(to: sessions.appendingPathComponent("first.jsonl"))
        let second = sessions.appendingPathComponent("second.jsonl")
        let bytes = rollout("second")
        let client = CodexLocalRolloutActivityClient(configuration: .init(isEnabled: true, codexHomeURL: root,
            pollIntervalSeconds: 120, candidateRefreshSeconds: 120))
        let secondStart = expectation(description: "Recheck runs after in-flight delivery ends")
        await client.start(handler: { record, _ in
            guard case .activity(let event) = record.update, event.event == .userPromptSubmit else { return }
            if record.threadIdentity?.threadID == "first" {
                do { try bytes.write(to: second) } catch { XCTFail("Fixture write failed"); return }
                await client.recheck()
            } else if record.threadIdentity?.threadID == "second" { secondStart.fulfill() }
        }, connectionStateHandler: { _ in })
        await fulfillment(of: [secondStart], timeout: 3)
        await client.stop()
    }

    func testBootstrapWindowStartingExactlyOnNewlineRetainsFirstFullRecord() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = root.appendingPathComponent("sessions/2026/10/01")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let limit = 1_048_576
        var data = Data(#"{"type":"session_meta","payload":{"id":"edge-session","source":"cli"}}"#.utf8)
        data.append(10)
        let start = Data(#"{"type":"event_msg","payload":{"type":"task_started","turn_id":"edge-turn"}}"#.utf8)
        data.append(start)
        data.append(10)
        data.append(Data(repeating: 32, count: limit - start.count - 2))
        data.append(10)
        try data.write(to: directory.appendingPathComponent("active.jsonl"))

        let client = CodexLocalRolloutActivityClient(configuration: .init(isEnabled: true, codexHomeURL: root, startupTailBytes: limit))
        let sink = LocalRolloutSink()
        let finished = expectation(description: "initial poll completed")
        finished.assertForOverFulfill = false
        await client.start(handler: { record, replay in await sink.append(record: record, replay: replay) },
                           connectionStateHandler: { _ in }, healthHandler: { health in
            if health == .ready || health == .receiving { finished.fulfill() }
        })
        await fulfillment(of: [finished], timeout: 5)
        await client.stop()
        let snapshot = await sink.snapshot()
        XCTAssertTrue(snapshot.records.contains { item in
            if case .activity(let event) = item.record.update { return item.replay && event.event == .userPromptSubmit }
            return false
        })
    }

    func testSessionHashesMatchPersistedUTF8Identities() {
        XCTAssertEqual(CodexActivityPrivacy.hashIdentifier("任务/é/🌙"), "60dc17bf781b066822b68b38c7d385de9a4f5e72b6578b1957b1f652d4cb6c60")
    }

    func testNativePlanKeepsOnlyStatusCountsAndHashedIdentifiers()
        throws {
        let line = #"{"method":"turn/plan/updated","emittedAtMs":1788451200123,"params":{"threadId":"private-thread","turnId":"private-turn","explanation":"private explanation","plan":[{"step":"private first","status":"completed"},{"step":"private second","status":"inProgress"},{"step":"private third","status":"pending"},{"step":"private fourth","status":"pending"}]}}"#

        let event = try XCTUnwrap(
            CodexAppServerActivityNotificationDecoder.decode(line: line)
        )

        XCTAssertEqual(event.schemaVersion, 3)
        XCTAssertEqual(event.event, .preToolUse)
        XCTAssertEqual(event.source, .appServer)
        XCTAssertEqual(event.planSource, .appServer)
        XCTAssertEqual(
            event.sessionHash,
            CodexActivityPrivacy.hashIdentifier("private-thread")
        )
        XCTAssertEqual(
            event.turnHash,
            CodexActivityPrivacy.hashIdentifier("private-turn")
        )
        XCTAssertEqual(
            event.planProgress,
            CodexActivityPlanProgress(
                completedSteps: 1,
                inProgressSteps: 1,
                pendingSteps: 2
            )
        )
        XCTAssertEqual(
            event.occurredAt.timeIntervalSince1970,
            1_788_451_200.123,
            accuracy: 0.0001
        )
        let reflected = String(reflecting: event)
        XCTAssertFalse(reflected.contains("private first"))
        XCTAssertFalse(reflected.contains("private explanation"))
        XCTAssertFalse(reflected.contains("private-thread"))
    }

    func testTurnOutcomesKeepCompletionTruth() throws {
        let completed = try XCTUnwrap(decodeTurn(status: "completed"))
        XCTAssertEqual(completed.event, .stop)
        XCTAssertEqual(completed.turnCompletionStatus, .completed)
        XCTAssertEqual(
            CodexActivityReducer.snapshot(for: completed)?
                .approximateProgressFraction,
            1
        )

        let interrupted = try XCTUnwrap(decodeTurn(status: "interrupted"))
        XCTAssertEqual(interrupted.event, .interrupt)
        XCTAssertEqual(interrupted.turnCompletionStatus, .interrupted)
        XCTAssertEqual(
            CodexActivityReducer.snapshot(for: interrupted)?.state,
            .standby
        )
        XCTAssertNil(
            CodexActivityReducer.snapshot(for: interrupted)?
                .approximateProgressFraction
        )

        let failed = try XCTUnwrap(decodeTurn(status: "failed"))
        XCTAssertEqual(failed.event, .stop)
        XCTAssertEqual(failed.turnCompletionStatus, .failed)
        XCTAssertEqual(
            CodexActivityReducer.snapshot(for: failed)?.state,
            .error
        )
        XCTAssertNil(
            CodexActivityReducer.snapshot(for: failed)?
                .approximateProgressFraction
        )
        XCTAssertNil(decodeTurn(status: "unknown"))
    }

    func testGoalAndWaitNotificationsDoNotInventPlanProgress() throws {
        let goal = try XCTUnwrap(
            CodexAppServerActivityNotificationDecoder.decode(
                line: #"{"method":"thread/goal/updated","params":{"threadId":"thread","turnId":"turn","goal":{"objective":"private objective","status":"active"}}}"#
            )
        )
        XCTAssertEqual(goal.toolCategory, .goal)
        XCTAssertEqual(goal.goalStatus, .active)
        XCTAssertNil(goal.planProgress)
        XCTAssertNil(
            CodexActivityReducer.snapshot(for: goal)?
                .approximateProgressFraction
        )
        XCTAssertFalse(String(reflecting: goal).contains("private objective"))

        let approval = try XCTUnwrap(
            CodexAppServerActivityNotificationDecoder.decode(
                line: #"{"method":"thread/status/changed","params":{"threadId":"thread","status":{"type":"active","activeFlags":["waitingOnApproval"]}}}"#
            )
        )
        XCTAssertEqual(approval.waitReason, .approval)
        XCTAssertEqual(
            CodexActivityReducer.snapshot(for: approval)?.operationKey,
            .awaitingApproval
        )

        let userInput = try XCTUnwrap(
            CodexAppServerActivityNotificationDecoder.decode(
                line: #"{"method":"thread/status/changed","params":{"threadId":"thread","status":{"type":"active","activeFlags":["waitingOnUserInput"]}}}"#
            )
        )
        XCTAssertEqual(userInput.waitReason, .userInput)
        XCTAssertEqual(
            CodexActivityReducer.snapshot(for: userInput)?.operationKey,
            .awaitingUserInput
        )
    }

    func testTokenUsageKeepsOnlyCountsAndHashedTurnIdentity() throws {
        let line = #"{"method":"thread/tokenUsage/updated","emittedAtMs":1788451200456,"params":{"threadId":"private-thread","turnId":"private-turn","tokenUsage":{"total":{"inputTokens":12000,"cachedInputTokens":9000,"outputTokens":800,"reasoningOutputTokens":200,"totalTokens":13000},"last":{"inputTokens":4000,"cachedInputTokens":3000,"outputTokens":500,"reasoningOutputTokens":100,"totalTokens":4500},"modelContextWindow":272000}}}"#

        let update = try XCTUnwrap(
            CodexAppServerActivityNotificationDecoder.decodeTokenUsage(
                line: line
            )
        )

        XCTAssertEqual(
            update.sessionHash,
            CodexActivityPrivacy.hashIdentifier("private-thread")
        )
        XCTAssertEqual(
            update.turnHash,
            CodexActivityPrivacy.hashIdentifier("private-turn")
        )
        XCTAssertEqual(update.cumulativeTotalTokens, 13_000)
        XCTAssertEqual(update.lastReportedTotalTokens, 4_500)
        XCTAssertEqual(
            update.occurredAt.timeIntervalSince1970,
            1_788_451_200.456,
            accuracy: 0.0001
        )
        XCTAssertFalse(String(reflecting: update).contains("private-thread"))
        XCTAssertFalse(String(reflecting: update).contains("private-turn"))
        XCTAssertNil(
            CodexAppServerActivityNotificationDecoder.decode(line: line)
        )
    }

    func testMalformedTokenUsageIsRejected() {
        XCTAssertNil(
            CodexAppServerActivityNotificationDecoder.decodeTokenUsage(
                line: #"{"method":"thread/tokenUsage/updated","params":{"threadId":"thread","turnId":"turn","tokenUsage":{"total":{"totalTokens":100},"last":{"totalTokens":101}}}}"#
            )
        )
        XCTAssertNil(
            CodexAppServerActivityNotificationDecoder.decodeTokenUsage(
                line: #"{"method":"thread/tokenUsage/updated","params":{"threadId":"thread","turnId":"turn","tokenUsage":{"total":{"totalTokens":100.5},"last":{"totalTokens":20}}}}"#
            )
        )
        XCTAssertNil(
            CodexAppServerActivityNotificationDecoder.decodeTokenUsage(
                line: #"{"method":"thread/tokenUsage/updated","params":{"threadId":"thread","turnId":"","tokenUsage":{"total":{"totalTokens":100},"last":{"totalTokens":20}}}}"#
            )
        )
    }

    func testMalformedUnknownAndOversizedPlansAreRejected() throws {
        XCTAssertNil(
            CodexAppServerActivityNotificationDecoder.decode(
                line: #"{"id":1,"result":{}}"#
            )
        )
        XCTAssertNil(
            CodexAppServerActivityNotificationDecoder.decode(
                line: #"{"method":"turn/plan/updated","params":{"threadId":"thread","turnId":"turn","plan":[{"status":"doing"}]}}"#
            )
        )

        let plan = (0...CodexActivityPlanProgress.maximumStepCount).map {
            ["step": "private \($0)", "status": "pending"]
        }
        let object: [String: Any] = [
            "method": "turn/plan/updated",
            "params": [
                "threadId": "thread",
                "turnId": "turn",
                "plan": plan
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: object)
        XCTAssertNil(
            CodexAppServerActivityNotificationDecoder.decode(data: data)
        )
    }

    private func decodeTurn(
        status: String
    ) -> CodexActivityEvent? {
        CodexAppServerActivityNotificationDecoder.decode(
            line: """
            {"method":"turn/completed","params":{"threadId":"thread","turn":{"id":"turn","status":"\(status)"}}}
            """
        )
    }
}

private actor LocalRolloutSink {
    private(set) var records: [(
        record: CodexLocalRolloutDecodedRecord,
        replay: Bool
    )] = []
    private(set) var states: [CodexSharedAppServerConnectionState] = []

    func append(record: CodexLocalRolloutDecodedRecord, replay: Bool) {
        records.append((record, replay))
    }

    func append(state: CodexSharedAppServerConnectionState) {
        states.append(state)
    }

    func snapshot() -> (
        records: [(record: CodexLocalRolloutDecodedRecord, replay: Bool)],
        states: [CodexSharedAppServerConnectionState]
    ) {
        (records, states)
    }
}
