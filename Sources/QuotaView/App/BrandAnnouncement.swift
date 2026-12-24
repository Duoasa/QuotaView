import AppKit
import SwiftUI

/// Content is independent of the campaign's delivery and acknowledgement policy.
struct AnnouncementContent {
    struct VersionTransition {
        let previous: String?
        let current: String
    }

    enum Category {
        case highlight, feature, improvement, fix, announcement, reminder

        func title(copy: AppCopy) -> String {
            switch self {
            case .highlight: return copy.text("亮点", "Highlights")
            case .feature: return copy.text("功能更新", "Feature updates")
            case .fix: return copy.text("问题修复", "Bug fixes")
            case .improvement: return copy.text("改进", "Improvements")
            case .announcement: return copy.text("公告", "Announcements")
            case .reminder: return copy.text("提醒", "Reminders")
            }
        }

        var symbol: String {
            switch self {
            case .highlight: return "star.fill"
            case .feature: return "sparkles"
            case .fix: return "wrench.and.screwdriver.fill"
            case .improvement: return "bolt.fill"
            case .announcement: return "megaphone.fill"
            case .reminder: return "bell.fill"
            }
        }

        var color: Color {
            switch self {
            case .highlight: return .orange
            case .feature: return .purple
            case .fix, .improvement: return .blue
            case .announcement: return .indigo
            case .reminder: return .teal
            }
        }
    }

    static let websiteURL = URL(string: "https://quotaview.app/")!

    /// Only the bundled edition notice can offer a download.
    struct EditionChoice {
        let website = AnnouncementContent.websiteURL
        let download = URL(string: "https://quotaview.app/download/macos/official")!
        let learnMore: String
        let stay: String
        let upgrade: String

        init(copy: AppCopy) {
            learnMore = copy.text("前往官网了解正式版", "Learn more on the official website")
            stay = copy.text("继续使用开源版", "Keep using open source")
            upgrade = copy.text("升级到正式版", "Upgrade to the official edition")
        }
    }

    // Only bundled release notes supply a contribution. Remote text never selects a PR.
    struct PullRequest {
        let number: Int
        let author: String

        var label: String { "PR #\(number) · @\(author)" }
        var url: URL { URL(string: "https://github.com/Duoasa/QuotaView/pull/\(number)")! }
    }

    struct Item: Identifiable {
        let id: String
        let title: String
        let body: String
        var editionChoice: EditionChoice? = nil
        var pullRequest: PullRequest? = nil

        // The feed stays plain text. Only a standalone official domain can link
        // to the built-in homepage. Never interpret Markdown or server-supplied URLs.
        var displayBody: AttributedString {
            var text = AttributedString(body)
            if let pullRequest {
                var credit = AttributedString(pullRequest.label)
                credit.link = pullRequest.url
                return text + AttributedString(" ") + credit
            }
            guard editionChoice == nil, body.contains("quotaview.app"),
                  let match = body.range(of: #"(?<!\S)quotaview\.app(?=$|\s|[，。、,!?！？]|\.(?:\s|$)|에서(?:\s|$))"#,
                                        options: .regularExpression),
                  let range = Range(match, in: text) else { return text }
            text[range].link = AnnouncementContent.websiteURL
            return text
        }
    }

    struct Section: Identifiable {
        let id: String
        let category: Category
        let items: [Item]
        var initiallyExpanded = true
    }

    let title: String
    let version: VersionTransition?
    let sections: [Section]

    var editionChoice: EditionChoice? {
        sections.lazy.flatMap(\.items).compactMap(\.editionChoice).first
    }

    // Older clients receive the same event through the website feed. Keep one
    // receipt across an upgrade and include the event in the release window.
    static let holidayID = "oss-holiday-pro-2026"
    // 2026-12-24 00:00 to 2027-01-02 16:00 (UTC+8), end exclusive.
    private static let holidayWindow = Date(timeIntervalSince1970: 1_798_041_600)..<Date(timeIntervalSince1970: 1_798_876_800)

