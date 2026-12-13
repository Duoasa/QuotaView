import Darwin
import Foundation
import SQLite3

/// Actor-confined discovery. It does not decode activity, publish UI or modify Codex files.
final class CodexLocalRolloutDiscovery {
    typealias SessionMetadata = (threadID: String, sessionHash: String, workspaceName: String?,
        kind: CodexActivitySessionKind, subagentIdentity: CodexActivitySubagentIdentity?, desktopThreadID: UUID?)

    private struct CachedMetadata {
        let stamp: LocalLogFileStamp
        let value: SessionMetadata
        var lastUse: UInt64
    }
    private var metadataCache: [URL: CachedMetadata] = [:]
    private struct SourceFields: Hashable {
        let source: String?
        let threadSource: String?
    }
    private var sourceKinds: [SourceFields: CodexActivitySessionKind] = [:]
    private var metadataAccess: UInt64 = 0
    private(set) var metadataReadCount = 0

    /// Shared by discovery and tail polling; mutable state stays on the client actor.
    func sessionMetadata(from file: URL) -> SessionMetadata? {
        sessionMetadata(from: file, stamp: LocalLogFileStamp(file))
    }

    func sessionMetadata(from file: URL, stamp: LocalLogFileStamp?) -> SessionMetadata? {
        guard let stamp else {
            metadataCache.removeValue(forKey: file)
            return nil
        }
        metadataAccess &+= 1
        if var cached = metadataCache[file], cached.stamp == stamp {
            cached.lastUse = metadataAccess
            metadataCache[file] = cached
            return cached.value
        }
        metadataCache.removeValue(forKey: file)
        metadataReadCount += 1
        guard let value = Self.readSessionMetadata(from: file) else { return nil }
        // Never cache a header whose file changed while it was being read.
        if LocalLogFileStamp(file) == stamp {
            if metadataCache.count >= 2048,
               let oldest = metadataCache.min(by: { $0.value.lastUse < $1.value.lastUse })?.key {
                metadataCache.removeValue(forKey: oldest)
            }
            metadataCache[file] = CachedMetadata(stamp: stamp, value: value, lastUse: metadataAccess)
        }
        return value
    }

    struct Candidate: Sendable, Equatable {
        let fileURL: URL
        let threadID: String
        let sessionHash: String
        let workspaceName: String?
        let sessionKind: CodexActivitySessionKind
        let metadataKind: CodexActivitySessionKind
        let title: String?
        let threadMetadata: CodexLocalRolloutThreadMetadata?
    }

    private struct ThreadRow {
        let path: String
        let sessionHash: String
        let kind: CodexActivitySessionKind
        let workspaceName: String?
        let display: CodexLocalRolloutThreadMetadata

        init(statement: OpaquePointer, path: String, id: String, kind: CodexActivitySessionKind) {
            func text(_ index: Int32) -> String? {
                sqlite3_column_text(statement, index).map { String(cString: $0) }
            }
            self.path = path
            self.kind = kind
            sessionHash = CodexActivityPrivacy.hashIdentifier(id)
            workspaceName = CodexActivityPrivacy.workspaceName(from: text(2))
            let name = text(6)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let explicit = name.map { !$0.isEmpty && $0.utf8.count <= 512 } ?? false
            let tokens = sqlite3_column_type(statement, 9) == SQLITE_INTEGER ? sqlite3_column_int64(statement, 9) : nil
            display = .init(title: explicit ? name : text(5), titleIsExplicitName: explicit,
                            model: text(7), reasoningEffort: text(8), cumulativeTotalTokens: tokens)
        }
    }

    private struct DatabaseCache {
        let stamp: LocalLogFileStamp
        let commit: LocalSQLiteSnapshot.Commit
        let prefix: [ThreadRow]
        let hasMore: Bool
        let internalFiles: InternalFileIndex
    }
    private var databaseCache: DatabaseCache?

    private let codexHomeURL: URL
    private let maximumCandidateCount: Int
    private let fileManager: FileManager
    private var history: [SessionDirectory] = []
    private var historyPass: UInt64 = 0
    private var discoveredFiles: [String: Date] = [:]
    private typealias DatedFile = (key: String, value: Date)
    private var rankedFiles: [DatedFile] = []
    // nil requests a full rebuild, including the first scan and large change batches.
    private var changedPaths: Set<String>?

    private(set) var partialHeaders: [URL: LocalLogFileStamp] = [:]
    let sessionsURL: URL

