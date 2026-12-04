import Foundation
@testable import AppCore

/// Anchor for `Bundle(for:)` to find the test bundle's `Fixtures` folder.
final class WakeFixtureBundleToken {}

enum WakeFixtures {
    static func pmset(_ name: String) throws -> String {
        let url = Bundle(for: WakeFixtureBundleToken.self)
            .url(forResource: "Fixtures", withExtension: nil)!
            .appending(path: "pmset/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// Parser pinned to a fixed zone so one-off dates don't depend on the machine.
    static let parser = PmsetParser(timeZone: TimeZone(identifier: "Europe/Berlin")!)

    static func schedule(_ name: String) throws -> PmsetSchedule {
        parser.parse(try pmset(name))
    }
}

/// Scripted `ProcessRunning`: answers `pmset -g sched` with the next queued output (the last one repeats)
/// and `osascript` with `osascriptResult`. Never launches anything.
actor WakeFakeProcessRunner: ProcessRunning {
    private var schedOutputs: [String]
    private let osascriptResult: ProcessResult
    private let schedExitCode: Int32
    private(set) var requests: [ProcessRequest] = []

    init(schedOutputs: [String], schedExitCode: Int32 = 0,
         osascriptResult: ProcessResult = WakeFakeProcessRunner.result(exitCode: 0)) {
        self.schedOutputs = schedOutputs
        self.schedExitCode = schedExitCode
        self.osascriptResult = osascriptResult
    }

    static func result(exitCode: Int32, stdout: String = "", stderr: String = "", timedOut: Bool = false) -> ProcessResult {
        ProcessResult(exitCode: exitCode, stdout: stdout, stderr: stderr, timedOut: timedOut, duration: 0.1)
    }

    func run(_ request: ProcessRequest) async throws -> ProcessResult {
        requests.append(request)
        switch request.executable.path {
        case "/usr/bin/pmset":
            precondition(request.arguments == ["-g", "sched"], "tests must never write with pmset")
            let output = schedOutputs.count > 1 ? schedOutputs.removeFirst() : (schedOutputs.first ?? "")
            return Self.result(exitCode: schedExitCode, stdout: output, stderr: schedExitCode == 0 ? "" : "pmset: boom")
        case "/usr/bin/osascript":
            return osascriptResult
        default:
            throw ProcessRunError.launchFailed("unexpected executable \(request.executable.path)")
        }
    }

    var osascriptRequests: [ProcessRequest] { requests.filter { $0.executable.path == "/usr/bin/osascript" } }
    var readCount: Int { requests.filter { $0.executable.path == "/usr/bin/pmset" }.count }
}

/// Fake `PrivilegedCommandRunning` that records commands and returns a fixed outcome.
actor WakeFakePrivilegedRunner: PrivilegedCommandRunning {
    private let outcome: PrivilegedCommandOutcome
    private(set) var commands: [String] = []

    init(outcome: PrivilegedCommandOutcome) { self.outcome = outcome }

    func runWithAdministratorPrivileges(_ shellCommand: String) async -> PrivilegedCommandOutcome {
        commands.append(shellCommand)
        return outcome
    }
}
