import SwiftUI

/// Pure text for the header's "Next: …" line, unit-testable without SwiftUI.
enum PopoverCountdown {
    /// "in 13h 58m", "in 2d 3h", "in 7m", "in 42s", "now".
    ///
    /// Minutes are rounded *up*, so the countdown never under-promises ("in 1m" until the last minute, then
    /// seconds). The text changes exactly at `target − k·60 s` (and every second in the last minute), which
    /// is when `Schedule` asks SwiftUI to re-render.
    static func remainingText(until target: Date, now: Date) -> String {
        let remaining = target.timeIntervalSince(now)
        if remaining <= 0 { return "now" }
        if remaining < 60 { return "in \(Int(remaining.rounded(.up)))s" }
        let minutes = Int((remaining / 60).rounded(.up))
        if minutes >= 24 * 60 {
            let days = minutes / (24 * 60)
            let hours = (minutes % (24 * 60)) / 60
            return hours == 0 ? "in \(days)d" : "in \(days)d \(hours)h"
        }
        if minutes >= 60 {
            let m = minutes % 60
            return m == 0 ? "in \(minutes / 60)h" : "in \(minutes / 60)h \(m)m"
        }
        return "in \(minutes)m"
    }

    /// "05:30" today, otherwise "Tue 05:30" (24h, like `TimeOfDay.formatted`).
    static func whenText(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let time = HistoryFormat.clock(date, calendar: calendar)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        guard let day = Weekday(calendarWeekday: calendar.component(.weekday, from: date)) else { return time }
        return "\(day.shortName) \(time)"
    }

    /// A `TimelineSchedule` that re-renders only when the countdown text can change: at each whole minute
    /// before `target` (measured from the target, not the wall clock), every second in the last minute,
    /// and once a minute after the target has passed (until the scheduler publishes the next run).
    ///
    /// Why custom: `.periodic(by: 1)` would re-render the popover every second for hours; `.everyMinute`
    /// ticks on wall-clock minutes, which are out of phase with a target like 05:30:00 + jitter.
    struct Schedule: TimelineSchedule {
        let target: Date

        func entries(from startDate: Date, mode: TimelineScheduleMode) -> Entries {
            Entries(upcoming: startDate, target: target)
        }

        struct Entries: Sequence, IteratorProtocol {
            var upcoming: Date?
            let target: Date

            mutating func next() -> Date? {
                guard let current = upcoming else { return nil }
                upcoming = Self.entry(after: current, target: target)
                return current
            }

            static func entry(after date: Date, target: Date) -> Date {
                let remaining = target.timeIntervalSince(date)
                if remaining > 60 {
                    // The next instant at which ceil(remaining / 60) drops by one.
                    let k = (remaining / 60).rounded(.up) - 1
                    return target.addingTimeInterval(-k * 60)
                }
                if remaining > 0 {
                    let s = remaining.rounded(.up) - 1
                    return target.addingTimeInterval(-s)
                }
                return date.addingTimeInterval(60)
            }
        }
    }
}
