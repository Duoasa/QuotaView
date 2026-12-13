import Darwin
import Foundation
import os

/// A privacy-bounded projection of one Claude Code transcript line.
public enum ClaudeCodeTranscriptRecord: Equatable, Sendable {
    case customTitle(String)
    case summary(String)
    /// A typed user prompt. Tool results, meta and interrupt markers are excluded.
    case userPrompt(String)
    case interrupted
    case requestBoundary(Date)
    case assistantText(messageID: String, text: String)
    case toolUse(id: String, name: String, input: String)
    case toolResult(toolUseID: String, text: String, isError: Bool)
    case invalidUsage
    case usage(key: String, model: String, usage: ClaudeCodeTokenUsage, timestamp: Date?)
}

public enum ClaudeCodeTranscriptDecoder {
    public static let maximumLineBytes = 4_194_304
    static let maximumTextBytes = 65_536

    /// Main-thread records only; sidechain (subagent) lines belong to the agent transcript.
    public static func records(_ line: Data, includeSidechain: Bool = false) -> [ClaudeCodeTranscriptRecord] {
        guard !line.isEmpty, line.count <= maximumLineBytes,
              let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let type = object["type"] as? String else { return [] }
        if !includeSidechain, object["isSidechain"] as? Bool == true { return [] }
        switch type {
        case "custom-title":
            return text(object["customTitle"] ?? object["title"]).map { [.customTitle($0)] } ?? []
        case "summary":
            return text(object["summary"]).map { [.summary($0)] } ?? []
        case "user":
            let records = userRecords(object)
            guard records.contains(where: { if case .userPrompt = $0 { return true }; if case .toolResult = $0 { return true }; return false }),
                  let date = LocalLogTimestamp.date(object["timestamp"]) else { return records }
            return [.requestBoundary(date)] + records
        case "assistant":
            return assistantRecords(object)
        default:
            return []
        }
    }

    private static func userRecords(_ object: [String: Any]) -> [ClaudeCodeTranscriptRecord] {
        guard let message = object["message"] as? [String: Any] else { return [] }
        let meta = object["isMeta"] as? Bool == true || object["isCompactSummary"] as? Bool == true
        if let content = message["content"] as? String {
            if isInterrupt(content) { return [.interrupted] }
            guard !meta, !isCommandEnvelope(content), let prompt = text(content) else { return [] }
            return [.userPrompt(prompt)]
        }
        var records: [ClaudeCodeTranscriptRecord] = []
        var promptParts: [String] = []
        for part in message["content"] as? [[String: Any]] ?? [] {
            switch part["type"] as? String {
            case "tool_result":
                guard let id = part["tool_use_id"] as? String, !id.isEmpty else { continue }
                records.append(.toolResult(toolUseID: id, text: bounded(resultText(part["content"])),
                                           isError: part["is_error"] as? Bool == true))
            case "text":
                guard let value = part["text"] as? String else { continue }
                if isInterrupt(value) { records.append(.interrupted) }
                else if !meta, !isCommandEnvelope(value) { promptParts.append(value) }
            default: continue
            }
        }
        if let prompt = text(promptParts.joined(separator: "\n")) { records.insert(.userPrompt(prompt), at: 0) }
        return records
    }

