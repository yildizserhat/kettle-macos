import Foundation

/// Static facts about the app. The name is read from the bundle (CFBundleName ← PRODUCT_NAME ← APP_NAME in
/// Config/App.xcconfig), so renaming the app never requires touching Swift code.
enum AppInfo {
    static let name: String =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? ProcessInfo.processInfo.processName

    static let bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "local.\(name.lowercased())"

    static let version: String =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"

    static let build: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"

    /// "© 2026 Serhat Yildiz" (NSHumanReadableCopyright in project.yml).
    static let copyright: String? = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String


    /// True when the process is hosting unit tests: the app must then not start the scheduler,
    /// touch the real data folder, or show UI prompts.
    static let isRunningTests: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || NSClassFromString("XCTestCase") != nil


    /// The app's earlier name. Its data folder, wake events and sudoers file are taken over on first launch.
    static let previousName = "Warmup"
    static let previousBundleIdentifier = "com.serhat.warmup"
}

/// Locations of everything the app writes. All derived from `AppInfo.name`.
enum AppPaths {
    /// ~/Library/Application Support/<AppName>/
    static let supportDirectory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Application Support")
        return base.appending(path: AppInfo.name, directoryHint: .isDirectory)
    }()

    static var tasksFile: URL { supportDirectory.appending(path: "tasks.json") }
    static var historyFile: URL { supportDirectory.appending(path: "history.jsonl") }
    static var settingsFile: URL { supportDirectory.appending(path: "settings.json") }
    /// Persisted slot de-duplication state ("No double runs").
    static var slotsFile: URL { supportDirectory.appending(path: "slots.json") }

    static var homeDirectory: URL { URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true) }

    /// The data folder used before the rename (~/Library/Application Support/Warmup/).
    static var previousSupportDirectory: URL {
        supportDirectory.deletingLastPathComponent().appending(path: AppInfo.previousName, directoryHint: .isDirectory)
    }

    /// Moves the pre-rename data folder to the current one, once: only when the old folder exists and the new
    /// one doesn't. Returns true if it moved. Never merges or overwrites.
    @discardableResult
    static func adoptPreviousDataFolder(from old: URL, to new: URL, fileManager: FileManager = .default) -> Bool {
        guard old.standardizedFileURL != new.standardizedFileURL,
              fileManager.fileExists(atPath: old.path),
              !fileManager.fileExists(atPath: new.path) else { return false }
        do {
            try fileManager.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.moveItem(at: old, to: new)
            return true
        } catch {
            Log.app.error("Couldn't move \(old.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// "~/Library/…" for display.
    static func abbreviated(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}
