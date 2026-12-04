import Foundation
import Observation

/// What the menu bar icon shows.
enum MenuBarStatus: Equatable, Sendable {
    case idle, running, paused, failed, awake

    var symbolName: String {
        switch self {
        case .idle: "moon.zzz"
        case .running: "moon.stars"
        case .paused: "pause.circle"
        case .failed: "exclamationmark.triangle"
        case .awake: "cup.and.saucer"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .idle: "\(AppInfo.name): idle"
        case .running: "\(AppInfo.name): running a task"
        case .paused: "\(AppInfo.name): paused"
        case .failed: "\(AppInfo.name): last run failed"
        case .awake: "\(AppInfo.name): keeping the Mac awake"
        }
    }
}

/// Settings window sidebar sections.
enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
    case tasks, general, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tasks: "Tasks"
        case .general: "General"
        case .about: "About"
        }
    }

    var symbolName: String {
        switch self {
        case .tasks: "checklist"
        case .general: "gearshape"
        case .about: "info.circle"
        }
    }
}

/// Which settings page (and optionally which item) is shown. Lets the popover and notifications deep-link.
@Observable
@MainActor
final class SettingsRouter {
    var selection: SettingsSection? = .tasks
    /// Task to select in the Tasks page.
    var focusedTaskID: UUID?
    /// Run to expand in its task's "Runs" list (notification / popover click).
    var focusedRunID: UUID?
}

/// One row of the popover's "Today" list.
struct TodayItem: Identifiable, Sendable {
    enum State: Sendable, Equatable {
        case pending, running
        /// The time has passed and no scheduled run happened (e.g. the app wasn't running yet).
        case notRun
        case finished(RunRecord)
    }

    var id: UUID { task.id }
    let task: ScheduledTask
    let time: Date
    let state: State
}

/// Composition root and shared UI state for the popover and the Settings window.
///
/// Owns every service and wires them together (stores → scheduler → executor → actions/history/notifications).
/// Main-actor isolated: it is only touched by SwiftUI and by the (also main-actor) scheduler; long-running work
/// (processes, pmset, network waits) runs off the main actor inside the services and reports back here.
@Observable
@MainActor
final class AppState {
    let router = SettingsRouter()

    // Persistence
    let taskStore: TaskStore
    let settingsStore: SettingsStore
    let history: HistoryModel

    // Execution & scheduling
    let processRunner = ProcessRunner()
    let shellEnvironment: ShellEnvironment
    let claudeLocator: ClaudeLocator
    let notifications: NotificationService
    let scheduler: Scheduler

    // System
    let wake: WakeManager
    let keepAwake: KeepAwakeManager
    let loginItem: LoginItemService

    /// Set when a run fails; cleared when the popover is opened.
    var hasUnseenFailure = false

    /// Opens the Settings window (set by AppDelegate, which owns the window).
    @ObservationIgnored var showSettingsHandler: ((SettingsSection?) -> Void)?

    private let isLive: Bool
    @ObservationIgnored private var started = false
    /// Opts out of App Nap (see `start()`); held for the app's lifetime.
    @ObservationIgnored private var appNapActivity: NSObjectProtocol?

    /// - Parameters:
    ///   - dataDirectory: where tasks/settings/history/slots live (a temp dir in tests).
    ///   - isLive: false in unit tests: no notifications, no scheduler timer, no system reads at launch.
    init(dataDirectory: URL = AppPaths.supportDirectory, isLive: Bool = !AppInfo.isRunningTests) {
        self.isLive = isLive
        func file(_ url: URL) -> URL { dataDirectory.appending(path: url.lastPathComponent) }

        let taskStore = TaskStore(fileURL: file(AppPaths.tasksFile))
        let settingsStore = SettingsStore(fileURL: file(AppPaths.settingsFile))
        let history = HistoryModel(fileURL: file(AppPaths.historyFile))
        let shellEnvironment = ShellEnvironment(runner: processRunner)
        let notifications = NotificationService(isEnabled: isLive)

        let dispatcher = ActionDispatcher(
            processRunner: processRunner,
            environment: shellEnvironment,
            claudePathOverride: { [settingsStore] in
                await MainActor.run { settingsStore.settings.claudePathOverride }
            },
            notifier: notifications
        )
        let power = PowerAssertion()
        let executor = RunExecutor(
            actions: dispatcher,
            network: NetworkMonitor(),
            power: power,
            history: history.store,
            notifier: notifications
        )
        let scheduler = Scheduler(
            tasks: { [taskStore] in taskStore.tasks },
            settings: { [settingsStore] in settingsStore.settings },
            slotTracker: SlotTracker(fileURL: file(AppPaths.slotsFile)),
            executor: executor,
            power: power
        )

        self.taskStore = taskStore
        self.settingsStore = settingsStore
        self.history = history
        self.shellEnvironment = shellEnvironment
        self.claudeLocator = ClaudeLocator(runner: processRunner)
        self.notifications = notifications
        self.scheduler = scheduler
        self.wake = WakeManager(
            runner: processRunner,
            privileged: PrivilegedCommandRunner(processRunner: processRunner),
            tasks: { [taskStore] in taskStore.tasks },
            settings: { [settingsStore] in settingsStore.settings }
        )
        self.keepAwake = KeepAwakeManager(runner: processRunner, power: power,
                                          mode: { [settingsStore] in settingsStore.settings.keepAwake },
                                          lidOption: { [settingsStore] in settingsStore.settings.keepAwakeWithLidClosed })
        self.loginItem = LoginItemService()

        let wake = self.wake
        let keepAwake = self.keepAwake
        taskStore.onTasksChanged = { [scheduler] in
            scheduler.reschedule()
            wake.reconcile()
        }
        settingsStore.onSettingsChanged = { [scheduler] old, new in
            scheduler.reschedule()
            if old.isPaused != new.isPaused || old.wakeLeadMinutes != new.wakeLeadMinutes { wake.reconcile() }
            if old.keepAwake != new.keepAwake || old.keepAwakeWithLidClosed != new.keepAwakeWithLidClosed { keepAwake.update() }
        }
        scheduler.onRecord = { [weak self] record in
            if record.status.isFailure { self?.hasUnseenFailure = true }
        }
        notifications.onOpenRun = { [weak self] runID in self?.openHistory(focusing: runID) }
    }