    private static func assistantRecords(_ object: [String: Any]) -> [ClaudeCodeTranscriptRecord] {
        guard let message = object["message"] as? [String: Any] else { return [] }
        let messageID = message["id"] as? String ?? object["uuid"] as? String ?? ""
        var records: [ClaudeCodeTranscriptRecord] = []
        var texts: [String] = []
        for part in message["content"] as? [[String: Any]] ?? [] {
            switch part["type"] as? String {
            case "text":
                if let value = part["text"] as? String, !value.isEmpty { texts.append(value) }
            case "tool_use":
                guard let id = part["id"] as? String, !id.isEmpty, let name = part["name"] as? String else { continue }
                let input: String
                if let value = part["input"], JSONSerialization.isValidJSONObject(["v": value]),
                   let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]) {
                    input = bounded(String(decoding: data, as: UTF8.self))
                } else { input = "" }
                records.append(.toolUse(id: id, name: name, input: input))
            default: continue // Thinking blocks are private reasoning.
            }
        }
        // One response streams as several lines; each line's uuid names its own blocks.
        let textID = object["uuid"] as? String ?? messageID
        if !textID.isEmpty, let joined = text(texts.joined(separator: "\n"), limit: maximumTextBytes) {
            records.insert(.assistantText(messageID: textID, text: joined), at: 0)
        }
        if let usage = usageRecord(in: object, message: message, id: messageID) { records.append(usage) }
        return records
    }

    /// Usage history includes sidechains, but never needs prompt, tool or assistant text.
    static func usageRecord(_ line: Data) -> ClaudeCodeTranscriptRecord? {
        guard !line.isEmpty, line.count <= maximumLineBytes,
              mayContainUsage(line),
              let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              object["type"] as? String == "assistant",
              let message = object["message"] as? [String: Any] else { return nil }
        return usageRecord(in: object, message: message, id: message["id"] as? String ?? object["uuid"] as? String ?? "")
    }

    // A literal key can start only at a quote. Escaped ASCII in the key, or
    // a UTF-16/32 record, must go through Foundation's ordinary decoder.
    private static func mayContainUsage(_ line: Data) -> Bool {
        let key: StaticString = "usage\""
        let asciiEscape: StaticString = "\\u00"
        return line.withUnsafeBytes { bytes in
            guard var cursor = bytes.baseAddress else { return false }
            let end = cursor + bytes.count
            let suffixLength = key.utf8CodeUnitCount
            while end - cursor > suffixLength,
                  let quote = memchr(cursor, 0x22, end - cursor - suffixLength) {
                cursor = UnsafeRawPointer(quote) + 1
                if memcmp(cursor, key.utf8Start, suffixLength) == 0 { return true }
            }
            return memmem(bytes.baseAddress, bytes.count, asciiEscape.utf8Start, asciiEscape.utf8CodeUnitCount) != nil
                || memchr(bytes.baseAddress, 0, bytes.count) != nil
        }
    }

    private static func usageRecord(in object: [String: Any], message: [String: Any], id: String) -> ClaudeCodeTranscriptRecord? {
        let model = message["model"] as? String ?? ""
        guard let raw = message["usage"], !(raw is NSNull), model != "<synthetic>" else { return nil }
        guard let counters = raw as? [String: Any], let usage = ClaudeCodeTokenUsage(usage: counters) else { return .invalidUsage }
        let request = object["requestId"] as? String ?? ""
        guard !id.isEmpty || !request.isEmpty else { return nil }
        return .usage(key: id + ":" + request, model: model, usage: usage, timestamp: LocalLogTimestamp.date(object["timestamp"]))
    }

    private static func resultText(_ value: Any?) -> String {
        if let text = value as? String { return text }
        return (value as? [[String: Any]] ?? []).compactMap { part in
            part["type"] as? String == "text" ? part["text"] as? String : nil
        }.joined(separator: "\n")
    }

    static func isInterrupt(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[Request interrupted by user")
    }

    private static func isCommandEnvelope(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["<command-name>", "<command-message>", "<local-command-", "<bash-input>", "<bash-stdout>",
                "<bash-stderr>", "<system-reminder>", "<user-prompt-submit-hook>", "Caveat:"].contains { trimmed.hasPrefix($0) }
    }

    private static func text(_ value: Any?, limit: Int = 4_096) -> String? {
        guard let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : bounded(trimmed, limit: limit)
    }

    static func bounded(_ value: String, limit: Int = maximumTextBytes) -> String {
        guard value.utf8.count > limit else { return value }
        var prefix = String(decoding: value.utf8.prefix(limit), as: UTF8.self)
        // A cut inside a multi-byte scalar decodes as one replacement character.
        if prefix.hasSuffix("\u{FFFD}") { prefix.removeLast() }
        return prefix
    }
}

/// Reads appended JSONL lines from one private, regular transcript file.
/// A truncated or replaced file restarts at its beginning.
public struct ClaudeCodeTranscriptTail: Sendable {
    public let path: String
    public private(set) var offset: UInt64
    private var lines = LocalLogLines(limit: ClaudeCodeTranscriptDecoder.maximumLineBytes)
    private var identity: (device: dev_t, inode: ino_t)?

