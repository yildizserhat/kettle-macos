import AppKit
import Foundation
import Observation

/// Decides when tasks run and starts their runs.
///
/// **Why `@MainActor`:** it owns UI-observable state (`nextRun`, `runningTaskIDs`, …) read by SwiftUI, a single
/// timer, and the `SlotTracker`; keeping all of that on one actor means no locks and a strict order between
/// "mark slot handled" and "start run". Nothing slow happens here: each run executes in `RunExecutor.execute`,
/// which is `@concurrent` (off the main actor), and only reports its record back.
///
/// **Timer:** one `Task` sleeping until the earliest next fire, capped at `maxTimerInterval` (60 s). The cap is a
/// safety net: a relative sleep can't fire while the Mac is asleep (it fires late, after wake) and doesn't notice
/// wall-clock or time-zone changes, so we never trust a long sleep; every wake-up just re-evaluates against the
/// wall clock. Wake/clock/time-zone notifications re-evaluate immediately.
///
/// **Evaluation** (`evaluate(at:)`): collect due, unhandled slots since `MissedRunPolicy.lookbackStart`, decide
/// each (`run` / `skipMissed` / `ignore`), apply pause, persist the handled slots + heartbeat in one write, then
/// start runs. Different tasks may run concurrently; one task never runs twice at the same time.
@MainActor
@Observable
final class Scheduler {
    /// The next scheduled run, for the popover/menu.
    struct UpcomingRun: Equatable, Sendable {
        var taskID: UUID
        var taskName: String
        var date: Date
    }

    static let maxTimerInterval: TimeInterval = 60
    /// after a wake, hold the Mac awake if a task is due within `wakeLeadMinutes + 2` minutes.
    static let wakeHoldExtraMinutes = 2

    // MARK: Observable state

    private(set) var nextRun: UpcomingRun?
    private(set) var runningTaskIDs: Set<UUID> = []
    /// Most recent record per task produced by this scheduler (this session). The popover filters to today;
    /// history (`HistoryStore`) is the source for anything older.
    private(set) var lastRecords: [UUID: RunRecord] = [:]
    /// True after a failed run until `acknowledgeFailure()` (menu bar warning icon).
    private(set) var lastRunFailed = false

    /// Called on the main actor for every record (runs and skips). Use to update `AppState`.
    @ObservationIgnored var onRecord: ((RunRecord) -> Void)?
    /// Called when `runningTaskIDs` changes between empty and non-empty.
    @ObservationIgnored var onRunningChanged: ((Bool) -> Void)?

    var isRunningAnyTask: Bool { !runningTaskIDs.isEmpty }

    func isRunning(_ taskID: UUID) -> Bool { runningTaskIDs.contains(taskID) }

    func acknowledgeFailure() { lastRunFailed = false }

    // MARK: Dependencies

    @ObservationIgnored private let tasksProvider: () -> [ScheduledTask]
    @ObservationIgnored private let settingsProvider: () -> AppSettings
    @ObservationIgnored private let slotTracker: SlotTracker
    @ObservationIgnored private let executor: RunExecutor
    @ObservationIgnored private let calculatorFactory: () -> NextFireCalculator
    @ObservationIgnored private let clock: any DateProviding
    @ObservationIgnored private let power: any PowerAssertionProviding
    /// When this app process started. Slots before it happened while the app was quit (`MissedRunPolicy`).
    @ObservationIgnored let sessionStart: Date

    @ObservationIgnored private var calculator: NextFireCalculator
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    /// In-flight runs by task ID (at most one per task).
    @ObservationIgnored private var runs: [UUID: Task<Void, Never>] = [:]
    /// In-flight history appends for skip records.
    @ObservationIgnored private var pendingWrites: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var wakeHold: WakeHold?

    /// A power assertion taken after a system wake to bridge the gap until a soon-due task has finished.
    private struct WakeHold {
        var slot: SlotKey
        var handle: any PowerAssertionHandle
    }

    init(
        tasks: @escaping () -> [ScheduledTask],
        settings: @escaping () -> AppSettings,
        slotTracker: SlotTracker,
        executor: RunExecutor,
        calculatorFactory: @escaping () -> NextFireCalculator = { NextFireCalculator.system() },
        clock: any DateProviding = SystemDateProvider(),
        power: any PowerAssertionProviding,
        sessionStart: Date? = nil
    ) {
        self.tasksProvider = tasks
        self.settingsProvider = settings
        self.slotTracker = slotTracker
        self.executor = executor
        self.calculatorFactory = calculatorFactory
        self.clock = clock
        self.power = power
        self.sessionStart = sessionStart ?? clock.now()
        self.calculator = calculatorFactory()
    }

    // MARK: Lifecycle

    /// Installs the system observers, evaluates immediately (app launch) and arms the timer.
    /// No-op while hosting unit tests: tests drive `evaluate(at:)` directly.
    func start() {
        guard !AppInfo.isRunningTests else {
            Log.scheduler.info("Hosting unit tests: scheduler not started")
            return
        }
        guard !isStarted else { return }
        isStarted = true
        installObservers()
        Log.scheduler.info("Scheduler started")
        reschedule()
    }

