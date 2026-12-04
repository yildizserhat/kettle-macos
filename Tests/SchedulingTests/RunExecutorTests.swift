import Foundation
import Testing
@testable import AppCore

@Suite("RunExecutor")
struct RunExecutorTests {
    private func timedOut() -> ActionOutcome { ActionOutcome(result: .timedOut, errorMessage: "Timed out after 120 s") }

    @Test func successOnFirstAttempt() async {
        let rig = SchedExecutorRig()
        let task = Sched.task(hour: 5, minute: 30, retryCount: 2)
        let record = await rig.executor.execute(task, trigger: .scheduled, scheduledFor: Sched.date("2026-06-01T03:30:00Z"))
        #expect(record.status == .success)
        #expect(record.attempts == 1)
        #expect(record.trigger == .scheduled)
        #expect(record.scheduledFor == Sched.date("2026-06-01T03:30:00Z"))
        #expect(record.stdout == "ok")
        #expect(rig.sleeps.requested.isEmpty)
        #expect(await rig.history.records == [record])
        #expect(await rig.notifier.notified.isEmpty)  // notifyOnSuccess is off
        #expect(rig.power.acquired == 1 && rig.power.released == 1)
    }

    @Test func notifiesOnSuccessWhenEnabled() async {
        let rig = SchedExecutorRig()
        let record = await rig.executor.execute(Sched.task(hour: 5, minute: 30, notifyOnSuccess: true), trigger: .manual, scheduledFor: nil)
        #expect(await rig.notifier.notified == [record])
    }

    @Test func retriesUpToRetryCountWithDelay() async {
        let rig = SchedExecutorRig(actions: SchedFakeActions(outcomes: [.failure("1"), .failure("2"), .failure("3"), .failure("never")]))
        let task = Sched.task(hour: 5, minute: 30, retryCount: 2, retryDelaySeconds: 30)
        let record = await rig.executor.execute(task, trigger: .scheduled, scheduledFor: nil)
        #expect(record.status == .failed)
        #expect(record.attempts == 3)
        #expect(record.errorMessage == "3")
        #expect(await rig.actions.callCount == 3)
        #expect(rig.sleeps.requested == [.seconds(30), .seconds(30)])
        #expect(await rig.history.records.count == 1)
        #expect(await rig.notifier.notified.count == 1)
        #expect(rig.power.acquired == 1 && rig.power.released == 1)
    }

    @Test func stopsRetryingAfterSuccess() async {
        let rig = SchedExecutorRig(actions: SchedFakeActions(outcomes: [.failure("flaky"), .success(stdout: "done")]))
        let record = await rig.executor.execute(Sched.task(hour: 5, minute: 30, retryCount: 5, retryDelaySeconds: 7), trigger: .scheduled, scheduledFor: nil)
        #expect(record.status == .success)
        #expect(record.attempts == 2)
        #expect(record.errorMessage == nil)
        #expect(rig.sleeps.requested == [.seconds(7)])
        #expect(await rig.notifier.notified.isEmpty)
    }

    @Test func zeroRetriesMeansOneAttempt() async {
        let rig = SchedExecutorRig(actions: SchedFakeActions(outcomes: [.failure("nope")]))
        let record = await rig.executor.execute(Sched.task(hour: 5, minute: 30, retryCount: 0), trigger: .scheduled, scheduledFor: nil)
        #expect(record.attempts == 1)
        #expect(rig.sleeps.requested.isEmpty)
    }

    @Test func timedOutStatusComesFromTheLastAttempt() async {
        let rig1 = SchedExecutorRig(actions: SchedFakeActions(outcomes: [.failure("x"), timedOut()]))
        let r1 = await rig1.executor.execute(Sched.task(hour: 5, minute: 30, retryCount: 1), trigger: .scheduled, scheduledFor: nil)
        #expect(r1.status == .timedOut)
        #expect(r1.attempts == 2)

        let rig2 = SchedExecutorRig(actions: SchedFakeActions(outcomes: [timedOut(), .failure("x")]))
        let r2 = await rig2.executor.execute(Sched.task(hour: 5, minute: 30, retryCount: 1), trigger: .scheduled, scheduledFor: nil)
        #expect(r2.status == .failed)
    }

