import Foundation
import Testing
@testable import AppCore

@Suite("NextFireCalculator")
struct NextFireCalculatorTests {
    let calc = Sched.calculator()

    private func schedule(_ hour: Int, _ minute: Int, _ weekdays: Set<Weekday> = Weekday.all) -> Schedule {
        Schedule(time: TimeOfDay(hour: hour, minute: minute), weekdays: weekdays)
    }

    // MARK: DST, Europe/Amsterdam

    /// 2026-03-29: 02:00 CET → 03:00 CEST. 02:30 doesn't exist → runs at 03:00 CEST (01:00Z).
    @Test func springForwardSkippedTimeRunsAtThree() {
        let next = calc.nextFire(for: schedule(2, 30), after: Sched.date("2026-03-28T12:00:00Z"))
        #expect(next == Sched.date("2026-03-29T01:00:00Z"))
        // The day after is back to normal (CEST).
        #expect(calc.nextFire(for: schedule(2, 30), after: next!) == Sched.date("2026-03-30T00:30:00Z"))
        // Exactly one slot on the transition day.
        let day = DateInterval(start: Sched.date("2026-03-28T23:00:00Z"), end: Sched.date("2026-03-29T21:59:59Z"))
        #expect(calc.fireDates(for: schedule(2, 30), in: day) == [Sched.date("2026-03-29T01:00:00Z")])
    }

    @Test func springForwardUnaffectedTime() {
        #expect(calc.nextFire(for: schedule(5, 30), after: Sched.date("2026-03-28T12:00:00Z"))
                == Sched.date("2026-03-29T03:30:00Z"))  // 05:30 CEST
        #expect(calc.nextFire(for: schedule(5, 30), after: Sched.date("2026-03-27T12:00:00Z"))
                == Sched.date("2026-03-28T04:30:00Z"))  // 05:30 CET the day before
    }

    /// 2026-10-25: 03:00 CEST → 02:00 CET. 02:30 happens twice → runs once, at the first (CEST, 00:30Z).
    @Test func fallBackRepeatedTimeRunsOnce() {
        let first = calc.nextFire(for: schedule(2, 30), after: Sched.date("2026-10-24T12:00:00Z"))
        #expect(first == Sched.date("2026-10-25T00:30:00Z"))
        // Asking again from the first 02:30 or from inside the repeated hour must skip the second 02:30 (01:30Z).
        let nextDay = Sched.date("2026-10-26T01:30:00Z")
        #expect(calc.nextFire(for: schedule(2, 30), after: first!) == nextDay)
        #expect(calc.nextFire(for: schedule(2, 30), after: Sched.date("2026-10-25T01:00:00Z")) == nextDay)
        #expect(calc.nextFire(for: schedule(2, 30), after: Sched.date("2026-10-25T01:15:00Z")) == nextDay)
        // The whole local day (25 hours long) contains exactly one slot.
        let day = DateInterval(start: Sched.date("2026-10-24T22:00:00Z"), end: Sched.date("2026-10-25T22:59:59Z"))
        #expect(calc.fireDates(for: schedule(2, 30), in: day) == [Sched.date("2026-10-25T00:30:00Z")])
    }

    @Test func fallBackUnaffectedTime() {
        #expect(calc.nextFire(for: schedule(5, 30), after: Sched.date("2026-10-24T12:00:00Z"))
                == Sched.date("2026-10-25T04:30:00Z"))  // 05:30 CET
    }

    // MARK: Weekdays and boundaries

    @Test func weekdaySubset() {
        let mwf = schedule(9, 0, [.monday, .wednesday, .friday])
        // Saturday 2026-06-06 → Monday 2026-06-08 09:00 CEST.
        #expect(calc.nextFire(for: mwf, after: Sched.date("2026-06-06T10:00:00Z")) == Sched.date("2026-06-08T07:00:00Z"))
        let twoWeeks = DateInterval(start: Sched.date("2026-06-01T00:00:00Z"), end: Sched.date("2026-06-14T23:00:00Z"))
        let dates = calc.fireDates(for: mwf, in: twoWeeks)
        #expect(dates.count == 6)
        #expect(dates == dates.sorted())
        let calendar = Sched.calendar()
        for date in dates {
            let weekday = Weekday(calendarWeekday: calendar.component(.weekday, from: date))
            #expect(weekday.map { mwf.weekdays.contains($0) } == true)
            #expect(calendar.component(.hour, from: date) == 9)
        }
    }

    @Test func weekendOnlyFromWeekday() {
        let weekends = schedule(10, 0, Weekday.weekends)
        // Monday 2026-06-01 → Saturday 2026-06-06 10:00 CEST.
        #expect(calc.nextFire(for: weekends, after: Sched.date("2026-06-01T12:00:00Z")) == Sched.date("2026-06-06T08:00:00Z"))
    }

    @Test func afterExactlyAFireTimeReturnsTheNextOne() {
        let mwf = schedule(9, 0, [.monday, .wednesday, .friday])
        let monday = Sched.date("2026-06-08T07:00:00Z")
        #expect(calc.nextFire(for: mwf, after: monday) == Sched.date("2026-06-10T07:00:00Z"))
        #expect(calc.nextFire(for: mwf, after: monday.addingTimeInterval(-1)) == monday)
    }

    @Test func yearBoundary() {
        // 2026-12-31 23:30 CET → 2027-01-01 00:00 CET.
        #expect(calc.nextFire(for: schedule(0, 0), after: Sched.date("2026-12-31T22:30:00Z")) == Sched.date("2026-12-31T23:00:00Z"))
        // Wednesday 2026-12-30 → Monday 2027-01-04 07:00 CET.
        #expect(calc.nextFire(for: schedule(7, 0, [.monday]), after: Sched.date("2026-12-30T12:00:00Z"))
                == Sched.date("2027-01-04T06:00:00Z"))
    }

    @Test func occurrenceOnDay() {
        let weekdaysOnly = schedule(7, 15, Weekday.weekdays)
        // Sunday 2026-06-07 → none; Monday 2026-06-08 → 07:15 CEST.
        #expect(calc.occurrence(of: weekdaysOnly, on: Sched.date("2026-06-07T12:00:00Z")) == nil)
        #expect(calc.occurrence(of: weekdaysOnly, on: Sched.date("2026-06-08T21:00:00Z")) == Sched.date("2026-06-08T05:15:00Z"))
        // Midnight task belongs to its own day.
        #expect(calc.occurrence(of: schedule(0, 0), on: Sched.date("2026-06-08T12:00:00Z")) == Sched.date("2026-06-07T22:00:00Z"))
    }

    @Test func invalidScheduleNeverFires() {
        let none = Schedule(time: TimeOfDay(hour: 9, minute: 0), weekdays: [])
        #expect(calc.nextFire(for: none, after: Sched.date("2026-06-01T00:00:00Z")) == nil)
        #expect(calc.fireDates(for: none, in: DateInterval(start: Sched.date("2026-06-01T00:00:00Z"), duration: 7 * 86400)).isEmpty)
    }

    @Test func usesTheCalendarsTimeZone() {
        let utc = Sched.calculator(TimeZone(identifier: "UTC")!)
        #expect(utc.nextFire(for: schedule(9, 0), after: Sched.date("2026-06-01T00:00:00Z")) == Sched.date("2026-06-01T09:00:00Z"))
        #expect(calc.nextFire(for: schedule(9, 0), after: Sched.date("2026-06-01T00:00:00Z")) == Sched.date("2026-06-01T07:00:00Z"))
    }
}
