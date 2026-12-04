import Foundation
import Testing
@testable import AppCore

/// Real child processes (only harmless system binaries). Time bounds are generous: suites run in parallel.
@Suite("ProcessRunner")
struct ProcessRunnerTests {
    let runner = ProcessRunner()

    private func request(_ path: String, _ args: [String], timeout: TimeInterval = 20, grace: TimeInterval = 5) -> ProcessRequest {
        ProcessRequest(executable: URL(fileURLWithPath: path), arguments: args, timeout: timeout, terminationGrace: grace)
    }

    @Test func capturesStdout() async throws {
        let result = try await runner.run(request("/bin/echo", ["hello", "world"]))
        #expect(result.exitCode == 0)
        #expect(result.stdout == "hello world\n")
        #expect(result.stderr == "")
        #expect(!result.timedOut)
        #expect(result.duration < 5)
    }

    @Test func reportsNonZeroExit() async throws {
        let result = try await runner.run(request("/bin/sh", ["-c", "exit 3"]))
        #expect(result.exitCode == 3)
        #expect(!result.timedOut)
    }

    @Test func capturesStderrSeparately() async throws {
        let result = try await runner.run(request("/bin/sh", ["-c", "echo out; echo err >&2"]))
        #expect(result.stdout == "out\n")
        #expect(result.stderr == "err\n")
    }

    @Test func passesEnvironmentAndWorkingDirectory() async throws {
        var req = request("/bin/sh", ["-c", "echo \"$EXEC_TEST_VAR\"; pwd"])
        req.environment = ["EXEC_TEST_VAR": "a b; c", "PATH": "/usr/bin:/bin"]
        req.workingDirectory = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
        let result = try await runner.run(req)
        #expect(result.stdout == "a b; c\n/private/tmp\n")
    }

    /// > 64 KB pipe buffer: would deadlock if output were only read after exit.
    @Test func largeOutputDoesNotDeadlock() async throws {
        let result = try await runner.run(request("/bin/sh", ["-c", "/usr/bin/yes | /usr/bin/head -c 300000; /usr/bin/yes e | /usr/bin/head -c 200000 >&2"]))
        #expect(result.exitCode == 0)
        #expect(result.stdout.utf8.count == 300_000)
        #expect(result.stderr.utf8.count == 200_000)
    }

    @Test func timeoutTerminatesProcess() async throws {
        let start = Date()
        let result = try await runner.run(request("/bin/sleep", ["30"], timeout: 1, grace: 1))
        #expect(result.timedOut)
        #expect(Date().timeIntervalSince(start) < 10)
    }

    /// A child that ignores SIGTERM must be SIGKILLed after the grace period.
    @Test func timeoutEscalatesToKill() async throws {
        let start = Date()
        let result = try await runner.run(request("/bin/sh", ["-c", "trap '' TERM; /bin/sleep 8 & wait; /bin/sleep 8"], timeout: 1, grace: 1))
        #expect(result.timedOut)
        #expect(Date().timeIntervalSince(start) < 7)
    }

    /// A grandchild keeps the pipe open after the child exits; we must not wait for it.
    @Test func backgroundGrandchildDoesNotBlockCompletion() async throws {
        let start = Date()
        let result = try await runner.run(request("/bin/sh", ["-c", "echo started; /bin/sleep 20 &"]))
        #expect(result.exitCode == 0)
        #expect(result.stdout == "started\n")
        #expect(Date().timeIntervalSince(start) < 8)
    }

    @Test func cancellationTerminatesAndThrows() async throws {
        let runner = runner
        let req = request("/bin/sleep", ["30"], timeout: 60, grace: 1)
        let start = Date()
        let task = Task { try await runner.run(req) }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        await #expect(throws: ProcessRunError.cancelled) { try await task.value }
        #expect(Date().timeIntervalSince(start) < 8)
    }

    @Test func alreadyCancelledTaskThrowsWithoutLaunching() async throws {
        let runner = runner
        let req = request("/bin/sleep", ["30"])
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await runner.run(req)
        }
        await #expect(throws: ProcessRunError.cancelled) { try await task.value }
    }

    @Test func missingExecutableIsLaunchFailure() async throws {
        await #expect {
            try await runner.run(request("/nonexistent/definitely-not-here", []))
        } throws: { error in
            if case .launchFailed = error as? ProcessRunError { return true }
            return false
        }
    }

    @Test func missingWorkingDirectoryIsLaunchFailure() async throws {
        var req = request("/bin/echo", ["x"])
        req.workingDirectory = URL(fileURLWithPath: "/nonexistent/dir-\(UUID().uuidString)", isDirectory: true)
        await #expect {
            try await runner.run(req)
        } throws: { error in
            if case .launchFailed = error as? ProcessRunError { return true }
            return false
        }
    }
}
