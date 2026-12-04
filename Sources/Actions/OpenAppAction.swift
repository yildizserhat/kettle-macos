import Foundation

/// Launches an application bundle via `NSWorkspace.openApplication(at:configuration:)`.
/// If it's already running it's activated (brought to the front).
struct OpenAppAction: TaskActionRunner {
    var workspace: any WorkspaceOpening
    var homeDirectory: String = NSHomeDirectory()
    var fileExists: @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }

    func run(_ task: ScheduledTask, timeout: TimeInterval) async -> ActionOutcome {
        guard case .openApp(let config) = task.action else { return .failure("Not an Open application task") }
        let path = ExecPaths.expandingTilde(config.appPath.trimmingCharacters(in: .whitespaces), home: homeDirectory)
        guard !path.isEmpty else { return .failure("No application chosen") }
        guard fileExists(path) else { return .failure("Application not found at \(path)") }
        do {
            try await workspace.openApplication(at: URL(fileURLWithPath: path, isDirectory: true))
            return .success()
        } catch {
            return .failure("Couldn't open \(config.appName): \(error.localizedDescription)")
        }
    }
}
