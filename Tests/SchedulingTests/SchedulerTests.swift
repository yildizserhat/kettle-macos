import Foundation
import Testing
@testable import AppCore

/// Owns the mutable inputs a `Scheduler` reads through its provider closures.
@MainActor
final class SchedHarness {
    var tasks: [ScheduledTask]
    var settings = AppSettings()
    let slotsFile: URL
    let clock: SchedFakeClock
    let rig: SchedExecutorRig
    let schedulerPower = SchedFakePower()

    init(tasks: [ScheduledTask], now: Date, actions: SchedFakeActions = SchedFakeActions()) {
        self.tasks = tasks
        self.slotsFile = Sched.tempDirectory().appending(path: "slots.json")
        self.clock = SchedFakeClock(now)
        self.rig = SchedExecutorRig(actions: actions, clock: clock)
    }

    /// A new scheduler (and slot tracker) on the same slots file: simulates an app (re)launch at `sessionStart`.
    func makeScheduler(sessionStart: Date) -> Scheduler {
        Scheduler(
            tasks: { [unowned self] in self.tasks },
            settings: { [unowned self] in self.settings },
            slotTracker: SlotTracker(fileURL: slotsFile),
            executor: rig.executor,
            calculatorFactory: { Sched.calculator() },
            clock: clock,
            power: schedulerPower,
            sessionStart: sessionStart
        )
    }

    func evaluate(_ scheduler: Scheduler, at iso: String) async {
        clock.set(Sched.date(iso))
        scheduler.evaluate(at: Sched.date(iso))
        await scheduler.waitUntilIdle()
    }
}

@MainActor
@Suite("Scheduler")
struct SchedulerTests {
    /// 05:30 Europe/Amsterdam (CEST) on 2026-06-01.
    let slot = Sched.date("2026-06-01T03:30:00Z")
    let task = Sched.task(name: "Warm up", hour: 5, minute: 30)

    @Test func runsOnceAtTheSlot() async {
        let h = SchedHarness(tasks: [task], now: Sched.date("2026-06-01T03:00:00Z"))
        let scheduler = h.makeScheduler(sessionStart: Sched.date("2026-06-01T03:00:00Z"))

        await h.evaluate(scheduler, at: "2026-06-01T03:29:00Z")
        #expect(await h.rig.actions.callCount == 0)
        #expect(scheduler.nextRun == Scheduler.UpcomingRun(taskID: task.id, taskName: "Warm up", date: slot))

        await h.evaluate(scheduler, at: "2026-06-01T03:30:00Z")
        await h.evaluate(scheduler, at: "2026-06-01T03:30:30Z")
        await h.evaluate(scheduler, at: "2026-06-01T03:35:00Z")
        #expect(await h.rig.actions.callCount == 1)
        let records = await h.rig.history.records
        #expect(records.count == 1)
        #expect(records.first?.status == .success)
        #expect(records.first?.trigger == .scheduled)
        #expect(records.first?.scheduledFor == slot)
        #expect(scheduler.lastRecords[task.id]?.status == .success)
        #expect(scheduler.runningTaskIDs.isEmpty)
        #expect(scheduler.nextRun?.date == Sched.date("2026-06-02T03:30:00Z"))
    }

    @Test func noDoubleRunAcrossRestart() async {
        let h = SchedHarness(tasks: [task], now: slot)
        let first = h.makeScheduler(sessionStart: Sched.date("2026-06-01T03:00:00Z"))
        await h.evaluate(first, at: "2026-06-01T03:30:10Z")
        #expect(await h.rig.actions.callCount == 1)

        // App quits and relaunches within the grace window: the slot is still "due", but already handled.
        let second = h.makeScheduler(sessionStart: Sched.date("2026-06-01T03:32:00Z"))
        await h.evaluate(second, at: "2026-06-01T03:32:00Z")
        #expect(await h.rig.actions.callCount == 1)
        #expect(await h.rig.history.records.count == 1)
    }

    @Test func relaunchWithinGraceRunsAMissedSlot() async {
        let h = SchedHarness(tasks: [task], now: slot)
        let first = h.makeScheduler(sessionStart: Sched.date("2026-06-01T03:00:00Z"))
        await h.evaluate(first, at: "2026-06-01T03:20:00Z")  // last heartbeat, then the app quits

        let second = h.makeScheduler(sessionStart: Sched.date("2026-06-01T03:36:00Z"))
        await h.evaluate(second, at: "2026-06-01T03:36:00Z")  // 6 min late, grace is 10
        #expect(await h.rig.actions.callCount == 1)
    }

