import AppKit

/// The bits of `NSWorkspace` the actions use, behind a protocol so tests can use a fake.
protocol WorkspaceOpening: Sendable {
    /// Opens a URL in its default app. Returns false if no app could open it.
    func open(_ url: URL) async -> Bool
    /// Launches (or activates) the `.app` bundle at `url`.
    func openApplication(at url: URL) async throws
}

/// `NSWorkspace` is AppKit's API for "open this file/URL/app like Finder would". It's main-thread UI API, so
/// calls hop to the main actor.
struct SystemWorkspace: WorkspaceOpening {
    func open(_ url: URL) async -> Bool {
        await MainActor.run { NSWorkspace.shared.open(url) }
    }

    @MainActor
    func openApplication(at url: URL) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}

/// Opens a URL with `NSWorkspace.open`. Any scheme the system knows works (https, mailto, app URLs).
struct OpenURLAction: TaskActionRunner {
    var workspace: any WorkspaceOpening

    func run(_ task: ScheduledTask, timeout: TimeInterval) async -> ActionOutcome {
        guard case .openURL(let config) = task.action else { return .failure("Not an Open URL task") }
        let text = config.url.trimmingCharacters(in: .whitespaces)
        guard ScheduledTask.isValidURL(text), let url = URL(string: text) else {
            return .failure("Invalid URL: \(text)")
        }
        return await workspace.open(url) ? .success() : .failure("No application could open \(text)")
    }
}
