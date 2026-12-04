import Foundation
import Testing
@testable import AppCore

@Suite("HistoryStore")
struct HistoryStoreTests {
    let dir = PersistTempDir()
    var url: URL { dir.file("Kettle/history.jsonl") }
    let t0 = PersistFixtures.date("2026-12-01T05:30:00Z")

    func lines() throws -> [String] {
        try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
    }

    @Test func appendsOneCompactLinePerRecordAndLoadsNewestFirst() async throws {
        let store = HistoryStore(fileURL: url)
        let a = PersistFixtures.record(name: "A", startedAt: t0, stdout: "line 1\nline 2")
        let b = PersistFixtures.record(name: "B", status: .failed, startedAt: t0.addingTimeInterval(60))
        await store.append(a)
        await store.append(b)

        let lines = try lines()
        #expect(lines.count == 2)
        #expect(lines[0].hasPrefix("{"))
        #expect(lines[0].contains(#""startedAt":"2026-12-01T05:30:00.000Z""#))
        #expect(try String(contentsOf: url, encoding: .utf8).hasSuffix("\n"))

        let loaded = await store.loadAll()
        #expect(loaded == [b, a])
    }

    @Test func missingFileLoadsEmpty() async {
        #expect(await HistoryStore(fileURL: url).loadAll().isEmpty)
    }

    @Test func malformedLinesAreSkipped() async throws {
        let store = HistoryStore(fileURL: url)
        let a = PersistFixtures.record(name: "A", startedAt: t0)
        await store.append(a)
        // A garbage line and a line cut off mid-write (no trailing newline).
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("not json\n\n{\"id\":\"truncated".utf8))
        try handle.close()

        let b = PersistFixtures.record(name: "B", startedAt: t0.addingTimeInterval(1))
        await store.append(b) // must start on its own line
        #expect(await store.loadAll() == [b, a])
    }

    @Test func outputIsTruncatedOnAppend() async throws {
        let store = HistoryStore(fileURL: url)
        let huge = String(repeating: "é", count: RunRecord.maxOutputBytes) // 2 bytes each
        let record = PersistFixtures.record(startedAt: t0, stdout: huge, stderr: huge)
        await store.append(record)
        let loaded = try #require(await store.loadAll().first)
        #expect(try #require(loaded.stdout).utf8.count <= RunRecord.maxOutputBytes)
        #expect(try #require(loaded.stderr).utf8.count <= RunRecord.maxOutputBytes)
        #expect(loaded.stdout?.hasSuffix("[truncated]") == true)
    }

    @Test func pruneByAge() async throws {
        let store = HistoryStore(fileURL: url)
        let now = PersistFixtures.date("2026-12-31T12:00:00Z")
        let old = PersistFixtures.record(name: "old", startedAt: now.addingTimeInterval(-31 * 86_400))
        let recent = PersistFixtures.record(name: "recent", startedAt: now.addingTimeInterval(-29 * 86_400))
        await store.append(old)
        await store.append(recent)

        let removed = await store.prune(maxAge: 30, maxEntries: 1000, now: now)
        #expect(removed == 1)
        #expect(await store.loadAll() == [recent])
        #expect(try lines().count == 1)
    }

    @Test func pruneByCountKeepsNewest() async {
        let store = HistoryStore(fileURL: url)
        var records: [RunRecord] = []
        for i in 0..<10 {
            let r = PersistFixtures.record(name: "r\(i)", startedAt: t0.addingTimeInterval(Double(i) * 60))
            records.append(r)
            await store.append(r)
        }
        #expect(await store.prune(maxAge: 365, maxEntries: 3, now: t0) == 7)
        #expect(await store.loadAll() == Array(records.suffix(3).reversed()))
    }

    @Test func bothLimitsApply() async {
        let store = HistoryStore(fileURL: url)
        let now = PersistFixtures.date("2026-12-31T12:00:00Z")
        // 3 too old, 5 recent; keep at most 2 → the 2 newest recent ones.
        var recent: [RunRecord] = []
        for i in 0..<3 { await store.append(PersistFixtures.record(name: "old\(i)", startedAt: now.addingTimeInterval(-40 * 86_400 + Double(i)))) }
        for i in 0..<5 {
            let r = PersistFixtures.record(name: "new\(i)", startedAt: now.addingTimeInterval(-Double(5 - i) * 3600))
            recent.append(r)
            await store.append(r)
        }
        #expect(await store.prune(maxAge: 30, maxEntries: 2, now: now) == 6)
        #expect(await store.loadAll().map(\.taskName) == ["new4", "new3"])

        // Age limit stricter than count limit.
        #expect(await store.prune(maxAge: 30, maxEntries: 1000, now: now.addingTimeInterval(30 * 86_400 - 3600 * 1.5)) == 1)
        #expect(await store.loadAll().map(\.taskName) == ["new4"])
    }

    @Test func pruneWithNothingToRemoveLeavesFileUntouched() async throws {
        let store = HistoryStore(fileURL: url)
        await store.append(PersistFixtures.record(startedAt: t0))
        let before = try Data(contentsOf: url)
        #expect(await store.prune(maxAge: 30, maxEntries: 1000, now: t0) == 0)
        #expect(try Data(contentsOf: url) == before)
    }

    @Test func onAppendIsCalledWithTheStoredRecord() async {
        let received = PersistRecordBox()
        let store = HistoryStore(fileURL: url, onAppend: { received.add($0) })
        let r = PersistFixtures.record(startedAt: t0, stdout: String(repeating: "x", count: RunRecord.maxOutputBytes + 10))
        await store.append(r)
        #expect(received.all.count == 1)
        #expect(received.all.first?.id == r.id)
        #expect((received.all.first?.stdout?.utf8.count ?? .max) <= RunRecord.maxOutputBytes)
    }
}

