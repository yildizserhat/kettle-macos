import Foundation
import Testing
@testable import AppCore

@MainActor
@Suite("Popover: today's runs")
struct TodayItemsTests {
    let ams: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Amsterdam")!; return c }()

    func at(_ h: Int, _ m: Int) -> Date {
        ams.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: h, minute: m))!
    }

    @Test func manualRunDoesNotTickTheScheduledRow() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "today-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let state = AppState(dataDirectory: dir, isLive: false)
        let morning = ScheduledTask(name: "Morning", schedule: Schedule(time: TimeOfDay(hour: 6, minute: 0), weekdays: Weekday.all),
                                    action: .claude(ClaudeActionConfig()))
        let evening = ScheduledTask(name: "Evening", schedule: Schedule(time: TimeOfDay(hour: 22, minute: 0), weekdays: Weekday.all),
                                    action: .claude(ClaudeActionConfig()))
        state.taskStore.add(morning)
        state.taskStore.add(evening)
        await state.history.store.append(RunRecord(taskId: morning.id, taskName: "Morning", trigger: .manual,
                                                   startedAt: at(19, 0), finishedAt: at(19, 0), status: .success, attempts: 1))
        await state.history.reload()

        let items = state.todayItems(now: at(20, 0), calendar: ams)
        #expect(items.first { $0.task.id == morning.id }?.state == .notRun)
        #expect(items.first { $0.task.id == evening.id }?.state == .pending)
    }
}
