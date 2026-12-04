import Foundation

/// Day of the week, ordered Monday-first (ISO 8601 / European order, matching pmset's `MTWRFSU`).
///
/// Note: `Calendar` numbers weekdays Sunday = 1 … Saturday = 7 (Gregorian). Use
/// `calendarWeekday` / `init?(calendarWeekday:)` to convert; never use `rawValue` with `Calendar`.
enum Weekday: Int, Codable, CaseIterable, Comparable, Hashable, Sendable, Identifiable {
    case monday = 1, tuesday, wednesday, thursday, friday, saturday, sunday

    var id: Int { rawValue }

    static func < (lhs: Weekday, rhs: Weekday) -> Bool { lhs.rawValue < rhs.rawValue }

    /// `Calendar.component(.weekday, …)` value (Sunday = 1, Monday = 2, …, Saturday = 7).
    var calendarWeekday: Int { self == .sunday ? 1 : rawValue + 1 }

    init?(calendarWeekday: Int) {
        switch calendarWeekday {
        case 1: self = .sunday
        case 2...7: self.init(rawValue: calendarWeekday - 1)
        default: return nil
        }
    }

    /// The day letter pmset uses: M T W R F S U.
    var pmsetLetter: Character {
        switch self {
        case .monday: "M"
        case .tuesday: "T"
        case .wednesday: "W"
        case .thursday: "R"
        case .friday: "F"
        case .saturday: "S"
        case .sunday: "U"
        }
    }

    init?(pmsetLetter: Character) {
        guard let day = Weekday.allCases.first(where: { $0.pmsetLetter == pmsetLetter }) else { return nil }
        self = day
    }

    /// One-letter label for toggles (M T W T F S S).
    var initial: String {
        switch self {
        case .monday: "M"
        case .tuesday, .thursday: "T"
        case .wednesday: "W"
        case .friday: "F"
        case .saturday, .sunday: "S"
        }
    }

    /// "Mon", "Tue", … (fixed English, matches the rest of the UI copy).
    var shortName: String {
        switch self {
        case .monday: "Mon"
        case .tuesday: "Tue"
        case .wednesday: "Wed"
        case .thursday: "Thu"
        case .friday: "Fri"
        case .saturday: "Sat"
        case .sunday: "Sun"
        }
    }

    static let all: Set<Weekday> = Set(allCases)
    static let weekdays: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]
    static let weekends: Set<Weekday> = [.saturday, .sunday]
}

extension Set where Element == Weekday {
    /// Human summary: "Every day", "Weekdays", "Weekends", or "Mon, Wed, Fri".
    var summary: String {
        if self == Weekday.all { return "Every day" }
        if self == Weekday.weekdays { return "Weekdays" }
        if self == Weekday.weekends { return "Weekends" }
        if isEmpty { return "Never" }
        return sorted().map(\.shortName).joined(separator: ", ")
    }
}