    public init(path: String, offset: UInt64 = 0) {
        self.path = path
        self.offset = offset
    }

    public static func fileSize(_ path: String) -> UInt64? {
        LocalLogFileStamp(URL(fileURLWithPath: path), owned: true)?.size
    }

    mutating func readUsage(maximumBytes: Int, expected: LocalLogFileStamp,
                            receive: (ClaudeCodeTranscriptRecord) -> Void) -> Int {
        // Keep normal incremental reads on the streaming path.
        if expected.size <= offset || expected.size - offset < 131_072 || maximumBytes < 131_072 {
            return read(maximumBytes: maximumBytes, expected: expected) { line in
                if let record = ClaudeCodeTranscriptDecoder.usageRecord(line) { receive(record) }
            }
        }
        var lines: [Data] = []
        var bytes = 0

        func flush() {
            guard !lines.isEmpty else { return }
            let groups = min(4, (lines.count + 63) / 64)
            if groups == 1 {
                for line in lines {
                    if let record = ClaudeCodeTranscriptDecoder.usageRecord(line) { receive(record) }
                }
            } else {
                let batch = lines
                // Workers decode independent lines. Reduce the results in transcript order
                // so an earlier occurrence of a response still owns its usage.
                let results = OSAllocatedUnfairLock(initialState: Array(repeating: [ClaudeCodeTranscriptRecord](), count: groups))
                DispatchQueue.concurrentPerform(iterations: groups) { group in
                    let range = (batch.count * group / groups)..<(batch.count * (group + 1) / groups)
                    let records = batch[range].compactMap(ClaudeCodeTranscriptDecoder.usageRecord)
                    results.withLock { $0[group] = records }
                }
                for group in results.withLock({ $0 }) {
                    for record in group { receive(record) }
                }
            }
            lines.removeAll(keepingCapacity: true)
            bytes = 0
        }

        let consumed = read(maximumBytes: maximumBytes, expected: expected) { line in
            lines.append(line)
            bytes += line.count
            if lines.count >= 2048 || bytes >= 2_097_152 { flush() }
        }
        flush()
        return consumed
    }

    public mutating func readLines(maximumBytes: Int = 4_194_304) -> [Data] {
        var result: [Data] = []
        _ = read(maximumBytes: maximumBytes, expected: nil) { result.append($0) }
        return result
    }

    /// Pin accounting reads to the file that was enumerated. Bytes consumed are independent of cursor resets.
    mutating func read(maximumBytes: Int, expected: LocalLogFileStamp?, body: (Data) -> Void) -> Int {
        guard maximumBytes > 0 else { return 0 }
        let descriptor = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { return 0 }
        defer { Darwin.close(descriptor) }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, let stamp = LocalLogFileStamp(metadata, owned: true),
              expected.map({ stamp.continues($0) }) ?? true else { return 0 }
        if let identity, identity.device != stamp.device || identity.inode != stamp.inode || stamp.size < offset {
            offset = 0; lines = LocalLogLines(limit: ClaudeCodeTranscriptDecoder.maximumLineBytes)
        } else if stamp.size < offset {
            offset = 0
        }
        identity = (stamp.device, stamp.inode)
        guard stamp.size > offset, lseek(descriptor, off_t(offset), SEEK_SET) >= 0 else { return 0 }
        let end = expected?.size ?? stamp.size
        guard offset < end else { return 0 }
        let budget = Int(min(UInt64(maximumBytes), end - offset))
        var consumed = 0
        var buffer = [UInt8](repeating: 0, count: min(65_536, budget))
        buffer.withUnsafeMutableBytes { bytes in
            while consumed < budget {
                let count = Darwin.read(descriptor, bytes.baseAddress, min(bytes.count, budget - consumed))
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { break }
                lines.consume(UnsafeRawBufferPointer(rebasing: bytes[..<count]), body: body)
                consumed += count; offset += UInt64(count)
            }
        }
        return consumed
    }

    /// The first bytes, for title discovery without replaying a long history.
    public static func headLines(_ path: String, maximumBytes: Int = 262_144) -> [Data] {
        var tail = ClaudeCodeTranscriptTail(path: path)
        return tail.readLines(maximumBytes: maximumBytes)
    }
}
