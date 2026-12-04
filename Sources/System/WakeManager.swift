import AppKit
import Foundation
import Observation

/// Pure planning for automatic wakes (unit-tested).
enum WakeAutoPlanner {
    /// How far ahead one-off wakes are kept scheduled. Two days means wakes still happen for a while if
    /// the app isn't running, without piling up hundreds of events.
    static let horizon: TimeInterval = 48 * 3600
    /// Don't (re)schedule a wake that is about to happen; pmset may reject times in the past.
    static let minimumLeadFromNow: TimeInterval = 60

    /// Wake times for every enabled task with "Wake Mac" on: each slot in the horizon minus the lead time.
    /// Empty while paused (tasks would be skipped anyway).
    static func desiredWakes(
        tasks: [ScheduledTask],
        leadMinutes: Int,
        isPaused: Bool,
        now: Date,
        calculator: NextFireCalculator,
        horizon: TimeInterval = horizon
    ) -> [Date] {
        guard !isPaused else { return [] }
        let lead = TimeInterval(max(0, leadMinutes) * 60)
        // Look a bit further than the horizon so a slot just after it still gets its (earlier) wake.
        let interval = DateInterval(start: now, end: now.addingTimeInterval(horizon + lead))
        var wakes = Set<Date>()
        for task in tasks where task.isEnabled && task.wakesMac && task.schedule.isValid {
            for slot in calculator.fireDates(for: task.schedule, in: interval) {
                let wake = slot.addingTimeInterval(-lead)
                if wake > now.addingTimeInterval(minimumLeadFromNow) && wake <= now.addingTimeInterval(horizon) {
                    wakes.insert(wholeSeconds(wake))
                }
            }
        }
        return wakes.sorted()
    }

    /// What to add and cancel so `existing` (our events in pmset) becomes `desired`.
    static func diff(desired: [Date], existing: [Date]) -> (add: [Date], cancel: [Date]) {
        let want = Set(desired.map(wholeSeconds))
        let have = Set(existing.map(wholeSeconds))
        return (want.subtracting(have).sorted(), have.subtracting(want).sorted())
    }

    /// pmset's date/time argument: "MM/dd/yy HH:mm:ss", 24h, local time (man pmset).
    static func dateArgument(_ date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = timeZone
        f.dateFormat = "MM/dd/yy HH:mm:ss"
        return f.string(from: date)
    }

    /// `sudo` argv for adding/cancelling one of our wakes. The owner tag lets us find our own events in
    /// `pmset -g sched` and never touch Apple's.
    static func sudoArguments(cancel: Bool, date: Date, owner: String = AppInfo.name, timeZone: TimeZone = .current) -> [String] {
        ["-n", WakeAccess.pmsetPath, "schedule"] + (cancel ? ["cancel"] : [])
            + ["wake", dateArgument(date, timeZone: timeZone), owner]
    }

    /// Our upcoming wakes as listed by `pmset -g sched`.
    static func ownWakes(in schedule: PmsetSchedule, owner: String = AppInfo.name, after now: Date) -> [Date] {
        schedule.oneOffEvents
            .filter { $0.owner == owner && $0.kind == "wake" }
            .compactMap(\.date)
            .filter { $0 > now }
            .sorted()
    }

    private static func wholeSeconds(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }
}

/// Keeps one-off `pmset` wakes in step with the tasks that have "Wake Mac" on — no Apply button, no prompts
/// (after the one-time `WakeAccess` setup).
///
/// Main-actor because it publishes UI state; the pmset/sudo calls are awaited off the main thread by
/// `ProcessRunner`. Reconciliations are serialized: a request while one is running schedules exactly one more.
@Observable
@MainActor
final class WakeManager {
    enum Access: Equatable, Sendable { case unknown, authorized, notSetUp }

    private(set) var access: Access = .unknown
    /// Our upcoming wakes, as confirmed by `pmset -g sched`.
    private(set) var scheduledWakes: [Date] = []
    private(set) var lastError: String?
    private(set) var isBusy = false

    @ObservationIgnored private let runner: any ProcessRunning
    @ObservationIgnored private let wakeAccess: WakeAccess
    @ObservationIgnored private let tasksProvider: () -> [ScheduledTask]
    @ObservationIgnored private let settingsProvider: () -> AppSettings
    @ObservationIgnored private let clock: any DateProviding
    @ObservationIgnored private var isReconciling = false
    @ObservationIgnored private var needsAnotherPass = false
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?

    init(
        runner: any ProcessRunning,
        privileged: any PrivilegedCommandRunning,
        tasks: @escaping () -> [ScheduledTask],
        settings: @escaping () -> AppSettings,
        clock: any DateProviding = SystemDateProvider()
    ) {
        self.runner = runner
        self.wakeAccess = WakeAccess(runner: runner, privileged: privileged)
        self.tasksProvider = tasks
        self.settingsProvider = settings
        self.clock = clock
    }

    /// Any enabled task wants the Mac woken.
    var isWanted: Bool { tasksProvider().contains { $0.isEnabled && $0.wakesMac } }

    var nextWake: Date? { scheduledWakes.first }

    // MARK: Lifecycle

