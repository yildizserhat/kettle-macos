import Foundation
import Observation

/// The user's tasks, persisted to tasks.json. Main-actor isolated: it's read by SwiftUI and the
/// (main-actor) scheduler, and every mutation is saved synchronously (the file is tiny).
///
/// Loading:
/// - missing file → empty list (the file is created on the first mutation);
/// - unreadable/undecodable file → moved aside to `tasks.corrupt-<timestamp>.json`, empty list, `lastError` set;
/// - `schemaVersion` newer than this build understands → **read-only**: tasks are shown if they still decode,
///   but nothing is ever written, so an older build can't clobber data written by a newer one;
/// - `schemaVersion` older (or missing) → migrated, the original backed up, and the file rewritten.
///
/// Mutations are ignored (and logged) while `isReadOnly` is true; the UI should disable editing then.
@MainActor
@Observable
final class TaskStore {
    /// Tasks in storage order (insertion order). Use `sortedTasks` for display.
    private(set) var tasks: [ScheduledTask] = []

    /// True when the file on disk must not be written (newer schema, or a corrupt file couldn't be moved aside).
    private(set) var isReadOnly = false

    /// A user-facing description of the last load/save problem (nil = all good).
    private(set) var lastError: String?

    /// Called after every change to `tasks` (mutations and `load()`), e.g. for the scheduler to reschedule.
    @ObservationIgnored var onTasksChanged: (@MainActor () -> Void)?

    @ObservationIgnored let fileURL: URL
    @ObservationIgnored private let clock: any DateProviding

    /// Loads the file immediately, so a mutation can never overwrite tasks that weren't read yet.
    init(fileURL: URL = AppPaths.tasksFile, clock: any DateProviding = SystemDateProvider()) {
        self.fileURL = fileURL
        self.clock = clock
        readFromDisk()
    }

    // MARK: Queries

