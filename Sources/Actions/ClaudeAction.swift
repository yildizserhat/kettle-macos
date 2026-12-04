import Foundation

/// Runs the task's AI CLI (`claude -p …`, `codex exec …`, `gemini -p …`, see `AITool.arguments`) with the captured login-shell environment,
/// in the configured working directory (default: home).
///
/// The prompt and arguments go to `Process` as an argv array, never through a shell, so a prompt like
/// `"; rm -rf ~` is just text that Claude receives.
struct ClaudeAction: TaskActionRunner {
    var runner: any ProcessRunning
    var environment: any ShellEnvironmentProviding
    var locator: ClaudeLocator
    /// Current value of the Claude path setting (read at run time so Settings changes apply immediately).
    var claudePathOverride: @Sendable () async -> String?

    func run(_ task: ScheduledTask, timeout: TimeInterval) async -> ActionOutcome {
        guard case .claude(let config) = task.action else { return .failure("Not an AI prompt task") }
        let env = await environment.environment()
        // The custom path in Settings → General is for the Claude CLI only; other tools are found on PATH.
        let override = config.tool == .claude ? await claudePathOverride() : nil
        guard let claude = locator.resolve(override: override, environment: env, executable: config.tool.executableName) else {
            return .failure(config.tool == .claude
                ? "Claude CLI not found. Set its path in Settings → General."
                : "\(config.tool.displayName) CLI (\(config.tool.executableName)) not found. Install it, then try again.")
        }
        let request = Self.makeRequest(claudePath: claude.path, config: config, environment: env,
                                       homeDirectory: locator.homeDirectory, timeout: timeout)
        Log.actions.info("Running \(config.tool.displayName, privacy: .public) for task \(task.name, privacy: .public) via \(claude.path, privacy: .public)")
        return await ActionOutcome.running(request, with: runner)
    }

    static func makeRequest(
        claudePath: String, config: ClaudeActionConfig, environment: [String: String],
        homeDirectory: String, timeout: TimeInterval
    ) -> ProcessRequest {
        ProcessRequest(
            executable: URL(fileURLWithPath: claudePath),
            arguments: config.tool.arguments(prompt: config.prompt, extra: config.extraArguments),
            environment: environment,
            workingDirectory: ExecPaths.workingDirectory(config.workingDirectory, home: homeDirectory),
            timeout: timeout
        )
    }
}