    /// Starts everything that touches the system. Called once from `applicationDidFinishLaunching`.
    func start() {
        guard isLive, !started else { return }
        started = true
        // App Nap: macOS throttles timers of apps with no visible windows (our normal state as a menu bar app),
        // which can delay a scheduled run by minutes. This activity disables App Nap but still allows the Mac
        // to idle-sleep; keeping it awake during runs is done separately with IOPMAssertions.
        appNapActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "\(AppInfo.name) runs tasks at scheduled times"
        )
        // Must happen before didFinishLaunching returns, or a notification click that launched the app is lost.
        notifications.install()
        scheduler.start()
        // The lid switch only stays on while its permission exists (e.g. after the rule was removed).
        keepAwake.onLidPermissionMissing = { [weak self] in
            self?.settingsStore.update { $0.keepAwakeWithLidClosed = false }
        }
        keepAwake.start()
        Task { [weak self] in
            guard let self, settingsStore.settings.keepAwakeWithLidClosed else { return }
            if !(await wake.canDisableLidSleep()) {
                settingsStore.update { $0.keepAwakeWithLidClosed = false }
            }
        }

        Task {
            await history.reload()
            history.startDailyPrune(settings: settingsStore)
        }
        Task { _ = await shellEnvironment.environment() }   // warm the PATH capture
        wake.start()
        Task { await firstLaunchFlows() }
    }

    func stop() {
        scheduler.stop()
        wake.stop()
        keepAwake.stop()
        history.stopDailyPrune()
    }

    // MARK: Derived state

    var isPaused: Bool {
        get { settingsStore.settings.isPaused }
        set { settingsStore.update { $0.isPaused = newValue } }
    }

    var isRunning: Bool { scheduler.isRunningAnyTask }

    var menuBarStatus: MenuBarStatus {
        if isRunning { return .running }
        if hasUnseenFailure { return .failed }
        if keepAwake.isKeepingAwake { return .awake }
        if isPaused { return .paused }
        return .idle
    }

    /// Enabled tasks that have a slot today, in time order, with today's run state.
    func todayItems(now: Date = Date(), calendar: Calendar = .current) -> [TodayItem] {
        let calculator = NextFireCalculator(calendar: calendar)
        return taskStore.tasks
            .filter(\.isEnabled)
            .compactMap { task -> TodayItem? in
                guard let time = calculator.occurrence(of: task.schedule, on: now) else { return nil }
                let state: TodayItem.State
                if scheduler.isRunning(task.id) {
                    state = .running
                } else if let record = scheduledRecordToday(for: task.id, calendar: calendar, now: now) {
                    state = .finished(record)
                } else {
                    state = time <= now ? .notRun : .pending
                }
                return TodayItem(task: task, time: time, state: state)
            }
            .sorted { ($0.time, $0.task.name) < ($1.time, $1.task.name) }
    }

    /// Today's *scheduled* run of the task. "Run now" runs don't count: the row is about the scheduled time,
    /// so a manual run must not make it look as if the 06:00 run happened.
    private func scheduledRecordToday(for taskID: UUID, calendar: Calendar, now: Date) -> RunRecord? {
        if let record = scheduler.lastRecords[taskID], record.trigger == .scheduled,
           let slot = record.scheduledFor, calendar.isDate(slot, inSameDayAs: now) {
            return record
        }
        guard let record = history.latestRecordToday(for: taskID, calendar: calendar, now: now),
              record.trigger == .scheduled else { return nil }
        return record
    }

    // MARK: Actions

    /// "Run now": ignores schedule and pause; returns false if the task is already running.
    @discardableResult
    func runNow(_ task: ScheduledTask) -> Bool {
        scheduler.runNow(task)
    }

    func acknowledgeFailure() {
        hasUnseenFailure = false
        scheduler.acknowledgeFailure()
    }

    func showSettings(_ section: SettingsSection? = nil) {
        showSettingsHandler?(section)
    }

    /// Opens the task the run belongs to, with that run expanded.
    func openHistory(focusing runID: UUID?) {
        router.focusedRunID = runID
        if let runID, let run = history.record(id: runID) { router.focusedTaskID = run.taskId }
        showSettings(.tasks)
    }

    /// Resolved Claude CLI (override → PATH of the captured login env → known locations).
    func resolveClaude() async -> ClaudeResolution? {
        let env = await shellEnvironment.environment()
        return claudeLocator.resolve(override: settingsStore.settings.claudePathOverride, environment: env)
    }

    // MARK: First launch

    private func firstLaunchFlows() async {
        if settingsStore.settings.notificationPermissionAskedBy != AppInfo.bundleIdentifier {
            // macOS's own prompt can't carry an explanation, so explain first.
            if NotificationExplainer.confirm() {
                _ = await notifications.requestAuthorizationIfNeeded()
            }
            settingsStore.update { $0.notificationPermissionAskedBy = AppInfo.bundleIdentifier }
        }
    }
}
