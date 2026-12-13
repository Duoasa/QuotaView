import CryptoKit
import Darwin
import Foundation

/// Timestamp formats accepted by Codex and Claude transcripts, including numeric UTC offsets.
public enum LocalLogTimestamp {
    private final class Parsers: @unchecked Sendable {
        let lock = NSLock()
        let whole = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        init() { fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds] }
    }
    private static let parsers = Parsers()

    private static let seconds = Date.ISO8601FormatStyle(includingFractionalSeconds: false)
    private static let milliseconds = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    /// Canonical modern UTC log times are the common case. Keep all other spellings on
    /// the legacy parser, including offsets, extended fractions and unusual calendar dates.
    private static func canonicalDate(_ text: String) -> Date? {
        let count = text.utf8.count
        guard count == 20 || count == 24 else { return nil }
        let canonical = text.utf8.withContiguousStorageIfAvailable { bytes -> Bool in
            guard bytes[0] == 50, bytes[1] == 48, bytes[count - 1] == 90 else { return false }
            for index in 2..<(count - 1) {
                switch index {
                case 4, 7: if bytes[index] != 45 { return false }
                case 10: if bytes[index] != 84 { return false }
                case 13, 16: if bytes[index] != 58 { return false }
                case 19: if bytes[index] != 46 { return false }
                default: if !(48...57).contains(bytes[index]) { return false }
                }
            }
            func pair(_ start: Int) -> Int { Int(bytes[start] - 48) * 10 + Int(bytes[start + 1] - 48) }
            return (1...12).contains(pair(5)) && (1...31).contains(pair(8))
                && pair(11) < 24 && pair(14) < 60 && pair(17) < 60
        }
        guard canonical == true, let date = try? (count == 20 ? seconds : milliseconds).parse(text) else { return nil }
        // Match the millisecond precision and epoch conversion used by ISO8601DateFormatter.
        return Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000)
    }

    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        if let result = canonicalDate(text) { return result }
        return parsers.lock.withLock {
            parsers.fractional.date(from: text) ?? parsers.whole.date(from: text)
        }
    }

    /// Antigravity timestamps use the default ISO8601DateFormatter options.
    public static func wholeSecondsDate(_ text: String) -> Date? {
        if text.utf8.count == 20, let date = canonicalDate(text) { return date }
        return parsers.lock.withLock { parsers.whole.date(from: text) }
    }
}

/// Only the unfinished record survives between reads. Discard through the newline after an oversized record.
struct LocalLogLines: Sendable {
    private let limit: Int
    private var pending = Data()
    private var discarding: Bool

    init(limit: Int, discardingFirst: Bool = false) {
        self.limit = limit
        discarding = discardingFirst
    }

    mutating func consume(_ data: Data, body: (Data) -> Void) {
        data.withUnsafeBytes { consume($0, body: body) }
    }

    mutating func consume(_ bytes: UnsafeRawBufferPointer, body: (Data) -> Void) {
        guard var start = bytes.baseAddress, !bytes.isEmpty else { return }
        let end = start + bytes.count
        while start < end {
            let newline = memchr(start, Int32(0x0A), end - start)
            let count = (newline.map { UnsafeRawPointer($0) } ?? end) - start
            if !discarding {
                if count > limit - pending.count {
                    pending = Data()
                    discarding = true
                } else if newline != nil && pending.isEmpty {
                    if count > 0 { body(Data(bytes: start, count: count)) }
                } else {
                    pending.append(start.assumingMemoryBound(to: UInt8.self), count: count)
                    if newline != nil && !pending.isEmpty {
                        body(pending)
                        pending = Data()
                    }
                }
            }
            guard let newline else { break }
            discarding = false
            start = UnsafeRawPointer(newline) + 1
        }
    }
}

