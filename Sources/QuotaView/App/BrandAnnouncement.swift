import AppKit
import SwiftUI

/// Content is independent of the campaign's delivery and acknowledgement policy.
struct AnnouncementContent {
    struct VersionTransition {
        let previous: String?
        let current: String
    }

    enum Category {
        case highlight, feature, improvement, announcement, reminder

        func title(copy: AppCopy) -> String {
            switch self {
            case .highlight: return copy.text("亮点", "Highlights")
            case .feature: return copy.text("新功能", "What's new")
            case .improvement: return copy.text("改进", "Improvements")
            case .announcement: return copy.text("公告", "Announcements")
            case .reminder: return copy.text("提醒", "Reminders")
            }
        }

        var symbol: String {
            switch self {
            case .highlight: return "star.fill"
            case .feature: return "sparkles"
            case .improvement: return "bolt.fill"
            case .announcement: return "megaphone.fill"
            case .reminder: return "bell.fill"
            }
        }

        var color: Color {
            switch self {
            case .highlight: return .orange
            case .feature: return .purple
            case .improvement: return .blue
            case .announcement: return .indigo
            case .reminder: return .teal
            }
        }
    }

    struct Item: Identifiable {
        let id: String
        let title: String
        let body: String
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

    static func current(copy: AppCopy, bundle: Bundle = .main) -> Self {
        let version = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).map { version in
            let build = bundle.object(forInfoDictionaryKey: "QuotaViewDisplayBuildNumber").map { " Build \($0)" } ?? ""
            return VersionTransition(previous: nil, current: version + build)
        }
        return Self(title: copy.text("更新与公告", "Updates & announcements"), version: version, sections: [
            Section(id: "announcements", category: .announcement, items: [
                Item(id: "open-source-and-website", title: copy.text("版本与官网说明", "Version and website"),
                     body: copy.text("0.9.9 是 QuotaView 的最后一个开源版本，项目官网即将上线。", "0.9.9 is the last open-source version of QuotaView. The project’s official website is coming soon."))
            ]),
            Section(id: "build4-changes", category: .feature, items: [
                Item(id: "island-glass", title: copy.text("灵动岛视觉更新", "A new look for the island"),
                     body: copy.text("液态玻璃面板采用全新的渲染方式，光影过渡更自然。额度界面也经过重新设计，剩余额度和重置时间一目了然。", "The island’s Liquid Glass panel now renders light and shadow more smoothly. The redesigned quota view makes it easier to see how much quota is left and when it resets.")),
                Item(id: "agent-usage", title: copy.text("Agent 用量详情", "Agent usage details"),
                     body: copy.text("点灵动岛上的额度摘要即可查看首个来源，通过顶部标签切换 Agent，查看各自的额度、余额或用量图表。", "Click the island’s quota summary to open the first source. Use the tabs to view each agent’s quotas, balance, or usage charts.")),
                Item(id: "remote-announcements", title: copy.text("应用内公告", "In-app announcements"),
                     body: copy.text("QuotaView 运行时会接收官网公告。关闭后也可以在「设置 → 关于 → 更新与公告」查看有效消息。", "QuotaView checks for announcements while running. Revisit active messages in Settings → About → Updates & announcements."))
            ])
        ])
    }
}

/// An explicit release list keeps a preview from becoming a public announcement.
struct BrandAnnouncementCampaign {
    let id: String
    let releaseBuilds: Set<String>

    // Each approved stable release has an independent acknowledgement.
    static let current = Self(id: "brand-refresh-2026", releaseBuilds: ["102", "149", "158", "189", "238", "281", "296"])
    var storageKey: String { "announcement.\(id).acknowledgedBuilds" }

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
        var enabled = bundle.bundleIdentifier == "com.quotaview.menubar"
        #if DEBUG
        if bundle.bundleIdentifier == "com.quotaview.development073" {
            if ProcessInfo.processInfo.arguments.contains("--preview-brand-announcement") {
                showPreview(copy: copy())
                return
            }
            enabled = ProcessInfo.processInfo.arguments.contains("--enable-development-announcements")
        }
        #endif
        guard enabled else { return }
        if let data = defaults.data(forKey: feedKey) { feed = try? RemoteAnnouncementFeed.decode(data) }
        let campaign = BrandAnnouncementCampaign.current
        if campaign.shouldPresent(build: build, acknowledged: Set(defaults.stringArray(forKey: campaign.storageKey) ?? [])) {
            present(copy: copy(), announcement: .current(copy: copy(), bundle: bundle), preview: false) {
                let seen = Set(defaults.stringArray(forKey: campaign.storageKey) ?? [])
                defaults.set(campaign.acknowledging(build: build, in: seen).sorted(), forKey: campaign.storageKey)
            }
        }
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
            guard let self else { return }
            var ids = Set(defaults.stringArray(forKey: receiptKey) ?? [])
            ids.insert(message.id)
            defaults.set(ids.sorted(), forKey: receiptKey)
        }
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
            Button(action: dismiss) {
                Text(copy.text("好", "OK"))
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity).frame(height: 36)
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(BrandAnnouncementButtonStyle())
            .keyboardShortcut(.defaultAction)
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea(.container, edges: .top)
        .onExitCommand(perform: dismiss)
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
                            (Text(item.title + copy.text("：", ": ")).fontWeight(.semibold)
                             + Text(item.body).foregroundColor(.secondary))
                                .font(.system(size: 12)).lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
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
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .background(Color.white.opacity(configuration.isPressed ? 0.16 : 0.08),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1))
    }
}
