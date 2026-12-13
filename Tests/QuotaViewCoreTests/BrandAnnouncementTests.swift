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

    func testBuild6ExplainsMaintenanceAndOffersBothEditionsInEveryLanguage() throws {
        let english = try XCTUnwrap(AnnouncementContent.current(copy: AppCopy(language: .english)).sections.first?.items)
        for language in AppPreferences.Language.allCases {
            let content = AnnouncementContent.current(copy: AppCopy(language: language))
            XCTAssertEqual(content.sections.map { $0.items.map(\.id) }, [
                ["open-source-maintenance", "official-edition-1-0"],
                ["six-new-agents", "agent-usage-history"],
                ["shared-codex-turn", "codex-workspace-switch"]
            ])
            let notices = try XCTUnwrap(content.sections.first?.items)
            let maintenance = try XCTUnwrap(notices.first)
            let official = try XCTUnwrap(notices.last)
            XCTAssertNil(maintenance.editionChoice)
            XCTAssertTrue(maintenance.body.contains("Build 6"))
            XCTAssertTrue(maintenance.body.contains("GitHub"))
            XCTAssertTrue(maintenance.body.contains("4"))
            XCTAssertFalse(maintenance.body.contains("GitHub Releases"))
            XCTAssertTrue(official.title.contains("1.0"))
            XCTAssertTrue(official.body.contains("48"))
            XCTAssertTrue(official.body.contains("2"))
            XCTAssertTrue(official.body.contains("Pro"))
            if language != .english {
                for (local, source) in zip(notices, english) {
                    XCTAssertNotEqual(local.title, source.title, language.localeIdentifier)
                    XCTAssertNotEqual(local.body, source.body, language.localeIdentifier)
                }
            }
            let choice = try XCTUnwrap(official.editionChoice)
            XCTAssertEqual(content.editionChoice?.download, choice.download)
            XCTAssertEqual(choice.website.absoluteString, "https://quotaview.app/")
            XCTAssertEqual(choice.download.absoluteString, "https://quotaview.app/download/macos/official")
            XCTAssertNotEqual(choice.stay, choice.upgrade)
            XCTAssertTrue([choice.stay, choice.upgrade, choice.learnMore].allSatisfy { !$0.isEmpty })
            if language == .simplifiedChinese {
                XCTAssertEqual(maintenance.title, "开源版进入维护模式")
                XCTAssertTrue(maintenance.body.contains("最后一次功能更新"))
                XCTAssertTrue(maintenance.body.contains("仅修复问题"))
                XCTAssertTrue(maintenance.body.contains("源码继续在 GitHub 公开"))
                XCTAssertTrue(maintenance.body.contains("4 张任务卡"))
                XCTAssertTrue(official.body.contains("新功能和新 Agent 仅在正式版推出"))
                XCTAssertTrue(official.body.contains("跨 Agent 用量总览"))
                XCTAssertTrue(official.body.contains("免费模式（2 张任务卡）"))
                XCTAssertEqual(choice.learnMore, "前往官网了解正式版")
                XCTAssertEqual(choice.stay, "继续使用开源版")
                XCTAssertEqual(choice.upgrade, "升级到正式版")
            }
            let agents = try XCTUnwrap(content.sections.first(where: { $0.category == .feature })?.items.first)
            for name in ["Orca", "T3 Code", "WorkBuddy", "ZCode", "Pi", "Qoder"] {
                XCTAssertTrue(agents.body.contains(name), language.localeIdentifier)
            }
            XCTAssertTrue(agents.body.contains("17"))
            XCTAssertTrue(content.sections.flatMap(\.items).allSatisfy { !$0.title.isEmpty && !$0.body.isEmpty })
        }
    }

    func testBuild6RemoteMessagesCannotOfferAnUpgrade() {
        let message = AnnouncementContent.Item(id: "official-edition-1-0", title: "Remote", body: "News")
        let remote = AnnouncementContent(title: "News", version: nil, sections: [
            .init(id: "remote", category: .announcement, items: [message])
        ])
        XCTAssertNil(remote.editionChoice)
    }

    func testBuild6ShowsOnceAfterBuild5OrEarlierDevelopmentPreviews() {
        let campaign = BrandAnnouncementCampaign.current
        let build = BrandAnnouncementCampaign.updateBuild
        XCTAssertEqual(build, "302")
        let histories: [Set<String>] = [[], ["297"], ["296", "297", "299", "300", "301"]]
        for previous in histories {
            XCTAssertTrue(campaign.shouldPresent(build: build, acknowledged: previous))
            let seen = campaign.acknowledging(build: build, in: previous)
            XCTAssertEqual(seen, previous.union([build]))
            XCTAssertFalse(campaign.shouldPresent(build: build, acknowledged: seen))
            XCTAssertFalse(campaign.shouldPresent(build: "303", acknowledged: seen))
        }
    }

    func testBuild6DevelopmentLaunchShowsOnlyBundledNews() {
        typealias Campaign = BrandAnnouncementCampaign
        let development = "com.quotaview.development073"
        let build = Campaign.updateBuild
        XCTAssertEqual(Campaign.launchMode(bundleID: "com.quotaview.menubar", build: build, arguments: []), .bundledAndRemote)
        XCTAssertEqual(Campaign.launchMode(bundleID: nil, build: build, arguments: []), .disabled)
        XCTAssertEqual(Campaign.launchMode(bundleID: development, build: "301", arguments: []), .disabled)
        XCTAssertEqual(Campaign.launchMode(bundleID: development, build: "303", arguments: []), .disabled)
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
