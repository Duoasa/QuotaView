import Foundation

/// Public, text-only messages served by the QuotaView website. Build numbers
/// here are CFBundleVersion, shared by the public App and Widget targets.
struct RemoteAnnouncementFeed: Decodable {
    static let endpoint = URL(string: "https://quotaview.app/announcements/macos.json")!
    static let byteLimit = 128 * 1024

    struct Message: Decodable {
        struct Text: Decodable {
            let title: String
            let body: String
            var isUsable: Bool {
                !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.count <= 160 &&
                !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && body.count <= 4000
            }
        }
        let id: String
        let minBuild: Int?
        let maxBuild: Int?
        let startsAt: Date?
        let expiresAt: Date?
        let translations: [String: Text]

        func localized(_ language: String) -> Text? {
            var keys = [language]
            if language == "zh-Hant" { keys.append("zh-Hans") }
            keys += ["en", "zh-Hans"]
            return keys.lazy.compactMap { translations[$0] }.first { $0.isUsable }
        }

        func isEligible(build: Int, now: Date) -> Bool {
            !id.isEmpty && id.utf8.count <= 128 &&
            build >= (minBuild ?? 0) && build <= (maxBuild ?? Int.max) &&
            startsAt.map { $0 <= now } != false && expiresAt.map { now < $0 } != false
        }
    }

    // The public feed is untagged. Reject messages explicitly addressed to a different edition.
    let channel: String?
    let schemaVersion: Int
    let announcements: [Message]

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= byteLimit else { throw URLError(.dataLengthExceedsMaximum) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let feed = try decoder.decode(Self.self, from: data)
        guard feed.channel == nil, feed.schemaVersion == 1, feed.announcements.count <= 100,
              Set(feed.announcements.map(\.id)).count == feed.announcements.count else {
            throw URLError(.cannotParseResponse)
        }
        return feed
    }

    func active(build: Int, now: Date, language: String) -> [Message] {
        announcements.filter { $0.isEligible(build: build, now: now) && $0.localized(language) != nil }
    }

    func nextUnread(build: Int, now: Date, language: String, seen: Set<String>) -> Message? {
        active(build: build, now: now, language: language).first { !seen.contains($0.id) }
    }

    static func fetch(session: URLSession, url: URL = endpoint) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 12)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url == url, http.mimeType == "application/json" else { throw URLError(.badServerResponse) }
        guard response.expectedContentLength <= byteLimit else { throw URLError(.dataLengthExceedsMaximum) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < byteLimit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }
}
