import Foundation
import Testing
@testable import AppCore

@Suite("PmsetCommandBuilder")
struct PmsetCommandBuilderTests {
    private let t0528 = TimeOfDay(hour: 5, minute: 28)

    private func event(_ kind: PowerEventKind, _ days: Set<Weekday>, _ hour: Int, _ minute: Int, second: Int = 0) -> RepeatingPowerEvent {
        RepeatingPowerEvent(kind: kind, time: TimeOfDay(hour: hour, minute: minute), second: second, days: days, rawLine: "")
    }

    @Test func everyDayWake() throws {
        let args = try PmsetCommandBuilder.repeatArguments(wake: WakeSpec(time: t0528, days: Weekday.all), preserving: [])
        #expect(args == ["repeat", "wakeorpoweron", "MTWRFSU", "05:28:00"])
    }

    @Test func daysAreAlwaysInPmsetOrder() throws {
        let args = try PmsetCommandBuilder.repeatArguments(
            wake: WakeSpec(time: TimeOfDay(hour: 0, minute: 0), days: [.sunday, .friday, .monday, .thursday]), preserving: [])
        #expect(args == ["repeat", "wakeorpoweron", "MRFU", "00:00:00"])
    }

    @Test func preservesSleep() throws {
        let args = try PmsetCommandBuilder.repeatArguments(
            wake: WakeSpec(time: t0528, days: Weekday.weekdays),
            preserving: [event(.sleep, Weekday.all, 23, 0)])
        #expect(args == ["repeat", "wakeorpoweron", "MTWRF", "05:28:00", "sleep", "MTWRFSU", "23:00:00"])
    }

    @Test func preservesShutdownAndRestartWithSeconds() throws {
        let shutdown = try PmsetCommandBuilder.repeatArguments(
            wake: WakeSpec(time: t0528, days: [.saturday]), preserving: [event(.shutdown, [.tuesday, .wednesday], 11, 0)])
        #expect(shutdown == ["repeat", "wakeorpoweron", "S", "05:28:00", "shutdown", "TW", "11:00:00"])

        let restart = try PmsetCommandBuilder.repeatArguments(
            wake: nil, preserving: [event(.restart, Weekday.weekends, 3, 15, second: 30)])
        #expect(restart == ["repeat", "restart", "SU", "03:15:30"])
    }

    @Test func disablingKeepsOtherEvents() throws {
        let args = try PmsetCommandBuilder.repeatArguments(wake: nil, preserving: [event(.sleep, Weekday.all, 23, 0)])
        #expect(args == ["repeat", "sleep", "MTWRFSU", "23:00:00"])
    }

    @Test func cancelOnlyWhenNothingRemains() throws {
        #expect(try PmsetCommandBuilder.repeatArguments(wake: nil, preserving: []) == ["repeat", "cancel"])
        let withWake = try PmsetCommandBuilder.repeatArguments(wake: WakeSpec(time: t0528, days: [.monday]), preserving: [])
        #expect(!withWake.contains("cancel"))
    }

