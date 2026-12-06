import Foundation
import os
@testable import AppCore

// Fakes and helpers for the scheduling tests. Prefixed `Sched` to avoid clashes with other test files.

enum Sched {
    static let amsterdam = TimeZone(identifier: "Europe/Amsterdam")!

    static func calendar(_ zone: TimeZone = amsterdam) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    static func calculator(_ zone: TimeZone = amsterdam) -> NextFireCalculator {
        NextFireCalculator(calendar: calendar(zone))
    }

    /// Parses an ISO 8601 UTC timestamp like "2026-03-29T01:00:00Z".
    static func date(_ iso: String) -> Date {
        let formatter = ISO8601DateFormatter()
        guard let date = formatter.date(from: iso) else { fatalError("Bad test date \(iso)") }
        return date
    }

    /// A fresh, unique temp directory per test (Swift Testing runs tests in parallel).
    static func tempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "SchedulingTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func task(
        name: String = "Task",
        hour: Int, minute: Int,
        weekdays: Set<Weekday> = Weekday.all,
        retryCount: Int = 0,
        retryDelaySeconds: Int = 30,
        requiresNetwork: Bool = false,
        notifyOnSuccess: Bool = false,
        notifyOnFailure: Bool = true
    ) -> ScheduledTask {
        ScheduledTask(
            name: name,
            schedule: Schedule(time: TimeOfDay(hour: hour, minute: minute), weekdays: weekdays),
            action: .shell(ShellActionConfig(command: "true")),
            retryCount: retryCount,
            retryDelaySeconds: retryDelaySeconds,
            requiresNetwork: requiresNetwork,
            notifyOnSuccess: notifyOnSuccess,
            notifyOnFailure: notifyOnFailure,
            createdAt: Date(timeIntervalSince1970: 0)
        )
    }
}

struct SchedFakeClock: DateProviding {
    private let current: OSAllocatedUnfairLock<Date>

    init(_ date: Date) { current = OSAllocatedUnfairLock(initialState: date) }

    func now() -> Date { current.withLock { $0 } }
    func set(_ date: Date) { current.withLock { $0 = date } }
}

/// Scripted action results; records which tasks were executed. Can block until `unblock()`.
actor SchedFakeActions: ActionExecuting {
    private var outcomes: [ActionOutcome]
    private(set) var executedTaskIDs: [UUID] = []
    private var isBlocked: Bool
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// Outcomes are consumed in order; once exhausted, every attempt succeeds.
    init(outcomes: [ActionOutcome] = [], blocked: Bool = false) {
        self.outcomes = outcomes
        self.isBlocked = blocked
    }

    var callCount: Int { executedTaskIDs.count }

    func execute(_ task: ScheduledTask) async -> ActionOutcome {
        executedTaskIDs.append(task.id)
        if isBlocked {
            await withCheckedContinuation { waiters.append($0) }
        }
        return outcomes.isEmpty ? .success(stdout: "ok") : outcomes.removeFirst()
    }

    func unblock() {
        isBlocked = false
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}

struct SchedFakeNetwork: NetworkWaiting {
    var available: Bool
    func waitForNetwork(timeout: TimeInterval) async -> Bool { available }
}

final class SchedFakePower: PowerAssertionProviding {
    private let counts = OSAllocatedUnfairLock(initialState: (acquired: 0, released: 0))

    var acquired: Int { counts.withLock { $0.acquired } }
    var released: Int { counts.withLock { $0.released } }
    var held: Int { counts.withLock { $0.acquired - $0.released } }

    func preventIdleSleep(reason: String) -> any PowerAssertionHandle {
        counts.withLock { $0.acquired += 1 }
        return Handle { [counts] in counts.withLock { $0.released += 1 } }
    }

    func preventDisplaySleep(reason: String) -> any PowerAssertionHandle {
        preventIdleSleep(reason: reason)
    }

    final class Handle: PowerAssertionHandle {
        private let onRelease: OSAllocatedUnfairLock<(@Sendable () -> Void)?>
        init(_ onRelease: @escaping @Sendable () -> Void) {
            self.onRelease = OSAllocatedUnfairLock(initialState: onRelease)
        }
        func release() {
            let callback = onRelease.withLock { value -> (@Sendable () -> Void)? in
                defer { value = nil }
                return value
            }
            callback?()
        }
    }
}

actor SchedFakeHistory: HistoryRecording {
    private(set) var records: [RunRecord] = []
    func append(_ record: RunRecord) async { records.append(record) }
}

actor SchedFakeNotifier: RunNotifying {
    private(set) var notified: [RunRecord] = []
    func notifyRunFinished(_ record: RunRecord, task: ScheduledTask) async { notified.append(record) }
}

/// Records requested sleeps instead of waiting.
final class SchedSleepRecorder: Sendable {
    private let durations = OSAllocatedUnfairLock(initialState: [Duration]())
    var requested: [Duration] { durations.withLock { $0 } }

    var sleeper: RunExecutor.Sleeper {
        { [durations] duration in durations.withLock { $0.append(duration) } }
    }
}

/// Everything a `RunExecutor` needs, as fakes.
struct SchedExecutorRig {
    let actions: SchedFakeActions
    let power = SchedFakePower()
    let history = SchedFakeHistory()
    let notifier = SchedFakeNotifier()
    let sleeps = SchedSleepRecorder()
    let clock: SchedFakeClock
    let executor: RunExecutor

    init(actions: SchedFakeActions = SchedFakeActions(), network: Bool = true, clock: SchedFakeClock = SchedFakeClock(Sched.date("2026-06-01T08:00:00Z"))) {
        self.actions = actions
        self.clock = clock
        self.executor = RunExecutor(
            actions: actions, network: SchedFakeNetwork(available: network), power: power,
            history: history, notifier: notifier, clock: clock, sleep: sleeps.sleeper
        )
    }
}
