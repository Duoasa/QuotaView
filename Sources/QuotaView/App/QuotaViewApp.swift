import AppKit
import SwiftUI

@main
@MainActor
struct QuotaViewApp: App {
    @NSApplicationDelegateAdaptor(QuotaViewAppDelegate.self)
    private var appDelegate

    var body: some Scene {
        Settings {
            SettingsView(
                store: appDelegate.store,
                preferences: appDelegate.preferences,
                activityRuntime: appDelegate.activityRuntime,
                updateController: appDelegate.updateController
            )
            .environment(\.locale, appDelegate.preferences.locale)
        }
        .windowResizability(.contentSize)
    }
}

@MainActor
final class QuotaViewAppDelegate: NSObject, NSApplicationDelegate {
    let store: CodexStatusStore
    let preferences: AppPreferences
    let activityRuntime: CodexActivityRuntime
    let updateController: AppUpdateController

    private var settingsWindowController: QuotaViewSettingsWindowController?
    private var isPreparingTermination = false

    override init() {
        AstaSansFontRegistrar.registerBundledFonts()
        let preferences = AppPreferences()
        if Bundle.main.bundleIdentifier == "com.quotaview.development073",
           UserDefaults.standard.object(forKey: "development073.initialized") == nil {
            preferences.codexActivityIslandEnabled = true
            UserDefaults.standard.set(true, forKey: "development073.initialized")
        }
        let statusStore = CodexStatusStore(preferences: preferences)
        self.preferences = preferences
        self.store = statusStore
        self.activityRuntime = CodexActivityRuntime(
            preferences: preferences,
            quotaStatusStore: statusStore
        )
        self.updateController = AppUpdateController()
        super.init()
    }

    func applicationDidFinishLaunching(
        _ notification: Notification
    ) {
        // The controller admits only the official, trusted Release identity.
        // Debug and isolated development builds remain inactive.
        updateController.start()
        let settings = QuotaViewSettingsWindowController(
            store: store,
            preferences: preferences,
            activityRuntime: activityRuntime,
            updateController: updateController
        )
        settingsWindowController = settings
        activityRuntime.onOpenSettings = { [weak settings] in settings?.openSettings() }
        store.start()
        activityRuntime.start()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            BrandAnnouncementController.shared.presentOnLaunch { [preferences = self.preferences] in preferences.copy }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindowController?.openSettings()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication
    ) -> Bool {
        false
    }

    func applicationShouldTerminate(
        _ sender: NSApplication
    ) -> NSApplication.TerminateReply {
        guard !isPreparingTermination else {
            return .terminateLater
        }

        isPreparingTermination = true
        BrandAnnouncementController.shared.stop()
        Task {
            async let stopStatus: Void = store.stop()
            async let stopActivity: Void = activityRuntime.stop()
            _ = await (stopStatus, stopActivity)
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
