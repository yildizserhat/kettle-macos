import Foundation
import Observation

/// Run history as JSON Lines: one compact JSON object per line in history.jsonl.
///
/// JSON Lines keeps appends cheap (no rewrite of the whole file per run) and makes a damaged line harmless:
/// malformed lines are skipped and logged, never fatal. An `actor` serialises appends and prunes, so the
/// scheduler can record runs from any task without a lock.
///
/// Order: the file is in append order; `loadAll()` returns it reversed ("newest first" = most recently recorded).
actor HistoryStore: HistoryRecording {
    nonisolated let fileURL: URL
    private let onAppend: (@Sendable (RunRecord) -> Void)?
    private let encoder = JSONStore.makeEncoder(pretty: false)
    private let decoder = JSONStore.makeDecoder()

    /// - Parameter onAppend: called (on this actor) after each record was written, e.g. to update the UI model.
    init(fileURL: URL = AppPaths.historyFile, onAppend: (@Sendable (RunRecord) -> Void)? = nil) {
        self.fileURL = fileURL
        self.onAppend = onAppend
    }

    // MARK: HistoryRecording

    /// Appends one line. stdout/stderr/errorMessage are truncated to `RunRecord.maxOutputBytes` defensively.
    /// Write errors are logged (the protocol is non-throwing: history must never break a run).
    func append(_ record: RunRecord) {
        let record = Self.truncated(record)
        do {
            var line = try encoder.encode(record)
            line.append(Self.newline)
            try appendToFile(line)
        } catch {
            Log.persistence.error("Couldn't append to history: \(error.localizedDescription, privacy: .public)")
            return
        }
        onAppend?(record)
    }

    // MARK: Reading

    /// All records, newest first. Malformed lines are skipped (and logged).
    func loadAll() -> [RunRecord] {
        Array(readInFileOrder().reversed())
    }

    // MARK: Pruning

    /// Drops records whose `finishedAt` is older than `maxAgeDays` days before `now`, then keeps only the
    /// newest `maxEntries`. Both limits apply. The file is rewritten atomically only if something was removed
    /// (malformed lines are dropped by a rewrite). Returns the number of records removed.
    ///
    /// The app calls this on launch and every 24 h (see `HistoryModel.startDailyPrune(settings:)`).
    @discardableResult
    func prune(maxAge maxAgeDays: Int, maxEntries: Int, now: Date = Date()) -> Int {
        let all = readInFileOrder()
        let cutoff = now.addingTimeInterval(-TimeInterval(max(0, maxAgeDays)) * 86_400)
        let kept = Array(all.filter { $0.finishedAt >= cutoff }.suffix(max(0, maxEntries)))
        let removed = all.count - kept.count
        guard removed > 0 else { return 0 }
        do {
            var data = Data()
            for record in kept {
                data.append(try encoder.encode(record))
                data.append(Self.newline)
            }
            try JSONStore.writeAtomically(data, to: fileURL)
            Log.persistence.info("Pruned \(removed) history records, kept \(kept.count)")
        } catch {
            Log.persistence.error("Couldn't prune history: \(error.localizedDescription, privacy: .public)")
            return 0
        }
        return removed
    }

    /// Removes every run of one task (its "Clear" button). Returns how many were removed.
    @discardableResult
    func remove(taskId: UUID) -> Int {
        let all = readInFileOrder()
        let kept = all.filter { $0.taskId != taskId }
        guard kept.count < all.count else { return 0 }
        do {
            var data = Data()
            for record in kept {
                data.append(try encoder.encode(record))
                data.append(Self.newline)
            }
            try JSONStore.writeAtomically(data, to: fileURL)
        } catch {
            Log.persistence.error("Couldn't clear history: \(error.localizedDescription, privacy: .public)")
            return 0
        }
        return all.count - kept.count
    }

    // MARK: Private

    private static let newline = UInt8(ascii: "\n")

    private func readInFileOrder() -> [RunRecord] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            Log.persistence.error("Couldn't read history: \(error.localizedDescription, privacy: .public)")
            return []
        }
        var records: [RunRecord] = []
        var malformed = 0
        for line in data.split(separator: Self.newline, omittingEmptySubsequences: true) {
            if line.allSatisfy({ $0 == UInt8(ascii: " ") || $0 == UInt8(ascii: "\r") || $0 == UInt8(ascii: "\t") }) { continue }
            do {
                records.append(try decoder.decode(RunRecord.self, from: Data(line)))
            } catch {
                malformed += 1
            }
        }
        if malformed > 0 {
            Log.persistence.error("Skipped \(malformed) malformed line(s) in \(self.fileURL.lastPathComponent, privacy: .public)")
        }
        return records
    }

    /// Appends at the end of the file via `FileHandle` (no rewrite). If the previous write was cut off before its
    /// newline (crash, full disk), a newline is inserted first so the damaged line stays isolated.
    private func appendToFile(_ line: Data) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: fileURL.path) {
            try JSONStore.createParentDirectory(of: fileURL)
            guard fm.createFile(atPath: fileURL.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: fileURL.path])
            }
        }
        let handle = try FileHandle(forUpdating: fileURL)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        var payload = line
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1) != Data([Self.newline]) {
                payload.insert(Self.newline, at: 0)
            }
            try handle.seekToEnd()
        }
        try handle.write(contentsOf: payload)
    }

    private static func truncated(_ record: RunRecord) -> RunRecord {
        var r = record
        r.stdout = r.stdout?.truncatedUTF8()
        r.stderr = r.stderr?.truncatedUTF8()
        r.errorMessage = r.errorMessage?.truncatedUTF8()
        return r
    }
}