    /// Authoritative exclusions can retract an already-observed identity without
    /// admitting a new internal task to the visible activity stream.
    private(set) var excludedIdentities: [URL: CodexLocalRolloutThreadIdentity] = [:]
    private(set) var readFailed = false
    private(set) var unsupportedMetadata = false

    init(codexHomeURL: URL, maximumCandidateCount: Int, fileManager: FileManager) {
        self.codexHomeURL = codexHomeURL
        self.sessionsURL = codexHomeURL.appendingPathComponent("sessions", isDirectory: true).standardizedFileURL
        self.maximumCandidateCount = maximumCandidateCount
        self.fileManager = fileManager
    }

    func reset() {
        databaseCache = nil
        metadataCache.removeAll()
        sourceKinds.removeAll()
        history.removeAll()
        discoveredFiles.removeAll()
        rankedFiles.removeAll()
        changedPaths = nil
        partialHeaders.removeAll(keepingCapacity: true)
        excludedIdentities.removeAll()
    }

    func recheck() { history.removeAll() }

    func recentCandidates(changedDirectories: Set<URL> = [], days: Set<URL>? = nil, scanHistory: Bool = true,
                          observedFiles: Set<URL> = []) -> [Candidate] {
        let databaseURL = codexHomeURL
            .appendingPathComponent("state_5.sqlite")
        readFailed = false
        unsupportedMetadata = false
        partialHeaders.removeAll(keepingCapacity: true)
        excludedIdentities.removeAll()
        let rootPath = resolvedSessionsPrefix()
        var internalFiles = InternalFileIndex(rootPath: rootPath, sessionsPrefix: sessionsURL.path + "/")
        let fromDatabase = candidatesFromDatabase(
            databaseURL: databaseURL,
            rootPath: rootPath, internalFiles: &internalFiles
        ) ?? []
        for file in observedFiles {
            let ids = internalFiles.threadIDs(at: file.path)
            guard !ids.isEmpty, let stamp = Self.rolloutStamp(file, rootPath: rootPath),
                  let metadata = sessionMetadata(from: file, stamp: stamp),
                  ids.contains(where: { $0.utf8.elementsEqual(metadata.threadID.utf8) }) else { continue }
            excludedIdentities[file] = .init(threadID: metadata.threadID, sessionHash: metadata.sessionHash,
                                             sessionKind: .internalTask)
        }
        let fromDirectory = candidatesFromSessionsDirectory(sessionsURL, rootPath: rootPath,
            days: days ?? recentDayDirectories(at: Date()), changedDirectories: changedDirectories,
            scanHistory: scanHistory, internalFiles: &internalFiles)
        var merged = Dictionary(fromDirectory.map { ($0.fileURL, $0) }, uniquingKeysWith: { a, _ in a })
        for candidate in fromDatabase { merged[candidate.fileURL] = candidate }
        // Capture one modification date per candidate so sorting never rereads a moving file.
        let dated: [(candidate: Candidate, date: Date)] = merged.values.map { candidate in
            let date = discoveredFiles[candidate.fileURL.path] ?? Self.rolloutStamp(candidate.fileURL, rootPath: rootPath)?.modified
            return (candidate, date ?? Date.distantPast)
        }
        let ranked = dated.sorted { left, right in
            left.date == right.date ? left.candidate.fileURL.path < right.candidate.fileURL.path : left.date > right.date
        }
        return ranked.prefix(maximumCandidateCount).map(\.candidate)
    }

    private func sourceKind(for fields: SourceFields) -> CodexActivitySessionKind {
        // Only the two exact source values determine this classification. Keep
        // common pairs across commits without retaining arbitrarily large JSON.
        if let kind = sourceKinds[fields] { return kind }
        let kind = CodexActivitySessionKind.classify(source: fields.source, threadSource: fields.threadSource)
        if (fields.source?.utf8.count ?? 0) <= 1024, (fields.threadSource?.utf8.count ?? 0) <= 128 {
            if sourceKinds.count >= 1024 { sourceKinds.removeAll(keepingCapacity: true) }
            sourceKinds[fields] = kind
        }
        return kind
    }

