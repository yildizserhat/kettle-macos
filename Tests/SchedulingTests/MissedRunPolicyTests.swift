import Foundation
import Testing
@testable import AppCore

@Suite("MissedRunPolicy")
struct MissedRunPolicyTests {
    let taskA = UUID()
    let taskB = UUID()
    let grace: TimeInterval = 600
    let slot = Sched.date("2026-06-01T03:30:00Z")

    private func decide(_ slots: [SlotKey], now: Date, sessionStart: Date) -> [MissedRunDecision] {
        MissedRunPolicy.decide(candidates: slots, now: now, graceWindow: grace, sessionStart: sessionStart).map(\.decision)
    }

    @Test func onTimeAndGraceEdgeRun() {
        let key = SlotKey(taskId: taskA, scheduledFor: slot)
        let session = Sched.date("2026-06-01T00:00:00Z")
        #expect(decide([key], now: slot, sessionStart: session) == [.run])
        #expect(decide([key], now: slot.addingTimeInterval(grace), sessionStart: session) == [.run])
        #expect(decide([key], now: slot.addingTimeInterval(grace + 1), sessionStart: session) == [.skipMissed])
    }

    @Test func missedWhileAppWasQuitIsIgnored() {
        let key = SlotKey(taskId: taskA, scheduledFor: slot)
        let session = slot.addingTimeInterval(60)  // launched one minute after the slot
        #expect(decide([key], now: slot.addingTimeInterval(120), sessionStart: session) == [.run])
        #expect(decide([key], now: slot.addingTimeInterval(grace + 60), sessionStart: session) == [.ignore])
    }

    @Test func missedWhileRunningOrAsleepIsRecorded() {
        let key = SlotKey(taskId: taskA, scheduledFor: slot)
        #expect(decide([key], now: slot.addingTimeInterval(3 * 3600), sessionStart: slot) == [.skipMissed])
    }

    @Test func severalSlotsOfOneTaskRunOnlyTheNewest() {
        let wideGrace: TimeInterval = 3 * 86400
        let session = Sched.date("2026-05-01T00:00:00Z")
        let slots = (0..<3).map { SlotKey(taskId: taskA, scheduledFor: slot.addingTimeInterval(Double($0) * 86400)) }
        let other = SlotKey(taskId: taskB, scheduledFor: slot)
        let now = slots[2].scheduledFor.addingTimeInterval(60)
        let result = MissedRunPolicy.decide(candidates: slots.reversed() + [other], now: now, graceWindow: wideGrace, sessionStart: session)
        let byKey = Dictionary(uniqueKeysWithValues: result.map { ($0.slot, $0.decision) })
        #expect(byKey[slots[0]] == .skipMissed)
        #expect(byKey[slots[1]] == .skipMissed)
        #expect(byKey[slots[2]] == .run)
        #expect(byKey[other] == .run)
        #expect(result.map(\.slot.scheduledFor) == result.map(\.slot.scheduledFor).sorted())
        // Superseded in-grace slots are recorded as missed even if they predate this launch.
        let lateSession = slots[1].scheduledFor.addingTimeInterval(1)
        let result2 = MissedRunPolicy.decide(candidates: slots, now: now, graceWindow: wideGrace, sessionStart: lateSession)
        #expect(result2.map(\.decision) == [.skipMissed, .skipMissed, .run])
    }

    @Test func futureCandidatesAreDropped() {
        let future = SlotKey(taskId: taskA, scheduledFor: slot.addingTimeInterval(60))
        #expect(MissedRunPolicy.decide(candidates: [future], now: slot, graceWindow: grace, sessionStart: slot).isEmpty)
    }

    @Test func lookbackStart() {
        let now = Sched.date("2026-06-01T12:00:00Z")
        let session = Sched.date("2026-06-01T11:00:00Z")
        // Fresh install: only the grace window before launch.
        #expect(MissedRunPolicy.lookbackStart(lastEvaluatedAt: nil, sessionStart: session, graceWindow: grace, now: now)
                == session.addingTimeInterval(-grace))
        // App quit long ago: heartbeat is older than session − grace → session − grace wins.
        #expect(MissedRunPolicy.lookbackStart(lastEvaluatedAt: Sched.date("2026-05-31T20:00:00Z"), sessionStart: session, graceWindow: grace, now: now)
                == session.addingTimeInterval(-grace))
        // Running (or asleep) since the session started: the heartbeat wins.
        let heartbeat = Sched.date("2026-06-01T11:30:00Z")
        #expect(MissedRunPolicy.lookbackStart(lastEvaluatedAt: heartbeat, sessionStart: session, graceWindow: grace, now: now) == heartbeat)
        // Clock set backwards: never beyond now.
        #expect(MissedRunPolicy.lookbackStart(lastEvaluatedAt: now.addingTimeInterval(3600), sessionStart: session, graceWindow: grace, now: now) == now)
        // Asleep for weeks: capped at 7 days.
        let longAgo = Sched.date("2026-04-01T00:00:00Z")
        #expect(MissedRunPolicy.lookbackStart(lastEvaluatedAt: nil, sessionStart: longAgo, graceWindow: grace, now: now)
                == now.addingTimeInterval(-MissedRunPolicy.maximumLookback))
    }

    @Test func graceWindowHasAFloor() {
        #expect(MissedRunPolicy.effectiveGraceWindow(minutes: 0) == MissedRunPolicy.minimumGraceWindow)
        #expect(MissedRunPolicy.effectiveGraceWindow(minutes: 10) == 600)
    }
}
