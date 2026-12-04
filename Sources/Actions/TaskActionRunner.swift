import Foundation

/// Runs ONE attempt of one kind of action. One conforming type per action kind, one file each;
/// `ActionDispatcher` picks the runner by `task.action`. Adding an action type = new `TaskAction` case + new runner.
protocol TaskActionRunner: Sendable {
    func run(_ task: ScheduledTask, timeout: TimeInterval) async -> ActionOutcome
}

/// Supplies the environment for child processes (implemented by `ShellEnvironment`; tests use a fixed dictionary).
protocol ShellEnvironmentProviding: Sendable {
    func environment() async -> [String: String]
}

extension ActionOutcome {
    /// Maps a finished process to an outcome: timeout wins over the exit code; exit 0 = success.
    /// stdout/stderr are truncated for storage and empty streams become nil.
    init(processResult r: ProcessResult, timeout: TimeInterval) {
        let stdout = r.stdout.isEmpty ? nil : r.stdout.truncatedUTF8()
        let stderr = r.stderr.isEmpty ? nil : r.stderr.truncatedUTF8()
        if r.timedOut {
            self.init(result: .timedOut, exitCode: nil, stdout: stdout, stderr: stderr,
                      errorMessage: "Timed out after \(ExecFormat.seconds(timeout))")
        } else if r.exitCode == 0 {
            self.init(result: .success, exitCode: 0, stdout: stdout, stderr: stderr, errorMessage: nil)
        } else {
            self.init(result: .failure, exitCode: r.exitCode, stdout: stdout, stderr: stderr,
                      errorMessage: "Exited with code \(r.exitCode)")
        }
    }

    /// Launch failures and cancellation. `ActionOutcome` has no "cancelled" case, so cancellation is a failure
    /// with the message "Cancelled".
    init(processError error: any Error) {
        let message = (error as? ProcessRunError)?.errorDescription ?? error.localizedDescription
        self.init(result: .failure, errorMessage: message)
    }

    /// Runs `request` and maps the result or error.
    static func running(_ request: ProcessRequest, with runner: any ProcessRunning) async -> ActionOutcome {
        do {
            let result = try await runner.run(request)
            return ActionOutcome(processResult: result, timeout: request.timeout)
        } catch {
            return ActionOutcome(processError: error)
        }
    }
}

/// Path helpers for the Actions module (prefixed to avoid clashing with helpers elsewhere in the app module).
enum ExecPaths {
    /// Expands a leading `~` / `~/` against `home`. Other paths are returned unchanged.
    static func expandingTilde(_ path: String, home: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return (home as NSString).appendingPathComponent(String(path.dropFirst(2))) }
        return path
    }

    /// Working directory for a process: the configured one (with `~` expanded) or the home directory.
    static func workingDirectory(_ configured: String?, home: String) -> URL {
        let trimmed = configured?.trimmingCharacters(in: .whitespaces) ?? ""
        let path = trimmed.isEmpty ? home : expandingTilde(trimmed, home: home)
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Default "is this a runnable file" check: exists, is not a directory, and has an execute bit for us.
    /// (`isExecutableFile` alone is also true for directories, which have a "search" bit.)
    static func isExecutableFile(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }
}

enum ExecFormat {
    static func seconds(_ t: TimeInterval) -> String {
        t == t.rounded() ? "\(Int(t))s" : String(format: "%.1fs", t)
    }
}