/// Nanosecond metadata detects replacements and same-size rewrites even when mtime is restored.
public struct LocalLogFileStamp: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    public let size: UInt64
    let modifiedSeconds: Int
    let modifiedNanos: Int
    let changedSeconds: Int
    let changedNanos: Int

    init?(_ info: stat, owned: Bool = false) {
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0,
              !owned || info.st_uid == getuid() else { return nil }
        device = info.st_dev; inode = info.st_ino; size = UInt64(info.st_size)
        modifiedSeconds = info.st_mtimespec.tv_sec; modifiedNanos = info.st_mtimespec.tv_nsec
        changedSeconds = info.st_ctimespec.tv_sec; changedNanos = info.st_ctimespec.tv_nsec
    }

    public init?(_ url: URL, owned: Bool = false) {
        var info = stat()
        let result = owned ? lstat(url.path, &info) : stat(url.path, &info)
        guard result == 0 else { return nil }
        self.init(info, owned: owned)
    }

    /// Inspect a name returned by readdir relative to the same open directory.
    public init?(ownedEntry name: String, inDirectory descriptor: Int32) {
        var info = stat()
        guard fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        self.init(info, owned: true)
    }

    /// Fixed-width little-endian components for a persistent source fingerprint.
    public func appendRevisionBytes(to data: inout Data) {
        let fields: [UInt64] = [UInt64(truncatingIfNeeded: device), inode, size,
                                UInt64(truncatingIfNeeded: modifiedSeconds), UInt64(truncatingIfNeeded: modifiedNanos),
                                UInt64(truncatingIfNeeded: changedSeconds), UInt64(truncatingIfNeeded: changedNanos)]
        fields.map(\.littleEndian).withUnsafeBytes { data.append(contentsOf: $0) }
    }

    var modified: Date { Date(timeIntervalSince1970: Double(modifiedSeconds) + Double(modifiedNanos) * 1e-9) }
    func continues(_ old: Self) -> Bool {
        device == old.device && inode == old.inode && (self == old || size > old.size)
    }
}

/// Reads complete lines from an owned transcript. Writers may replace old rows and
/// append in the same write, so verify the previous bytes before reusing decoded rows.
public struct VerifiedLocalLogTail: Sendable {
    private var previous: LocalLogFileStamp?
    private var digest: SHA256.Digest?
    private let maximumLineBytes: Int
    private var lines: LocalLogLines

    public init(maximumLineBytes: Int = 4_194_304) {
        self.maximumLineBytes = maximumLineBytes
        lines = LocalLogLines(limit: maximumLineBytes)
    }

    /// On failure the caller must discard this cursor and its unpublished rows.
    public mutating func read(_ file: URL, revision: LocalLogFileStamp,
                              reset: () -> Void, line: (Data) -> Void) -> Bool {
        let fd = file.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        }
        guard fd >= 0 else { return false }
        defer { close(fd) }
        func fileStamp() -> LocalLogFileStamp? {
            var info = stat()
            guard fstat(fd, &info) == 0 else { return nil }
            return LocalLogFileStamp(info, owned: true)
        }
        guard let opened = fileStamp(), opened.continues(revision) else { return false }
        var offset: UInt64 = 0
        var hash = SHA256()
        let capacity = Int(min(revision.size, 65_536))
        var buffer = [UInt8](repeating: 0, count: capacity)
        func readTo(_ end: UInt64, visit: (UnsafeRawBufferPointer) -> Void) -> Bool {
            buffer.withUnsafeMutableBytes { bytes in
                while offset < end {
                    guard !Task.isCancelled else { return false }
                    let count = Darwin.read(fd, bytes.baseAddress, Int(min(UInt64(bytes.count), end - offset)))
                    if count < 0, errno == EINTR { continue }
                    guard count > 0 else { return false }
                    visit(UnsafeRawBufferPointer(rebasing: bytes[..<count]))
                    offset += UInt64(count)
                }
                return true
            }
        }
        var append = false
        if let previous, revision.size >= previous.size {
            guard readTo(previous.size, visit: { hash.update(bufferPointer: $0) }) else { return false }
            append = hash.finalize() == digest
        }
        if !append {
            if offset != 0 {
                guard lseek(fd, 0, SEEK_SET) == 0 else { return false }
                offset = 0
                hash = SHA256()
            }
            lines = LocalLogLines(limit: maximumLineBytes)
            reset()
        }
        guard readTo(revision.size, visit: { bytes in
            hash.update(bufferPointer: bytes)
            lines.consume(bytes, body: line)
        }), let observed = fileStamp() else { return false }
        let result = hash.finalize()
        if observed != revision {
            // A busy writer may have appended during a cold scan. Publish the captured
            // prefix only if it still matches, then pick up the rest on the next scan.
            guard observed.continues(revision), lseek(fd, 0, SEEK_SET) == 0 else { return false }
            offset = 0
            var check = SHA256()
            guard readTo(revision.size, visit: { check.update(bufferPointer: $0) }),
                  check.finalize() == result else { return false }
        }
        digest = result
        previous = revision
        return true
    }
}