/// Main-actor view of the history for SwiftUI (each task's "Runs" list, popover "today" status).
///
/// Owns the `HistoryStore`; pass `model.store` to the scheduler as its `HistoryRecording`. Records appended
/// through the store show up here automatically (in order, via an `AsyncStream`), so no reload is needed.
/// Call `reload()` once at launch.
@MainActor
@Observable
final class HistoryModel {
    /// Newest first.
    private(set) var records: [RunRecord] = []
    private(set) var hasLoaded = false

    @ObservationIgnored let store: HistoryStore
    @ObservationIgnored private let appendContinuation: AsyncStream<RunRecord>.Continuation
    @ObservationIgnored private var pruneTask: Task<Void, Never>?
    /// Records that arrived while a reload was reading the file, so the reload doesn't drop them.
    @ObservationIgnored private var appendedDuringReload: [RunRecord] = []
    @ObservationIgnored private var reloadsInFlight = 0

    init(fileURL: URL = AppPaths.historyFile) {
        let (stream, continuation) = AsyncStream.makeStream(of: RunRecord.self)
        appendContinuation = continuation
        store = HistoryStore(fileURL: fileURL, onAppend: { continuation.yield($0) })
        // Inherits the main actor from this init. Holds `self` weakly so the model can be released.
        Task { [weak self] in
            for await record in stream {
                self?.didAppend(record)
            }
        }
    }

    deinit {
        appendContinuation.finish()
    }

    /// Re-reads the whole file.
    func reload() async {
        reloadsInFlight += 1
        let loaded = await store.loadAll()
        reloadsInFlight -= 1
        let loadedIDs = Set(loaded.map(\.id))
        let missed = appendedDuringReload.filter { !loadedIDs.contains($0.id) }
        if reloadsInFlight == 0 { appendedDuringReload.removeAll() }
        records = missed.reversed() + loaded
        hasLoaded = true
    }

    func record(id: UUID) -> RunRecord? {
        records.first { $0.id == id }
    }

    /// Records matching both filters (nil = any), newest first.
    func filtered(taskId: UUID?, status: RunStatus?) -> [RunRecord] {
        records.filter { record in
            (taskId == nil || record.taskId == taskId) && (status == nil || record.status == status)
        }
    }

    /// The run that represents "today" for a task in the popover: the newest record whose `scheduledFor` falls
    /// on `now`'s day in `calendar`; otherwise the newest manual run started that day; otherwise nil (pending).
    func latestRecordToday(for taskId: UUID, calendar: Calendar = .current, now: Date = Date()) -> RunRecord? {
        let mine = records.lazy.filter { $0.taskId == taskId }
        if let scheduled = mine.first(where: { $0.scheduledFor.map { calendar.isDate($0, inSameDayAs: now) } ?? false }) {
            return scheduled
        }
        return mine.first { $0.trigger == .manual && calendar.isDate($0.startedAt, inSameDayAs: now) }
    }

    /// Prunes the file (both limits apply) and reloads.
    func prune(maxAge maxAgeDays: Int, maxEntries: Int, now: Date = Date()) async {
        let removed = await store.prune(maxAge: maxAgeDays, maxEntries: maxEntries, now: now)
        if removed > 0 || !hasLoaded { await reload() }
    }

    /// Deletes every run from history. Doesn't affect which slots already ran.
    func clear() async {
        await prune(maxAge: 0, maxEntries: 0, now: .distantFuture)
    }

    /// Deletes one task's runs (the "Clear" button on its page).
    func clear(taskID: UUID) async {
        if await store.remove(taskId: taskID) > 0 { await reload() }
    }

    /// Prunes now and then every 24 h, reading the retention limits from `settings` each time
    /// (on launch and daily). Call once at launch; calling again restarts the timer.
    /// `Task.sleep` runs on the continuous clock, which keeps counting while the Mac sleeps.
    func startDailyPrune(settings: SettingsStore, interval: Duration = .seconds(24 * 60 * 60)) {
        pruneTask?.cancel()
        pruneTask = Task { [weak self, weak settings] in
            while !Task.isCancelled {
                // Re-read every cycle so retention changes apply; no strong refs are held while sleeping.
                guard let limits = settings?.settings, self != nil else { return }
                await self?.prune(maxAge: limits.historyRetentionDays, maxEntries: limits.historyMaxEntries)
                try? await Task.sleep(for: interval)
            }
        }
    }

    func stopDailyPrune() {
        pruneTask?.cancel()
        pruneTask = nil
    }

    private func didAppend(_ record: RunRecord) {
        if reloadsInFlight > 0 { appendedDuringReload.append(record) }
        guard !records.contains(where: { $0.id == record.id }) else { return }
        records.insert(record, at: 0)
    }
}
