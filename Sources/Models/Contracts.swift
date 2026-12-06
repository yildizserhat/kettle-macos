import Foundation

// ─────────────────────────────────────────────────────────────────────────────
// Cross-module contracts. Every interaction with the system (processes, IOKit, network, files, clock)
// goes through one of these small protocols, so scheduling/wake/import logic can be unit-tested with fakes.
// Concrete implementations live in Actions/, System/ and Persistence/.
// ─────────────────────────────────────────────────────────────────────────────

// MARK: Processes

/// A child process to launch. Arguments are passed as an array (no shell interpolation).
struct ProcessRequest: Sendable, Equatable {
    var executable: URL
    var arguments: [String] = []
    /// nil = inherit the app's own environment.
    var environment: [String: String]?
    var workingDirectory: URL?
    /// Hard limit; on expiry the process gets SIGTERM, then SIGKILL after `terminationGrace`.
    var timeout: TimeInterval = 120
    var terminationGrace: TimeInterval = 5
}

struct ProcessResult: Sendable, Equatable {
    var exitCode: Int32
    var stdout: String
    var stderr: String
    var timedOut: Bool
    var duration: TimeInterval
}

enum ProcessRunError: Error, Equatable, LocalizedError {
    case launchFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .launchFailed(let message): "Couldn't start process: \(message)"
        case .cancelled: "Cancelled"
        }
    }
}

/// Runs a child process to completion (implemented by `ProcessRunner`).
protocol ProcessRunning: Sendable {
    func run(_ request: ProcessRequest) async throws -> ProcessResult
}

// MARK: Actions

/// Outcome of ONE attempt of a task's action.
struct ActionOutcome: Sendable, Equatable {
    enum Result: Sendable, Equatable { case success, failure, timedOut }

    var result: Result
    var exitCode: Int32?
    var stdout: String?
    var stderr: String?
    var errorMessage: String?

    static func success(stdout: String? = nil) -> ActionOutcome { ActionOutcome(result: .success, stdout: stdout) }
    static func failure(_ message: String) -> ActionOutcome { ActionOutcome(result: .failure, errorMessage: message) }
}

/// Executes one attempt of a task's action (implemented in Actions/; dispatches on `task.action`).
protocol ActionExecuting: Sendable {
    func execute(_ task: ScheduledTask) async -> ActionOutcome
}

// MARK: Power / network

/// A held "prevent idle system sleep" assertion. Release exactly once; releasing twice is a no-op.
protocol PowerAssertionHandle: AnyObject, Sendable {
    func release()
}

/// Creates IOPMAssertions (implemented by `PowerAssertion`).
protocol PowerAssertionProviding: Sendable {
    /// Blocks idle system sleep; the display may still turn off.
    func preventIdleSleep(reason: String) -> any PowerAssertionHandle
    /// Blocks idle display sleep, which also keeps the system awake.
    func preventDisplaySleep(reason: String) -> any PowerAssertionHandle
}

/// Waits until the network path is satisfied (implemented by `NetworkMonitor`).
protocol NetworkWaiting: Sendable {
    /// Returns true as soon as the path is `.satisfied`, false after `timeout` seconds.
    func waitForNetwork(timeout: TimeInterval) async -> Bool
}

// MARK: History / notifications

/// Append-only run history (implemented by `HistoryStore`).
protocol HistoryRecording: Sendable {
    func append(_ record: RunRecord) async
}

/// Posts user notifications about finished runs (implemented in System/Notifications).
protocol RunNotifying: Sendable {
    func notifyRunFinished(_ record: RunRecord, task: ScheduledTask) async
}

// MARK: Time

/// Injectable clock for tests.
protocol DateProviding: Sendable {
    func now() -> Date
}

struct SystemDateProvider: DateProviding {
    func now() -> Date { Date() }
}
