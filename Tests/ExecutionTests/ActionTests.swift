import Foundation
import Testing
@testable import AppCore

@Suite("Actions")
struct ActionTests {
    static let env = ["PATH": "/captured/bin:/usr/bin", "HOME": ExecFixtures.home]

    static func claudeAction(runner: ExecRecordingRunner, executables: Set<String> = ["/captured/bin/claude"],
                             override: String? = nil) -> ClaudeAction {
        ClaudeAction(
            runner: runner,
            environment: FixedShellEnvironment(values: env),
            locator: ClaudeLocator(homeDirectory: ExecFixtures.home, runner: runner, isExecutable: { executables.contains($0) }),
            claudePathOverride: { override }
        )
    }

    // MARK: Claude

    @Test func claudePassesPromptAsSingleArgvElement() async throws {
        let runner = ExecRecordingRunner()
        let config = ClaudeActionConfig(prompt: "\"; rm -rf ~", extraArguments: ["--model", "sonnet; echo pwned"],
                                        workingDirectory: "~/proj")
        let outcome = await Self.claudeAction(runner: runner).run(ExecFixtures.task(.claude(config)), timeout: 42)
        #expect(outcome.result == .success)

        let request = try #require(await runner.requests.first)
        #expect(request.executable.path == "/captured/bin/claude")
        #expect(request.arguments == ["-p", "\"; rm -rf ~", "--model", "sonnet; echo pwned"])
        #expect(request.environment == Self.env)
        #expect(request.workingDirectory?.path == "/Users/tester/proj")
        #expect(request.timeout == 42)
    }

    @Test func claudeDefaultsToHomeDirectoryAndUsesOverride() async throws {
        let runner = ExecRecordingRunner()
        let action = Self.claudeAction(runner: runner, executables: ["/captured/bin/claude", "/my/claude"], override: "/my/claude")
        _ = await action.run(ExecFixtures.task(.claude(ClaudeActionConfig())), timeout: 10)
        let request = try #require(await runner.requests.first)
        #expect(request.executable.path == "/my/claude")
        #expect(request.arguments == ["-p", "hi"])
        #expect(request.workingDirectory?.path == ExecFixtures.home)
    }

    @Test func claudeNotFoundFailsWithoutRunning() async {
        let runner = ExecRecordingRunner()
        let outcome = await Self.claudeAction(runner: runner, executables: []).run(ExecFixtures.task(.claude(ClaudeActionConfig())), timeout: 10)
        #expect(outcome.result == .failure)
        #expect(outcome.errorMessage?.contains("not found") == true)
        #expect(await runner.requests.isEmpty)
    }

    // MARK: Outcome mapping

    @Test func nonZeroExitIsFailureWithMessage() async {
        let runner = ExecRecordingRunner { _ in ProcessResult(exitCode: 7, stdout: "", stderr: "bad thing\n", timedOut: false, duration: 1) }
        let outcome = await Self.claudeAction(runner: runner).run(ExecFixtures.task(.claude(ClaudeActionConfig())), timeout: 10)
        #expect(outcome == ActionOutcome(result: .failure, exitCode: 7, stdout: nil, stderr: "bad thing\n", errorMessage: "Exited with code 7"))
    }

    @Test func timeoutWinsOverExitCode() {
        let outcome = ActionOutcome(processResult: ProcessResult(exitCode: 137, stdout: "partial", stderr: "", timedOut: true, duration: 5), timeout: 5)
        #expect(outcome.result == .timedOut)
        #expect(outcome.exitCode == nil)
        #expect(outcome.stdout == "partial")
        #expect(outcome.errorMessage == "Timed out after 5s")
    }

    @Test func outputIsTruncatedTo16KB() {
        let big = String(repeating: "x", count: 100_000)
        let outcome = ActionOutcome(processResult: ProcessResult(exitCode: 0, stdout: big, stderr: big, timedOut: false, duration: 1), timeout: 5)
        #expect((outcome.stdout?.utf8.count ?? 0) <= RunRecord.maxOutputBytes)
        #expect((outcome.stderr?.utf8.count ?? 0) <= RunRecord.maxOutputBytes)
        #expect(outcome.stdout?.hasSuffix("[truncated]") == true)
    }

    @Test func processErrorsBecomeFailures() {
        #expect(ActionOutcome(processError: ProcessRunError.cancelled) == .failure("Cancelled"))
        #expect(ActionOutcome(processError: ProcessRunError.launchFailed("no such file")) == .failure("Couldn't start process: no such file"))
    }

    // MARK: Shell

    @Test func shellRunsLoginZshWithCommandAsOneArgument() async throws {
        let runner = ExecRecordingRunner { _ in .execOK(stdout: "ok\n") }
        let action = ShellAction(runner: runner, environment: FixedShellEnvironment(values: Self.env), homeDirectory: ExecFixtures.home)
        let command = "cd ~/x && echo \"$HOME\" | wc -c; ls 'a b'"
        let outcome = await action.run(ExecFixtures.task(.shell(ShellActionConfig(command: command, workingDirectory: "/tmp"))), timeout: 15)
        #expect(outcome == ActionOutcome(result: .success, exitCode: 0, stdout: "ok\n"))
        let request = try #require(await runner.requests.first)
        #expect(request.executable.path == "/bin/zsh")
        #expect(request.arguments == ["-lc", command])
        #expect(request.environment == Self.env)
        #expect(request.workingDirectory?.path == "/tmp")
        #expect(request.timeout == 15)
    }

