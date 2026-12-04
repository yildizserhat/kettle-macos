import Foundation

/// One schedule slot of one task: "task X's 05:30 run on 2026-03-29".
///
/// `scheduledFor` is normalised to whole seconds since 1970 so equality survives a JSON round trip
/// (slots are minute-aligned anyway).
struct SlotKey: Hashable, Codable, Sendable {
    let taskId: UUID
    let scheduledFor: Date

    init(taskId: UUID, scheduledFor: Date) {
        self.taskId = taskId
        self.scheduledFor = Date(timeIntervalSince1970: scheduledFor.timeIntervalSince1970.rounded(.down))
    }

    private enum CodingKeys: String, CodingKey { case taskId, scheduledFor }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(taskId: try c.decode(UUID.self, forKey: .taskId),
                  scheduledFor: try c.decode(Date.self, forKey: .scheduledFor))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(taskId, forKey: .taskId)
        try c.encode(scheduledFor, forKey: .scheduledFor)
    }
}

/// Remembers which schedule slots were already handled (run, skipped or ignored) so a slot never runs twice,
/// including across app restarts ("No double runs"). Also persists `lastEvaluatedAt`, the scheduler's
/// heartbeat, which bounds how far back the next evaluation looks for missed slots (see `MissedRunPolicy`).
///
/// Persisted as small JSON at `fileURL` (production: `AppPaths.slotsFile`), written atomically (temp file +
/// rename, so a crash mid-write never leaves a half-written file). Entries older than `retention` are pruned.
///
/// `@MainActor` because its only client, `Scheduler`, is main-actor isolated; the file is a few KB, so the
/// synchronous write is negligible and keeps "mark handled *before* the run starts" trivially ordered.
@MainActor
final class SlotTracker {
    nonisolated static let defaultRetention: TimeInterval = 7 * 24 * 3600

    let fileURL: URL
    let retention: TimeInterval
    private(set) var lastEvaluatedAt: Date?
    private var handled: Set<SlotKey> = []

    private struct FileContents: Codable {
        var schemaVersion = 1
        var lastEvaluatedAt: Date?
        var handled: [SlotKey]
    }

    init(fileURL: URL, retention: TimeInterval = SlotTracker.defaultRetention) {
        self.fileURL = fileURL
        self.retention = retention
        load()
    }

    var handledCount: Int { handled.count }

    func hasHandled(_ slot: SlotKey) -> Bool {
        handled.contains(slot)
    }

    /// Marks one slot handled and persists immediately. Call when a run STARTS (before execution),
    /// so a crash during the run can't cause a re-run after relaunch.
    func markHandled(_ slot: SlotKey) {
        record(handled: [slot], evaluatedAt: nil)
    }

    /// Marks slots handled and/or advances the heartbeat with a single atomic write.
    func record(handled slots: some Sequence<SlotKey>, evaluatedAt: Date?) {
        handled.formUnion(slots)
        if let evaluatedAt { lastEvaluatedAt = evaluatedAt }
        save()
    }

    /// Drops entries whose slot is older than `retention` before `now`. Persists only if something changed.
    func prune(now: Date) {
        let cutoff = now.addingTimeInterval(-retention)
        let before = handled.count
        handled = handled.filter { $0.scheduledFor >= cutoff }
        if handled.count != before { save() }
    }

    // MARK: Persistence

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let contents = try decoder.decode(FileContents.self, from: data)
            handled = Set(contents.handled)
            lastEvaluatedAt = contents.lastEvaluatedAt
        } catch {
            // Start empty rather than refusing to schedule. Worst case: a slot inside the grace window re-runs.
            Log.persistence.error("Couldn't read slots file, starting empty: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func save() {
        let contents = FileContents(
            lastEvaluatedAt: lastEvaluatedAt,
            handled: handled.sorted { ($0.scheduledFor, $0.taskId.uuidString) < ($1.scheduledFor, $1.taskId.uuidString) }
        )
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.makeEncoder().encode(contents).write(to: fileURL, options: .atomic)
        } catch {
            Log.persistence.error("Couldn't write slots file: \(error.localizedDescription, privacy: .public)")
        }
    }
}
