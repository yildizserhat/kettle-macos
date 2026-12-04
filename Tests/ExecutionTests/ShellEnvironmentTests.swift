import Foundation
import Testing
@testable import AppCore

@Suite("ShellEnvironment")
struct ShellEnvironmentTests {
    struct FixedDate: DateProviding { var date = Date(timeIntervalSince1970: 1_000); func now() -> Date { date } }

    /// Extracts the markers from the request's `-c` script, so fakes can answer like the real shell.
    static func markers(of request: ProcessRequest) -> (begin: String, end: String) {
        let script = request.arguments.last ?? ""
        let found = script.split(separator: "'").map(String.init).filter { $0.hasPrefix("__APP_ENV_") }
        return (found[0], found[1])
    }

    @Test func parsesEnvIgnoringJunkAroundMarkers() {
        let output = "Welcome to zsh!\nlast login: today\n__B__PATH=/a:/b\0HOME=/Users/x\0MULTI=line1\nline2\0EQ=a=b=c\0__E__logout junk\n"
        let env = ShellEnvironment.parseCapturedOutput(output, beginMarker: "__B__", endMarker: "__E__")
        #expect(env == ["PATH": "/a:/b", "HOME": "/Users/x", "MULTI": "line1\nline2", "EQ": "a=b=c"])
    }

    @Test func parseReturnsNilWithoutMarkers() {
        #expect(ShellEnvironment.parseCapturedOutput("PATH=/a\0", beginMarker: "__B__", endMarker: "__E__") == nil)
        #expect(ShellEnvironment.parseCapturedOutput("__B__PATH=/a\0", beginMarker: "__B__", endMarker: "__E__") == nil)
        #expect(ShellEnvironment.parseCapturedOutput("__B____E__", beginMarker: "__B__", endMarker: "__E__") == nil)
    }

    @Test func parseSkipsMalformedEntries() {
        let env = ShellEnvironment.parseCapturedOutput("__B__=nokey\0novalue\0A=\0B=1\0__E__", beginMarker: "__B__", endMarker: "__E__")
        #expect(env == ["A": "", "B": "1"])
    }

    @Test func capturesViaInteractiveLoginZsh() async {
        let runner = ExecRecordingRunner { request in
            let m = Self.markers(of: request)
            return .execOK(stdout: "rc noise\n\(m.begin)PATH=/custom/bin:/usr/bin\0FOO=bar\0PWD=/x\0SHLVL=1\0_=/usr/bin/env\0\(m.end)")
        }
        let shell = ShellEnvironment(runner: runner, baseEnvironment: ["PATH": "/usr/bin"], homeDirectory: ExecFixtures.home,
                                     dateProvider: FixedDate())
        let env = await shell.environment()
        #expect(env == ["PATH": "/custom/bin:/usr/bin", "FOO": "bar"])
        #expect(await shell.status == .captured(at: Date(timeIntervalSince1970: 1_000)))

        let requests = await runner.requests
        #expect(requests.count == 1)
        #expect(requests[0].executable.path == "/bin/zsh")
        #expect(requests[0].arguments.first == "-ilc")
        #expect(requests[0].arguments.last?.contains("/usr/bin/env -0") == true)
        #expect(requests[0].timeout == 10)

        // Cached: no second capture.
        _ = await shell.environment()
        #expect(await runner.requests.count == 1)
    }

    @Test func concurrentCallersShareOneCapture() async {
        let runner = ExecRecordingRunner { request in
            let m = Self.markers(of: request)
            return .execOK(stdout: "\(m.begin)PATH=/p\0\(m.end)")
        }
        let shell = ShellEnvironment(runner: runner, homeDirectory: ExecFixtures.home)
        async let a = shell.environment()
        async let b = shell.environment()
        async let c = shell.environment()
        let results = await [a, b, c]
        #expect(results.allSatisfy { $0["PATH"] == "/p" })
        #expect(await runner.requests.count == 1)
    }

    @Test func fallsBackOnTimeout() async {
        let runner = ExecRecordingRunner { _ in
            ProcessResult(exitCode: 143, stdout: "", stderr: "", timedOut: true, duration: 10)
        }
        let shell = ShellEnvironment(runner: runner, baseEnvironment: ["PATH": "/usr/bin:/sbin", "LANG": "en_US.UTF-8"],
                                     homeDirectory: ExecFixtures.home, dateProvider: FixedDate())
        let env = await shell.environment()
        #expect(env["PATH"] == "/Users/tester/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/sbin")
        #expect(env["LANG"] == "en_US.UTF-8")
        guard case .fellBack(_, let reason) = await shell.status else { Issue.record("expected fallback"); return }
        #expect(reason.contains("timed out"))
    }

    @Test func fallsBackOnLaunchFailureAndGarbage() async {
        let failing = ShellEnvironment(runner: ExecRecordingRunner { _ in throw ProcessRunError.launchFailed("nope") },
                                       baseEnvironment: [:], homeDirectory: ExecFixtures.home)
        #expect(await failing.environment()["PATH"] == "/Users/tester/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin")

        let garbage = ShellEnvironment(runner: ExecRecordingRunner { _ in .execOK(stdout: "zsh: command not found: compdef\n") },
                                       baseEnvironment: [:], homeDirectory: ExecFixtures.home)
        _ = await garbage.environment()
        #expect(await !garbage.status.isCaptured)
    }

    @Test func recaptureReplacesCachedValue() async {
        let counter = ExecCallLog<Int>()
        let runner = ExecRecordingRunner { request in
            counter.append(1)
            let m = Self.markers(of: request)
            return .execOK(stdout: "\(m.begin)PATH=/v\(counter.all.count)\0\(m.end)")
        }
        let shell = ShellEnvironment(runner: runner, homeDirectory: ExecFixtures.home)
        #expect(await shell.environment()["PATH"] == "/v1")
        #expect(await shell.recapture().isCaptured)
        #expect(await shell.environment()["PATH"] == "/v2")
    }

    /// Runs the user's real login shell once (read-only: it only prints the environment). Fails if their
    /// rc files break `zsh -ilc` — which is exactly what the app would hit at launch.
    @Test func realCaptureFindsAPath() async {
        let shell = ShellEnvironment()
        let env = await shell.environment()
        #expect(!(env["PATH"] ?? "").isEmpty)
        let status = await shell.status
        #expect(status.isCaptured, "login shell capture fell back: \(status)")
        #expect(env["PWD"] == nil)
    }
}