    private func candidatesFromDatabase(
        databaseURL: URL,
        rootPath: String?, internalFiles: inout InternalFileIndex
    ) -> [Candidate]? {
        guard let rootPath, let stamp = LocalLogFileStamp(databaseURL),
              let connection = LocalSQLiteSnapshot.ReadConnection(databaseURL, stamp: stamp, busyTimeout: 100) else {
            databaseCache = nil
            return nil
        }
        defer { withExtendedLifetime(connection) {} }
        let database = connection.database
        let commit = connection.beginSnapshot(databaseURL: databaseURL)
        if let cache = databaseCache, cache.stamp == stamp, let commit, commit.matches(cache.commit),
           cache.internalFiles.rootPath == rootPath {
            var result: [Candidate] = []
            for row in cache.prefix {
                if let value = candidate(for: row, rootPath: rootPath) { result.append(value) }
                if result.count == maximumCandidateCount { break }
            }
            // Removing a formerly visible file can uncover a row below the saved prefix.
            if !cache.hasMore || result.count == maximumCandidateCount {
                internalFiles = cache.internalFiles
                return result
            }
            excludedIdentities.removeAll(keepingCapacity: true)
        }
        databaseCache = nil
        connection.enableMappedScan()

        // Columns differ across Codex releases. Project each optional field into
        // a stable position instead of making all metadata depend on one schema.
        var columns = Set<String>()
        var schema: OpaquePointer?
        if sqlite3_prepare_v2(database, "PRAGMA table_info(threads)", -1, &schema, nil) == SQLITE_OK,
           let schema {
            while sqlite3_step(schema) == SQLITE_ROW {
                if let name = sqlite3_column_text(schema, 1) { columns.insert(String(cString: name)) }
            }
        }
        if let schema { sqlite3_finalize(schema) }
        func field(_ name: String) -> String { columns.contains(name) ? name : "NULL" }
        let sql = """
        SELECT id, rollout_path, cwd, \(field("source")), \(field("thread_source")),
               \(field("title")), \(field("name")), \(field("model")),
               \(field("reasoning_effort")), \(field("tokens_used"))
        FROM threads
        WHERE archived = 0
        ORDER BY updated_at_ms DESC, id DESC
        LIMIT ?
        """
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(database, sql, -1, &statement, nil) != SQLITE_OK {
            if let statement { sqlite3_finalize(statement) }
            return nil
        }
        guard let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int(statement, 1, Int32(max(maximumCandidateCount, 1024)))

        var result: [Candidate] = []
        var previous: (fields: SourceFields, kind: CodexActivitySessionKind)?
        var prefix: [ThreadRow] = []
        var hasMore = false
        var cacheBytes = 0
        let cacheLimit = 2_097_152
        var step = sqlite3_step(statement)
        // The UI candidate cap must not truncate internal-task exclusions.
        // SQL still bounds this scan to 1024 rows.
        while step == SQLITE_ROW {
            defer { step = sqlite3_step(statement) }
            let fields = SourceFields(source: sqlite3_column_text(statement, 3).map { String(cString: $0) },
                                      threadSource: sqlite3_column_text(statement, 4).map { String(cString: $0) })
            let databaseKind: CodexActivitySessionKind
            if let previous, previous.fields == fields {
                databaseKind = previous.kind
            } else {
                databaseKind = sourceKind(for: fields)
                previous = (fields, databaseKind)
            }
            // Beyond the display limit only authoritative internal exclusions affect the result.
            if result.count == maximumCandidateCount && databaseKind != .internalTask {
                hasMore = true
                continue
            }
            guard let idPointer = sqlite3_column_text(statement, 0), let pathPointer = sqlite3_column_text(statement, 1) else { continue }
            let id = String(cString: idPointer)
            let path = String(cString: pathPointer)
            cacheBytes += path.utf8.count + id.utf8.count
            if databaseKind == .internalTask {
                internalFiles.insert(path: path, threadID: id)
                continue
            }
            let row = ThreadRow(statement: statement, path: path, id: id, kind: databaseKind)
            cacheBytes += (row.workspaceName?.utf8.count ?? 0) + (row.display.title?.utf8.count ?? 0)
                + (row.display.model?.utf8.count ?? 0) + (row.display.reasoningEffort?.utf8.count ?? 0)
            if commit != nil && cacheBytes <= cacheLimit { prefix.append(row) }
            if let value = candidate(for: row, rootPath: rootPath) { result.append(value) }
        }
        if step == SQLITE_DONE, let commit, cacheBytes <= cacheLimit {
            databaseCache = DatabaseCache(stamp: stamp, commit: commit, prefix: prefix,
                hasMore: hasMore, internalFiles: internalFiles)
        }
        return result
    }

