import Foundation

/// Executes one attempt of a task by picking the runner for `task.action` (the scheduler's `ActionExecuting`).
/// The timeout comes from `task.timeoutSeconds`.
struct ActionDispatcher: ActionExecuting {
    let claude: ClaudeAction
    let shell: ShellAction
    let openURL: OpenURLAction
    let openApp: OpenAppAction
    let notify: NotifyAction

    /// - Parameters:
    ///   - claudePathOverride: reads the current Claude path setting (nil/blank = auto-detect).
    ///   - isExecutable: override only in tests (Claude lookup).
    init(
        processRunner: any ProcessRunning = ProcessRunner(),
        environment: any ShellEnvironmentProviding,
        claudePathOverride: @escaping @Sendable () async -> String?,
        workspace: any WorkspaceOpening = SystemWorkspace(),
        notifier: any NotificationPosting,
        homeDirectory: String = NSHomeDirectory(),
        isExecutable: @escaping @Sendable (String) -> Bool = { ExecPaths.isExecutableFile($0) }
    ) {
        let locator = ClaudeLocator(homeDirectory: homeDirectory, runner: processRunner, isExecutable: isExecutable)
        claude = ClaudeAction(runner: processRunner, environment: environment, locator: locator,
                              claudePathOverride: claudePathOverride)
        shell = ShellAction(runner: processRunner, environment: environment, homeDirectory: homeDirectory)
        openURL = OpenURLAction(workspace: workspace)
        openApp = OpenAppAction(workspace: workspace, homeDirectory: homeDirectory)
        notify = NotifyAction(notifier: notifier)
    }

    func runner(for kind: TaskActionKind) -> any TaskActionRunner {
        switch kind {
        case .claude: claude
        case .shell: shell
        case .openURL: openURL
        case .openApp: openApp
        case .notify: notify
        }
    }

    func execute(_ task: ScheduledTask) async -> ActionOutcome {
        let outcome = await runner(for: task.action.kind).run(task, timeout: TimeInterval(task.timeoutSeconds))
        Log.actions.info("Task \(task.name, privacy: .public) attempt finished: \(String(describing: outcome.result), privacy: .public)")
        return outcome
    }
}
