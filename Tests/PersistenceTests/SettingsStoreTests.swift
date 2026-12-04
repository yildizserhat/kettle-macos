import Foundation
import Testing
@testable import AppCore

@MainActor
@Suite("SettingsStore")
struct SettingsStoreTests {
    let dir = PersistTempDir()
    var url: URL { dir.file("settings.json") }

    func write(_ json: String) throws { try Data(json.utf8).write(to: url) }

    @Test func defaultsWhenMissing() {
        let store = SettingsStore(fileURL: url)
        #expect(store.settings == AppSettings())
        #expect(store.lastError == nil)
        #expect(!FileManager.default.fileExists(atPath: url.path), "no file until something changes")
    }

    @Test func changesAreSavedAndReloaded() {
        let store = SettingsStore(fileURL: url)
        var calls: [(AppSettings, AppSettings)] = []
        store.onSettingsChanged = { calls.append(($0, $1)) }

        store.settings.isPaused = true
        store.update { $0.graceWindowMinutes = 20; $0.claudePathOverride = "/opt/claude" }
        store.settings.isPaused = true // no-op: unchanged

        #expect(calls.count == 2)
        #expect(calls.first?.0.isPaused == false)
        #expect(calls.first?.1.isPaused == true)

        let reopened = SettingsStore(fileURL: url)
        #expect(reopened.settings.isPaused)
        #expect(reopened.settings.graceWindowMinutes == 20)
        #expect(reopened.settings.claudePathOverride == "/opt/claude")
    }

    @Test func unknownAndMissingKeysAreTolerated() throws {
        try write(#"{ "isPaused": true, "someFutureKey": [1, 2, 3], "wakeLeadMinutes": 5 }"#)
        let store = SettingsStore(fileURL: url)
        var expected = AppSettings()
        expected.isPaused = true
        expected.wakeLeadMinutes = 5
        #expect(store.settings == expected)
        #expect(store.lastError == nil)
    }

    @Test func valuesAreClampedOnLoad() throws {
        try write(#"{ "graceWindowMinutes": -5, "wakeLeadMinutes": 999, "historyRetentionDays": 0, "historyMaxEntries": 1000000 }"#)
        let s = SettingsStore(fileURL: url).settings
        #expect(s.graceWindowMinutes == AppSettings.Limits.graceWindowMinutes.lowerBound)
        #expect(s.wakeLeadMinutes == AppSettings.Limits.wakeLeadMinutes.upperBound)
        #expect(s.historyRetentionDays == AppSettings.Limits.historyRetentionDays.lowerBound)
        #expect(s.historyMaxEntries == AppSettings.Limits.historyMaxEntries.upperBound)
    }

    @Test func valuesAreClampedOnUpdate() {
        let store = SettingsStore(fileURL: url)
        store.settings.graceWindowMinutes = 10_000
        store.update { $0.historyMaxEntries = 1 }
        #expect(store.settings.graceWindowMinutes == 240)
        #expect(store.settings.historyMaxEntries == 50)
        #expect(SettingsStore(fileURL: url).settings.graceWindowMinutes == 240)
    }

    @Test func corruptFileIsMovedAsideAndDefaultsUsed() throws {
        try write(#"{ "isPaused": "yes please" }"#)
        let store = SettingsStore(fileURL: url)
        #expect(store.settings == AppSettings())
        #expect(store.lastError != nil)
        let names = dir.contents
        #expect(names.count == 1)
        #expect(names.first?.hasPrefix("settings.corrupt-") == true)
        #expect(names.first?.hasSuffix(".json") == true)
    }

    @Test func savedFileIsPrettySortedJSON() throws {
        let store = SettingsStore(fileURL: url)
        store.settings.isPaused = true
        let json = try String(contentsOf: url, encoding: .utf8)
        #expect(json.contains("\"isPaused\" : true"))
        let keys = json.split(separator: "\n").compactMap { line -> String? in
            guard let start = line.firstIndex(of: "\"") else { return nil }
            return String(line[start...].dropFirst().prefix { $0 != "\"" })
        }
        #expect(keys == keys.sorted())
    }
}
