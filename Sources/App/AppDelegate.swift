import AppKit
import SwiftUI

/// AppKit lifecycle hooks that SwiftUI's `App` doesn't expose.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// In unit tests the app is only a test host: give it a throwaway data folder so it never reads or writes
    /// the real ~/Library/Application Support/<AppName>.
    let appState = AppInfo.isRunningTests
        ? AppState(dataDirectory: FileManager.default.temporaryDirectory.appending(path: "AppHost-\(UUID().uuidString)"), isLive: false)
        : { AppDelegate.takeOverFromPreviousName(); return AppState() }()
    private lazy var settingsWindow = SettingsWindowController(appState: appState)

    func applicationDidFinishLaunching(_ notification: Notification) {
        // "Sleepy night" theme is always dark, regardless of the system appearance.
        NSApp.appearance = NSAppearance(named: .darkAqua)
        // Agent apps have no visible menu bar, but key equivalents (⌘C/⌘V/⌘W…) are still routed
        // through NSApp.mainMenu, so text fields need an Edit menu to support copy & paste.
        NSApp.mainMenu = MainMenu.make()
        // Text fields here hold commands, CLI arguments, paths and URLs, so macOS's typing "helpers" corrupt them
        // (`--model` → `—model`, "quotes" → “quotes”). Turn them off for this app only (its own defaults domain,
        // which takes precedence over the system-wide setting; nothing else on the Mac is affected).
        for key in ["NSAutomaticDashSubstitutionEnabled", "NSAutomaticQuoteSubstitutionEnabled",
                    "NSAutomaticTextReplacementEnabled", "NSAutomaticSpellingCorrectionEnabled"] {
            UserDefaults.standard.set(false, forKey: key)
        }

        if AppInfo.isRunningTests {
            Log.app.info("Hosting unit tests: not starting services")
            return
        }
        Log.app.info("\(AppInfo.name, privacy: .public) \(AppInfo.version, privacy: .public) launched")
        appState.showSettingsHandler = { [weak self] section in self?.showSettings(section) }
        appState.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState.stop()
    }

    func showSettings(_ section: SettingsSection?) {
        settingsWindow.show(section: section)
    }

    /// The app used to be called Warmup. On the first launch under the new name, quit a still-running Warmup
    /// (so it can't write to its folder mid-move) and move its data folder over. Later launches do nothing:
    /// the move only happens while the new folder doesn't exist yet.
    private static func takeOverFromPreviousName() {
        let old = AppPaths.previousSupportDirectory, new = AppPaths.supportDirectory
        guard FileManager.default.fileExists(atPath: old.path), !FileManager.default.fileExists(atPath: new.path) else { return }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: AppInfo.previousBundleIdentifier)
        running.forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(5)
        while running.contains(where: { !$0.isTerminated }), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        if AppPaths.adoptPreviousDataFolder(from: old, to: new) {
            Log.app.info("Moved data from \(old.path, privacy: .public)")
        }
    }
}