    static func current(copy: AppCopy, bundle: Bundle = .main, now: Date = Date(),
                        seen: Set<String> = []) -> Self {
        let version = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).map { version in
            let build = bundle.object(forInfoDictionaryKey: "QuotaViewDisplayBuildNumber").map { " Build \($0)" } ?? ""
            return VersionTransition(previous: nil, current: version + build)
        }
        let choice = EditionChoice(copy: copy)
        let notice: Item
        let showHoliday = holidayWindow.contains(now) && !seen.contains(holidayID)
        if showHoliday {
            notice = Item(id: holidayID, title: copy.text("🎄 圣诞跨年，正式版 Pro 限时免费使用", "🎄 Use Pro free for the holidays"),
                          body: copy.text("至北京时间 1 月 2 日 16:00。\n下载正式版并联网打开，即可使用全部 Pro 功能，包括多 Agent 桌面小组件和重置雷达。试用已过期也能参加，无需绑卡，到期不扣费。\n节日促销 7 折。开源版现有功能继续免费。", "Ends Jan 2 at 00:00 PST.\nDownload the official Mac app and open it online to use all Pro features, including multi-agent widgets and Reset Radar. Expired trials are welcome. No card or automatic charge.\nSave 30% during the holiday sale. Existing open-source features stay free."),
                          editionChoice: choice)
        } else {
            notice = Item(id: "edition-info", title: copy.text("开源版与正式版", "Open source and official editions"),
                          body: copy.text("开源版现有功能继续免费。多 Agent 桌面小组件和重置雷达可在正式版中体验。", "Existing open-source features stay free. Try multi-agent desktop widgets and Reset Radar in the official Mac app."),
                          editionChoice: choice)
        }
        let announcement = Section(id: "announcements", category: .announcement, items: [notice])
        let fixes = Section(id: "build7-fixes", category: .fix, items: [
            Item(id: "antigravity-conversation", title: copy.text("Antigravity 会话跳转", "Antigravity conversation links"),
                 body: copy.text("修复了新版 Antigravity 无法从灵动岛跳回原会话的问题。", "You can open the original conversation from the Island again in recent versions of Antigravity.")),
            Item(id: "island-keyboard-focus", title: copy.text("键盘焦点", "Keyboard focus"),
                 body: copy.text("开启键盘导航时，收起灵动岛后不再残留额度按钮的蓝色焦点框。", "With keyboard navigation on, the blue focus ring around the quota button now disappears when the Island collapses.")),
            Item(id: "claude-cache-cost", title: copy.text("Claude Code 费用估算", "Claude Code cost estimates"),
                 body: copy.text("分别按缓存读取和写入的单价估算，修复了每日费用偏高的问题。", "Daily estimates now account for separate cache read and write rates to avoid overstating costs."),
                 pullRequest: PullRequest(number: 191, author: "code2rich"))
        ])
        return Self(title: copy.text("更新与公告", "Updates & announcements"), version: version,
                    sections: showHoliday ? [announcement, fixes] : [fixes, announcement])
    }
}

/// Bundled announcements use explicit build numbers and independent receipts.
struct BrandAnnouncementCampaign {
    let id: String
    let releaseBuilds: Set<String>

    static let updateBuild = "303"
    static let current = Self(id: "brand-refresh-2026", releaseBuilds: ["102", "149", "158", "189", "238", "281", "296", "297", "302", updateBuild])
    var storageKey: String { "announcement.\(id).acknowledgedBuilds" }

    enum LaunchMode { case disabled, preview, bundledOnly, bundledAndRemote }

    static func launchMode(bundleID: String?, build: String, arguments: [String]) -> LaunchMode {
        if bundleID == "com.quotaview.menubar" { return .bundledAndRemote }
        #if DEBUG
        if bundleID == "com.quotaview.development073" {
            if arguments.contains("--preview-brand-announcement") { return .preview }
            if arguments.contains("--enable-development-announcements") { return .bundledAndRemote }
            // Opt in only this development update, without starting the remote feed.
            if build == updateBuild { return .bundledOnly }
        }
        #endif
        return .disabled
    }

