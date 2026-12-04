import Foundation
import Testing
@testable import AppCore

@Suite("PmsetParser")
struct PmsetParserTests {
    private let berlin = TimeZone(identifier: "Europe/Berlin")!

    @Test func specFixtureEveryDay0528() throws {
        let s = try WakeFixtures.schedule("spec-every-day-0528.txt")
        #expect(s.unparsedRepeatingLines.isEmpty)
        #expect(s.repeating.count == 1)
        let wake = try #require(s.wakeEvent)
        #expect(wake.kind == .wakeOrPowerOn)
        #expect(wake.time == TimeOfDay(hour: 5, minute: 28))
        #expect(wake.days == Weekday.all)
        #expect(wake.rawLine == "wakepoweron at 5:28AM every day")
        #expect(s.otherRepeatingEvents.isEmpty)

        #expect(s.oneOffEvents.count == 2)
        let first = s.oneOffEvents[0]
        #expect(first.kind == "wake")
        #expect(first.owner == "com.apple.alarm.user-invisible-com.apple.calaccessd.alarmEngine.alarm.name")
        #expect(first.isUserVisible == nil)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = berlin
        let expected = calendar.date(from: DateComponents(year: 2026, month: 6, day: 3, hour: 9, minute: 45, second: 0))
        #expect(first.date == expected)
    }

    @Test func specFixtureEveryDay0628() throws {
        let s = try WakeFixtures.schedule("spec-every-day-0628.txt")
        #expect(s.wakeEvent?.time == TimeOfDay(hour: 6, minute: 28))
        #expect(s.wakeEvent?.days == Weekday.all)
        #expect(s.oneOffEvents.count == 1)
        #expect(s.oneOffEvents[0].owner == "com.apple.alarm.user-invisible-com.apple.acmd.alarm")
    }

    /// Real output of this Mac: no `Repeating power events:` header at all, `User visible: true` suffix.
    @Test func thisMacNoRepeatingSection() throws {
        let s = try WakeFixtures.schedule("this-mac-no-repeating.txt")
        #expect(s.repeating.isEmpty)
        #expect(s.unparsedRepeatingLines.isEmpty)
        #expect(s.wakeEvent == nil)
        #expect(s.oneOffEvents.count == 2)
        #expect(s.oneOffEvents[0].isUserVisible == true)
        #expect(s.oneOffEvents[0].owner == "com.apple.alarm.user-visible-PreciseTaskScheduler")
        #expect(s.oneOffEvents[0].date != nil)
        #expect(s.oneOffEvents[1].isUserVisible == nil)
    }

    @Test func emptyOutput() {
        #expect(WakeFixtures.parser.parse("") == .empty)
        #expect(WakeFixtures.parser.parse("\n\n") == .empty)
    }

    @Test func weekdaysOnly() throws {
        let s = try WakeFixtures.schedule("weekdays-only.txt")
        #expect(s.wakeEvent?.days == Weekday.weekdays)
        #expect(s.wakeEvent?.time == TimeOfDay(hour: 5, minute: 28))
    }

    @Test func weekendsOnly() throws {
        let s = try WakeFixtures.schedule("weekends-only.txt")
        #expect(s.wakeEvent?.days == Weekday.weekends)
        #expect(s.wakeEvent?.time == TimeOfDay(hour: 9, minute: 0))
        #expect(s.oneOffEvents.isEmpty)
    }

    @Test func wakeAndSleep() throws {
        let s = try WakeFixtures.schedule("wake-and-sleep.txt")
        #expect(s.repeating.count == 2)
        #expect(s.wakeEvent?.kind == .wakeOrPowerOn)
        let sleep = try #require(s.otherRepeatingEvents.first)
        #expect(s.otherRepeatingEvents.count == 1)
        #expect(sleep.kind == .sleep)
        #expect(sleep.time == TimeOfDay(hour: 23, minute: 0))
        #expect(sleep.days == Weekday.all)
        #expect(s.oneOffEvents.first?.isUserVisible == true)
        #expect(s.linesBlockingApply.isEmpty)
    }

    /// pmset prints a single day as its full English name.
    @Test func singleDayNames() throws {
        let s = try WakeFixtures.schedule("single-day.txt")
        #expect(s.wakeEvent?.days == [.monday])
        #expect(s.wakeEvent?.time == TimeOfDay(hour: 12, minute: 5))
        let shutdown = try #require(s.otherRepeatingEvents.first)
        #expect(shutdown.kind == .shutdown)
        #expect(shutdown.days == [.friday])
        #expect(shutdown.time == TimeOfDay(hour: 0, minute: 0))
    }

    /// pmset's catch-all for other subsets: kind and time are kept, days are unknown, raw line is shown.
    @Test func someDays() throws {
        let s = try WakeFixtures.schedule("some-days.txt")
        #expect(s.repeating.isEmpty)
        #expect(s.wakeEvent == nil)
        #expect(s.unparsedRepeatingLines == ["wakepoweron at 5:28AM Some days"])
        let partial = try #require(s.wakeEventWithUnknownDays)
        #expect(partial.kind == .wakeOrPowerOn)
        #expect(partial.time == TimeOfDay(hour: 5, minute: 28))
        // A power-on line gets replaced by the new wake anyway, so it doesn't block applying.
        #expect(s.linesBlockingApply.isEmpty)
    }