    /// End to end with the real runner (no fakes): exit codes flow through to the outcome.
    @Test func shellEndToEnd() async {
        let action = ShellAction(runner: ProcessRunner(), environment: FixedShellEnvironment(values: ["PATH": "/usr/bin:/bin"]))
        let ok = await action.run(ExecFixtures.task(.shell(ShellActionConfig(command: "echo hi"))), timeout: 20)
        #expect(ok.result == .success)
        #expect(ok.stdout?.hasSuffix("hi\n") == true)  // -l sources ~/.zprofile, which may print a banner
        let failed = await action.run(ExecFixtures.task(.shell(ShellActionConfig(command: "exit 4"))), timeout: 20)
        #expect(failed.result == .failure)
        #expect(failed.exitCode == 4)
        #expect(failed.errorMessage == "Exited with code 4")
    }

    // MARK: Open URL / app, notify

    @Test func openURL() async {
        let workspace = ExecFakeWorkspace()
        let action = OpenURLAction(workspace: workspace)
        #expect(await action.run(ExecFixtures.task(.openURL(OpenURLActionConfig(url: " https://example.com/a?b=1 "))), timeout: 5) == .success())
        #expect(workspace.openedURLs.all == [URL(string: "https://example.com/a?b=1")!])

        let invalid = await action.run(ExecFixtures.task(.openURL(OpenURLActionConfig(url: "https://"))), timeout: 5)
        #expect(invalid.result == .failure)
        #expect(workspace.openedURLs.all.count == 1)

        var refusing = ExecFakeWorkspace()
        refusing.openResult = false
        let refused = await OpenURLAction(workspace: refusing).run(ExecFixtures.task(.openURL(OpenURLActionConfig(url: "things:///today"))), timeout: 5)
        #expect(refused.result == .failure)
    }

    @Test func openApp() async {
        let workspace = ExecFakeWorkspace()
        let action = OpenAppAction(workspace: workspace, homeDirectory: ExecFixtures.home, fileExists: { $0 == "/Applications/Notes.app" })
        #expect(await action.run(ExecFixtures.task(.openApp(OpenAppActionConfig(appPath: "/Applications/Notes.app"))), timeout: 5) == .success())
        #expect(workspace.openedApps.all.map(\.path) == ["/Applications/Notes.app"])

        let missing = await action.run(ExecFixtures.task(.openApp(OpenAppActionConfig(appPath: "/Applications/Gone.app"))), timeout: 5)
        #expect(missing.errorMessage == "Application not found at /Applications/Gone.app")

        var failing = ExecFakeWorkspace()
        failing.appError = ExecTestError(message: "damaged")
        let failed = await OpenAppAction(workspace: failing, fileExists: { _ in true })
            .run(ExecFixtures.task(.openApp(OpenAppActionConfig(appPath: "/Applications/Notes.app"))), timeout: 5)
        #expect(failed == .failure("Couldn't open Notes: damaged"))
    }

    @Test func notify() async {
        let notifier = ExecFakeNotifier()
        let task = ExecFixtures.task(.notify(NotifyActionConfig(title: "Stand up", body: "Stretch")))
        #expect(await NotifyAction(notifier: notifier).run(task, timeout: 5) == .success())
        #expect(notifier.posts.all == [.init(title: "Stand up", body: "Stretch", userInfo: ["taskId": task.id.uuidString])])

        var failing = ExecFakeNotifier()
        failing.error = ExecTestError(message: "denied")
        #expect(await NotifyAction(notifier: failing).run(task, timeout: 5) == .failure("Couldn't post notification: denied"))
    }

    // MARK: Dispatcher

    @Test func dispatcherRoutesByActionAndUsesTaskTimeout() async throws {
        let runner = ExecRecordingRunner()
        let workspace = ExecFakeWorkspace()
        let notifier = ExecFakeNotifier()
        let dispatcher = ActionDispatcher(
            processRunner: runner, environment: FixedShellEnvironment(values: Self.env), claudePathOverride: { nil },
            workspace: workspace, notifier: notifier, homeDirectory: ExecFixtures.home,
            isExecutable: { $0 == "/captured/bin/claude" }
        )

        #expect(await dispatcher.execute(ExecFixtures.task(.shell(ShellActionConfig(command: "true")), timeout: 33)).result == .success)
        #expect(await dispatcher.execute(ExecFixtures.task(.claude(ClaudeActionConfig()), timeout: 44)).result == .success)
        let requests = await runner.requests
        #expect(requests.map(\.executable.path) == ["/bin/zsh", "/captured/bin/claude"])
        #expect(requests.map(\.timeout) == [33, 44])

        _ = await dispatcher.execute(ExecFixtures.task(.openURL(OpenURLActionConfig(url: "https://example.com"))))
        #expect(workspace.openedURLs.all.count == 1)
        _ = await dispatcher.execute(ExecFixtures.task(.notify(NotifyActionConfig(title: "T", body: "B"))))
        #expect(notifier.posts.all.map(\.title) == ["T"])
        #expect(await runner.requests.count == 2)

        #expect(dispatcher.runner(for: .openApp) is OpenAppAction)
        #expect(dispatcher.runner(for: .claude) is ClaudeAction)
    }
}
