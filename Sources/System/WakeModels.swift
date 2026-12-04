import Foundation

// Models for the macOS repeating power schedule.
//
// Background for non-macOS readers: `pmset` is the CLI front end of the power-management daemon
// (`powerd`). Its "repeat" schedule holds at most ONE power-on event (wake / poweron / wakeorpoweron)
// and ONE power-off event (sleep / shutdown / restart), and `pmset repeat …` always replaces the whole
// repeating schedule. Reading it (`pmset -g sched`) needs no privileges; writing needs root.

// MARK: Event kind

/// The type of a scheduled power event.
///
/// pmset uses two different vocabularies, kept strictly apart here:
/// - **printed** by `pmset -g sched` (`printedName`): the IOKit constant `kIOPMAutoWakeOrPowerOn`
///   is the string `"wakepoweron"`, so that's what the listing shows;
/// - **accepted** by `pmset repeat …` (`commandKeyword`): the CLI spells the same type `wakeorpoweron`.
enum PowerEventKind: String, CaseIterable, Hashable, Sendable {
    /// Wake from sleep only.
    case wake
    /// Wake from sleep, or power on if the Mac is shut down. Printed `wakepoweron`, written `wakeorpoweron`.
    case wakeOrPowerOn
    /// Power on from shutdown only.
    case powerOn
    case sleep
    case shutdown
    case restart

    /// Parses the type word as printed by `pmset -g sched`. `wakeorpoweron` is accepted defensively too.
    init?(printedName: String) {
        switch printedName.lowercased() {
        case "wake": self = .wake
        case "wakepoweron", "wakeorpoweron": self = .wakeOrPowerOn
        case "poweron": self = .powerOn
        case "sleep": self = .sleep
        case "shutdown": self = .shutdown
        case "restart": self = .restart
        default: return nil
        }
    }

    /// How `pmset -g sched` prints this type.
    var printedName: String {
        switch self {
        case .wake: "wake"
        case .wakeOrPowerOn: "wakepoweron"
        case .powerOn: "poweron"
        case .sleep: "sleep"
        case .shutdown: "shutdown"
        case .restart: "restart"
        }
    }

    /// The type keyword `pmset repeat` accepts (see `man pmset`, "SCHEDULED EVENT ARGUMENTS").
    var commandKeyword: String {
        switch self {
        case .wake: "wake"
        case .wakeOrPowerOn: "wakeorpoweron"
        case .powerOn: "poweron"
        case .sleep: "sleep"
        case .shutdown: "shutdown"
        case .restart: "restart"
        }
    }

    /// The "power on" half of the repeating pair (the slot our wake setting occupies).
    var isPowerOn: Bool { self == .wake || self == .wakeOrPowerOn || self == .powerOn }

    /// Whether the event wakes a *sleeping* Mac (`poweron` alone only starts a shut-down Mac).
    var wakesFromSleep: Bool { self == .wake || self == .wakeOrPowerOn }
}

// MARK: Parsed pmset output

/// One fully parsed line of the `Repeating power events:` section, e.g. `wakepoweron at 5:28AM every day`.
struct RepeatingPowerEvent: Hashable, Sendable {
    var kind: PowerEventKind
    var time: TimeOfDay
    /// pmset prints minute precision today; kept in case a seconds field ever shows up.
    var second: Int = 0
    var days: Set<Weekday>
    /// The original line (trimmed), for display and debugging.
    var rawLine: String

    /// Same schedule, ignoring the raw text.
    func isSameSchedule(as other: RepeatingPowerEvent) -> Bool {
        kind == other.kind && time == other.time && second == other.second && days == other.days
    }
}

/// A repeating line whose kind and time parsed but whose days pmset doesn't spell out.
///
/// From the string table of `/usr/bin/pmset` on the development Mac: the days are printed as `every day`,
/// `weekdays only`, `weekends only`, a single day name (`Monday` … `Sunday`), or the catch-all **`Some days`**
/// for any other subset (e.g. MWF). `Some days` makes the exact days unrecoverable from the text.
struct RepeatingPowerEventWithUnknownDays: Hashable, Sendable {
    var kind: PowerEventKind
    var time: TimeOfDay
    var second: Int = 0
    var rawLine: String
}

