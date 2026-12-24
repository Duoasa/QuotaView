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

    func testBuild7FixesAndHolidayNoticeInEveryLanguage() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-24T00:00:00Z"))
        let english = AnnouncementContent.current(copy: AppCopy(language: .english), now: now)
        for language in AppPreferences.Language.allCases {
            let content = AnnouncementContent.current(copy: AppCopy(language: language), now: now)
            XCTAssertEqual(content.sections.map { $0.items.map(\.id) }, [
                ["oss-holiday-pro-2026"],
                ["antigravity-conversation", "island-keyboard-focus", "claude-cache-cost"]
            ])
            XCTAssertEqual(content.sections.map(\.category), [.announcement, .fix])
            for (item, source) in zip(content.sections.flatMap(\.items), english.sections.flatMap(\.items)) {
                XCTAssertFalse(item.title.isEmpty || item.body.isEmpty)
                if language != .english {
                    XCTAssertNotEqual(item.title, source.title, language.localeIdentifier)
                    XCTAssertNotEqual(item.body, source.body, language.localeIdentifier)
                }
            }
            let holiday = try XCTUnwrap(content.sections.first?.items.first)
            let choice = try XCTUnwrap(holiday.editionChoice)
            XCTAssertEqual(choice.website.absoluteString, "https://quotaview.app/")
            XCTAssertEqual(choice.download.absoluteString, "https://quotaview.app/download/macos/official")
            XCTAssertNotEqual(choice.stay, choice.upgrade)
            XCTAssertTrue([choice.stay, choice.upgrade, choice.learnMore].allSatisfy { !$0.isEmpty })
            XCTAssertFalse(holiday.body.contains("$") || holiday.body.contains("13.9") || holiday.body.contains("13,9"))
            if language == .simplifiedChinese {
                XCTAssertTrue(holiday.title.contains("正式版 Pro 限时免费使用"))
                XCTAssertTrue(holiday.body.contains("节日促销 7 折"))
                XCTAssertTrue(holiday.body.contains("开源版现有功能继续免费"))
                XCTAssertEqual(choice.learnMore, "前往官网了解正式版")
                XCTAssertEqual(choice.stay, "继续使用开源版")
                XCTAssertEqual(choice.upgrade, "升级到正式版")
            }
        }
    }

    func testOnlyBundledClaudeFixCreditsItsContributorInEveryLanguage() throws {
        for language in AppPreferences.Language.allCases {
            let content = AnnouncementContent.current(copy: AppCopy(language: language))
            let items = content.sections.flatMap(\.items).filter { $0.pullRequest != nil }
            XCTAssertEqual(items.map(\.id), ["claude-cache-cost"])
            let item = try XCTUnwrap(items.first)
            let text = item.displayBody
            XCTAssertEqual(String(text.characters), item.body + " PR #191 · @code2rich")
            let links = text.runs.filter { $0.link != nil }
            XCTAssertEqual(links.count, 1)
            let link = try XCTUnwrap(links.first)
            XCTAssertEqual(String(text[link.range].characters), "PR #191 · @code2rich")
            XCTAssertEqual(link.link?.absoluteString, "https://github.com/Duoasa/QuotaView/pull/191")
        }
        let remote = AnnouncementContent.Item(id: "claude-cache-cost", title: "News",
                                              body: "[PR #191 · @code2rich](https://github.com/Duoasa/QuotaView/pull/191)")
        XCTAssertTrue(remote.displayBody.runs.allSatisfy { $0.link == nil })
    }

    func testBuild7RespectsHolidayWindowAndPreviousRemoteReceipt() throws {
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-23T16:00:00Z"))
        let end = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-02T08:00:00Z"))
        let copy = AppCopy(language: .simplifiedChinese)
        func notice(_ now: Date, seen: Set<String> = []) throws -> AnnouncementContent.Item {
            let content = AnnouncementContent.current(copy: copy, now: now, seen: seen)
            let active = (start..<end).contains(now) && !seen.contains("oss-holiday-pro-2026")
            XCTAssertEqual(content.sections.map(\.category), active ? [.announcement, .fix] : [.fix, .announcement])
            XCTAssertEqual(content.sections.first { $0.category == .fix }?.items.count, 3)
            return try XCTUnwrap(content.sections.first { $0.category == .announcement }?.items.first)
        }
        let holiday = "oss-holiday-pro-2026"
        XCTAssertEqual(try notice(start.addingTimeInterval(-1)).id, "edition-info")
        XCTAssertEqual(try notice(start).id, holiday)
        XCTAssertEqual(try notice(end.addingTimeInterval(-1)).id, holiday)
        XCTAssertEqual(try notice(start, seen: [holiday]).id, "edition-info")
        XCTAssertEqual(try notice(start, seen: ["other"]).id, holiday)
        XCTAssertEqual(try notice(end).id, "edition-info")
        XCTAssertFalse(try notice(end).body.contains("7 折"))
        // Manual review ignores the auto-launch receipt but still honors expiry.
        XCTAssertEqual(try notice(start).id, holiday)
        XCTAssertEqual(try notice(end.addingTimeInterval(1)).id, "edition-info")
    }

    func testOnlyOfficialDomainBecomesAClickableHomepage() {
        func links(_ body: String) -> [URL] {
            let item = AnnouncementContent.Item(id: "remote", title: "News", body: body)
            XCTAssertEqual(String(item.displayBody.characters), body)
            return item.displayBody.runs.compactMap { $0.link }
        }
        for text in ["从官网 quotaview.app 下载正式版", "Our site is quotaview.app.", "quotaview.app에서 Mac", "quotaview.app"] {
            XCTAssertEqual(links(text).map(\.absoluteString), ["https://quotaview.app/"])
        }
        for text in ["https://example.org", "quotaview.app.example.org", "notquotaview.app", "fake.quotaview.app",
                     "quotaview.app/path", "quotaview.app@other.org", "[quotaview.app](https://example.org)"] {
            XCTAssertTrue(links(text).isEmpty)
        }
    }

    func testRemoteMessagesCannotOfferAnUpgrade() {
        let message = AnnouncementContent.Item(id: "official-edition-1-0", title: "Remote", body: "News")
        let remote = AnnouncementContent(title: "News", version: nil, sections: [
            .init(id: "remote", category: .announcement, items: [message])
        ])
        XCTAssertNil(remote.editionChoice)
    }

    func testBuild7ShowsOnceAfterBuild6OrEarlier() {
        let campaign = BrandAnnouncementCampaign.current
        let build = BrandAnnouncementCampaign.updateBuild
        XCTAssertEqual(build, "303")
        let histories: [Set<String>] = [[], ["302"], ["296", "297", "299", "300", "301", "302"]]
        for previous in histories {
            XCTAssertTrue(campaign.shouldPresent(build: build, acknowledged: previous))
            let seen = campaign.acknowledging(build: build, in: previous)
            XCTAssertEqual(seen, previous.union([build]))
            XCTAssertFalse(campaign.shouldPresent(build: build, acknowledged: seen))
            XCTAssertFalse(campaign.shouldPresent(build: "304", acknowledged: seen))
        }
    }

    func testBuild7DevelopmentLaunchShowsOnlyBundledNews() {
        typealias Campaign = BrandAnnouncementCampaign
        let development = "com.quotaview.development073"
        let build = Campaign.updateBuild
        XCTAssertEqual(Campaign.launchMode(bundleID: "com.quotaview.menubar", build: build, arguments: []), .bundledAndRemote)
        XCTAssertEqual(Campaign.launchMode(bundleID: nil, build: build, arguments: []), .disabled)
        XCTAssertEqual(Campaign.launchMode(bundleID: development, build: "302", arguments: []), .disabled)
        XCTAssertEqual(Campaign.launchMode(bundleID: development, build: "304", arguments: []), .disabled)
        #if DEBUG
        XCTAssertEqual(Campaign.launchMode(bundleID: development, build: build, arguments: []), .bundledOnly)
        XCTAssertEqual(Campaign.launchMode(bundleID: development, build: build, arguments: ["--preview-brand-announcement"]), .preview)
        #else
        XCTAssertEqual(Campaign.launchMode(bundleID: development, build: build, arguments: []), .disabled)
        #endif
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
            #"{"schemaVersion":1,"channel":"macos-official","announcements":[]}"#,
            #"{"schemaVersion":2,"announcements":[]}"#,
            "{\"schemaVersion\":1,\"announcements\":[\(message),\(message)]}",
            "<html>not a feed</html>"
        ] { XCTAssertThrowsError(try RemoteAnnouncementFeed.decode(Data(json.utf8))) }
        XCTAssertThrowsError(try RemoteAnnouncementFeed.decode(Data(repeating: 0, count: RemoteAnnouncementFeed.byteLimit + 1)))
    }
}