    func shouldPresent(build: String, acknowledged: Set<String>) -> Bool {
        releaseBuilds.contains(build) && !acknowledged.contains(build)
    }

    func acknowledging(build: String, in acknowledged: Set<String>) -> Set<String> {
        guard releaseBuilds.contains(build) else { return acknowledged }
        return acknowledged.union([build])
    }
}

@MainActor
final class BrandAnnouncementController: NSObject, NSWindowDelegate {
    static let shared = BrandAnnouncementController()
    private var controller: NSWindowController?
    private var acknowledge: (() -> Void)?

    private var feed: RemoteAnnouncementFeed?
    private var polling: Task<Void, Never>?
    private var session: URLSession?
    private var currentBuild: Int?
    private var currentCopy: (() -> AppCopy)?
    private var defaults = UserDefaults.standard
    private let feedKey = "announcement.remote.feed.v1"
    private let receiptKey = "announcement.remote.acknowledgedIDs"
    private var freshFeed = false

    static var isAvailable: Bool {
        #if DEBUG
        if Bundle.main.bundleIdentifier == "com.quotaview.development073" { return true }
        #endif
        return !BrandAnnouncementCampaign.current.releaseBuilds.isEmpty
    }

    func presentOnLaunch(copy: @escaping () -> AppCopy, bundle: Bundle = .main, defaults: UserDefaults = .standard) {
        guard polling == nil else { return }
        self.defaults = defaults
        currentCopy = copy
        guard let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let number = Int(build) else { return }
        currentBuild = number
        let mode = BrandAnnouncementCampaign.launchMode(
            bundleID: bundle.bundleIdentifier, build: build, arguments: ProcessInfo.processInfo.arguments
        )
        guard mode != .disabled else { return }
        if mode == .preview {
            showPreview(copy: copy())
            return
        }
        if mode == .bundledAndRemote, let data = defaults.data(forKey: feedKey) {
            feed = try? RemoteAnnouncementFeed.decode(data)
        }
        let campaign = BrandAnnouncementCampaign.current
        if campaign.shouldPresent(build: build, acknowledged: Set(defaults.stringArray(forKey: campaign.storageKey) ?? [])) {
            let readIDs = Set(defaults.stringArray(forKey: receiptKey) ?? [])
            let content = AnnouncementContent.current(copy: copy(), bundle: bundle, seen: readIDs)
            let includesHoliday = content.sections.contains { $0.items.contains { $0.id == AnnouncementContent.holidayID } }
            present(copy: copy(), announcement: content, preview: false) { [weak self] in
                if includesHoliday { self?.acknowledgeMessage(AnnouncementContent.holidayID) }
                let seen = Set(defaults.stringArray(forKey: campaign.storageKey) ?? [])
                defaults.set(campaign.acknowledging(build: build, in: seen).sorted(), forKey: campaign.storageKey)
            }
        }
        guard mode == .bundledAndRemote else { return }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config)
        self.session = session
        polling = Task { [weak self] in
            while !Task.isCancelled {
                if let data = try? await RemoteAnnouncementFeed.fetch(session: session),
                   !Task.isCancelled, let next = try? RemoteAnnouncementFeed.decode(data) {
                    guard let self else { return }
                    feed = next
                    freshFeed = true
                    defaults.set(data, forKey: feedKey)
                    presentNextRemote()
                }
                do { try await Task.sleep(for: .seconds(900)) } catch { return }
            }
        }
    }

    func stop() {
        polling?.cancel()
        polling = nil
        session?.invalidateAndCancel()
        session = nil
        freshFeed = false
    }

    private func activeMessages(copy: AppCopy) -> [RemoteAnnouncementFeed.Message] {
        guard let currentBuild, let feed else { return [] }
        return feed.active(build: currentBuild, now: Date(), language: copy.language.localeIdentifier)
    }

    private func presentNextRemote() {
        guard freshFeed, controller == nil, let currentBuild, let copy = currentCopy?() else { return }
        let seen = Set(defaults.stringArray(forKey: receiptKey) ?? [])
        guard let message = feed?.nextUnread(build: currentBuild, now: Date(), language: copy.language.localeIdentifier, seen: seen),
              let item = message.item(language: copy.language.localeIdentifier) else { return }
        let content = AnnouncementContent(title: copy.text("公告", "Announcements"), version: nil,
            sections: [.init(id: "remote", category: .announcement, items: [item])])
        present(copy: copy, announcement: content, preview: false) { [weak self] in
            self?.acknowledgeMessage(message.id)
        }
    }

    private func acknowledgeMessage(_ id: String) {
        var ids = Set(defaults.stringArray(forKey: receiptKey) ?? [])
        ids.insert(id)
        defaults.set(ids.sorted(), forKey: receiptKey)
    }

    func showPreview(copy: AppCopy) {
        let release = AnnouncementContent.current(copy: copy)
        let messages = activeMessages(copy: copy).compactMap { $0.item(language: copy.language.localeIdentifier) }
        var sections = release.sections
        if !messages.isEmpty { sections.append(.init(id: "remote", category: .announcement, items: messages)) }
        let content = AnnouncementContent(title: release.title, version: release.version, sections: sections)
        present(copy: copy, announcement: content, preview: BrandAnnouncementCampaign.current.releaseBuilds.isEmpty, onDismiss: nil)
    }

    private func present(copy: AppCopy, announcement: AnnouncementContent, preview: Bool, onDismiss: (() -> Void)?) {
        if let window = controller?.window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        acknowledge = onDismiss
        let content = AnnouncementView(copy: copy, announcement: announcement, preview: preview) { [weak self] in
            self?.controller?.window?.performClose(nil)
        }
        let window = BrandAnnouncementWindow(contentViewController: NSHostingController(rootView: content))
        window.title = announcement.title
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.standardWindowButton(.closeButton)?.isHidden = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.delegate = self
        SettingsWindowMetrics.applyOuterShape(to: window)
        window.contentMinSize = NSSize(width: 400, height: 360)
        let available = NSScreen.main?.visibleFrame.size ?? NSSize(width: 900, height: 900)
        window.setContentSize(NSSize(width: min(460, available.width - 48),
                                     height: min(580, available.height - 64)))
        window.center()
        controller = NSWindowController(window: window)
        controller?.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        let action = acknowledge
        acknowledge = nil
        controller = nil
        action?()
        DispatchQueue.main.async { [weak self] in self?.presentNextRemote() }
    }
}

