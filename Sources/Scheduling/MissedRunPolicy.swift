import Foundation

/// What to do with a due, not-yet-handled schedule slot.
enum MissedRunDecision: Equatable, Sendable {
    /// Start the run now.
    case run
    /// Too late, but the app was running (or the Mac was asleep) at the time: record `skippedMissed` in history.
    case skipMissed
    /// Too late and the app wasn't running at the time: no history entry (don't backfill periods the
    /// app was quit), but mark the slot handled so it's never reconsidered.
    case ignore
}

/// Pure decision logic for due slots ("Missed runs"). No clock, no I/O: everything is a parameter.
enum MissedRunPolicy {
    /// The effective grace window is never shorter than this. With a 0-minute setting, a timer that fires a few
    /// milliseconds late (or a busy main thread) would otherwise turn every on-time run into a "missed" one.
    static let minimumGraceWindow: TimeInterval = 60

    /// Never look back further than this (matches `SlotTracker`'s retention, so a slot we evaluate is always
    /// still remembered as handled afterwards). Only matters after a sleep/clock jump of more than a week.
    static let maximumLookback: TimeInterval = SlotTracker.defaultRetention

    static func effectiveGraceWindow(minutes: Int) -> TimeInterval {
        max(TimeInterval(minutes) * 60, minimumGraceWindow)
    }

    /// Earliest `scheduledFor` worth considering: `max(lastEvaluatedAt, sessionStart − grace)`, clamped to
    /// `[now − maximumLookback, now]`.
    ///
    /// - `lastEvaluatedAt` (the persisted heartbeat): every slot before it was already decided by an earlier
    ///   evaluation. While the app runs it is at most ~1 minute old, except after a system sleep: then it is the
    ///   moment before sleeping, so slots missed during sleep become candidates (→ run or `skippedMissed`).
    /// - `sessionStart − grace`: slots from before this launch are only interesting if they can still run
    ///   (within grace); anything older happened while the app was quit and is not backfilled.
    /// - Clamped to `now` so a clock set backwards (heartbeat in the "future") yields an empty range instead of
    ///   an invalid one; already-run slots are still protected by `SlotTracker`.
    static func lookbackStart(
        lastEvaluatedAt: Date?, sessionStart: Date, graceWindow: TimeInterval, now: Date
    ) -> Date {
        var start = sessionStart.addingTimeInterval(-graceWindow)
        if let lastEvaluatedAt, lastEvaluatedAt > start { start = lastEvaluatedAt }
        start = max(start, now.addingTimeInterval(-maximumLookback))
        return min(start, now)
    }

    /// Decides every candidate. Candidates must be due (`scheduledFor ≤ now`) and not yet handled; anything in
    /// the future is ignored defensively. Returned in ascending `scheduledFor` order.
    ///
    /// Rules:
    /// - Within grace (`now − scheduledFor ≤ graceWindow`, inclusive): `.run`. If one task has several such
    ///   slots, only the most recent runs; the older in-grace ones are `.skipMissed`. (Can't happen with one
    ///   slot per day and grace ≤ 240 min, but keeps the policy total.)
    /// - Outside grace: `.skipMissed` if `scheduledFor ≥ sessionStart` (missed while the app was running or the
    ///   Mac slept), `.ignore` if `scheduledFor < sessionStart` (the app wasn't running).
    static func decide(
        candidates: [SlotKey], now: Date, graceWindow: TimeInterval, sessionStart: Date
    ) -> [(slot: SlotKey, decision: MissedRunDecision)] {
        let due = Set(candidates).filter { $0.scheduledFor <= now }
        // Most recent in-grace slot per task.
        var runnable: [UUID: SlotKey] = [:]
        for slot in due where now.timeIntervalSince(slot.scheduledFor) <= graceWindow {
            if let existing = runnable[slot.taskId], existing.scheduledFor >= slot.scheduledFor { continue }
            runnable[slot.taskId] = slot
        }
        return due
            .sorted { ($0.scheduledFor, $0.taskId.uuidString) < ($1.scheduledFor, $1.taskId.uuidString) }
            .map { slot in
                if runnable[slot.taskId] == slot { return (slot, .run) }
                if now.timeIntervalSince(slot.scheduledFor) <= graceWindow { return (slot, .skipMissed) }
                return (slot, slot.scheduledFor >= sessionStart ? .skipMissed : .ignore)
            }
    }
}
