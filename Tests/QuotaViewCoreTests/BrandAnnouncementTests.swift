import XCTest
@testable import QuotaView

final class BrandAnnouncementTests: XCTestCase {
    func testEachEligibleReleaseGetsItsOwnReminder() {
        let campaign = BrandAnnouncementCampaign(id: "fixture", releaseBuilds: ["101", "102"])
        XCTAssertTrue(campaign.shouldPresent(build: "101", acknowledged: []))
        let first = campaign.acknowledging(build: "101", in: [])
        XCTAssertFalse(campaign.shouldPresent(build: "101", acknowledged: first))
        XCTAssertTrue(campaign.shouldPresent(build: "102", acknowledged: first))
        let both = campaign.acknowledging(build: "102", in: first)
        XCTAssertFalse(campaign.shouldPresent(build: "102", acknowledged: both))
        XCTAssertEqual(both, ["101", "102"])
    }

    func testSkippingFirstReleaseStillShowsSecondButNotLaterBuilds() {
        let campaign = BrandAnnouncementCampaign(id: "fixture", releaseBuilds: ["101", "102"])
        XCTAssertTrue(campaign.shouldPresent(build: "102", acknowledged: []))
        XCTAssertFalse(campaign.shouldPresent(build: "103", acknowledged: []))
        XCTAssertEqual(campaign.acknowledging(build: "103", in: ["101"]), ["101"])
    }

    func testUnconfiguredCampaignCannotAnnounceAndCampaignReceiptsAreSeparate() {
        let unconfigured = BrandAnnouncementCampaign(id: "preview", releaseBuilds: [])
        XCTAssertFalse(unconfigured.shouldPresent(build: "91", acknowledged: []))
        XCTAssertNotEqual(BrandAnnouncementCampaign(id: "first", releaseBuilds: []).storageKey,
                          BrandAnnouncementCampaign(id: "second", releaseBuilds: []).storageKey)
    }

    func testBuild5IntroducesMaintenancePolicyFeaturesAndFixes() throws {
        let content = AnnouncementContent.current(copy: AppCopy(language: .simplifiedChinese))
        let first = try XCTUnwrap(content.sections.first?.items.first)
        XCTAssertEqual(first.id, "open-source-maintenance")
        XCTAssertEqual(first.body, "macOS 开源版将继续维护，更新频率会降低。后续版本可通过应用内更新或 QuotaView 官网获取。")
        XCTAssertEqual(content.sections.map { $0.items.map(\.id) }, [
            ["open-source-maintenance"], ["claude-desktop-quota", "primary-agent-capsules"],
            ["claude-account-switch", "invalid-quota-values", "quota-refresh-without-cli"]
        ])
        XCTAssertTrue(BrandAnnouncementCampaign.current.shouldPresent(build: "297", acknowledged: ["296"]))
        XCTAssertFalse(BrandAnnouncementCampaign.current.shouldPresent(build: "297", acknowledged: ["297"]))
    }

    func testRemoteDeliveryChecksVersionTimeLanguageAndReceipts() throws {
        let data = Data(#"""
        {"schemaVersion":1,"announcements":[
          {"id":"first","minBuild":296,"maxBuild":296,"startsAt":"2026-12-06T00:00:00Z","expiresAt":"2026-12-07T00:00:00Z",
           "translations":{"zh-Hans":{"title":"通知","body":"正文"},"en":{"title":"Notice","body":"Body"}}},
          {"id":"second","translations":{"en":{"title":"Second","body":"Body"}}}
        ]}
        """#.utf8)
        let feed = try RemoteAnnouncementFeed.decode(data)
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-06T00:00:00Z"))
        func next(_ build: Int, _ date: Date, _ seen: Set<String> = []) -> RemoteAnnouncementFeed.Message? {
            feed.nextUnread(build: build, now: date, language: "zh-Hans", seen: seen)
        }
        XCTAssertEqual(next(296, start)?.localized("zh-Hans")?.title, "通知")
        XCTAssertEqual(next(296, start)?.localized("ja")?.title, "Notice")
        XCTAssertEqual(next(296, start, ["first"])?.id, "second")
        XCTAssertNil(next(296, start, ["first", "second"]))
        XCTAssertEqual(next(295, start)?.id, "second")
        XCTAssertEqual(next(297, start)?.id, "second")
        XCTAssertEqual(next(296, start.addingTimeInterval(-1))?.id, "second")
        XCTAssertEqual(next(296, start.addingTimeInterval(86400))?.id, "second")
        XCTAssertEqual(feed.active(build: 296, now: start, language: "en").count, 2)
    }

    func testEmptyWithdrawnAndMalformedFeeds() throws {
        let empty = try RemoteAnnouncementFeed.decode(Data(#"{"schemaVersion":1,"announcements":[]}"#.utf8))
        XCTAssertNil(empty.nextUnread(build: 296, now: Date(), language: "en", seen: []))
        let message = #"{"id":"repeat","translations":{}}"#
        for json in [
            #"{"schemaVersion":2,"announcements":[]}"#,
            "{\"schemaVersion\":1,\"announcements\":[\(message),\(message)]}",
            "<html>not a feed</html>"
        ] { XCTAssertThrowsError(try RemoteAnnouncementFeed.decode(Data(json.utf8))) }
        XCTAssertThrowsError(try RemoteAnnouncementFeed.decode(Data(repeating: 0, count: RemoteAnnouncementFeed.byteLimit + 1)))
    }
}