    private func candidate(for row: ThreadRow, rootPath: String) -> Candidate? {
        guard let verified = Self.verifiedRollout(row.path, rootPath: rootPath) else { return nil }
        let path = sessionsURL.path + "/" + verified.path.dropFirst(rootPath.count)
        let file = URL(fileURLWithPath: path, isDirectory: false)
        if discoveredFiles[path] != nil { updateFile(path, modified: verified.stamp.modified) }
        guard let metadata = sessionMetadata(from: file, stamp: verified.stamp),
              metadata.sessionHash == row.sessionHash else { return nil }
        guard metadata.kind != .internalTask else {
            excludedIdentities[file] = .init(threadID: metadata.threadID, sessionHash: metadata.sessionHash,
                                              sessionKind: .internalTask)
            return nil
        }
        let kind = CodexActivitySessionKind.resolving(row.kind, metadata.kind)
        var display = row.display
        if kind == .user { display.desktopThreadID = metadata.desktopThreadID }
        return Candidate(fileURL: file, threadID: metadata.threadID, sessionHash: metadata.sessionHash,
            workspaceName: row.workspaceName, sessionKind: kind, metadataKind: metadata.kind,
            title: display.title ?? metadata.subagentIdentity?.title, threadMetadata: display.isEmpty ? nil : display)
    }

    /// Exists for one scan. Parent aliases may change between scans. A regular
    /// file reached through a parent alias still has the same final name.
    private struct InternalFileIndex {
        private struct Row {
            let path: String
            let threadID: String
        }
        let rootPath: String?
        let sessionsPrefix: String
        private var pending: [String: [Row]] = [:]
        private var unkeyed: [Row] = []
        private var verified: [String: [String]] = [:]

        init(rootPath: String?, sessionsPrefix: String) {
            self.rootPath = rootPath
            self.sessionsPrefix = sessionsPrefix
        }

        mutating func insert(path: String, threadID: String) {
            let row = Row(path: path, threadID: threadID)
            if let key = Self.asciiLeafKey(path) {
                pending[key, default: []].append(row)
            } else {
                unkeyed.append(row)
            }
        }

        mutating func threadIDs(at path: String) -> [String] {
            // The cached index retains database names only. Resolve parent aliases afresh each scan.
            if !unkeyed.isEmpty {
                for row in unkeyed { verify(row) }
                unkeyed.removeAll()
            }
            if !pending.isEmpty {
                if let key = Self.asciiLeafKey(path) {
                    for row in pending.removeValue(forKey: key) ?? [] { verify(row) }
                } else {
                    // Unicode case folding can make an ASCII and a non-ASCII
                    // filename refer to the same file on a case-insensitive volume.
                    let remaining = pending.values
                    pending.removeAll()
                    for rows in remaining {
                        for row in rows { verify(row) }
                    }
                }
            }
            return verified[path] ?? []
        }

        private mutating func verify(_ row: Row) {
            guard let rootPath, let file = verifiedRollout(row.path, rootPath: rootPath) else { return }
            let path = sessionsPrefix + file.path.dropFirst(rootPath.count)
            verified[path, default: []].append(row.threadID)
        }

        private static func asciiLeafKey(_ path: String) -> String? {
            let bytes = path.utf8
            let start = bytes.lastIndex(of: 47).map { bytes.index(after: $0) } ?? bytes.startIndex
            let leaf = bytes[start...]
            guard leaf.allSatisfy({ $0 < 128 }) else { return nil }
            return String(decoding: leaf, as: UTF8.self).lowercased()
        }
    }

    private func updateFile(_ path: String, modified: Date?) {
        guard discoveredFiles[path] != modified else { return }
        discoveredFiles[path] = modified
        if let count = changedPaths?.count {
            if count < 64 { changedPaths?.insert(path) }
            else { changedPaths = nil }
        }
    }

    private func recentFiles() -> [DatedFile] {
        if changedPaths?.isEmpty == true { return rankedFiles }
        // Keep the ordered run for unchanged paths. Swift's adaptive sort merges it
        // with the much shorter run of new or modified files on directory events.
        if let changedPaths {
            rankedFiles.removeAll { changedPaths.contains($0.key) }
            for path in changedPaths {
                if let modified = discoveredFiles[path] { rankedFiles.append((path, modified)) }
            }
        } else {
            rankedFiles = Array(discoveredFiles)
        }
        rankedFiles.sort { left, right in
            left.value == right.value ? left.key < right.key : left.value > right.value
        }
        if rankedFiles.count > 1024 {
            for file in rankedFiles.dropFirst(1024) { discoveredFiles.removeValue(forKey: file.key) }
            rankedFiles.removeLast(rankedFiles.count - 1024)
        }
        changedPaths = []
        return rankedFiles
    }