    /// Defensive: letter strings, with or without "on" / "only".
    @Test func dayLetters() throws {
        let s = try WakeFixtures.schedule("day-letters.txt")
        #expect(s.unparsedRepeatingLines.isEmpty)
        #expect(s.wakeEvent?.days == [.monday, .wednesday, .friday])
        let restart = try #require(s.otherRepeatingEvents.first)
        #expect(restart.kind == .restart)
        #expect(restart.days == [.tuesday, .thursday])
        #expect(restart.time == TimeOfDay(hour: 0, minute: 30))
    }

    @Test func unparseableLinesAreKeptRaw() throws {
        let s = try WakeFixtures.schedule("unparseable.txt")
        #expect(s.repeating.isEmpty)
        #expect(s.unparsedRepeatingLines == [
            "wakepoweron at 25:99AM every day",
            "frobnicate at 5:00AM every day",
            "sleep at 11:00PM Some days",
            "this line makes no sense",
        ])
        // The bad wake line would be replaced anyway; the rest would be lost by `pmset repeat`.
        #expect(s.linesBlockingApply == [
            "frobnicate at 5:00AM every day",
            "sleep at 11:00PM Some days",
            "this line makes no sense",
        ])
        #expect(s.oneOffEvents.count == 1)
        #expect(s.oneOffEvents[0].kind == nil)
        #expect(s.oneOffEvents[0].rawLine == "garbage one-off line")
    }

    @Test(arguments: [
        ("5:28AM", 5, 28, 0),
        ("12:05PM", 12, 5, 0),
        ("12:00AM", 0, 0, 0),
        ("0:05AM", 0, 5, 0),
        ("11:59PM", 23, 59, 0),
        ("1:00pm", 13, 0, 0),
        ("5:28:30AM", 5, 28, 30),
        ("17:15", 17, 15, 0),
        ("07:15:09", 7, 15, 9),
    ])
    func validTimes(text: String, hour: Int, minute: Int, second: Int) throws {
        let (time, sec) = try #require(PmsetParser.parseRepeatingTime(text))
        #expect(time == TimeOfDay(hour: hour, minute: minute))
        #expect(sec == second)
    }

    @Test(arguments: ["13:00PM", "5:60AM", "24:00", "5AM", "5:5AM", "abc", "", "5:28XM", "5:28:61AM"])
    func invalidTimes(text: String) {
        #expect(PmsetParser.parseRepeatingTime(text) == nil)
    }

    @Test func daysForms() {
        #expect(PmsetParser.parseDays("every day") == .exact(Weekday.all))
        #expect(PmsetParser.parseDays("weekdays only") == .exact(Weekday.weekdays))
        #expect(PmsetParser.parseDays("weekends only") == .exact(Weekday.weekends))
        #expect(PmsetParser.parseDays("Sunday") == .exact([.sunday]))
        #expect(PmsetParser.parseDays("Some days") == .someDays)
        #expect(PmsetParser.parseDays("MTWRFSU") == .exact(Weekday.all))
        #expect(PmsetParser.parseDays("SU") == .exact(Weekday.weekends))
        #expect(PmsetParser.parseDays("on MWF") == .exact([.monday, .wednesday, .friday]))
        #expect(PmsetParser.parseDays("TR only") == .exact([.tuesday, .thursday]))
        // Never guess: duplicates, lowercase letters, unknown letters, empty.
        #expect(PmsetParser.parseDays("MM") == .invalid)
        #expect(PmsetParser.parseDays("mwf") == .invalid)
        #expect(PmsetParser.parseDays("MXF") == .invalid)
        #expect(PmsetParser.parseDays("on ") == .invalid)
        #expect(PmsetParser.parseDays("sometimes") == .invalid)
    }

    @Test func printedDaysMirrorsPmset() {
        #expect(PmsetParser.printedDays(for: Weekday.all) == .exact(Weekday.all))
        #expect(PmsetParser.printedDays(for: Weekday.weekdays) == .exact(Weekday.weekdays))
        #expect(PmsetParser.printedDays(for: [.monday]) == .exact([.monday]))
        #expect(PmsetParser.printedDays(for: [.monday, .wednesday]) == .someDays)
        #expect(PmsetParser.printedDays(for: []) == .invalid)
    }

    @Test func kindVocabularies() {
        #expect(PowerEventKind(printedName: "wakepoweron") == .wakeOrPowerOn)
        #expect(PowerEventKind(printedName: "wakeorpoweron") == .wakeOrPowerOn)
        #expect(PowerEventKind.wakeOrPowerOn.printedName == "wakepoweron")
        #expect(PowerEventKind.wakeOrPowerOn.commandKeyword == "wakeorpoweron")
        #expect(PowerEventKind(printedName: "nap") == nil)
    }

    @Test func unknownSectionIsIgnored() {
        let s = WakeFixtures.parser.parse("""
        Some future header:
          wakepoweron at 5:28AM every day
        Repeating power events:
          sleep at 10:00PM every day
        """)
        #expect(s.repeating.count == 1)
        #expect(s.repeating[0].kind == .sleep)
    }
}