    /// Stops the timer and observers and releases any wake hold. Runs already in progress finish normally.
    func stop() {
        isStarted = false
        timerTask?.cancel()
        timerTask = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        releaseWakeHold()
    }

    /// Re-evaluates now and re-arms the timer. Call when tasks or settings change and on resume from pause.
    func reschedule() {
        evaluate(at: clock.now())
    }

    /// Manual "Run now": ignores schedule and pause, trigger `.manual`, doesn't touch slot de-dup.
    /// Returns false (and does nothing) if this task is already running.
    @discardableResult
    func runNow(_ task: ScheduledTask) -> Bool {
        guard !runningTaskIDs.contains(task.id) else {
            Log.scheduler.info("“\(task.name, privacy: .public)” is already running; ignoring Run now")
            return false
        }
        startRun(task, trigger: .manual, scheduledFor: nil)
        return true
    }

    // MARK: Evaluation

    /// One scheduling pass at `now`. All bookkeeping is synchronous; runs are started as child `Task`s
    /// (await them in tests with `waitUntilIdle()`).
    func evaluate(at now: Date) {
        let settings = settingsProvider()
        let grace = MissedRunPolicy.effectiveGraceWindow(minutes: settings.graceWindowMinutes)
        let tasks = tasksProvider().filter { $0.isEnabled && $0.schedule.isValid }
        let tasksByID = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        slotTracker.prune(now: now)

        let lookback = MissedRunPolicy.lookbackStart(
            lastEvaluatedAt: slotTracker.lastEvaluatedAt, sessionStart: sessionStart, graceWindow: grace, now: now
        )
        let range = DateInterval(start: lookback, end: now)
        var candidates: [SlotKey] = []
        for task in tasks {
            for date in calculator.fireDates(for: task.schedule, in: range) {
                let slot = SlotKey(taskId: task.id, scheduledFor: date)
                if !slotTracker.hasHandled(slot) { candidates.append(slot) }
            }
        }

        let decisions = MissedRunPolicy.decide(
            candidates: candidates, now: now, graceWindow: grace, sessionStart: sessionStart
        )

        // Every candidate is settled in this pass (the heartbeat moves past it), then persisted in ONE
        // atomic write before any run starts, so a crash can't lead to a re-run.
        var toRun: [(ScheduledTask, SlotKey)] = []
        var skips: [(ScheduledTask, SlotKey, RunStatus, String?)] = []
        for (slot, decision) in decisions {
            guard let task = tasksByID[slot.taskId] else { continue }
            switch decision {
            case .ignore:
                Log.scheduler.info("“\(task.name, privacy: .public)” slot \(slot.scheduledFor, privacy: .public) passed while the app was quit; ignoring")
            case .skipMissed:
                skips.append((task, slot, .skippedMissed, "Missed: the Mac was asleep or busy at the scheduled time."))
            case .run where settings.isPaused:
                skips.append((task, slot, .skippedPaused, nil))
            case .run where runningTaskIDs.contains(task.id):
                skips.append((task, slot, .skippedMissed, "The previous run of this task was still in progress."))
            case .run:
                toRun.append((task, slot))
            }
        }
        slotTracker.record(handled: decisions.map(\.slot), evaluatedAt: now)

        for (task, slot, status, message) in skips {
            recordSkip(task, slot: slot, status: status, message: message, at: now)
        }
        for (task, slot) in toRun {
            Log.scheduler.info("Starting “\(task.name, privacy: .public)” for slot \(slot.scheduledFor, privacy: .public)")
            startRun(task, trigger: .scheduled, scheduledFor: slot.scheduledFor)
        }

        updateNextRun(tasks: tasks, now: now)
        checkWakeHold(now: now, tasksByID: tasksByID)
        armTimer(now: now)
    }

    /// Awaits all in-flight runs and history writes (tests; also usable before quitting).
    func waitUntilIdle() async {
        while let work = runs.values.first ?? pendingWrites.values.first {
            await work.value
        }
    }

    // MARK: System events

    /// After a system wake: re-evaluate (catch slots missed while asleep) and, if a task is due within
    /// `wakeLeadMinutes + 2` minutes, hold a power assertion until that task's run has finished, so a
    /// pmset-woken Mac doesn't fall back asleep before the task fires.
    func handleWake(at now: Date) {
        Log.scheduler.info("System woke; re-evaluating")
        evaluate(at: now)
        let settings = settingsProvider()
        guard !settings.isPaused, wakeHold == nil else { return }
        let horizon = now.addingTimeInterval(TimeInterval(settings.wakeLeadMinutes + Self.wakeHoldExtraMinutes) * 60)
        let soonest = tasksProvider()
            .filter { $0.isEnabled && $0.schedule.isValid }
            .compactMap { task in calculator.nextFire(for: task.schedule, after: now).map { (task, $0) } }
            .min { $0.1 < $1.1 }
        guard let (task, date) = soonest, date <= horizon else { return }
        Log.scheduler.info("Holding the Mac awake for “\(task.name, privacy: .public)” due at \(date, privacy: .public)")
        let handle = power.preventIdleSleep(reason: "\(AppInfo.name): “\(task.name)” is due soon")
        wakeHold = WakeHold(slot: SlotKey(taskId: task.id, scheduledFor: date), handle: handle)
    }

