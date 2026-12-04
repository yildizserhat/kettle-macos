import Foundation
import Testing
@testable import AppCore

@MainActor
@Suite("TaskStore")
struct TaskStoreTests {
    let dir = PersistTempDir()
    let clock = PersistTestClock(PersistFixtures.date("2026-12-04T10:00:00Z"))
    var url: URL { dir.file("Kettle/tasks.json") }

    func makeStore() -> TaskStore { TaskStore(fileURL: url, clock: clock) }

    @Test func startsEmptyWithoutCreatingAFile() {
        let store = makeStore()
        #expect(store.tasks.isEmpty)
        #expect(!store.isReadOnly)
        #expect(store.lastError == nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func crudPersistsAcrossInstances() throws {
        let store = makeStore()
        var changes = 0
        store.onTasksChanged = { changes += 1 }

        let a = PersistFixtures.task(name: "A")
        let b = PersistFixtures.task(name: "B", action: .shell(ShellActionConfig(command: "true")))
        store.add(a)
        store.add(b)
        #expect(FileManager.default.fileExists(atPath: url.path), "parent directory is created")
        #expect(store.task(id: a.id) == a)

        var edited = a
        edited.name = "A edited"
        edited.createdAt = PersistFixtures.date("1999-01-01T00:00:00Z") // must not be overwritten
        clock.set(PersistFixtures.date("2026-12-04T11:00:00Z"))
        store.update(edited)
        let updated = try #require(store.task(id: a.id))
        #expect(updated.name == "A edited")
        #expect(updated.updatedAt == PersistFixtures.date("2026-12-04T11:00:00Z"))
        #expect(updated.createdAt == a.createdAt)

        store.delete(id: b.id)
        #expect(store.task(id: b.id) == nil)
        #expect(changes == 4)

        let reopened = makeStore()
        #expect(reopened.tasks == [updated])
    }

    @Test func updateOfUnknownIdIsIgnored() {
        let store = makeStore()
        store.update(PersistFixtures.task())
        #expect(store.tasks.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func duplicateCopiesWithNewIdNameAndTimestamps() throws {
        let store = makeStore()
        let original = PersistFixtures.task(name: "Morning")
        let other = PersistFixtures.task(name: "Other")
        store.add(original)
        store.add(other)

        let copy = try #require(store.duplicate(id: original.id))
        #expect(copy.id != original.id)
        #expect(copy.name == "Morning copy")
        #expect(copy.createdAt == clock.now())
        #expect(copy.updatedAt == clock.now())
        #expect(copy.schedule == original.schedule)
        #expect(copy.action == original.action)
        #expect(store.tasks.map(\.id) == [original.id, copy.id, other.id])
        #expect(makeStore().task(id: copy.id) == copy)

        #expect(store.duplicate(id: UUID()) == nil)
    }

    @Test func sortedTasksOrdersByTimeThenName() {
        let store = makeStore()
        store.add(PersistFixtures.task(name: "zeta", hour: 9))
        store.add(PersistFixtures.task(name: "Beta", hour: 5, minute: 30))
        store.add(PersistFixtures.task(name: "alpha", hour: 5, minute: 30))
        store.add(PersistFixtures.task(name: "Early", hour: 5, minute: 0))
        #expect(store.sortedTasks.map(\.name) == ["Early", "alpha", "Beta", "zeta"])
    }

    @Test func savedFileIsPrettyVersionedJSON() throws {
        let store = makeStore()
        store.add(PersistFixtures.task())
        let json = try String(contentsOf: url, encoding: .utf8)
        #expect(json.contains("\"schemaVersion\" : 1"))
        #expect(json.contains("\n  \"tasks\" : ["))
    }

    @Test func corruptFileIsMovedAsideAndNotOverwritten() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let garbage = Data("{ \"schemaVersion\": 1, \"tasks\": [ { oops".utf8)
        try garbage.write(to: url)

        let store = makeStore()
        #expect(store.tasks.isEmpty)
        #expect(!store.isReadOnly)
        #expect(store.lastError?.contains("moved to tasks.corrupt-20261204T100000Z.json") == true)

        let aside = url.deletingLastPathComponent().appending(path: "tasks.corrupt-20261204T100000Z.json")
        #expect(try Data(contentsOf: aside) == garbage)
        #expect(!FileManager.default.fileExists(atPath: url.path))

        // Starts from defaults and can save again.
        store.add(PersistFixtures.task())
        #expect(makeStore().tasks.count == 1)
    }

    @Test func validJSONWithWrongShapeIsAlsoMovedAside() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{ "schemaVersion": 1, "tasks": [ { "name": "no id" } ] }"#.utf8).write(to: url)
        let store = makeStore()
        #expect(store.tasks.isEmpty)
        #expect(dir.contents == ["Kettle"])
        let names = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        #expect(names == ["tasks.corrupt-20261204T100000Z.json"])
    }

    @Test func newerSchemaVersionIsReadOnly() throws {
        let task = PersistFixtures.task(name: "From the future")
        var object = try #require(
            try JSONSerialization.jsonObject(with: JSONStore.makeEncoder().encode(TasksFile(tasks: [task]))) as? [String: Any])
        object["schemaVersion"] = 99
        object["somethingNew"] = ["a": 1]
        let data = try JSONSerialization.data(withJSONObject: object)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)

        let store = makeStore()
        #expect(store.isReadOnly)
        #expect(store.tasks.map(\.name) == ["From the future"])
        #expect(store.lastError?.contains("newer version") == true)

        store.add(PersistFixtures.task(name: "new"))
        store.update(task)
        store.delete(id: task.id)
        #expect(store.duplicate(id: task.id) == nil)
        #expect(store.tasks.map(\.name) == ["From the future"])
        #expect(try Data(contentsOf: url) == data, "file must be untouched")
    }

    @Test func missingSchemaVersionIsMigratedAndBackedUp() throws {
        let task = PersistFixtures.task()
        let tasksJSON = try JSONStore.makeEncoder().encode([task])
        let legacy = Data(#"{ "tasks": "#.utf8) + tasksJSON + Data(" }".utf8)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try legacy.write(to: url)

        let store = makeStore()
        #expect(!store.isReadOnly)
        #expect(store.tasks == [task])
        let rewritten = try String(contentsOf: url, encoding: .utf8)
        #expect(rewritten.contains("\"schemaVersion\" : 1"))
        let backup = url.deletingLastPathComponent().appending(path: "tasks.schema-0.backup.json")
        #expect(try Data(contentsOf: backup) == legacy)
    }

    @Test func outOfRangeValuesAreClampedOnLoad() throws {
        var task = PersistFixtures.task()
        task.timeoutSeconds = 1
        task.retryCount = 50
        task.retryDelaySeconds = -3
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONStore.write(TasksFile(tasks: [task]), to: url)

        let loaded = try #require(makeStore().tasks.first)
        #expect(loaded.timeoutSeconds == 5)
        #expect(loaded.retryCount == 10)
        #expect(loaded.retryDelaySeconds == 0)
    }

    @Test func loadRereadsDiskAndNotifies() throws {
        let store = makeStore()
        let other = makeStore()
        other.add(PersistFixtures.task(name: "written elsewhere"))
        var notified = false
        store.onTasksChanged = { notified = true }
        store.load()
        #expect(store.tasks.map(\.name) == ["written elsewhere"])
        #expect(notified)
    }

    @Test func addContentsOfSavesAll() {
        let store = makeStore()
        store.add(contentsOf: [PersistFixtures.task(name: "1"), PersistFixtures.task(name: "2")])
        #expect(makeStore().tasks.map(\.name) == ["1", "2"])
    }
}
