import Foundation

/// Pure parser for the output of `/usr/bin/pmset -g sched`.
///
/// Output shapes (real output of the development Mac plus the spec's fixtures):
/// ```
/// Repeating power events:
///   wakepoweron at 5:28AM every day
///   sleep at 11:00PM weekdays only
/// Scheduled power events:
///  [0]  wake at 06/03/2026 09:45:00 by 'com.apple.alarm.user-invisible-…'
///  [1]  wake at 12/04/2026 17:15:00 by 'com.apple.alarm.user-visible-…' User visible: true
/// ```
/// - The `Repeating power events:` header is absent entirely when there are no repeating events.
/// - pmset formats the repeating time as `%d:%d%d%cM` (12-hour, no seconds). Midnight may print as `12:xxAM`
///   or `0:xxAM`; both are accepted.
/// - Days print as `every day`, `weekdays only`, `weekends only`, one day name (`Monday`), or `Some days`
///   for any other subset (from the string table of `/usr/bin/pmset`). `MTWRF`-style letter strings (optionally
///   `on MWF` / `MWF only`) are accepted defensively in case another macOS version prints them.
///
/// Anything that doesn't match exactly is kept raw in `unparsedRepeatingLines`; nothing is guessed.
struct PmsetParser: Sendable {
    /// Time zone the one-off dates are printed in (the Mac's local zone). Injected for tests.
    var timeZone: TimeZone = .current