    @Test func slotMissedWhileAppWasQuitLeavesNoHistory() async {
        let h = SchedHarness(tasks: [task], now: slot)
        let first = h.makeScheduler(sessionStart: Sched.date("2026-06-01T02:00:00Z"))
        await h.evaluate(first, at: "2026-06-01T03:00:00Z")

        let second = h.makeScheduler(sessionStart: Sched.date("2026-06-01T06:00:00Z"))
        await h.evaluate(second, at: "2026-06-01T06:00:00Z")
        #expect(await h.rig.actions.callCount == 0)
        #expect(await h.rig.history.records.isEmpty)
    }

    @Test func slotMissedWhileAsleepIsRecordedAsSkipped() async {
        let h = SchedHarness(tasks: [task], now: slot)
        let scheduler = h.makeScheduler(sessionStart: Sched.date("2026-06-01T00:00:00Z"))
        await h.evaluate(scheduler, at: "2026-06-01T02:00:00Z")  // last evaluation before sleeping
        await h.evaluate(scheduler, at: "2026-06-01T05:00:00Z")  // woke 90 min after the slot
        #expect(await h.rig.actions.callCount == 0)
        let records = await h.rig.history.records
        #expect(records.map(\.status) == [.skippedMissed])
        #expect(records.first?.scheduledFor == slot)
        #expect(await h.rig.notifier.notified.isEmpty)

        await h.evaluate(scheduler, at: "2026-06-01T05:01:00Z")
        #expect(await h.rig.history.records.count == 1)
    }

    @Test func pausedRecordsSkippedPausedAndNeverRunsTheSlot() async {
        let h = SchedHarness(tasks: [task], now: slot)
        h.settings.isPaused = true
        let scheduler = h.makeScheduler(sessionStart: Sched.date("2026-06-01T03:00:00Z"))
        await h.evaluate(scheduler, at: "2026-06-01T03:30:05Z")
        #expect(await h.rig.actions.callCount == 0)
        #expect(await h.rig.history.records.map(\.status) == [.skippedPaused])
        #expect(scheduler.lastRecords[task.id]?.status == .skippedPaused)

        // Resuming inside the grace window doesn't resurrect the paused slot.
        h.settings.isPaused = false
        await h.evaluate(scheduler, at: "2026-06-01T03:31:00Z")
        #expect(await h.rig.actions.callCount == 0)
        #expect(await h.rig.history.records.count == 1)
    }

    @Test func manualRunIgnoresPauseAndSlotDedup() async {
        let h = SchedHarness(tasks: [task], now: Sched.date("2026-06-01T03:00:00Z"))
        h.settings.isPaused = true
        let scheduler = h.makeScheduler(sessionStart: Sched.date("2026-06-01T03:00:00Z"))

        #expect(scheduler.runNow(task))
        await scheduler.waitUntilIdle()
        #expect(scheduler.runNow(task))
        await scheduler.waitUntilIdle()
        let manual = await h.rig.history.records
        #expect(manual.count == 2)
        #expect(manual.allSatisfy { $0.trigger == .manual && $0.scheduledFor == nil })

        // Manual runs didn't consume the scheduled slot.
        h.settings.isPaused = false
        await h.evaluate(scheduler, at: "2026-06-01T03:30:00Z")
        #expect(await h.rig.actions.callCount == 3)
        #expect(await h.rig.history.records.last?.trigger == .scheduled)
    }

    @Test func sameTaskNeverRunsTwiceConcurrently() async {
        let actions = SchedFakeActions(blocked: true)
        let other = Sched.task(name: "Other", hour: 5, minute: 30)
        let h = SchedHarness(tasks: [task, other], now: Sched.date("2026-06-01T03:29:00Z"), actions: actions)
        let scheduler = h.makeScheduler(sessionStart: Sched.date("2026-06-01T03:00:00Z"))

        #expect(scheduler.runNow(task))
        #expect(!scheduler.runNow(task))
        #expect(scheduler.isRunning(task.id))

        // The slot comes due while the manual run is still going: `task` is skipped, `other` runs alongside.
        scheduler.evaluate(at: slot)
        #expect(scheduler.runningTaskIDs == [task.id, other.id])
        await actions.unblock()
        await scheduler.waitUntilIdle()

        #expect(await actions.callCount == 2)
        let records = await h.rig.history.records
        let skipped = records.filter { $0.status == .skippedMissed }
        #expect(skipped.count == 1 && skipped.first?.taskId == task.id)
        #expect(records.filter { $0.status == .success }.count == 2)
        #expect(scheduler.runningTaskIDs.isEmpty)
    }

