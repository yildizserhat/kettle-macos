import Foundation
import Testing
@testable import AppCore

@Suite("ClaudeLocator")
struct ClaudeLocatorTests {
    static func locator(executables: Set<String>, runner: any ProcessRunning = ExecRecordingRunner()) -> ClaudeLocator {
        ClaudeLocator(homeDirectory: ExecFixtures.home, runner: runner, isExecutable: { executables.contains($0) })
    }

    let pathEnv = ["PATH": "/first/bin::~/tilde/bin:/second/bin"]

    @Test func overrideWinsWhenExecutable() {
        let l = Self.locator(executables: ["/custom/claude", "/second/bin/claude", "/opt/homebrew/bin/claude"])
        #expect(l.resolve(override: "/custom/claude", environment: pathEnv) == ClaudeResolution(path: "/custom/claude", source: .override))
    }

    @Test func overrideExpandsTilde() {
        let l = Self.locator(executables: ["/Users/tester/bin/claude"])
        #expect(l.resolve(override: "~/bin/claude", environment: [:]) == ClaudeResolution(path: "/Users/tester/bin/claude", source: .override))
    }

    @Test func nonExecutableOrBlankOverrideFallsThroughToPath() {
        let l = Self.locator(executables: ["/second/bin/claude"])
        let expected = ClaudeResolution(path: "/second/bin/claude", source: .path)
        #expect(l.resolve(override: "/missing/claude", environment: pathEnv) == expected)
        #expect(l.resolve(override: "  ", environment: pathEnv) == expected)
        #expect(l.resolve(override: nil, environment: pathEnv) == expected)
    }

    @Test func pathIsSearchedInOrderAndBeforeKnownLocations() {
        let l = Self.locator(executables: ["/Users/tester/tilde/bin/claude", "/second/bin/claude", "/Users/tester/.local/bin/claude"])
        #expect(l.resolve(override: nil, environment: pathEnv) == ClaudeResolution(path: "/Users/tester/tilde/bin/claude", source: .path))
    }

    @Test func relativePathEntriesAreIgnored() {
        // An empty PATH entry means "current directory" to a shell; we never resolve relative to the cwd.
        let l = Self.locator(executables: ["claude", "./claude", "bin/claude"])
        #expect(l.resolve(override: nil, environment: ["PATH": ":.:bin"]) == nil)
    }

    @Test func knownLocationsInSpecOrder() {
        #expect(Self.locator(executables: []).knownLocations == [
            "/Users/tester/.local/bin/claude", "/Users/tester/.claude/local/claude",
            "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
        ])
        let l = Self.locator(executables: ["/usr/local/bin/claude", "/Users/tester/.claude/local/claude"])
        #expect(l.resolve(override: nil, environment: ["PATH": "/usr/bin:/bin"])
                == ClaudeResolution(path: "/Users/tester/.claude/local/claude", source: .knownLocation))
    }

    @Test func notFound() {
        #expect(Self.locator(executables: []).resolve(override: "/x", environment: pathEnv) == nil)
    }

    @Test func versionRunsDashDashVersionWithShortTimeout() async {
        let runner = ExecRecordingRunner { _ in .execOK(stdout: "\n2.1.0 (Claude Code)\n") }
        let l = Self.locator(executables: [], runner: runner)
        #expect(await l.version(at: "/opt/claude", environment: ["PATH": "/p"]) == "2.1.0 (Claude Code)")
        let request = await runner.requests.first
        #expect(request?.executable.path == "/opt/claude")
        #expect(request?.arguments == ["--version"])
        #expect(request?.timeout == 5)
        #expect(request?.environment == ["PATH": "/p"])
    }

    @Test func versionIsNilOnFailure() async {
        let failing = Self.locator(executables: [], runner: ExecRecordingRunner { _ in
            ProcessResult(exitCode: 1, stdout: "x", stderr: "", timedOut: false, duration: 0)
        })
        #expect(await failing.version(at: "/opt/claude") == nil)
        let throwing = Self.locator(executables: [], runner: ExecRecordingRunner { _ in throw ProcessRunError.launchFailed("x") })
        #expect(await throwing.version(at: "/opt/claude") == nil)
    }

    @Test func testPromptRunsClaudeActionRequest() async {
        let runner = ExecRecordingRunner { _ in .execOK(stdout: "Hello!") }
        let l = Self.locator(executables: [], runner: runner)
        let outcome = await l.testPrompt(claudePath: "/opt/claude", environment: ["PATH": "/p"], timeout: 30)
        #expect(outcome == ActionOutcome(result: .success, exitCode: 0, stdout: "Hello!"))
        #expect(await runner.requests.first?.arguments == ["-p", "hi"])
    }
}