    /// Sorted by time of day, then name (case-insensitive), then id for a stable order.
    var sortedTasks: [ScheduledTask] {
        tasks.sorted { a, b in
            if a.schedule.time != b.schedule.time { return a.schedule.time < b.schedule.time }
            switch a.name.localizedCaseInsensitiveCompare(b.name) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return a.id.uuidString < b.id.uuidString
            }
        }
    }

    func task(id: UUID) -> ScheduledTask? {
        tasks.first { $0.id == id }
    }

    // MARK: Mutations

    /// Adds a task as-is (its `createdAt`/`updatedAt` are kept). Replaces an existing task with the same id.
    func add(_ task: ScheduledTask) {
        guard checkWritable("add") else { return }
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index] = task
        } else {
            tasks.append(task)
        }
        didMutate()
    }

    /// Adds several tasks with one save.
    func add(contentsOf newTasks: [ScheduledTask]) {
        guard checkWritable("add"), !newTasks.isEmpty else { return }
        for task in newTasks {
            if let index = tasks.firstIndex(where: { $0.id == task.id }) {
                tasks[index] = task
            } else {
                tasks.append(task)
            }
        }
        didMutate()
    }

    /// Replaces the task with the same id and bumps `updatedAt`. Unknown ids are ignored (logged).
    func update(_ task: ScheduledTask) {
        guard checkWritable("update") else { return }
        guard let index = tasks.firstIndex(where: { $0.id == task.id }) else {
            Log.persistence.error("update: no task with id \(task.id.uuidString, privacy: .public)")
            return
        }
        var updated = task
        updated.createdAt = tasks[index].createdAt
        updated.updatedAt = clock.now()
        tasks[index] = updated
        didMutate()
    }

    func delete(id: UUID) {
        guard checkWritable("delete") else { return }
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks.remove(at: index)
        didMutate()
    }

    /// Copies a task: new id, name "<name> copy", both timestamps = now. Inserted right after the original.
    /// Returns nil if the id is unknown or the store is read-only.
    @discardableResult
    func duplicate(id: UUID) -> ScheduledTask? {
        guard checkWritable("duplicate") else { return nil }
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return nil }
        let now = clock.now()
        var copy = tasks[index]
        copy.id = UUID()
        copy.name = "\(copy.name) copy"
        copy.createdAt = now
        copy.updatedAt = now
        tasks.insert(copy, at: index + 1)
        didMutate()
        return copy
    }

    // MARK: Loading

    /// Re-reads tasks.json (discarding in-memory state) and notifies `onTasksChanged`.
    func load() {
        readFromDisk()
        onTasksChanged?()
    }

    private func readFromDisk() {
        isReadOnly = false
        lastError = nil
        tasks = []

        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }

        let data: Data
        let version: Int
        do {
            data = try Data(contentsOf: fileURL)
            version = try JSONStore.makeDecoder().decode(SchemaProbe.self, from: data).schemaVersion ?? 0
        } catch {
            handleCorrupt(error)
            return
        }

        let current = TasksFile.currentSchemaVersion
        if version > current {
            // Written by a newer build. Show what we can, never write.
            isReadOnly = true
            tasks = (try? JSONStore.makeDecoder().decode(TasksPayload.self, from: data).tasks) ?? []
            lastError = "\(fileURL.lastPathComponent) was saved by a newer version of \(AppInfo.name) "
                + "(schema \(version); this version understands \(current)). Editing is disabled so it isn't overwritten."
            Log.persistence.error("tasks.json schemaVersion \(version) > \(current): read-only mode")
            return
        }

        do {
            let file = try Self.migrate(data, from: version)
            tasks = file.tasks.map { $0.clampedToLimits() }
        } catch {
            handleCorrupt(error)
            return
        }

        if version < current {
            Log.persistence.info("Migrating tasks.json from schema \(version) to \(current)")
            backUpBeforeMigration(fromVersion: version)
            save()
        }
    }

    /// Migrates raw file data at `version` to the current `TasksFile`.
    ///
    /// Version 1 is the first schema, and files without a `schemaVersion` (0) have the same shape, so this is
    /// currently the identity. Future changes go here as sequential steps (v1→v2, v2→v3, …), e.g. by
    /// transforming the `JSONSerialization` object before the final typed decode.
    static func migrate(_ data: Data, from version: Int) throws -> TasksFile {
        let payload = try JSONStore.makeDecoder().decode(TasksPayload.self, from: data)
        return TasksFile(schemaVersion: TasksFile.currentSchemaVersion, tasks: payload.tasks)
    }

    private func handleCorrupt(_ error: any Error) {
        let movedTo = JSONStore.quarantine(fileURL, error: error, now: clock.now())
        if let movedTo {
            lastError = "\(fileURL.lastPathComponent) couldn't be read and was moved to \(movedTo.lastPathComponent). "
                + "Starting with no tasks."
        } else {
            isReadOnly = true
            lastError = "\(fileURL.lastPathComponent) couldn't be read or moved aside. Editing is disabled so it isn't overwritten."
        }
    }

    /// Keeps a copy of the pre-migration file next to it (`tasks.schema-0.backup.json`).
    private func backUpBeforeMigration(fromVersion version: Int) {
        let backup = fileURL.deletingLastPathComponent()
            .appending(path: "\(fileURL.deletingPathExtension().lastPathComponent).schema-\(version).backup.json")
        do {
            if FileManager.default.fileExists(atPath: backup.path) {
                try FileManager.default.removeItem(at: backup)
            }
            try FileManager.default.copyItem(at: fileURL, to: backup)
        } catch {
            Log.persistence.error("Couldn't back up tasks.json before migrating: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Saving

    private func didMutate() {
        save()
        onTasksChanged?()
    }

    private func save() {
        do {
            try JSONStore.write(TasksFile(tasks: tasks), to: fileURL)
            lastError = nil
        } catch {
            lastError = "Couldn't save \(fileURL.lastPathComponent): \(error.localizedDescription)"
            Log.persistence.error("Saving tasks.json failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func checkWritable(_ operation: String) -> Bool {
        if isReadOnly {
            Log.persistence.error("Ignored \(operation, privacy: .public): tasks.json is read-only")
        }
        return !isReadOnly
    }

    // MARK: Decoding helpers

    /// Reads only the version, so a newer/older layout can be detected before decoding the tasks.
    private struct SchemaProbe: Decodable {
        var schemaVersion: Int?
    }

    private struct TasksPayload: Decodable {
        var tasks: [ScheduledTask]
    }
}

private extension ScheduledTask {
    /// Applies `ScheduledTask.Limits` (spec: "enforced by the editor and on load") to hand-edited files.
    func clampedToLimits() -> ScheduledTask {
        var task = self
        task.timeoutSeconds = task.timeoutSeconds.limited(to: Limits.timeoutSeconds)
        task.retryCount = task.retryCount.limited(to: Limits.retryCount)
        task.retryDelaySeconds = task.retryDelaySeconds.limited(to: Limits.retryDelaySeconds)
        return task
    }
}

fileprivate extension Comparable {
    func limited(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
