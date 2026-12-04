import Foundation

/// A user-defined task.
struct ScheduledTask: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var isEnabled: Bool
    var schedule: Schedule
    var action: TaskAction
    var timeoutSeconds: Int
    var retryCount: Int
    var retryDelaySeconds: Int
    var requiresNetwork: Bool
    var notifyOnSuccess: Bool
    var notifyOnFailure: Bool
    /// Wake the Mac (from sleep) shortly before this task runs. Managed by `WakeManager`.
    var wakesMac: Bool
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        isEnabled: Bool = true,
        schedule: Schedule,
        action: TaskAction,
        timeoutSeconds: Int = 120,
        retryCount: Int = 2,
        retryDelaySeconds: Int = 30,
        requiresNetwork: Bool? = nil,
        notifyOnSuccess: Bool = false,
        notifyOnFailure: Bool = true,
        wakesMac: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.schedule = schedule
        self.action = action
        self.timeoutSeconds = timeoutSeconds
        self.retryCount = retryCount
        self.retryDelaySeconds = retryDelaySeconds
        self.requiresNetwork = requiresNetwork ?? action.kind.requiresNetworkByDefault
        self.notifyOnSuccess = notifyOnSuccess
        self.notifyOnFailure = notifyOnFailure
        self.wakesMac = wakesMac
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    // Lenient decoding: fields added after schema v1 (`wakesMac`) default when missing, so older
    // tasks.json files keep loading without a schema bump.
    private enum CodingKeys: String, CodingKey {
        case id, name, isEnabled, schedule, action, timeoutSeconds, retryCount, retryDelaySeconds
        case requiresNetwork, notifyOnSuccess, notifyOnFailure, wakesMac, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        isEnabled = try c.decode(Bool.self, forKey: .isEnabled)
        schedule = try c.decode(Schedule.self, forKey: .schedule)
        action = try c.decode(TaskAction.self, forKey: .action)
        timeoutSeconds = try c.decode(Int.self, forKey: .timeoutSeconds)
        retryCount = try c.decode(Int.self, forKey: .retryCount)
        retryDelaySeconds = try c.decode(Int.self, forKey: .retryDelaySeconds)
        requiresNetwork = try c.decode(Bool.self, forKey: .requiresNetwork)
        notifyOnSuccess = try c.decode(Bool.self, forKey: .notifyOnSuccess)
        notifyOnFailure = try c.decode(Bool.self, forKey: .notifyOnFailure)
        wakesMac = try c.decodeIfPresent(Bool.self, forKey: .wakesMac) ?? false
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
    }

    /// A new task as the editor's "Add" button creates it. Starts DISABLED: the editor saves it immediately,
    /// and a half-configured task must never fire (e.g. a real Claude prompt at 09:00) until the user turns it on.
    static func newDefault(now: Date = Date()) -> ScheduledTask {
        ScheduledTask(
            name: "New task",
            isEnabled: false,
            schedule: Schedule(time: TimeOfDay(hour: 9, minute: 0), weekdays: Weekday.all),
            action: .claude(ClaudeActionConfig()),
            createdAt: now
        )
    }

    /// Limits enforced by the editor and on load.
    enum Limits {
        static let timeoutSeconds = 5...3600
        static let retryCount = 0...10
        static let retryDelaySeconds = 0...3600
    }

    /// Human-readable validation problems (empty = valid). Used for inline validation in the editor.
    var validationErrors: [String] {
        var errors: [String] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { errors.append("Name can't be empty.") }
        if !schedule.time.isValid { errors.append("Time is invalid.") }
        if schedule.weekdays.isEmpty { errors.append("Pick at least one day.") }
        if !Limits.timeoutSeconds.contains(timeoutSeconds) { errors.append("Timeout must be 5–3600 seconds.") }
        if !Limits.retryCount.contains(retryCount) { errors.append("Retries must be 0–10.") }
        if !Limits.retryDelaySeconds.contains(retryDelaySeconds) { errors.append("Retry delay must be 0–3600 seconds.") }
        switch action {
        case .claude(let c):
            if c.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { errors.append("Prompt can't be empty.") }
            if let wd = c.workingDirectory, !wd.isEmpty, !wd.hasPrefix("/"), !wd.hasPrefix("~") {
                errors.append("Working directory must be an absolute path.")
            }
        case .shell(let s):
            if s.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { errors.append("Command can't be empty.") }
            if let wd = s.workingDirectory, !wd.isEmpty, !wd.hasPrefix("/"), !wd.hasPrefix("~") {
                errors.append("Working directory must be an absolute path.")
            }
        case .openURL(let u):
            if !Self.isValidURL(u.url) { errors.append("Enter a valid URL (e.g. https://example.com).") }
        case .openApp(let a):
            if a.appPath.isEmpty || !a.appPath.hasSuffix(".app") { errors.append("Choose an application.") }
        case .notify(let n):
            if n.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { errors.append("Title can't be empty.") }
        }
        return errors
    }

    var isValid: Bool { validationErrors.isEmpty }

    /// Needs a scheme; http(s) URLs also need a host. Other schemes (e.g. `things:`, `obsidian:`) are allowed.
    static func isValidURL(_ string: String) -> Bool {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespaces)),
              let scheme = url.scheme?.lowercased(), !scheme.isEmpty else { return false }
        if scheme == "http" || scheme == "https" {
            return !(url.host() ?? "").isEmpty
        }
        return true
    }
}

/// On-disk wrapper for tasks.json (keep a schemaVersion for migrations).
struct TasksFile: Codable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int = TasksFile.currentSchemaVersion
    var tasks: [ScheduledTask]
}