    @Test func rejectsEmptyDays() {
        #expect(throws: PmsetCommandBuilder.BuildError.emptyDays) {
            try PmsetCommandBuilder.repeatArguments(wake: WakeSpec(time: t0528, days: []), preserving: [])
        }
        #expect(throws: PmsetCommandBuilder.BuildError.emptyDays) {
            try PmsetCommandBuilder.repeatArguments(wake: nil, preserving: [event(.sleep, [], 23, 0)])
        }
    }

    @Test(arguments: [TimeOfDay(hour: 24, minute: 0), TimeOfDay(hour: -1, minute: 0), TimeOfDay(hour: 5, minute: 60)])
    func rejectsInvalidTime(time: TimeOfDay) {
        #expect(throws: PmsetCommandBuilder.BuildError.invalidTime) {
            try PmsetCommandBuilder.repeatArguments(wake: WakeSpec(time: time, days: Weekday.all), preserving: [])
        }
    }

    @Test func rejectsInvalidPreservedSecond() {
        #expect(throws: PmsetCommandBuilder.BuildError.invalidTime) {
            try PmsetCommandBuilder.repeatArguments(wake: nil, preserving: [event(.sleep, Weekday.all, 23, 0, second: 60)])
        }
    }

    @Test func rejectsPowerOnAsPreservedEvent() {
        #expect(throws: PmsetCommandBuilder.BuildError.preservedEventIsPowerOn) {
            try PmsetCommandBuilder.repeatArguments(wake: nil, preserving: [event(.wakeOrPowerOn, Weekday.all, 5, 0)])
        }
    }

    @Test func rejectsMoreThanOnePreservedEvent() {
        #expect(throws: PmsetCommandBuilder.BuildError.tooManyPreservedEvents) {
            try PmsetCommandBuilder.repeatArguments(
                wake: nil, preserving: [event(.sleep, Weekday.all, 23, 0), event(.shutdown, Weekday.all, 23, 30)])
        }
    }

    @Test func shellCommand() throws {
        let args = try PmsetCommandBuilder.repeatArguments(
            wake: WakeSpec(time: t0528, days: Weekday.weekdays), preserving: [event(.sleep, Weekday.all, 23, 0)])
        let command = try PmsetCommandBuilder.shellCommand(arguments: args)
        #expect(command == "/usr/bin/pmset repeat wakeorpoweron MTWRF 05:28:00 sleep MTWRFSU 23:00:00")
        #expect(try PmsetCommandBuilder.shellCommand(arguments: ["repeat", "cancel"]) == "/usr/bin/pmset repeat cancel")
    }

    /// Only fixed keywords, `MTWRFSU` letters and `HH:mm:ss` may reach the shell.
    @Test(arguments: [
        ["repeat", "cancel; rm -rf ~"],
        ["repeat", "wakeorpoweron", "MTWRFSU", "05:28:00", "&&", "reboot"],
        ["repeat", "wakeorpoweron", "MTWRFSUX", "05:28:00"],
        ["repeat", "wakeorpoweron", "MM", "05:28:00"],
        ["repeat", "wakeorpoweron", "M", "5:28"],
        ["repeat", "wakeorpoweron", "M", "24:00:00"],
        ["repeat", "wakeorpoweron", "M", "05:28:00\""],
        ["repeat", "wakeorpoweron", "M", "$(id)"],
        ["repeat", "wakeorpoweron", "M", "05:28:00\n"],
        ["repeat", ""],
        ["repeat", "wakeorpoweron", "M", "０５:２８:００"],
    ])
    func whitelistRejectsUnsafeTokens(arguments: [String]) {
        #expect(throws: PmsetCommandBuilder.BuildError.self) {
            try PmsetCommandBuilder.shellCommand(arguments: arguments)
        }
    }

    @Test func builtCommandsOnlyUseWhitelistedCharacters() throws {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzMTWRFSU0123456789:/ ")
        for days in [Weekday.all, Weekday.weekdays, [.sunday], [.monday, .saturday]] as [Set<Weekday>] {
            for kind in [PowerEventKind.sleep, .shutdown, .restart] {
                let args = try PmsetCommandBuilder.repeatArguments(
                    wake: WakeSpec(time: TimeOfDay(hour: 23, minute: 59), days: days),
                    preserving: [event(kind, days, 0, 1)])
                let command = try PmsetCommandBuilder.shellCommand(arguments: args)
                #expect(command.allSatisfy(allowed.contains))
            }
        }
    }

    @Test func appleScriptQuoting() {
        #expect(PmsetCommandBuilder.appleScriptSource(shellCommand: "/usr/bin/pmset repeat cancel")
            == #"do shell script "/usr/bin/pmset repeat cancel" with administrator privileges"#)
        // Generic escaping (never needed for whitelisted commands, but must be correct).
        #expect(PmsetCommandBuilder.appleScriptStringLiteral(#"a "b" \c"#) == #""a \"b\" \\c""#)
    }
}
