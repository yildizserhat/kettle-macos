import Foundation

/// Outcome of running a shell command as root.
enum PrivilegedCommandOutcome: Equatable, Sendable {
    case succeeded(stdout: String)
    /// The user dismissed the authentication prompt. Not an error (show "Not changed").
    case cancelled
    case failed(String)
}

/// Runs a shell command with administrator privileges. Abstracted so `WakeScheduleService` can be tested
/// without ever showing a real password prompt.
protocol PrivilegedCommandRunning: Sendable {
    /// `shellCommand` must come from a validating builder (e.g. `PmsetCommandBuilder.shellCommand`):
    /// it's executed by `/bin/sh` as root.
    func runWithAdministratorPrivileges(_ shellCommand: String) async -> PrivilegedCommandOutcome
}

/// Runs commands as root via `osascript -e 'do shell script "…" with administrator privileges'`.
///
/// Why osascript: it's the standard way for a non-sandboxed app to run a one-off root command without
/// shipping a privileged helper (SMJobBless / SMAppService daemons need extra signing and install steps).
/// macOS shows its own authentication dialog (password or Touch ID); the app never sees the password.
/// The process is launched directly (argv array, no shell), so only AppleScript quoting applies to `-e`.
struct PrivilegedCommandRunner: PrivilegedCommandRunning {
    static let osascriptPath = "/usr/bin/osascript"

    let processRunner: any ProcessRunning
    /// The prompt waits for the user, so allow far longer than the default process timeout.
    var timeout: TimeInterval = 600

    init(processRunner: any ProcessRunning, timeout: TimeInterval = 600) {
        self.processRunner = processRunner
        self.timeout = timeout
    }

    /// The exact request sent to `ProcessRunning` (exposed for tests).
    func request(for shellCommand: String) -> ProcessRequest {
        ProcessRequest(
            executable: URL(fileURLWithPath: Self.osascriptPath),
            arguments: ["-e", PmsetCommandBuilder.appleScriptSource(shellCommand: shellCommand)],
            timeout: timeout
        )
    }

    func runWithAdministratorPrivileges(_ shellCommand: String) async -> PrivilegedCommandOutcome {
        let result: ProcessResult
        do {
            result = try await processRunner.run(request(for: shellCommand))
        } catch ProcessRunError.cancelled {
            return .cancelled
        } catch {
            return .failed(error.localizedDescription)
        }
        return Self.outcome(for: result)
    }

    /// Maps osascript's result. A dismissed prompt makes osascript exit 1 with stderr like
    /// `0:94: execution error: User canceled. (-128)` (-128 is AppleScript's `userCanceledErr`).
    static func outcome(for result: ProcessResult) -> PrivilegedCommandOutcome {
        if result.timedOut {
            return .failed("Timed out waiting for the administrator prompt.")
        }
        if result.exitCode == 0 {
            return .succeeded(stdout: result.stdout)
        }
        let stderr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if stderr.contains("(-128)") || stderr.localizedCaseInsensitiveContains("User canceled") {
            return .cancelled
        }
        // Drop osascript's "0:94: execution error: " location prefix; keep the message itself.
        let message = stderr.replacing(#/^\d+:\d+: execution error: /#, with: "")
        return .failed(message.isEmpty ? "osascript exited with code \(result.exitCode)." : message)
    }
}