    private func candidatesFromSessionsDirectory(
        _ sessionsURL: URL, rootPath: String?, days: Set<URL>, changedDirectories: Set<URL>,
        scanHistory: Bool, internalFiles: inout InternalFileIndex
    ) -> [Candidate] {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: sessionsURL.path, isDirectory: &isDirectory) else {
            history.removeAll()
            // Missing is normal on first install; inaccessible ancestors are not.
            var ancestor = sessionsURL.deletingLastPathComponent()
            while !fileManager.fileExists(atPath: ancestor.path), ancestor.path != "/" {
                ancestor.deleteLastPathComponent()
            }
            if !fileManager.isReadableFile(atPath: ancestor.path)
                || !fileManager.isExecutableFile(atPath: ancestor.path) { readFailed = true }
            return []
        }
        guard isDirectory.boolValue, fileManager.isReadableFile(atPath: sessionsURL.path),
              fileManager.isExecutableFile(atPath: sessionsURL.path) else {
            history.removeAll()
            readFailed = true
            return []
        }
        if scanHistory {
            historyPass &+= 1
            var unseen = Set(discoveredFiles.keys)
            if let folder = history.last, !folder.isCurrent(rootPath: rootPath) { history.removeAll() }
            if history.isEmpty, let root = SessionDirectory(path: sessionsURL.path) { history.append(root) }
            for _ in 0..<512 {
                guard let folder = history.last else { break }
                switch folder.next(pass: historyPass) {
                case let .file(path, modified):
                    updateFile(path, modified: modified)
                    unseen.remove(path)
                case .directory(let name):
                    let url = URL(fileURLWithPath: folder.prefix + name, isDirectory: true)
                    if (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) != true {
                        if let child = folder.openChild(name) { history.append(child) }
                        else if errno == EACCES || errno == EPERM { readFailed = true }
                    }
                case .end(let error):
                    if error != 0 { readFailed = true }
                    history.removeLast()
                case .other, .restart: break
                }
            }
            for directory in days {
                visitDirectory(directory, rootPath: rootPath, limit: 128) { path, modified in
                    updateFile(path, modified: modified)
                    unseen.remove(path)
                }
            }
            // An older, inactive conversation can receive new content without a
            // directory event. Refresh the retained files outside this scan page.
            var parents: [Substring: Bool] = [:]
            for file in unseen {
                guard let slash = file.lastIndex(of: "/") else { continue }
                let parent = file[..<slash]
                let inside = parents[parent] ?? Self.containsDirectory(String(parent), rootPath: rootPath)
                parents[parent] = inside
                var info = stat()
                updateFile(file, modified: inside && lstat(file, &info) == 0 ? LocalLogFileStamp(info)?.modified : nil)
            }
        }