@MainActor
@Suite("HistoryModel")
struct HistoryModelTests {
    let dir = PersistTempDir()
    var url: URL { dir.file("history.jsonl") }
    let ams: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        return c
    }()

    /// Waits (briefly) for the append stream to reach the model.
    func waitForCount(_ model: HistoryModel, _ count: Int) async throws {
        for _ in 0..<200 where model.records.count < count {
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func clearRemovesEverything() async throws {
        let model = HistoryModel(fileURL: url)
        for day in 1...3 {
            await model.store.append(PersistFixtures.record(startedAt: PersistFixtures.date("2026-12-0\(day)T05:30:00Z")))
        }
        await model.reload()
        #expect(model.records.count == 3)
        await model.clear()
        #expect(model.records.isEmpty)
        #expect(await HistoryStore(fileURL: url).loadAll().isEmpty)
    }

    @Test func clearOneTaskKeepsOthers() async throws {
        let model = HistoryModel(fileURL: url)
        let a = UUID(), b = UUID()
        await model.store.append(PersistFixtures.record(taskId: a, startedAt: PersistFixtures.date("2026-12-01T05:30:00Z")))
        await model.store.append(PersistFixtures.record(taskId: b, startedAt: PersistFixtures.date("2026-12-02T05:30:00Z")))
        await model.reload()
        await model.clear(taskID: a)
        #expect(model.records.map(\.taskId) == [b])
    }

    @Test func reloadAndLiveAppends() async throws {
        let model = HistoryModel(fileURL: url)
        let earlier = PersistFixtures.record(name: "earlier", startedAt: PersistFixtures.date("2026-12-01T05:30:00Z"))
        await HistoryStore(fileURL: url).append(earlier)
        await model.reload()
        #expect(model.hasLoaded)
        #expect(model.records == [earlier])

        let a = PersistFixtures.record(name: "a", startedAt: PersistFixtures.date("2026-12-02T05:30:00Z"))
        let b = PersistFixtures.record(name: "b", startedAt: PersistFixtures.date("2026-12-03T05:30:00Z"))
        await model.store.append(a)
        await model.store.append(b)
        try await waitForCount(model, 3)
        #expect(model.records.map(\.taskName) == ["b", "a", "earlier"])
        #expect(model.record(id: a.id) == a)

        await model.reload()
        #expect(model.records.map(\.taskName) == ["b", "a", "earlier"])
    }

    @Test func filtering() async throws {
        let model = HistoryModel(fileURL: url)
        let t1 = UUID(), t2 = UUID()
        let start = PersistFixtures.date("2026-12-01T05:30:00Z")
        await model.store.append(PersistFixtures.record(taskId: t1, status: .success, startedAt: start))
        await model.store.append(PersistFixtures.record(taskId: t1, status: .failed, startedAt: start))
        await model.store.append(PersistFixtures.record(taskId: t2, status: .failed, startedAt: start))
        await model.reload()

        #expect(model.filtered(taskId: nil, status: nil).count == 3)
        #expect(model.filtered(taskId: t1, status: nil).count == 2)
        #expect(model.filtered(taskId: nil, status: .failed).count == 2)
        #expect(model.filtered(taskId: t1, status: .failed).count == 1)
        #expect(model.filtered(taskId: t2, status: .success).isEmpty)
    }

    @Test func latestRecordTodayPrefersTodaysScheduledSlot() async throws {
        let model = HistoryModel(fileURL: url)
        let task = UUID()
        // 2026-12-04 in Amsterdam (UTC+1). 23:30 UTC on the 3rd is already the 4th in Amsterdam.
        let now = PersistFixtures.date("2026-12-04T15:00:00Z")
        let yesterday = PersistFixtures.record(taskId: task, name: "yesterday", scheduledFor: PersistFixtures.date("2026-12-03T04:30:00Z"),
                                               startedAt: PersistFixtures.date("2026-12-03T04:30:00Z"))
        let todaySlot = PersistFixtures.record(taskId: task, name: "today", status: .failed,
                                               scheduledFor: PersistFixtures.date("2026-12-03T23:30:00Z"),
                                               startedAt: PersistFixtures.date("2026-12-03T23:30:00Z"))
        let manualLater = PersistFixtures.record(taskId: task, name: "manual", trigger: .manual,
                                                 startedAt: PersistFixtures.date("2026-12-04T10:00:00Z"))
        let otherTask = PersistFixtures.record(name: "other", scheduledFor: now, startedAt: now)

        await model.store.append(yesterday)
        #expect(model.latestRecordToday(for: task, calendar: ams, now: now) == nil)

        await model.store.append(manualLater)
        await model.store.append(otherTask)
        try await waitForCount(model, 3)
        #expect(model.latestRecordToday(for: task, calendar: ams, now: now)?.taskName == "manual")

        await model.store.append(todaySlot)
        try await waitForCount(model, 4)
        #expect(model.latestRecordToday(for: task, calendar: ams, now: now)?.taskName == "today")
    }

    @Test func pruneReloads() async throws {
        let model = HistoryModel(fileURL: url)
        for i in 0..<60 {
            await model.store.append(PersistFixtures.record(name: "r\(i)", startedAt: PersistFixtures.date("2026-12-01T05:30:00Z").addingTimeInterval(Double(i))))
        }
        try await waitForCount(model, 60)
        await model.prune(maxAge: 30, maxEntries: 50, now: PersistFixtures.date("2026-12-02T00:00:00Z"))
        #expect(model.records.count == 50)
        #expect(model.records.first?.taskName == "r59")
    }

    @Test func dailyPruneRunsImmediatelyWithSettingsLimits() async throws {
        let settings = SettingsStore(fileURL: dir.file("settings.json"))
        settings.update { $0.historyMaxEntries = 50 }
        let model = HistoryModel(fileURL: url)
        let now = Date()
        for i in 0..<55 {
            await model.store.append(PersistFixtures.record(name: "r\(i)", startedAt: now.addingTimeInterval(Double(i - 100))))
        }
        try await waitForCount(model, 55)
        model.startDailyPrune(settings: settings)
        for _ in 0..<200 where model.records.count != 50 {
            try await Task.sleep(for: .milliseconds(5))
        }
        model.stopDailyPrune()
        #expect(model.records.count == 50)
    }
}

/// Thread-safe collector for `@Sendable` callbacks in tests.
final class PersistRecordBox: @unchecked Sendable {
    private let lock = NSLock()
    private var records: [RunRecord] = []
    func add(_ r: RunRecord) { lock.withLock { records.append(r) } }
    var all: [RunRecord] { lock.withLock { records } }
}
