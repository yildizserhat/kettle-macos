import Foundation
import Testing
@testable import AppCore

@MainActor
@Suite("SlotTracker")
struct SlotTrackerTests {
    let file = Sched.tempDirectory().appending(path: "slots.json")
    let task = UUID()

    @Test func persistsAcrossReload() {
        let slot = SlotKey(taskId: task, scheduledFor: Sched.date("2026-06-01T03:30:00Z"))
        let heartbeat = Sched.date("2026-06-01T03:31:00Z")
        let tracker = SlotTracker(fileURL: file)
        #expect(!tracker.hasHandled(slot))
        tracker.markHandled(slot)
        tracker.record(handled: [], evaluatedAt: heartbeat)
        #expect(tracker.hasHandled(slot))

        let reloaded = SlotTracker(fileURL: file)
        #expect(reloaded.hasHandled(slot))
        #expect(reloaded.lastEvaluatedAt == heartbeat)
        #expect(!reloaded.hasHandled(SlotKey(taskId: UUID(), scheduledFor: slot.scheduledFor)))
        #expect(!reloaded.hasHandled(SlotKey(taskId: task, scheduledFor: slot.scheduledFor.addingTimeInterval(86400))))
    }

    @Test func dedupesAndNormalisesSubSeconds() {
        let date = Sched.date("2026-06-01T03:30:00Z")
        let tracker = SlotTracker(fileURL: file)
        tracker.markHandled(SlotKey(taskId: task, scheduledFor: date))
        tracker.markHandled(SlotKey(taskId: task, scheduledFor: date.addingTimeInterval(0.4)))
        #expect(tracker.handledCount == 1)
        #expect(SlotTracker(fileURL: file).hasHandled(SlotKey(taskId: task, scheduledFor: date.addingTimeInterval(0.25))))
    }

    @Test func prunesEntriesOlderThanSevenDays() {
        let now = Sched.date("2026-06-10T12:00:00Z")
        let old = SlotKey(taskId: task, scheduledFor: now.addingTimeInterval(-8 * 86400))
        let recent = SlotKey(taskId: task, scheduledFor: now.addingTimeInterval(-6 * 86400))
        let tracker = SlotTracker(fileURL: file)
        tracker.record(handled: [old, recent], evaluatedAt: nil)
        tracker.prune(now: now)
        #expect(!tracker.hasHandled(old))
        #expect(tracker.hasHandled(recent))
        let reloaded = SlotTracker(fileURL: file)
        #expect(reloaded.handledCount == 1)
        #expect(reloaded.hasHandled(recent))
    }

    @Test func corruptFileStartsEmpty() throws {
        try Data("not json".utf8).write(to: file)
        let tracker = SlotTracker(fileURL: file)
        #expect(tracker.handledCount == 0)
        #expect(tracker.lastEvaluatedAt == nil)
    }

    @Test func createsMissingDirectory() {
        let nested = Sched.tempDirectory().appending(path: "a/b/slots.json")
        SlotTracker(fileURL: nested).markHandled(SlotKey(taskId: task, scheduledFor: Sched.date("2026-06-01T03:30:00Z")))
        #expect(FileManager.default.fileExists(atPath: nested.path))
    }
}