        if !changedDirectories.isEmpty {
            var directories = changedDirectories
            let rootAdded = changedDirectories.contains(codexHomeURL)
            if rootAdded { directories.insert(sessionsURL) }
            for day in days where rootAdded || changedDirectories.contains(where: { day.path.hasPrefix($0.path + "/") }) {
                directories.insert(day)
            }
            for directory in directories { refreshDirectory(directory, rootPath: rootPath) }
        }
        var result: [Candidate] = []
        for (path, _) in recentFiles() {
            guard internalFiles.threadIDs(at: path).isEmpty else { continue }
            let file = URL(fileURLWithPath: path, isDirectory: false)
            // Directory notifications update ranking only. Revalidate the complete path before opening a header.
            guard let stamp = Self.rolloutStamp(file, rootPath: rootPath) else { continue }
            updateFile(path, modified: stamp.modified)
            guard fileManager.isReadableFile(atPath: file.path) else { readFailed = true; continue }
            guard let metadata = sessionMetadata(from: file, stamp: stamp) else {
                // Only a complete incompatible metadata envelope is an error;
                // partial writes and ordinary future event types remain harmless.
                let line = Self.readMetadataLine(from: file)
                if line == nil, stamp.size < CodexLocalRolloutLineDecoder.maximumLineBytes,
                   partialHeaders.count < maximumCandidateCount {
                    partialHeaders[file] = stamp
                }
                if let line, let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                   object["type"] as? String == "session_meta" {
                    unsupportedMetadata = true
                }
                continue
            }
            guard metadata.kind != .internalTask else {
                excludedIdentities[file] = .init(threadID: metadata.threadID, sessionHash: metadata.sessionHash,
                                                  sessionKind: .internalTask)
                continue
            }
            result.append(Candidate(fileURL: file, threadID: metadata.threadID, sessionHash: metadata.sessionHash,
                                    workspaceName: metadata.workspaceName, sessionKind: metadata.kind, metadataKind: metadata.kind,
                                    title: metadata.subagentIdentity?.title,
                                    threadMetadata: metadata.desktopThreadID.map { .init(desktopThreadID: $0) }))
            if result.count == maximumCandidateCount { break }
        }
        return result
    }

    private func refreshDirectory(_ directory: URL, rootPath: String?) {
        let folder = directory.standardizedFileURL
        var current = Set<String>()
        let complete = visitDirectory(folder, rootPath: rootPath) { path, modified in
            updateFile(path, modified: modified)
            current.insert(path)
        }
        guard complete else { return }
        let prefix = folder.path + "/"
        for file in discoveredFiles.keys where !current.contains(file) && file.hasPrefix(prefix) {
            if !file.dropFirst(prefix.count).contains("/") { updateFile(file, modified: nil) }
        }
    }

    private static func containsDirectory(_ path: String, rootPath: String?) -> Bool {
        guard let rootPath, let resolved = resolvedDirectoryPath(path) else { return false }
        return resolved == rootPath.dropLast() || resolved.hasPrefix(rootPath)
    }

    @discardableResult
    private func visitDirectory(_ folder: URL, rootPath: String?, limit: Int = .max,
                                entry: (String, Date) -> Void) -> Bool {
        let path = folder.path
        guard Self.containsDirectory(path, rootPath: rootPath) else { return true }
        guard let directory = SessionDirectory(path: path, pageSize: 32 * 1024) else { return false }
        var remaining = limit
        while remaining > 0 {
            switch directory.next() {
            case let .file(path, modified): entry(path, modified)
            case .end(let error):
                if error != 0 { readFailed = true }
                return error == 0
            case .restart:
                // A volume can reject a later attribute page. The fallback starts
                // at the first entry, with the original scan budget.
                remaining = limit
                continue
            case .directory, .other: break
            }
            remaining -= 1
        }
        return false
    }

    /// One cursor per open directory. Keep unread attributes when a historical
    /// scan stops mid-page, including while a child directory is being visited.
    private final class SessionDirectory {
        enum Entry { case file(String, Date), directory(String), other, restart, end(Int32) }
        let prefix: String
        private let fd: Int32
        private var stream: UnsafeMutablePointer<DIR>?
        private let buffer: UnsafeMutableRawBufferPointer
        private var offset = 0
        private var unread = 0
        private var batchPass: UInt64 = 0

        convenience init?(path: String, pageSize: Int = 8192) {
            let fd = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            self.init(path: path, fd: fd, pageSize: pageSize)
        }

        private init(path: String, fd: Int32, pageSize: Int = 8192) {
            self.fd = fd
            prefix = path + "/"
            buffer = .allocate(byteCount: pageSize, alignment: 8)
        }

        deinit {
            if let stream { closedir(stream) }
            Darwin.close(fd)
            buffer.deallocate()
        }

        func isCurrent(rootPath: String?) -> Bool {
            var live = stat(), opened = stat()
            return CodexLocalRolloutDiscovery.containsDirectory(prefix, rootPath: rootPath)
                && stat(prefix, &live) == 0 && fstat(fd, &opened) == 0
                && live.st_dev == opened.st_dev && live.st_ino == opened.st_ino
        }

        func openChild(_ name: String) -> SessionDirectory? {
            guard faccessat(fd, name, X_OK, 0) == 0 else { return nil }
            let child = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard child >= 0 else { return nil }
            return SessionDirectory(path: prefix + name, fd: child)
        }

        func next(pass: UInt64 = 0) -> Entry {
            if let stream { return ordinaryEntry(stream) }
            if let entry = attributeEntry(pass: pass) { return entry }
            // Use the same directory inode with a fresh open-file description.
            // dup would share the offset already advanced by getattrlistbulk.
            let fallback = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            guard fallback >= 0 else { return .end(errno) }
            guard let stream = fdopendir(fallback) else {
                let error = errno
                Darwin.close(fallback)
                return .end(error)
            }
            self.stream = stream
            return .restart
        }

        /// Darwin packs these fields to four-byte alignment, including timespec.
        /// Missing attributes or incomplete records select the ordinary reader.
        private func attributeEntry(pass: UInt64) -> Entry? {
            let required = attrgroup_t(ATTR_CMN_NAME | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME)
            if unread == 0 {
                var request = attrlist()
                request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
                request.commonattr = required | attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
                unread = Int(getattrlistbulk(fd, &request, buffer.baseAddress, buffer.count, UInt64(FSOPT_PACK_INVAL_ATTRS)))
                guard unread > 0 else { return unread == 0 ? .end(0) : nil }
                offset = 0
                batchPass = pass
            }
            let attrOffset = MemoryLayout<UInt32>.size
            let nameOffset = attrOffset + MemoryLayout<attribute_set_t>.size
            let typeOffset = nameOffset + MemoryLayout<attrreference_t>.size
            let timeOffset = typeOffset + MemoryLayout<fsobj_type_t>.size
            let fixedSize = timeOffset + MemoryLayout<timespec>.size
            guard offset <= buffer.count - fixedSize, let base = buffer.baseAddress else { return nil }
            let row = base.advanced(by: offset)
            let length = Int(row.loadUnaligned(as: UInt32.self))
            guard length >= fixedSize, length <= buffer.count - offset,
                  row.loadUnaligned(fromByteOffset: attrOffset, as: attribute_set_t.self).commonattr & required == required else { return nil }
            offset += length
            unread -= 1
            let type = row.loadUnaligned(fromByteOffset: typeOffset, as: fsobj_type_t.self)
            guard type == VDIR.rawValue || type == VREG.rawValue else { return .other }
            let name = row.loadUnaligned(fromByteOffset: nameOffset, as: attrreference_t.self)
            let start = nameOffset + Int(name.attr_dataoffset)
            let size = Int(name.attr_length)
            guard start >= fixedSize, size > 1, start <= length - size else { return nil }
            let bytes = row.advanced(by: start).assumingMemoryBound(to: CChar.self)
            guard bytes[size - 1] == 0 else { return nil }
            guard bytes[0] != 46 else { return .other }
            let filename = FileManager.default.string(withFileSystemRepresentation: bytes, length: size - 1)
            // A writer can edit an older rollout between maintenance passes. Its
            // name is still in this page, but its previous attributes are stale.
            if batchPass != pass { return inspectedEntry(bytes, filename: filename) }
            if type == VDIR.rawValue { return .directory(filename) }
            guard filename.hasSuffix(".jsonl") else { return .other }
            let time = row.loadUnaligned(fromByteOffset: timeOffset, as: timespec.self)
            let date = Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) * 1e-9)
            return .file(prefix + filename, date)
        }

        private func ordinaryEntry(_ stream: UnsafeMutablePointer<DIR>) -> Entry {
            errno = 0
            guard let item = readdir(stream) else { return .end(errno) }
            let type = Int32(item.pointee.d_type)
            guard type == DT_DIR || type == DT_REG || type == DT_UNKNOWN else { return .other }
            let length = Int(item.pointee.d_namlen)
            return withUnsafeBytes(of: &item.pointee.d_name) { bytes in
                let name = bytes.bindMemory(to: CChar.self).baseAddress!
                guard name[0] != 46 else { return .other }
                let filename = FileManager.default.string(withFileSystemRepresentation: name, length: length)
                if type == DT_DIR { return .directory(filename) }
                guard type == DT_UNKNOWN || filename.hasSuffix(".jsonl") else { return .other }
                return inspectedEntry(name, filename: filename)
            }
        }

        private func inspectedEntry(_ name: UnsafePointer<CChar>, filename: String) -> Entry {
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return .other }
            if info.st_mode & S_IFMT == S_IFDIR { return .directory(filename) }
            guard filename.hasSuffix(".jsonl"), let stamp = LocalLogFileStamp(info) else { return .other }
            return .file(prefix + filename, stamp.modified)
        }
    }

    func recentDayDirectories(at now: Date) -> Set<URL> {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        var directories = Set<URL>()
        let root = sessionsURL
        for calendar in [Calendar.current, utc] {
            for offset in [0, -1] {
                guard let date = calendar.date(byAdding: .day, value: offset, to: now) else { continue }
                let parts = calendar.dateComponents([.year, .month, .day], from: date)
                let name = String(format: "%04d/%02d/%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
                directories.insert(root.appendingPathComponent(name, isDirectory: true))
            }
        }
        return directories
    }

    static func readSessionMetadata(
        from fileURL: URL
    ) -> SessionMetadata? {
        guard let line = readMetadataLine(from: fileURL),
              let object = try? JSONSerialization.jsonObject(with: line),
              let envelope = object as? [String: Any],
              envelope["type"] as? String == "session_meta",
              let payload = envelope["payload"] as? [String: Any],
              let id = payload["id"] as? String,
              !id.isEmpty, id.utf8.count <= 1024
        else {
            return nil
        }
        return (
            id,
            CodexActivityPrivacy.hashIdentifier(id),
            CodexActivityPrivacy.workspaceName(
                from: payload["cwd"] as? String
            ),
            CodexActivitySessionKind.classify(metadata: payload),
            CodexActivitySubagentIdentity.decode(payload, expectedThreadID: id),
            payload["originator"] as? String == "Codex Desktop" ? UUID(uuidString: id) : nil
        )
    }

    private static func readMetadataLine(from file: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        var data = Data()
        while data.count < CodexLocalRolloutLineDecoder.maximumLineBytes {
            guard let chunk = try? handle.read(upToCount: 4096), !chunk.isEmpty else { return nil }
            if let newline = chunk.firstIndex(of: 10) {
                data.append(chunk[..<newline])
                return data
            }
            data.append(chunk)
        }
        return nil
    }

    static func rolloutStamp(_ fileURL: URL, sessionsURL: URL) -> LocalLogFileStamp? {
        rolloutStamp(fileURL, rootPath: resolvedDirectoryPath(sessionsURL.path).map { $0 + "/" })
    }

    func resolvedSessionsPrefix() -> String? {
        Self.resolvedDirectoryPath(sessionsURL.path).map { $0 + "/" }
    }

    static func resolvedDirectoryPath(_ path: String) -> String? {
        // Most session paths already use the kernel's spelling. Aliases and firmlinks
        // can produce a different spelling, so resolve those through the selected path.
        if let canonical = fullPathAttribute(path), canonical.utf8.elementsEqual(path.utf8) { return path }
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return FileManager.default.string(withFileSystemRepresentation: resolved, length: strlen(resolved))
    }

    /// Read live attributes once. As with NSURL's isRegularFile, a symlink at the leaf
    /// is ineligible. Resolving the full path also excludes links through an ancestor.
    static func rolloutStamp(_ url: URL, rootPath: String?) -> LocalLogFileStamp? {
        verifiedRollout(url.path, rootPath: rootPath)?.stamp
    }

    private static func verifiedRollout(_ file: String, rootPath: String?) -> (stamp: LocalLogFileStamp, path: String)? {
        guard let rootPath, file.hasSuffix(".jsonl"), !file.hasSuffix("/.jsonl"), file != ".jsonl" else { return nil }
        var info = stat()
        guard lstat(file, &info) == 0, let stamp = LocalLogFileStamp(info) else { return nil }
        if info.st_nlink == 1, let path = fullPathAttribute(file), path.hasPrefix(rootPath) {
            return (stamp, path)
        }
        guard let resolved = realpath(file, nil) else { return nil }
        defer { free(resolved) }
        let path = FileManager.default.string(withFileSystemRepresentation: resolved, length: strlen(resolved))
        guard path.hasPrefix(rootPath) else { return nil }
        return (stamp, path)
    }

    /// Darwin can return the resolved spelling in one lookup. Hard links and
    /// volumes without this attribute use the component-by-component resolver.
    private static func fullPathAttribute(_ path: String) -> String? {
        var attributes = attrlist()
        attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attributes.commonattr = attrgroup_t(ATTR_CMN_FULLPATH)
        let header = MemoryLayout<UInt32>.size
        let fixed = header + MemoryLayout<attrreference_t>.size
        return withUnsafeTemporaryAllocation(byteCount: fixed + Int(PATH_MAX), alignment: 4) { buffer in
            guard let base = buffer.baseAddress,
                  getattrlist(path, &attributes, base, buffer.count, UInt32(FSOPT_REPORT_FULLSIZE | FSOPT_UNIQUE)) == 0 else { return nil }
            let size = Int(base.load(as: UInt32.self))
            guard size >= fixed, size <= buffer.count else { return nil }
            let name = base.load(fromByteOffset: header, as: attrreference_t.self)
            let start = header + Int(name.attr_dataoffset)
            let length = Int(name.attr_length)
            guard start >= fixed, length > 1, start <= size - length,
                  buffer[start + length - 1] == 0 else { return nil }
            let bytes = base.advanced(by: start).assumingMemoryBound(to: CChar.self)
            return FileManager.default.string(withFileSystemRepresentation: bytes, length: length - 1)
        }
    }
}