/// One entry of the `Scheduled power events:` (one-off) section. Display only, never modified.
/// Example: `[0]  wake at 06/03/2026 09:45:00 by 'com.apple.alarm…' User visible: true`.
struct OneOffPowerEvent: Hashable, Sendable {
    var rawLine: String
    /// Printed type word (`wake`, `poweron`, …), nil if the line didn't parse.
    var kind: String?
    var date: Date?
    /// Who scheduled it (bundle id / alarm name).
    var owner: String?
    /// Newer macOS versions append `User visible: true|false`.
    var isUserVisible: Bool?
}

/// Parsed `pmset -g sched`.
struct PmsetSchedule: Hashable, Sendable {
    /// Fully understood repeating events.
    var repeating: [RepeatingPowerEvent] = []
    /// Every repeating line that didn't parse exactly (shown raw in the UI, never guessed at).
    /// Includes the raw lines of `eventsWithUnknownDays`.
    var unparsedRepeatingLines: [String] = []
    /// Repeating events printed with `Some days` (kind + time known, days unknown).
    var eventsWithUnknownDays: [RepeatingPowerEventWithUnknownDays] = []
    /// One-off events (Apple's calendar alarms, analytics timers, …). Not managed by the app.
    var oneOffEvents: [OneOffPowerEvent] = []

    static let empty = PmsetSchedule()

    /// The repeating "power on" event (our wake), if pmset shows one with known days.
    var wakeEvent: RepeatingPowerEvent? { repeating.first { $0.kind.isPowerOn } }

    /// Repeating sleep / shutdown / restart events. `pmset repeat` replaces the whole repeating schedule,
    /// so these must be re-issued together with any wake change.
    var otherRepeatingEvents: [RepeatingPowerEvent] { repeating.filter { !$0.kind.isPowerOn } }

    /// A power-on event printed with `Some days`.
    var wakeEventWithUnknownDays: RepeatingPowerEventWithUnknownDays? {
        eventsWithUnknownDays.first { $0.kind.isPowerOn }
    }

    /// Unparsed repeating lines that applying a change would silently destroy: anything that isn't a
    /// recognizable power-on line (a power-on line is replaced by the new wake anyway, so it's safe to drop).
    var linesBlockingApply: [String] {
        unparsedRepeatingLines.filter { line in
            guard let word = line.split(separator: " ").first,
                  let kind = PowerEventKind(printedName: String(word)) else { return true }
            return !kind.isPowerOn
        }
    }
}

// MARK: Desired wake

/// The wake setting the user wants: a time on a set of weekdays. nil (`WakeSpec?`) means "no wake".
struct WakeSpec: Hashable, Sendable {
    var time: TimeOfDay
    var days: Set<Weekday>

    var isValid: Bool { time.isValid && !days.isEmpty }

    /// "every day", "on weekdays", "on weekends", "on Mon, Wed".
    var daysPhrase: String {
        if days == Weekday.all { return "every day" }
        if days == Weekday.weekdays { return "on weekdays" }
        if days == Weekday.weekends { return "on weekends" }
        return "on " + days.sorted().map(\.shortName).joined(separator: ", ")
    }

    /// "05:28 every day".
    var summary: String { "\(time.formatted) \(daysPhrase)" }
}

// MARK: Apply outcome

/// Result of `WakeScheduleService.apply(_:)`.
enum ApplyResult: Equatable, Sendable {
    /// pmset accepted the command. `matches` = the re-read schedule shows what was asked for
    /// For `Some days` subsets this means "consistent" (kind, time and the `Some days` marker match), not
    /// "confirmed": pmset's output can't show which days are set.
    case applied(matches: Bool)
    /// The user dismissed the password / Touch ID prompt. A normal outcome: UI shows "Not changed".
    case cancelled
    case failed(String)
}
