import Foundation
import Testing
@testable import AppCore

@Suite("Rename migration")
struct RenameMigrationTests {
    private func tempBase() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "RenameMigration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func movesOldFolderWhenNewOneIsMissing() throws {
        let base = try tempBase(); defer { try? FileManager.default.removeItem(at: base) }
        let old = base.appending(path: "Warmup"), new = base.appending(path: "Kettle")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("[]".utf8).write(to: old.appending(path: "tasks.json"))

        #expect(AppPaths.adoptPreviousDataFolder(from: old, to: new))
        #expect(FileManager.default.fileExists(atPath: new.appending(path: "tasks.json").path))
        #expect(!FileManager.default.fileExists(atPath: old.path))
    }

    @Test func neverOverwritesAnExistingNewFolder() throws {
        let base = try tempBase(); defer { try? FileManager.default.removeItem(at: base) }
        let old = base.appending(path: "Warmup"), new = base.appending(path: "Kettle")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: new.appending(path: "tasks.json"))

        #expect(!AppPaths.adoptPreviousDataFolder(from: old, to: new))
        #expect(try String(contentsOf: new.appending(path: "tasks.json"), encoding: .utf8) == "new")
        #expect(FileManager.default.fileExists(atPath: old.path))
    }

    @Test func doesNothingWithoutAnOldFolder() throws {
        let base = try tempBase(); defer { try? FileManager.default.removeItem(at: base) }
        #expect(!AppPaths.adoptPreviousDataFolder(from: base.appending(path: "Warmup"), to: base.appending(path: "Kettle")))
    }

    @Test func previousNamePointsAtTheOldFolder() {
        #expect(AppPaths.previousSupportDirectory.lastPathComponent == "Warmup")
        #expect(AppPaths.previousSupportDirectory.deletingLastPathComponent() == AppPaths.supportDirectory.deletingLastPathComponent())
    }
}
