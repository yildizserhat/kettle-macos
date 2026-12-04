import Foundation

/// Turns a `Schedule` (wall-clock time + weekdays) into concrete `Date`s in one time zone.
///
/// Pure value type: all time-zone knowledge comes from the injected `Calendar` (its `timeZone` must be set;
/// production uses the system time zone, tests use an explicit `TimeZone(identifier:)`). Recreate it when the
/// system time zone changes (`Scheduler` does this on `NSSystemTimeZoneDidChange`).
///
/// ## How slots are computed
/// Every calendar day has **at most one** slot per schedule. For each day we ask
/// `Calendar.nextDate(after: <just before that day starts>, matching: hh:mm:00, matchingPolicy: .nextTime,
/// repeatedTimePolicy: .first, direction: .forward)` and keep the result only if it lands on that same day and its
/// weekday (read back from the *resulting* date with the calendar) is in the schedule.
///
/// We deliberately never chain `nextDate(after: previousFire)`: on a fall-back day, asking for "the next 02:30"
/// from an instant *inside* the repeated hour returns the **second** 02:30 (1 h after the first), which would make
/// the task fire twice that night. Anchoring every lookup at the start of the day avoids that.
///
/// ## DST behaviour (documented for Europe/Amsterdam, applies to any zone)
/// - **Spring forward** (last Sunday of March, 02:00 CET → 03:00 CEST; 02:00–02:59 doesn't exist):
///   `matchingPolicy: .nextTime` moves a non-existent time to the first instant that does exist, so a task at
///   **02:30 runs at 03:00** that day (the moment the clocks jump, i.e. as close as possible to "when 02:30 would
///   have been"). Alternatives rejected: `.nextTimePreservingSmallerComponents` → 03:30 (later than needed),
///   `.previousTimePreservingSmallerComponents` → 01:30 (runs *before* its time, surprising), `.strict` → skips
///   that day entirely (silently drops a run). Tasks outside the gap (e.g. 05:30) are unaffected.
/// - **Fall back** (last Sunday of October, 03:00 CEST → 02:00 CET; 02:00–02:59 happens twice):
///   `repeatedTimePolicy: .first` picks the first pass, so a task at **02:30 runs once**, at 02:30 CEST
///   (00:30 UTC). The second 02:30 (CET) is never produced because each day yields one slot.
struct NextFireCalculator: Sendable {
    let calendar: Calendar

    /// Search horizon for `nextFire`: today plus the next 7 days always contains every weekday.
    private static let daysToSearch = 8

    init(calendar: Calendar) {
        self.calendar = calendar
    }

    /// Calculator for the current system time zone. `Calendar.current` is a snapshot, so call this again after
    /// `NSSystemTimeZoneDidChange` (and after `NSTimeZone.resetSystemTimeZone()`).
    static func system() -> NextFireCalculator {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        calendar.locale = Locale.current
        return NextFireCalculator(calendar: calendar)
    }

    /// The first slot strictly after `date`, or nil if the schedule has no weekdays / an invalid time.
    func nextFire(for schedule: Schedule, after date: Date) -> Date? {
        guard schedule.isValid else { return nil }
        var day = calendar.startOfDay(for: date)
        for _ in 0..<Self.daysToSearch {
            if let slot = occurrence(of: schedule, on: day), slot > date {
                return slot
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            day = calendar.startOfDay(for: next)
        }
        return nil
    }

    /// All slots inside `interval` (both ends inclusive), ascending.
    func fireDates(for schedule: Schedule, in interval: DateInterval) -> [Date] {
        guard schedule.isValid else { return [] }
        var result: [Date] = []
        var day = calendar.startOfDay(for: interval.start)
        while day <= interval.end {
            if let slot = occurrence(of: schedule, on: day), interval.contains(slot) {
                result.append(slot)
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        return result
    }

    /// The slot on the calendar day containing `day`, if the schedule runs on that weekday (for "today" lists).
    func occurrence(of schedule: Schedule, on day: Date) -> Date? {
        guard schedule.isValid else { return nil }
        let dayStart = calendar.startOfDay(for: day)
        // Anchor one second before the day starts so a 00:00 task matches the day's own midnight.
        guard let slot = calendar.nextDate(
            after: dayStart.addingTimeInterval(-1),
            matching: schedule.time.dateComponents,
            matchingPolicy: .nextTime,
            repeatedTimePolicy: .first,
            direction: .forward
        ) else { return nil }
        guard calendar.isDate(slot, inSameDayAs: dayStart),
              let weekday = Weekday(calendarWeekday: calendar.component(.weekday, from: slot)),
              schedule.weekdays.contains(weekday)
        else { return nil }
        return slot
    }
}
