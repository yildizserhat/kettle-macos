import Foundation

/// App-wide settings, persisted as settings.json in the data folder.
/// All fields have defaults and decoding is lenient, so adding fields never breaks old files.
struct AppSettings: Codable, Hashable, Sendable {
    /// Global "Pause all tasks".
    var isPaused: Bool = false
    /// Run a missed slot if we're at most this many minutes late.
    var graceWindowMinutes: Int = 10
    /// Tasks with "Wake Mac" on wake the Mac this many minutes before they run.
    var wakeLeadMinutes: Int = 2
    /// History retention: both limits apply.
    var historyRetentionDays: Int = 30
    var historyMaxEntries: Int = 1000
    /// Popover "Keep awake": prevent idle sleep never / while an AI CLI is working / always.
    var keepAwake: KeepAwakeMode = .whileAIWorks
    /// While keeping awake on the power adapter, closing the lid doesn't sleep the Mac (`pmset disablesleep`).
    var keepAwakeWithLidClosed: Bool = false
    /// User-configured Claude CLI path; nil/empty = auto-detect.
    var claudePathOverride: String?
    /// First-launch flows already shown. Notification permission belongs to a bundle id, so this records which
    /// app asked: after the Warmup → Kettle rename the flag no longer matches and Kettle asks once for itself.
    var notificationPermissionAskedBy: String?

    enum Limits {
        static let graceWindowMinutes = 0...240
        static let wakeLeadMinutes = 0...30
        static let historyRetentionDays = 1...365
        static let historyMaxEntries = 50...10_000
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        isPaused = try c.decodeIfPresent(Bool.self, forKey: .isPaused) ?? d.isPaused
        graceWindowMinutes = try c.decodeIfPresent(Int.self, forKey: .graceWindowMinutes) ?? d.graceWindowMinutes
        wakeLeadMinutes = try c.decodeIfPresent(Int.self, forKey: .wakeLeadMinutes) ?? d.wakeLeadMinutes
        historyRetentionDays = try c.decodeIfPresent(Int.self, forKey: .historyRetentionDays) ?? d.historyRetentionDays
        historyMaxEntries = try c.decodeIfPresent(Int.self, forKey: .historyMaxEntries) ?? d.historyMaxEntries
        keepAwake = (try? c.decodeIfPresent(KeepAwakeMode.self, forKey: .keepAwake)) ?? d.keepAwake
        keepAwakeWithLidClosed = try c.decodeIfPresent(Bool.self, forKey: .keepAwakeWithLidClosed) ?? d.keepAwakeWithLidClosed
        claudePathOverride = try c.decodeIfPresent(String.self, forKey: .claudePathOverride)
        notificationPermissionAskedBy = try c.decodeIfPresent(String.self, forKey: .notificationPermissionAskedBy)
    }
}
