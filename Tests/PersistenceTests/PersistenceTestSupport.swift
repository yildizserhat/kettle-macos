import Foundation
@testable import AppCore

/// A unique temporary directory, deleted when this object is released. Never touches the real data folder.
final class PersistTempDir {
    let url: URL

    init() {
        url = FileManager.default.temporaryDirectory
            .appending(path: "PersistenceTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func file(_ name: String) -> URL { url.appending(path: name) }

    /// File names in the directory, sorted.
    var contents: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// Clock that can be moved by tests. The lock makes the mutable date safe to share (`DateProviding: Sendable`).
final class PersistTestClock: DateProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date

    init(_ date: Date) { self.date = date }

    func now() -> Date { lock.withLock { date } }
    func set(_ newDate: Date) { lock.withLock { date = newDate } }
}

enum PersistFixtures {
    static let utc = TimeZone(identifier: "UTC")!

    /// Whole-second date (round-trips exactly through ISO-8601).
    static func date(_ iso: String) -> Date { JSONStore.parseDate(iso)! }

    static func task(name: String = "Morning", hour: Int = 5, minute: Int = 30,
                     action: TaskAction = .claude(ClaudeActionConfig()),
                     created: Date = date("2026-01-01T00:00:00Z")) -> ScheduledTask {
        ScheduledTask(name: name, schedule: Schedule(time: TimeOfDay(hour: hour, minute: minute)),
                      action: action, createdAt: created)
    }

    static func record(taskId: UUID = UUID(), name: String = "Morning", status: RunStatus = .success,
                       trigger: RunTrigger = .scheduled, scheduledFor: Date? = nil,
                       startedAt: Date, finishedAt: Date? = nil,
                       stdout: String? = nil, stderr: String? = nil) -> RunRecord {
        RunRecord(taskId: taskId, taskName: name, trigger: trigger, scheduledFor: scheduledFor,
                  startedAt: startedAt, finishedAt: finishedAt ?? startedAt.addingTimeInterval(2),
                  status: status, attempts: 1, exitCode: 0, stdout: stdout, stderr: stderr)
    }
}
