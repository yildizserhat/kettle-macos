import Foundation
import Observation

/// App settings, persisted to settings.json. Main-actor isolated (read by SwiftUI and the scheduler).
///
/// `settings` is a read/write property so SwiftUI can bind to it directly
/// (`@Bindable var store; Stepper(value: $store.settings.graceWindowMinutes)`). Every assignment is clamped to
/// `AppSettings.Limits` and saved if anything changed. `update { $0.isPaused = true }` does the same in one step.
///
/// A missing file means defaults (the file is created on the first change). An unreadable file is moved aside
/// to `settings.corrupt-<timestamp>.json` and defaults are used. Unknown keys are ignored and missing keys take
/// their defaults (see `AppSettings.init(from:)`).
@MainActor
@Observable
final class SettingsStore {
    private var stored: AppSettings

    /// A user-facing description of the last load/save problem (nil = all good).
    private(set) var lastError: String?

    /// Called after every effective change with the old and new values (e.g. the scheduler reacting to pause).
    @ObservationIgnored var onSettingsChanged: (@MainActor (_ old: AppSettings, _ new: AppSettings) -> Void)?

    @ObservationIgnored let fileURL: URL
    /// False if a corrupt file couldn't be moved aside: then we never write, to avoid destroying it.
    @ObservationIgnored private var canWrite = true

    init(fileURL: URL = AppPaths.settingsFile) {
        self.fileURL = fileURL
        self.stored = AppSettings()
        readFromDisk()
    }

    var settings: AppSettings {
        get { stored }
        set { apply(newValue) }
    }

    /// Mutates the settings in place, then clamps and saves once.
    func update(_ mutate: (inout AppSettings) -> Void) {
        var copy = stored
        mutate(&copy)
        apply(copy)
    }

    /// Re-reads settings.json.
    func load() {
        let old = stored
        readFromDisk()
        if old != stored { onSettingsChanged?(old, stored) }
    }

    /// Clamps every bounded value to `AppSettings.Limits`.
    static func clamped(_ settings: AppSettings) -> AppSettings {
        typealias L = AppSettings.Limits
        var s = settings
        s.graceWindowMinutes = min(max(s.graceWindowMinutes, L.graceWindowMinutes.lowerBound), L.graceWindowMinutes.upperBound)
        s.wakeLeadMinutes = min(max(s.wakeLeadMinutes, L.wakeLeadMinutes.lowerBound), L.wakeLeadMinutes.upperBound)
        s.historyRetentionDays = min(max(s.historyRetentionDays, L.historyRetentionDays.lowerBound), L.historyRetentionDays.upperBound)
        s.historyMaxEntries = min(max(s.historyMaxEntries, L.historyMaxEntries.lowerBound), L.historyMaxEntries.upperBound)
        return s
    }

    // MARK: Private

    private func apply(_ newValue: AppSettings) {
        let clamped = Self.clamped(newValue)
        let old = stored
        guard clamped != old else { return }
        stored = clamped
        save()
        onSettingsChanged?(old, clamped)
    }

    private func readFromDisk() {
        lastError = nil
        canWrite = true
        switch JSONStore.load(AppSettings.self, from: fileURL) {
        case .missing:
            stored = AppSettings()
        case .loaded(let value):
            // Clamped in memory only; the file is rewritten on the next change.
            stored = Self.clamped(value)
        case .corrupt(let movedTo, _):
            stored = AppSettings()
            if let movedTo {
                lastError = "\(fileURL.lastPathComponent) couldn't be read and was moved to \(movedTo.lastPathComponent). "
                    + "Using default settings."
            } else {
                canWrite = false
                lastError = "\(fileURL.lastPathComponent) couldn't be read or moved aside. Changes won't be saved."
            }
        }
    }

    private func save() {
        guard canWrite else {
            Log.persistence.error("Not saving settings.json: the unreadable original couldn't be moved aside")
            return
        }
        do {
            try JSONStore.write(stored, to: fileURL)
            lastError = nil
        } catch {
            lastError = "Couldn't save \(fileURL.lastPathComponent): \(error.localizedDescription)"
            Log.persistence.error("Saving settings.json failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
