import Foundation

/// A wall-clock time of day (local time zone), minute precision.
struct TimeOfDay: Codable, Hashable, Comparable, Sendable {
    var hour: Int    // 0...23
    var minute: Int  // 0...59

    init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }

    var isValid: Bool { (0...23).contains(hour) && (0...59).contains(minute) }
    var minutesSinceMidnight: Int { hour * 60 + minute }

    init(minutesSinceMidnight: Int) {
        let m = ((minutesSinceMidnight % 1440) + 1440) % 1440
        self.init(hour: m / 60, minute: m % 60)
    }

    /// Returns this time shifted by `minutes` (wrapping around midnight) and how many days it moved (-1, 0, +1).
    func adding(minutes: Int) -> (time: TimeOfDay, dayOffset: Int) {
        let total = minutesSinceMidnight + minutes
        let dayOffset = Int((Double(total) / 1440).rounded(.down))
        return (TimeOfDay(minutesSinceMidnight: total), dayOffset)
    }

    /// "05:30" (24h, zero-padded; always use with `.monospacedDigit()` in the UI).
    var formatted: String { String(format: "%02d:%02d", hour, minute) }

    static func < (lhs: TimeOfDay, rhs: TimeOfDay) -> Bool { lhs.minutesSinceMidnight < rhs.minutesSinceMidnight }

    /// Date components for `Calendar.nextDate(after:matching:…)`.
    var dateComponents: DateComponents { DateComponents(hour: hour, minute: minute, second: 0) }
}

/// When a task runs: a time of day on a set of weekdays (local time zone).
struct Schedule: Codable, Hashable, Sendable {
    var time: TimeOfDay
    var weekdays: Set<Weekday>

    init(time: TimeOfDay, weekdays: Set<Weekday> = Weekday.all) {
        self.time = time
        self.weekdays = weekdays
    }

    var isValid: Bool { time.isValid && !weekdays.isEmpty }

    var summary: String { "\(time.formatted) · \(weekdays.summary)" }

    // Weekdays are encoded as a sorted array so tasks.json diffs stay stable.
    private enum CodingKeys: String, CodingKey { case time, weekdays }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        time = try c.decode(TimeOfDay.self, forKey: .time)
        weekdays = Set(try c.decode([Weekday].self, forKey: .weekdays))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(time, forKey: .time)
        try c.encode(weekdays.sorted(), forKey: .weekdays)
    }
}
