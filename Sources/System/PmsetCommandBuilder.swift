import Foundation

/// Builds `pmset repeat …` commands from validated values only. Pure; never runs anything.
///
/// Syntax, from `man pmset` on the development Mac (SYNOPSIS / SCHEDULED EVENT ARGUMENTS / EXAMPLES):
/// ```
/// pmset repeat cancel
/// pmset repeat type weekdays time
///   type     - one of sleep, wake, poweron, shutdown, wakeorpoweron
///   time     - HH:mm:ss
///   weekdays - a subset of MTWRFSU ("M" and "MTWRF" are valid strings)
/// "Note that you may only have one pair of repeating events scheduled - a "power on" event and a
///  "power off" event."
/// Example with both halves of the pair in ONE command:
///   pmset repeat wakeorpoweron T 12:00:00 sleep MTWRFSU 20:00:00
/// ```
/// `restart` isn't in the man page's type list. It's an IOKit event type (`kIOPMAutoRestart`) and the
/// word appears in the pmset binary, but whether `repeat` accepts it is UNVERIFIED (testing would change
/// the system). It's only emitted to preserve a repeating `restart` that pmset itself reported; if pmset
/// rejected it, the command fails as a whole and the schedule stays unchanged.
enum PmsetCommandBuilder {
    static let pmsetPath = "/usr/bin/pmset"

    enum BuildError: Error, Equatable, LocalizedError {
        case emptyDays
        case invalidTime
        /// Only sleep / shutdown / restart can be preserved next to the wake.
        case preservedEventIsPowerOn
        /// pmset holds a single power-off event; more than one means we misread something.
        case tooManyPreservedEvents
        /// A token failed the character whitelist (should be impossible; defense in depth).
        case unsafeToken(String)

        var errorDescription: String? {
            switch self {
            case .emptyDays: "Pick at least one day."
            case .invalidTime: "The time is invalid."
            case .preservedEventIsPowerOn: "Internal error: a wake event can't be preserved next to a new wake."
            case .tooManyPreservedEvents: "pmset shows more than one repeating sleep/shutdown/restart entry; not changing it."
            case .unsafeToken(let token): "Internal error: refusing to run an unexpected command token \"\(token)\"."
            }
        }
    }

    /// The argv for `/usr/bin/pmset`.
    ///
    /// - Parameters:
    ///   - wake: desired wake, or nil to turn the wake off.
    ///   - preserving: the current repeating sleep/shutdown/restart events (`PmsetSchedule.otherRepeatingEvents`).
    /// - Returns: e.g. `["repeat", "wakeorpoweron", "MTWRF", "05:28:00", "sleep", "MTWRFSU", "23:00:00"]`,
    ///   or `["repeat", "cancel"]` when nothing remains.
    static func repeatArguments(wake: WakeSpec?, preserving others: [RepeatingPowerEvent]) throws -> [String] {
        guard others.count <= 1 else { throw BuildError.tooManyPreservedEvents }

        var arguments = ["repeat"]
        if let wake {
            arguments += try eventTokens(kind: .wakeOrPowerOn, days: wake.days, time: wake.time, second: 0)
        }
        for event in others {
            guard !event.kind.isPowerOn else { throw BuildError.preservedEventIsPowerOn }
            arguments += try eventTokens(kind: event.kind, days: event.days, time: event.time, second: event.second)
        }
        if arguments.count == 1 { arguments.append("cancel") }

        try validate(arguments)
        return arguments
    }

    /// The command line handed to `do shell script` (which runs it through `/bin/sh`), e.g.
    /// `/usr/bin/pmset repeat wakeorpoweron MTWRFSU 05:28:00`.
    ///
    /// Every token is re-checked against a strict whitelist (fixed keywords, `MTWRFSU` letters,
    /// `HH:mm:ss`), so the string can't contain anything the shell would interpret.
    static func shellCommand(arguments: [String]) throws -> String {
        try validate(arguments)
        let command = ([pmsetPath] + arguments).joined(separator: " ")
        // Belt and braces: the whole line may only contain these characters.
        guard command.unicodeScalars.allSatisfy(allowedCommandCharacters.contains) else {
            throw BuildError.unsafeToken(command)
        }
        return command
    }

    /// AppleScript source that runs `shellCommand` as root. `with administrator privileges` makes macOS show
    /// its own password / Touch ID prompt; no helper tool or stored credentials are involved.
    static func appleScriptSource(shellCommand: String) -> String {
        "do shell script \(appleScriptStringLiteral(shellCommand)) with administrator privileges"
    }

    /// An AppleScript string literal: wrapped in double quotes, with `\` and `"` backslash-escaped
    /// (the only two characters that are special inside AppleScript strings).
    static func appleScriptStringLiteral(_ text: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    // MARK: Private

    private static let commandKeywords: Set<String> = Set(PowerEventKind.allCases.map(\.commandKeyword)).union(["repeat", "cancel"])
    private static let allowedCommandCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzMTWRFSU0123456789:/ ")

    private static func eventTokens(kind: PowerEventKind, days: Set<Weekday>, time: TimeOfDay, second: Int) throws -> [String] {
        guard !days.isEmpty else { throw BuildError.emptyDays }
        guard time.isValid, (0...59).contains(second) else { throw BuildError.invalidTime }
        return [kind.commandKeyword, daysToken(days), timeToken(time, second: second)]
    }

    /// Days in canonical `MTWRFSU` order (pmset's own order, Monday first).
    static func daysToken(_ days: Set<Weekday>) -> String {
        String(days.sorted().map(\.pmsetLetter))
    }

    static func timeToken(_ time: TimeOfDay, second: Int = 0) -> String {
        String(format: "%02d:%02d:%02d", time.hour, time.minute, second)
    }

    /// Every token must be a known keyword, a non-empty run of distinct `MTWRFSU` letters, or `HH:mm:ss`.
    private static func validate(_ arguments: [String]) throws {
        for token in arguments {
            if commandKeywords.contains(token) { continue }
            if isDaysToken(token) || isTimeToken(token) { continue }
            throw BuildError.unsafeToken(token)
        }
    }

    private static func isDaysToken(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        var seen = Set<Character>()
        return token.allSatisfy { "MTWRFSU".contains($0) && seen.insert($0).inserted }
    }

    private static func isTimeToken(_ token: String) -> Bool {
        guard let match = token.wholeMatch(of: #/(?<h>[0-9]{2}):(?<m>[0-9]{2}):(?<s>[0-9]{2})/#),
              let h = Int(match.h), let m = Int(match.m), let s = Int(match.s) else { return false }
        return (0...23).contains(h) && (0...59).contains(m) && (0...59).contains(s)
    }
}
