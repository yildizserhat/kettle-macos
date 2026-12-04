import Foundation

/// The user's login-shell environment, used for Claude and shell actions.
///
/// Why: apps started from Finder/launchd get a minimal environment (`PATH=/usr/bin:/bin:/usr/sbin:/sbin`), not what
/// the user's `~/.zprofile`/`~/.zshrc` set up, so `claude` (in `~/.local/bin`) or Homebrew tools wouldn't be found.
/// We run `/bin/zsh -ilc …` once (interactive + login, so both .zprofile and .zshrc are sourced) and keep the result.
///
/// rc files often print things (banners, `echo`, plugin warnings), so the env is printed between two unique
/// markers with `env -0` (NUL-separated, so values containing newlines survive) and everything outside the markers
/// is ignored.
actor ShellEnvironment: ShellEnvironmentProviding {
    enum CaptureStatus: Sendable, Equatable {
        case notCaptured
        case captured(at: Date)
        case fellBack(at: Date, reason: String)

        var isCaptured: Bool { if case .captured = self { true } else { false } }
    }

    static let fallbackPathEntries = ["~/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
    /// Shell-session variables that would be misleading for a child started elsewhere.
    static let strippedVariables: Set<String> = ["PWD", "OLDPWD", "SHLVL", "_"]

    private let runner: any ProcessRunning
    private let shellPath: String
    private let timeout: TimeInterval
    private let baseEnvironment: [String: String]
    private let homeDirectory: String
    private let dateProvider: any DateProviding

    private var cached: [String: String]?
    private var inFlight: Task<(env: [String: String], status: CaptureStatus), Never>?
    private(set) var status: CaptureStatus = .notCaptured

    /// - Parameters:
    ///   - baseEnvironment: the app's own environment; the fallback is built from it.
    init(
        runner: any ProcessRunning = ProcessRunner(),
        shellPath: String = "/bin/zsh",
        timeout: TimeInterval = 10,
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: String = NSHomeDirectory(),
        dateProvider: any DateProviding = SystemDateProvider()
    ) {
        self.runner = runner
        self.shellPath = shellPath
        self.timeout = timeout
        self.baseEnvironment = baseEnvironment
        self.homeDirectory = homeDirectory
        self.dateProvider = dateProvider
    }

    /// The captured environment; captures lazily on first call. Concurrent callers share one capture.
    func environment() async -> [String: String] {
        if let cached { return cached }
        return await awaitCapture(inFlight ?? startCapture()).env
    }

    /// Re-runs the capture (Settings "Refresh") and returns the new status.
    @discardableResult
    func recapture() async -> CaptureStatus {
        await awaitCapture(startCapture()).status
    }

    private func startCapture() -> Task<(env: [String: String], status: CaptureStatus), Never> {
        let runner = runner, shellPath = shellPath, timeout = timeout
        let base = baseEnvironment, home = homeDirectory, dates = dateProvider
        let task = Task {
            await Self.capture(runner: runner, shellPath: shellPath, timeout: timeout,
                               baseEnvironment: base, homeDirectory: home, now: { dates.now() })
        }
        inFlight = task
        return task
    }

    private func awaitCapture(
        _ task: Task<(env: [String: String], status: CaptureStatus), Never>
    ) async -> (env: [String: String], status: CaptureStatus) {
        let result = await task.value
        // Only the newest capture publishes (a recapture can overtake an older one); the first of several
        // awaiters of the same capture publishes it and clears `inFlight`.
        if inFlight == task {
            cached = result.env
            status = result.status
            inFlight = nil
        }
        return result
    }

    // MARK: Capture (static: runs outside the actor)

    private static func capture(
        runner: any ProcessRunning, shellPath: String, timeout: TimeInterval,
        baseEnvironment: [String: String], homeDirectory: String, now: @Sendable () -> Date
    ) async -> (env: [String: String], status: CaptureStatus) {
        let token = UUID().uuidString
        let begin = "__APP_ENV_BEGIN_\(token)__", end = "__APP_ENV_END_\(token)__"
        let request = ProcessRequest(
            executable: URL(fileURLWithPath: shellPath),
            arguments: ["-ilc", captureCommand(begin: begin, end: end)],
            environment: baseEnvironment,
            workingDirectory: URL(fileURLWithPath: homeDirectory, isDirectory: true),
            timeout: timeout,
            terminationGrace: 2
        )
        let reason: String
        do {
            let result = try await runner.run(request)
            if result.timedOut {
                reason = "Login shell timed out after \(ExecFormat.seconds(timeout))"
            } else if let env = parseCapturedOutput(result.stdout, beginMarker: begin, endMarker: end), env["PATH"] != nil {
                Log.actions.info("Captured login shell environment (\(env.count) variables)")
                return (cleaned(env), .captured(at: now()))
            } else if result.exitCode != 0 {
                reason = "Login shell exited with code \(result.exitCode)"
            } else {
                reason = "Login shell output had no environment"
            }
        } catch {
            reason = (error as? ProcessRunError)?.errorDescription ?? error.localizedDescription
        }
        Log.actions.error("Login shell environment capture failed: \(reason, privacy: .public); using fallback PATH")
        return (fallbackEnvironment(base: baseEnvironment, homeDirectory: homeDirectory), .fellBack(at: now(), reason: reason))
    }

    /// The `-c` script: markers around `env -0`. Absolute `/usr/bin/env` so an alias or function can't interfere.
    static func captureCommand(begin: String, end: String) -> String {
        "printf '%s' '\(begin)'; /usr/bin/env -0; printf '%s' '\(end)'"
    }

    /// Parses `<junk><begin>K=V\0K=V\0…<end><junk>`. Returns nil if the markers are missing or nothing parsed.
    /// Splits each entry on the FIRST `=` (values may contain `=`), skips entries without one.
    static func parseCapturedOutput(_ output: String, beginMarker: String, endMarker: String) -> [String: String]? {
        guard let beginRange = output.range(of: beginMarker),
              let endRange = output.range(of: endMarker, range: beginRange.upperBound..<output.endIndex)
        else { return nil }
        var env: [String: String] = [:]
        for entry in output[beginRange.upperBound..<endRange.lowerBound].split(separator: "\0", omittingEmptySubsequences: true) {
            guard let eq = entry.firstIndex(of: "="), eq != entry.startIndex else { continue }
            env[String(entry[..<eq])] = String(entry[entry.index(after: eq)...])
        }
        return env.isEmpty ? nil : env
    }

    static func cleaned(_ env: [String: String]) -> [String: String] {
        env.filter { !strippedVariables.contains($0.key) }
    }

    /// The app's own environment with PATH = fallback entries (`~` expanded) followed by any remaining entries of
    /// the app's PATH.
    static func fallbackEnvironment(base: [String: String], homeDirectory: String) -> [String: String] {
        var entries = fallbackPathEntries.map { ExecPaths.expandingTilde($0, home: homeDirectory) }
        for entry in (base["PATH"] ?? "").split(separator: ":").map(String.init) where !entries.contains(entry) {
            entries.append(entry)
        }
        var env = base
        env["PATH"] = entries.joined(separator: ":")
        return env
    }
}

/// A fixed environment (tests, previews).
struct FixedShellEnvironment: ShellEnvironmentProviding {
    var values: [String: String]
    func environment() async -> [String: String] { values }
}