    @Test func disabledTasksDontRun() async {
        var disabled = task
        disabled.isEnabled = false
        let h = SchedHarness(tasks: [disabled], now: slot)
        let scheduler = h.makeScheduler(sessionStart: Sched.date("2026-06-01T03:00:00Z"))
        await h.evaluate(scheduler, at: "2026-06-01T03:30:00Z")
        #expect(await h.rig.actions.callCount == 0)
        #expect(scheduler.nextRun == nil)
    }

    @Test func failedRunSetsFailureFlag() async {
        let h = SchedHarness(tasks: [task], now: slot, actions: SchedFakeActions(outcomes: [.failure("boom")]))
        let scheduler = h.makeScheduler(sessionStart: Sched.date("2026-06-01T03:00:00Z"))
        var seen: [RunStatus] = []
        scheduler.onRecord = { seen.append($0.status) }
        await h.evaluate(scheduler, at: "2026-06-01T03:30:00Z")
        #expect(scheduler.lastRunFailed)
        #expect(seen == [.failed])
        scheduler.acknowledgeFailure()
        #expect(!scheduler.lastRunFailed)
    }

    @Test func wakeHoldsAssertionUntilTheDueTaskFinishes() async {
        let actions = SchedFakeActions(blocked: true)
        let h = SchedHarness(tasks: [task], now: Sched.date("2026-06-01T03:27:00Z"), actions: actions)
        let scheduler = h.makeScheduler(sessionStart: Sched.date("2026-06-01T00:00:00Z"))

        // wakeLeadMinutes 2 (+2): woken at 05:27 local, task at 05:30 → hold.
        scheduler.handleWake(at: Sched.date("2026-06-01T03:27:00Z"))
        #expect(scheduler.hasWakeHold)
        #expect(h.schedulerPower.held == 1)

        h.clock.set(slot)
        scheduler.evaluate(at: slot)
        #expect(scheduler.isRunning(task.id))
        #expect(h.schedulerPower.held == 1)  // still held while the run is in progress

        await actions.unblock()
        await scheduler.waitUntilIdle()
        #expect(!scheduler.hasWakeHold)
        #expect(h.schedulerPower.held == 0)
        #expect(h.rig.power.held == 0)
    }

    @Test func wakeWithNothingDueSoonTakesNoAssertion() {
        let h = SchedHarness(tasks: [task], now: Sched.date("2026-06-01T03:20:00Z"))
        let scheduler = h.makeScheduler(sessionStart: Sched.date("2026-06-01T00:00:00Z"))
        scheduler.handleWake(at: Sched.date("2026-06-01T03:20:00Z"))  // 10 min ahead > 4 min horizon
        #expect(!scheduler.hasWakeHold)
        #expect(h.schedulerPower.acquired == 0)
    }

    @Test func wakeHoldIsReleasedWhenPausedSlotIsSkipped() async {
        let h = SchedHarness(tasks: [task], now: Sched.date("2026-06-01T03:28:00Z"))
        let scheduler = h.makeScheduler(sessionStart: Sched.date("2026-06-01T00:00:00Z"))
        scheduler.handleWake(at: Sched.date("2026-06-01T03:28:00Z"))
        #expect(scheduler.hasWakeHold)
        h.settings.isPaused = true
        await h.evaluate(scheduler, at: "2026-06-01T03:30:00Z")
        #expect(!scheduler.hasWakeHold)
        #expect(h.schedulerPower.held == 0)
    }

    @Test func stopReleasesWakeHold() {
        let h = SchedHarness(tasks: [task], now: Sched.date("2026-06-01T03:28:00Z"))
        let scheduler = h.makeScheduler(sessionStart: Sched.date("2026-06-01T00:00:00Z"))
        scheduler.handleWake(at: Sched.date("2026-06-01T03:28:00Z"))
        scheduler.stop()
        #expect(h.schedulerPower.held == 0)
    }
}
