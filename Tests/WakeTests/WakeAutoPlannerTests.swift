import Foundation
import Testing
@testable import AppCore

@Suite("Automatic wakes")
struct WakeAutoPlannerTests {
    let ams = TimeZone(identifier: "Europe/Amsterdam")!
    var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = ams; return c }
    var calculator: NextFireCalculator { NextFireCalculator(calendar: calendar) }

    func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    func task(_ h: Int, _ m: Int, wakes: Bool = true, enabled: Bool = true, days: Set<Weekday> = Weekday.all) -> ScheduledTask {
        ScheduledTask(name: "T", isEnabled: enabled, schedule: Schedule(time: TimeOfDay(hour: h, minute: m), weekdays: days),
                      action: .claude(ClaudeActionConfig()), wakesMac: wakes)
    }

    @Test func wakesEveryWakingTaskWithinTwoDays() {
        let now = date(2026, 12, 4, 17, 0)
        let wakes = WakeAutoPlanner.desiredWakes(
            tasks: [task(6, 0), task(11, 15), task(16, 15), task(9, 0, wakes: false), task(7, 0, enabled: false)],
            leadMinutes: 2, isPaused: false, now: now, calculator: calculator)
        #expect(wakes == [
            date(2026, 12, 5, 5, 58), date(2026, 12, 5, 11, 13), date(2026, 12, 5, 16, 13),
            date(2026, 12, 6, 5, 58), date(2026, 12, 6, 11, 13), date(2026, 12, 6, 16, 13),
        ])
    }

    @Test func pausedMeansNoWakes() {
        #expect(WakeAutoPlanner.desiredWakes(tasks: [task(6, 0)], leadMinutes: 2, isPaused: true,
                                             now: date(2026, 12, 4, 17, 0), calculator: calculator).isEmpty)
    }

    @Test func skipsWakesAboutToHappenAndRespectsDays() {
        let now = date(2026, 12, 4, 5, 57, )   // Friday; the 05:58 wake is < 60 s away → skipped
        let wakes = WakeAutoPlanner.desiredWakes(tasks: [task(6, 0, days: [.friday, .saturday])], leadMinutes: 2,
                                                 isPaused: false, now: now, calculator: calculator)
        #expect(wakes == [date(2026, 12, 5, 5, 58)])
    }

    @Test func leadCrossingMidnightWakesThePreviousEvening() {
        let wakes = WakeAutoPlanner.desiredWakes(tasks: [task(0, 1, days: [.saturday])], leadMinutes: 2, isPaused: false,
                                                 now: date(2026, 12, 4, 12, 0), calculator: calculator)
        #expect(wakes == [date(2026, 12, 4, 23, 59)])
    }

    @Test func diffAddsAndCancels() {
        let a = date(2026, 12, 5, 5, 58), b = date(2026, 12, 5, 11, 13), c = date(2026, 12, 5, 16, 13)
        let (add, cancel) = WakeAutoPlanner.diff(desired: [a, b], existing: [b, c])
        #expect(add == [a])
        #expect(cancel == [c])
    }

    @Test func pmsetArguments() {
        let d = date(2026, 12, 5, 5, 58)
        #expect(WakeAutoPlanner.dateArgument(d, timeZone: ams) == "12/05/26 05:58:00")
        #expect(WakeAutoPlanner.sudoArguments(cancel: false, date: d, owner: "Warmup", timeZone: ams)
                == ["-n", "/usr/bin/pmset", "schedule", "wake", "12/05/26 05:58:00", "Warmup"])
        #expect(WakeAutoPlanner.sudoArguments(cancel: true, date: d, owner: "Warmup", timeZone: ams)
                == ["-n", "/usr/bin/pmset", "schedule", "cancel", "wake", "12/05/26 05:58:00", "Warmup"])
    }

    @Test func findsOnlyOwnWakesInPmsetOutput() {
        let output = """
        Repeating power events:
          wakepoweron at 5:58AM every day
        Scheduled power events:
         [0]  wake at 12/04/2026 17:15:00 by 'com.apple.alarm.user-visible-PreciseTaskScheduler' User visible: true
         [1]  wake at 12/05/2026 05:58:00 by 'Warmup'
         [2]  wake at 12/05/2026 11:13:00 by 'Warmup'
         [3]  wake at 12/05/2026 00:54:38 by 'com.apple.alarm.user-invisible-com.apple.osanalytics.hardhighengagementtimer'
        """
        let schedule = PmsetParser(timeZone: ams).parse(output)
        let own = WakeAutoPlanner.ownWakes(in: schedule, owner: "Warmup", after: date(2026, 12, 4, 17, 0))
        #expect(own == [date(2026, 12, 5, 5, 58), date(2026, 12, 5, 11, 13)])
    }

    @Test func readsPasswordlessEntriesFromSudoList() {
        let old = """
        User me may run the following commands on host:
            (ALL) ALL
            (root) NOPASSWD: /usr/bin/pmset schedule *
        """
        let entries = WakeAccess.passwordlessEntries(inSudoList: old)
        #expect(WakeAccess.wakeEntries.isSubset(of: entries))
        #expect(!WakeAccess.lidEntries.isSubset(of: entries))   // "(ALL) ALL" needs a password: doesn't count

        let new = "    (root) NOPASSWD: /usr/bin/pmset schedule *, /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"
        #expect(WakeAccess.lidEntries.isSubset(of: WakeAccess.passwordlessEntries(inSudoList: new)))
        // The rule we install is exactly what this parser accepts.
        let installed = "    (root) NOPASSWD: " + WakeAccess.sudoersRule(user: "me")!.components(separatedBy: "NOPASSWD: ")[1]
        let parsed = WakeAccess.passwordlessEntries(inSudoList: installed)
        #expect(WakeAccess.wakeEntries.union(WakeAccess.lidEntries).isSubset(of: parsed))
    }

    @Test func sudoersRuleIsNarrowAndValidated() {
        #expect(WakeAccess.sudoersRule(user: "serhat") == "serhat ALL=(root) NOPASSWD: /usr/bin/pmset schedule *, /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1\n")
        #expect(WakeAccess.sudoersRule(user: "bad user") == nil)
        #expect(WakeAccess.sudoersRule(user: "x;rm") == nil)
        #expect(WakeAccess.sudoersRule(user: "") == nil)
    }

    @Test func installCommandValidatesBeforeInstalling() {
        let cmd = WakeAccess.installCommand(ruleFile: "/var/folders/ab/T/kettle-sudoers-1")!
        #expect(cmd.hasPrefix("/usr/sbin/visudo -cf '/var/folders/ab/T/kettle-sudoers-1' && /usr/bin/install -m 0440 -o root -g wheel"))
        #expect(cmd.contains("'/etc/sudoers.d/kettle-pmset' && /bin/rm -f '/etc/sudoers.d/warmup-pmset'"))
        #expect(!cmd.contains("repeat"))
        #expect(WakeAccess.installCommand(ruleFile: "/tmp/x'; rm -rf /") == nil)
    }

    @Test func olderTasksWithoutWakesMacStillDecode() throws {
        let original = task(6, 0, wakes: true)
        var json = try JSONSerialization.jsonObject(with: JSONStore.makeEncoder().encode(original)) as! [String: Any]
        json.removeValue(forKey: "wakesMac")
        let decoded = try JSONStore.makeDecoder().decode(ScheduledTask.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.wakesMac == false)
        #expect(decoded.name == original.name)
    }
}