    func parse(_ output: String) -> PmsetSchedule {
        enum Section { case none, repeating, oneOff }
        var section = Section.none
        var schedule = PmsetSchedule()

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            if line.caseInsensitiveCompare("Repeating power events:") == .orderedSame {
                section = .repeating
                continue
            }
            if line.caseInsensitiveCompare("Scheduled power events:") == .orderedSame {
                section = .oneOff
                continue
            }
            // Any other unindented "Something:" line starts a section we don't know.
            if !(rawLine.first?.isWhitespace ?? false), line.hasSuffix(":") {
                section = .none
                continue
            }

            switch section {
            case .repeating:
                switch Self.parseRepeatingLine(line) {
                case .event(let event):
                    schedule.repeating.append(event)
                case .unknownDays(let event):
                    schedule.eventsWithUnknownDays.append(event)
                    schedule.unparsedRepeatingLines.append(line)
                case .unparsed:
                    schedule.unparsedRepeatingLines.append(line)
                }
            case .oneOff:
                schedule.oneOffEvents.append(parseOneOffLine(line))
            case .none:
                continue
            }
        }
        return schedule
    }

    // MARK: Repeating lines

    enum RepeatingLineResult: Equatable, Sendable {
        case event(RepeatingPowerEvent)
        case unknownDays(RepeatingPowerEventWithUnknownDays)
        case unparsed
    }

    /// Parses one trimmed line such as `wakepoweron at 5:28AM every day`.
    static func parseRepeatingLine(_ line: String) -> RepeatingLineResult {
        let pattern = #/^(?<kind>[A-Za-z]+) at (?<time>\S+) (?<days>.+)$/#
        guard let match = line.wholeMatch(of: pattern),
              let kind = PowerEventKind(printedName: String(match.kind)),
              let (time, second) = parseRepeatingTime(String(match.time)) else { return .unparsed }

        switch parseDays(String(match.days)) {
        case .exact(let days):
            return .event(RepeatingPowerEvent(kind: kind, time: time, second: second, days: days, rawLine: line))
        case .someDays:
            return .unknownDays(RepeatingPowerEventWithUnknownDays(kind: kind, time: time, second: second, rawLine: line))
        case .invalid:
            return .unparsed
        }
    }

    /// `5:28AM`, `12:05PM`, `12:00AM`, `0:05AM`, `5:28:30AM`; also unambiguous 24-hour `17:15` / `17:15:00`.
    static func parseRepeatingTime(_ text: String) -> (TimeOfDay, Int)? {
        let pattern = #/^(?<h>\d{1,2}):(?<m>\d{2})(?::(?<s>\d{2}))?(?<ampm>[AaPp][Mm])?$/#
        guard let match = text.wholeMatch(of: pattern),
              let hour = Int(match.h), let minute = Int(match.m) else { return nil }
        let second = match.s.flatMap { Int($0) } ?? 0
        guard (0...59).contains(minute), (0...59).contains(second) else { return nil }

        let hour24: Int
        if let ampm = match.ampm {
            guard (0...12).contains(hour) else { return nil }
            let isPM = ampm.lowercased() == "pm"
            hour24 = (hour % 12) + (isPM ? 12 : 0)
        } else {
            guard (0...23).contains(hour) else { return nil }
            hour24 = hour
        }
        return (TimeOfDay(hour: hour24, minute: minute), second)
    }

    enum DaysResult: Equatable, Sendable {
        case exact(Set<Weekday>)
        /// pmset's `Some days`: a subset it doesn't spell out.
        case someDays
        case invalid
    }

    static func parseDays(_ text: String) -> DaysResult {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        switch trimmed.lowercased() {
        case "every day", "everyday", "daily": return .exact(Weekday.all)
        case "weekdays only", "weekdays": return .exact(Weekday.weekdays)
        case "weekends only", "weekends": return .exact(Weekday.weekends)
        case "some days": return .someDays
        default: break
        }
        if let day = Weekday.allCases.first(where: { $0.fullName.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return .exact([day])
        }

        // Defensive: "MWF", "on MWF", "MWF only". Letters are case-sensitive and may not repeat.
        var letters = Substring(trimmed)
        if letters.hasPrefix("on ") { letters = letters.dropFirst(3) }
        if letters.hasSuffix(" only") { letters = letters.dropLast(5) }
        guard !letters.isEmpty else { return .invalid }
        var days = Set<Weekday>()
        for letter in letters {
            guard let day = Weekday(pmsetLetter: letter), days.insert(day).inserted else { return .invalid }
        }
        return .exact(days)
    }

    /// What pmset prints for a set of days. Used to verify `Some days` subsets as far as pmset allows.
    static func printedDays(for days: Set<Weekday>) -> DaysResult {
        if days.isEmpty { return .invalid }
        if days.count == 1 || days == Weekday.all || days == Weekday.weekdays || days == Weekday.weekends {
            return .exact(days)
        }
        return .someDays
    }

    // MARK: One-off lines

    /// Parses ` [0]  wake at 06/03/2026 09:45:00 by 'owner' User visible: true`. Never fails: unknown
    /// shapes keep only `rawLine`.
    func parseOneOffLine(_ line: String) -> OneOffPowerEvent {
        var event = OneOffPowerEvent(rawLine: line)
        let pattern = #/^\[\d+\]\s+(?<kind>\S+) at (?<date>\S+ \S+)(?: by '(?<owner>[^']*)')?(?<rest>.*)$/#
        guard let match = line.wholeMatch(of: pattern) else { return event }

        event.kind = String(match.kind)
        event.owner = match.owner.map(String.init)
        event.date = makeDateFormatter().date(from: String(match.date))

        let rest = match.rest.lowercased()
        if rest.contains("user visible: true") {
            event.isUserVisible = true
        } else if rest.contains("user visible: false") {
            event.isUserVisible = false
        }
        return event
    }

    /// `DateFormatter` isn't Sendable, so one is created per call (one-off lists are tiny).
    /// `en_US_POSIX` pins the format regardless of the user's locale/calendar settings.
    private func makeDateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "MM/dd/yyyy HH:mm:ss"
        return formatter
    }
}

extension Weekday {
    /// English day name as `pmset -g sched` prints it for a single-day repeat ("Monday").
    fileprivate var fullName: String {
        switch self {
        case .monday: "Monday"
        case .tuesday: "Tuesday"
        case .wednesday: "Wednesday"
        case .thursday: "Thursday"
        case .friday: "Friday"
        case .saturday: "Saturday"
        case .sunday: "Sunday"
        }
    }
}