    func start() {
        guard timer == nil else { return }
        reconcile()
        // Roll the 48h window forward and repair drift (e.g. events removed by hand) every hour.
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
                self?.reconcile()
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcile() }
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
    }

    // MARK: Reconcile

    /// Requests a pass (cheap to call often: tasks/settings changes, wake, timer).
    func reconcile() {
        if isReconciling { needsAnotherPass = true; return }
        isReconciling = true
        Task {
            repeat {
                needsAnotherPass = false
                await reconcilePass()
            } while needsAnotherPass
            isReconciling = false
        }
    }

    private func reconcilePass() async {
        let now = clock.now()
        access = await wakeAccess.isAuthorized() ? .authorized : .notSetUp
        guard let schedule = await readSchedule() else { return }
        let existing = WakeAutoPlanner.ownWakes(in: schedule, after: now)
        scheduledWakes = existing

        guard access == .authorized else {
            if isWanted { Log.wake.info("Wake wanted but access not set up") }
            return
        }
        let settings = settingsProvider()
        let desired = WakeAutoPlanner.desiredWakes(
            tasks: tasksProvider(),
            leadMinutes: settings.wakeLeadMinutes,
            isPaused: settings.isPaused,
            now: now,
            calculator: .system()
        )
        let (add, cancel) = WakeAutoPlanner.diff(desired: desired, existing: existing)
        let hasPreviousWakes = !WakeAutoPlanner.ownWakes(in: schedule, owner: AppInfo.previousName, after: now).isEmpty
        guard !add.isEmpty || !cancel.isEmpty || hasPreviousWakes else { lastError = nil; return }

        var errors: [String] = []
        // Wakes scheduled before the rename carry the old owner tag; replace them with our own.
        for date in WakeAutoPlanner.ownWakes(in: schedule, owner: AppInfo.previousName, after: now) {
            if let e = await runSudo(cancel: true, date: date, owner: AppInfo.previousName) { errors.append(e) }
        }
        for date in cancel { if let e = await runSudo(cancel: true, date: date) { errors.append(e) } }
        for date in add { if let e = await runSudo(cancel: false, date: date) { errors.append(e) } }
        lastError = errors.first
        Log.wake.info("Wakes: +\(add.count) −\(cancel.count)\(errors.isEmpty ? "" : " (\(errors.count) errors)", privacy: .public)")

        if let after = await readSchedule() {
            scheduledWakes = WakeAutoPlanner.ownWakes(in: after, after: clock.now())
        }
    }

    private func runSudo(cancel: Bool, date: Date, owner: String = AppInfo.name) async -> String? {
        let request = ProcessRequest(
            executable: URL(fileURLWithPath: WakeAccess.sudoPath),
            arguments: WakeAutoPlanner.sudoArguments(cancel: cancel, date: date, owner: owner),
            timeout: 15
        )
        do {
            let result = try await runner.run(request)
            if result.exitCode == 0 { return nil }
            let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return message.isEmpty ? "pmset exited with code \(result.exitCode)" : message
        } catch {
            return error.localizedDescription
        }
    }

    private func readSchedule() async -> PmsetSchedule? {
        let request = ProcessRequest(executable: URL(fileURLWithPath: WakeAccess.pmsetPath), arguments: ["-g", "sched"], timeout: 10)
        do {
            let result = try await runner.run(request)
            guard result.exitCode == 0 else {
                lastError = "pmset -g sched failed (exit \(result.exitCode))."
                return nil
            }
            return PmsetParser().parse(result.stdout)
        } catch {
            lastError = "Couldn't read the wake schedule: \(error.localizedDescription)"
            return nil
        }
    }

    // MARK: Setup (user-initiated only)

    /// Whether the installed rule covers lid-close sleep (no prompt).
    func canDisableLidSleep() async -> Bool { await wakeAccess.canDisableLidSleep() }

    /// Makes sure the rule also covers lid-close sleep (Keep awake's lid option), reinstalling it with the
    /// admin prompt if needed. Returns true when it does.
    func ensureLidAccess() async -> Bool {
        if await wakeAccess.canDisableLidSleep() { return true }
        _ = await wakeAccess.install()
        _ = await refreshAccess()
        return await wakeAccess.canDisableLidSleep()
    }

    /// Re-checks whether wakes can be scheduled without a password (no prompt).
    @discardableResult
    func refreshAccess() async -> Bool {
        let ok = await wakeAccess.isAuthorized()
        access = ok ? .authorized : .notSetUp
        return ok
    }

    /// Makes sure wake access is set up, showing the admin prompt if needed. Called when the user turns on
    /// "Wake Mac" for a task. Returns true if wakes can now be scheduled.
    func ensureAccess() async -> (granted: Bool, outcome: PrivilegedCommandOutcome?) {
        if await refreshAccess() { return (true, nil) }
        let outcome = await setUpAccess()
        return (await refreshAccess(), outcome)
    }

    /// One admin prompt: installs the sudoers rule.
    func setUpAccess() async -> PrivilegedCommandOutcome {
        isBusy = true
        defer { isBusy = false }
        let outcome = await wakeAccess.install()
        if case .succeeded = outcome, !(await wakeAccess.isAuthorized()) {
            lastError = "The rule was installed but sudo doesn't accept it. Check that /etc/sudoers includes /private/etc/sudoers.d."
        }
        reconcile()
        return outcome
    }
}
