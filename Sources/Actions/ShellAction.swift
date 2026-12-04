import Foundation

/// Runs `/bin/zsh -lc <command>` with the captured login-shell environment.
///
/// The command is ONE argv element: zsh parses it, which is the point of a shell action, but our code never
/// splices it into another shell string. `-l` makes it a login shell (sources `.zprofile`), not interactive.
struct ShellAction: TaskActionRunner {
    static let shellPath = "/bin/zsh"

    var runner: any ProcessRunning
    var environment: any ShellEnvironmentProviding
    var homeDirectory: String = NSHomeDirectory()

    func run(_ task: ScheduledTask, timeout: TimeInterval) async -> ActionOutcome {
        guard case .shell(let config) = task.action else { return .failure("Not a shell task") }
        let request = Self.makeRequest(config: config, environment: await environment.environment(),
                                       homeDirectory: homeDirectory, timeout: timeout)
        Log.actions.info("Running shell command for task \(task.name, privacy: .public)")
        return await ActionOutcome.running(request, with: runner)
    }

    static func makeRequest(
        config: ShellActionConfig, environment: [String: String], homeDirectory: String, timeout: TimeInterval
    ) -> ProcessRequest {
        ProcessRequest(
            executable: URL(fileURLWithPath: shellPath),
            arguments: ["-lc", config.command],
            environment: environment,
            workingDirectory: ExecPaths.workingDirectory(config.workingDirectory, home: homeDirectory),
            timeout: timeout
        )
    }
}
