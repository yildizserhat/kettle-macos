import Foundation

/// Executes ONE run of a task (scheduled or manual) end to end and produces its single `RunRecord`
/// (power assertion, network wait, retries; one history entry per run).
///
/// Flow: take a "prevent idle sleep" assertion → if `requiresNetwork`, wait up to `networkTimeout` for a usable
/// network (`skippedNoNetwork`, 0 attempts, if it never comes) → attempt; on failure/timeout retry up to
/// `retryCount` times, `retryDelaySeconds` apart → append the record to history → notify → release the
/// assertion (always, via `defer`, including on cancellation).
///
/// Timeouts are enforced by the action itself (`ProcessRunner` kills the child); a run is `timedOut` when its
/// last attempt reported `.timedOut`.
///
/// Notifications follow the task's flags: success → only if `notifyOnSuccess`; failures (incl. timeout and
/// no-network) → only if `notifyOnFailure`. Skip records (`recordSkipped`) and cancelled runs never notify.
struct RunExecutor: Sendable {
    typealias Sleeper = @Sendable (Duration) async throws -> Void

    let actions: any ActionExecuting
    let network: any NetworkWaiting
    let power: any PowerAssertionProviding
    let history: any HistoryRecording
    let notifier: any RunNotifying
    let clock: any DateProviding
    let sleep: Sleeper
    let networkTimeout: TimeInterval

    init(
        actions: any ActionExecuting,
        network: any NetworkWaiting,
        power: any PowerAssertionProviding,
        history: any HistoryRecording,
        notifier: any RunNotifying,
        clock: any DateProviding = SystemDateProvider(),
        sleep: @escaping Sleeper = { try await Task.sleep(for: $0) },
        networkTimeout: TimeInterval = 60
    ) {
        self.actions = actions
        self.network = network
        self.power = power
        self.history = history
        self.notifier = notifier
        self.clock = clock
        self.sleep = sleep
        self.networkTimeout = networkTimeout
    }

    /// Runs `task` once (with retries) and returns the record that was appended to history.
    ///
    /// `@concurrent` makes this always run on the global concurrent executor, never on the caller's actor
    /// (the scheduler calls it from the main actor; waiting/retrying must not happen there).
    @concurrent
    func execute(_ task: ScheduledTask, trigger: RunTrigger, scheduledFor: Date?) async -> RunRecord {
        let assertion = power.preventIdleSleep(reason: "\(AppInfo.name) is running “\(task.name)”")
        defer { assertion.release() }

        let startedAt = clock.now()
        var record = RunRecord(
            taskId: task.id, taskName: task.name, trigger: trigger, scheduledFor: scheduledFor,
            startedAt: startedAt, finishedAt: startedAt, status: .failed, attempts: 0
        )

        if task.requiresNetwork, !(await network.waitForNetwork(timeout: networkTimeout)) {
            record.status = .skippedNoNetwork
            record.errorMessage = "No network connection after \(Int(networkTimeout)) seconds."
            return await finish(record, task: task, cancelled: Task.isCancelled)
        }

        // "Run now" tries once so the result shows up immediately; only scheduled runs retry.
        let retries = trigger == .manual ? 0 : task.retryCount
        var cancelled = false
        var outcome = ActionOutcome.failure("Not run")
        while true {
            record.attempts += 1
            outcome = await actions.execute(task)
            if outcome.result == .success || record.attempts > retries { break }
            if Task.isCancelled { cancelled = true; break }
            Log.scheduler.info("“\(task.name, privacy: .public)” attempt \(record.attempts) failed; retrying in \(task.retryDelaySeconds)s")
            do {
                try await sleep(.seconds(task.retryDelaySeconds))
            } catch {
                cancelled = true
                break
            }
        }

        record.status = switch outcome.result {
        case .success: .success
        case .failure: .failed
        case .timedOut: .timedOut
        }
        record.exitCode = outcome.exitCode
        record.stdout = outcome.stdout?.truncatedUTF8()
        record.stderr = outcome.stderr?.truncatedUTF8()
        record.errorMessage = outcome.errorMessage
        if cancelled, record.status != .success {
            record.errorMessage = [record.errorMessage, "Cancelled before all retries ran."]
                .compactMap { $0 }.joined(separator: " ")
        }
        return await finish(record, task: task, cancelled: cancelled)
    }

    /// Records a run that was decided without executing (`skippedMissed`, `skippedPaused`): appended to history,
    /// never notified, no power assertion.
    func recordSkipped(
        _ task: ScheduledTask, status: RunStatus, scheduledFor: Date, at now: Date, message: String? = nil
    ) async -> RunRecord {
        let record = RunRecord(
            taskId: task.id, taskName: task.name, trigger: .scheduled, scheduledFor: scheduledFor,
            startedAt: now, finishedAt: now, status: status, attempts: 0, errorMessage: message
        )
        await history.append(record)
        return record
    }

    private func finish(_ record: RunRecord, task: ScheduledTask, cancelled: Bool) async -> RunRecord {
        var record = record
        record.finishedAt = clock.now()
        await history.append(record)
        if !cancelled, Self.shouldNotify(record, task: task) {
            await notifier.notifyRunFinished(record, task: task)
        }
        Log.scheduler.info("“\(task.name, privacy: .public)” finished: \(record.status.rawValue, privacy: .public) after \(record.attempts) attempt(s)")
        return record
    }

    static func shouldNotify(_ record: RunRecord, task: ScheduledTask) -> Bool {
        if record.status == .success { return task.notifyOnSuccess }
        if record.status.isFailure { return task.notifyOnFailure }
        return false
    }
}