    @Test func noNetworkSkipsAndCountsAsFailure() async {
        let rig = SchedExecutorRig(network: false)
        let task = Sched.task(hour: 5, minute: 30, retryCount: 3, requiresNetwork: true)
        let record = await rig.executor.execute(task, trigger: .scheduled, scheduledFor: nil)
        #expect(record.status == .skippedNoNetwork)
        #expect(record.attempts == 0)
        #expect(await rig.actions.callCount == 0)
        #expect(await rig.history.records.count == 1)
        #expect(await rig.notifier.notified.count == 1)  // isFailure + notifyOnFailure
        #expect(rig.power.acquired == 1 && rig.power.released == 1)
    }

    @Test func networkIsOnlyAwaitedWhenRequired() async {
        let rig = SchedExecutorRig(network: false)
        let record = await rig.executor.execute(Sched.task(hour: 5, minute: 30, requiresNetwork: false), trigger: .scheduled, scheduledFor: nil)
        #expect(record.status == .success)
    }

    @Test func failureNotificationRespectsTaskFlag() async {
        let rig = SchedExecutorRig(actions: SchedFakeActions(outcomes: [.failure("x")]))
        _ = await rig.executor.execute(Sched.task(hour: 5, minute: 30, notifyOnFailure: false), trigger: .scheduled, scheduledFor: nil)
        #expect(await rig.notifier.notified.isEmpty)
    }

    @Test func cancellationDuringRetryDelayStillRecordsAndReleases() async {
        let actions = SchedFakeActions(outcomes: [.failure("first")])
        let power = SchedFakePower()
        let history = SchedFakeHistory()
        let notifier = SchedFakeNotifier()
        let executor = RunExecutor(
            actions: actions, network: SchedFakeNetwork(available: true), power: power, history: history,
            notifier: notifier, clock: SchedFakeClock(Sched.date("2026-06-01T08:00:00Z")),
            sleep: { _ in throw CancellationError() }
        )
        let record = await executor.execute(Sched.task(hour: 5, minute: 30, retryCount: 3), trigger: .scheduled, scheduledFor: nil)
        #expect(record.status == .failed)
        #expect(record.attempts == 1)
        #expect(record.errorMessage?.contains("Cancelled") == true)
        #expect(await history.records.count == 1)
        #expect(await notifier.notified.isEmpty)
        #expect(power.acquired == 1 && power.released == 1)
    }

    @Test func truncatesCapturedOutput() async {
        let big = String(repeating: "a", count: RunRecord.maxOutputBytes * 2)
        let outcome = ActionOutcome(result: .success, exitCode: 0, stdout: big, stderr: big)
        let rig = SchedExecutorRig(actions: SchedFakeActions(outcomes: [outcome]))
        let record = await rig.executor.execute(Sched.task(hour: 5, minute: 30), trigger: .manual, scheduledFor: nil)
        #expect((record.stdout?.utf8.count ?? 0) <= RunRecord.maxOutputBytes)
        #expect((record.stderr?.utf8.count ?? 0) <= RunRecord.maxOutputBytes)
        #expect(record.exitCode == 0)
    }

    @Test func recordSkippedAppendsWithoutNotifyingOrAssertion() async {
        let rig = SchedExecutorRig()
        let now = Sched.date("2026-06-01T03:30:00Z")
        let record = await rig.executor.recordSkipped(Sched.task(hour: 5, minute: 30), status: .skippedPaused, scheduledFor: now, at: now)
        #expect(record.status == .skippedPaused)
        #expect(record.attempts == 0)
        #expect(await rig.history.records == [record])
        #expect(await rig.notifier.notified.isEmpty)
        #expect(rig.power.acquired == 0)
    }
}