    /// The system time zone changed: rebuild the calendar and re-evaluate.
    func handleTimeZoneChange() {
        // Foundation caches the system time zone per process; this drops the cache so TimeZone.current is fresh.
        NSTimeZone.resetSystemTimeZone()
        calculator = calculatorFactory()
        Log.scheduler.info("Time zone changed to \(self.calculator.calendar.timeZone.identifier, privacy: .public)")
        reschedule()
    }

    var hasWakeHold: Bool { wakeHold != nil }

    // MARK: Private

    private func installObservers() {
        // didWake is posted only on NSWorkspace's own notification center, not NotificationCenter.default.
        let workspace = NSWorkspace.shared.notificationCenter
        let wake = workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.handleWake(at: self.clock.now())
            }
        }
        observers.append((workspace, wake))

        let center = NotificationCenter.default
        // Posted when the user (or NTP) changes the wall clock.
        let clockChange = center.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                Log.scheduler.info("System clock changed; re-evaluating")
                self?.reschedule()
            }
        }
        let tzChange = center.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleTimeZoneChange() }
        }
        observers.append((center, clockChange))
        observers.append((center, tzChange))
    }

    private func startRun(_ task: ScheduledTask, trigger: RunTrigger, scheduledFor: Date?) {
        let wasIdle = runningTaskIDs.isEmpty
        runningTaskIDs.insert(task.id)
        if wasIdle { onRunningChanged?(true) }
        let executor = self.executor
        runs[task.id] = Task { [weak self] in
            let record = await executor.execute(task, trigger: trigger, scheduledFor: scheduledFor)
            self?.runFinished(record)
        }
    }

    private func runFinished(_ record: RunRecord) {
        runs[record.taskId] = nil
        runningTaskIDs.remove(record.taskId)
        if runningTaskIDs.isEmpty { onRunningChanged?(false) }
        publish(record)
        if let hold = wakeHold, let scheduledFor = record.scheduledFor,
           SlotKey(taskId: record.taskId, scheduledFor: scheduledFor) == hold.slot {
            releaseWakeHold()
        }
    }

    private func recordSkip(_ task: ScheduledTask, slot: SlotKey, status: RunStatus, message: String?, at now: Date) {
        Log.scheduler.info("“\(task.name, privacy: .public)” slot \(slot.scheduledFor, privacy: .public): \(status.rawValue, privacy: .public)")
        let executor = self.executor
        let id = UUID()
        pendingWrites[id] = Task { [weak self] in
            let record = await executor.recordSkipped(task, status: status, scheduledFor: slot.scheduledFor, at: now, message: message)
            self?.pendingWrites[id] = nil
            self?.publish(record)
        }
    }

    private func publish(_ record: RunRecord) {
        if let existing = lastRecords[record.taskId], existing.startedAt > record.startedAt {
            // Keep the newest; an older skip record may land after a newer run.
        } else {
            lastRecords[record.taskId] = record
        }
        if record.status.isFailure { lastRunFailed = true }
        onRecord?(record)
    }

    private func updateNextRun(tasks: [ScheduledTask], now: Date) {
        let next = tasks
            .compactMap { task in calculator.nextFire(for: task.schedule, after: now).map { (task, $0) } }
            .min { $0.1 < $1.1 }
        let upcoming = next.map { UpcomingRun(taskID: $0.0.id, taskName: $0.0.name, date: $0.1) }
        if upcoming != nextRun { nextRun = upcoming }
    }

    /// Releases the wake hold once its slot can no longer start a run: paused, task gone/disabled, or the slot
    /// was decided (handled) and the task isn't running. A run releases it on completion (`runFinished`).
    private func checkWakeHold(now: Date, tasksByID: [UUID: ScheduledTask]) {
        guard let hold = wakeHold else { return }
        let taskGone = tasksByID[hold.slot.taskId] == nil
        let settled = slotTracker.hasHandled(hold.slot) && !runningTaskIDs.contains(hold.slot.taskId)
        let paused = settingsProvider().isPaused
        // Safety net in case the slot is never evaluated (e.g. its time was edited after the wake).
        let expired = now > hold.slot.scheduledFor.addingTimeInterval(15 * 60) && !runningTaskIDs.contains(hold.slot.taskId)
        if taskGone || settled || paused || expired { releaseWakeHold() }
    }

    private func releaseWakeHold() {
        guard let hold = wakeHold else { return }
        hold.handle.release()
        wakeHold = nil
        Log.scheduler.info("Released wake hold")
    }

    private func armTimer(now: Date) {
        timerTask?.cancel()
        timerTask = nil
        guard isStarted else { return }
        var interval = Self.maxTimerInterval
        if let next = nextRun?.date {
            interval = min(interval, max(next.timeIntervalSince(now), 0.05))
        }
        timerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled, let self else { return }
            self.reschedule()
        }
    }
}