private extension RemoteAnnouncementFeed.Message {
    func item(language: String) -> AnnouncementContent.Item? {
        localized(language).map { .init(id: id, title: $0.title, body: $0.body) }
    }
}

private final class BrandAnnouncementWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

private enum BrandAnnouncementResources {
    @MainActor
    static let appIcon: NSImage = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        // Load the original PNG directly, without asset-catalog or ICNS representations.
        guard let url = bundle.url(forResource: "QuotaViewAppIcon", withExtension: "png"),
              let image = NSImage(contentsOf: url) else {
            assertionFailure("Missing announcement PNG icon")
            return NSImage(size: NSSize(width: 64, height: 64))
        }
        return image
    }()
}

private struct AnnouncementView: View {
    let copy: AppCopy
    let announcement: AnnouncementContent
    let preview: Bool
    let dismiss: () -> Void
    @State private var downloadOpenFailed = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                if preview {
                    Text(copy.text("预览", "Preview"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }.frame(height: 24).padding(.horizontal, 20).padding(.top, 4)

            ScrollView {
                VStack(spacing: 20) {
                    VStack(spacing: 10) {
                        Image(nsImage: BrandAnnouncementResources.appIcon)
                            .renderingMode(.original)
                            .resizable().interpolation(.high)
                            .scaledToFit().frame(width: 64, height: 64)
                            .accessibilityHidden(true)
                        Text(announcement.title)
                            .font(.system(size: 18, weight: .semibold))
                            .multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)
                        if let version = announcement.version {
                            HStack(spacing: 12) {
                                if let previous = version.previous {
                                    Text(previous).foregroundStyle(.secondary)
                                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                                        .accessibilityLabel(copy.text("更新至", "updated to"))
                                }
                                Text(version.current)
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 14).padding(.vertical, 5)
                            .background(.primary.opacity(0.04), in: Capsule())
                            .overlay(Capsule().strokeBorder(.primary.opacity(0.09), lineWidth: 1))
                            .accessibilityElement(children: .combine)
                        }
                    }.padding(.top, 8).padding(.bottom, 4)

                    VStack(spacing: 10) {
                        ForEach(announcement.sections.filter { !$0.items.isEmpty }) { section in
                            AnnouncementSectionView(copy: copy, section: section)
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 20)
                .frame(maxWidth: .infinity)
            }

            Divider()
            VStack(spacing: 8) {
                if let choice = announcement.editionChoice {
                    if downloadOpenFailed {
                        Text(copy.text("无法打开下载链接，请重试或前往官网下载。", "Couldn’t open the download link. Try again or download from the website."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 10) {
                        // Return and Escape dismiss the notice without starting a download.
                        Button(action: dismiss) { buttonLabel(choice.stay) }
                            .buttonStyle(BrandAnnouncementButtonStyle())
                            .keyboardShortcut(.defaultAction)
                        Button {
                            if NSWorkspace.shared.open(choice.download) { dismiss() }
                            else { downloadOpenFailed = true }
                        } label: {
                            buttonLabel(choice.upgrade, download: true)
                        }
                        .buttonStyle(BrandAnnouncementButtonStyle(prominent: true))
                        .help(copy.text("从官网下载正式版安装包", "Download the official installer from quotaview.app"))
                    }
                } else {
                    Button(action: dismiss) { buttonLabel(copy.text("好", "OK")) }
                        .buttonStyle(BrandAnnouncementButtonStyle())
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea(.container, edges: .top)
        .onExitCommand(perform: dismiss)
    }

    private func buttonLabel(_ title: String, download: Bool = false) -> some View {
        HStack(spacing: 5) {
            if download { Image(systemName: "arrow.down.circle").accessibilityHidden(true) }
            Text(title).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.9)
        }
        .font(.system(size: 13, weight: .semibold))
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 36)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct AnnouncementSectionView: View {
    let copy: AppCopy
    let section: AnnouncementContent.Section
    @State private var expanded: Bool

    init(copy: AppCopy, section: AnnouncementContent.Section) {
        self.copy = copy
        self.section = section
        _expanded = State(initialValue: section.initiallyExpanded)
    }

    var body: some View {
        VStack(spacing: 0) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: section.category.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(section.category.color.gradient,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .accessibilityHidden(true)
                    Text(section.category.title(copy: copy))
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(expanded ? copy.text("已展开", "Expanded") : copy.text("已收起", "Collapsed"))
            if expanded {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(section.items) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 6) {
                                (Text(item.title + copy.text("：", ": ")).fontWeight(.semibold)
                                 + Text(item.displayBody).foregroundColor(.secondary))
                                    .font(.system(size: 12)).lineSpacing(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let choice = item.editionChoice {
                                    Link(destination: choice.website) {
                                        HStack(spacing: 4) {
                                            Text(choice.learnMore)
                                            Text("quotaview.app")
                                            Image(systemName: "arrow.up.right").accessibilityHidden(true)
                                        }
                                        .font(.system(size: 12, weight: .medium))
                                        .multilineTextAlignment(.leading)
                                    }
                                    .help(choice.website.absoluteString)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
        }
        .background(.primary.opacity(0.035))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(.primary.opacity(0.1), lineWidth: 1))
    }
}

private struct BrandAnnouncementButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        let opacity = prominent ? (configuration.isPressed ? 0.74 : 0.94) : (configuration.isPressed ? 0.16 : 0.08)
        configuration.label
            .foregroundStyle(prominent ? Color.black : Color.primary)
            .background(Color.white.opacity(opacity),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1))
    }
}
