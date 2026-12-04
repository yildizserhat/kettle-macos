import Foundation

/// Where the Claude CLI was found.
struct ClaudeResolution: Sendable, Equatable {
    enum Source: String, Sendable, Equatable {
        /// The path configured in General settings.
        case override
        /// Found on the captured login-shell PATH (what `command -v claude` would print).
        case path
        /// One of the usual install locations.
        case knownLocation

        var displayName: String {
            switch self {
            case .override: "Custom path"
            case .path: "Found on PATH"
            case .knownLocation: "Default location"
            }
        }
    }

    var path: String
    var source: Source
}

/// Finds the `claude` executable and queries it.
///
/// Order: user override (if set and executable) → first `claude` on the captured PATH → known install locations.
/// The PATH lookup is done in Swift (same rules as `command -v`), so no shell is started just to find it.
struct ClaudeLocator: Sendable {
    var homeDirectory: String
    var runner: any ProcessRunning
    /// Injectable so tests never touch (or launch) the real `claude`.
    var isExecutable: @Sendable (String) -> Bool

    init(
        homeDirectory: String = NSHomeDirectory(),
        runner: any ProcessRunning = ProcessRunner(),
        isExecutable: @escaping @Sendable (String) -> Bool = { ExecPaths.isExecutableFile($0) }
    ) {
        self.homeDirectory = homeDirectory
        self.runner = runner
        self.isExecutable = isExecutable
    }

    var knownLocations: [String] { knownLocations(for: "claude") }

    func knownLocations(for name: String) -> [String] {
        (["~/.local/bin/\(name)"] + (name == "claude" ? ["~/.claude/local/claude"] : [])
            + ["/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)"])
            .map { ExecPaths.expandingTilde($0, home: homeDirectory) }
    }

    /// - Parameters:
    ///   - override: user-configured path; nil/blank = auto-detect. A set-but-not-executable override falls
    ///     through to auto-detection (Settings shows the resolved path and source, so the user can see it).
    ///   - environment: the captured login-shell environment (its PATH is searched).
    func resolve(override: String?, environment: [String: String], executable name: String = "claude") -> ClaudeResolution? {
        if let override = override?.trimmingCharacters(in: .whitespaces), !override.isEmpty {
            let path = ExecPaths.expandingTilde(override, home: homeDirectory)
            if isExecutable(path) { return ClaudeResolution(path: path, source: .override) }
            Log.actions.notice("Claude path override \(path, privacy: .public) is not executable; auto-detecting")
        }
        // Relative PATH entries ("", ".", "bin") would resolve against our cwd, so only absolute ones count.
        let dirs = (environment["PATH"] ?? "").split(separator: ":", omittingEmptySubsequences: true)
            .map { ExecPaths.expandingTilde(String($0), home: homeDirectory) }
            .filter { $0.hasPrefix("/") }
        for dir in dirs {
            let candidate = (dir as NSString).appendingPathComponent(name)
            if isExecutable(candidate) { return ClaudeResolution(path: candidate, source: .path) }
        }
        for candidate in knownLocations(for: name) where isExecutable(candidate) {
            return ClaudeResolution(path: candidate, source: .knownLocation)
        }
        return nil
    }

    /// `<path> --version` (5s timeout); the first non-empty output line, or nil on failure.
    func version(at path: String, environment: [String: String]? = nil) async -> String? {
        let request = ProcessRequest(
            executable: URL(fileURLWithPath: path),
            arguments: ["--version"],
            environment: environment,
            workingDirectory: URL(fileURLWithPath: homeDirectory, isDirectory: true),
            timeout: 5,
            terminationGrace: 1
        )
        guard let result = try? await runner.run(request), !result.timedOut, result.exitCode == 0 else { return nil }
        return result.stdout.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
    }

    /// Settings "Test" button: runs the real Claude action once (this spends Claude usage) and returns the outcome.
    func testPrompt(
        claudePath: String,
        config: ClaudeActionConfig = ClaudeActionConfig(),
        environment: [String: String],
        timeout: TimeInterval = 120
    ) async -> ActionOutcome {
        let request = ClaudeAction.makeRequest(claudePath: claudePath, config: config, environment: environment,
                                               homeDirectory: homeDirectory, timeout: timeout)
        return await ActionOutcome.running(request, with: runner)
    }
}
