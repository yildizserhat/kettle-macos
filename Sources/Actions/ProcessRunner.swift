import Darwin
import Foundation

/// Runs child processes with Foundation's `Process` (the macOS equivalent of Java's `ProcessBuilder`).
///
/// - stdout/stderr are drained *while* the child runs (via `FileHandle.readabilityHandler`). A pipe's kernel buffer
///   is only ~64 KB; a child that writes more than that blocks until someone reads, so reading only after exit
///   would deadlock.
/// - Never calls `waitUntilExit()`: that would block a thread of Swift's small cooperative pool. Instead the
///   `terminationHandler` (called on a Foundation-owned background queue) resumes a continuation.
/// - Timeout: SIGTERM, then SIGKILL after `terminationGrace` → `timedOut = true`.
/// - Swift Task cancellation: same TERM→KILL escalation, then throws `ProcessRunError.cancelled`.
/// - stdin is `/dev/null`, so an interactive shell or CLI can never block waiting for input.
///
/// Output is returned in full; callers that store it truncate it (`String.truncatedUTF8`).
struct ProcessRunner: ProcessRunning {
    /// After the child exits, how long to keep waiting for EOF on its pipes. A grandchild (e.g. a daemon started
    /// by a zsh plugin) can inherit the pipe's write end and keep it open forever; we don't wait for it.
    var outputDrainTimeout: TimeInterval = 1

    func run(_ request: ProcessRequest) async throws -> ProcessResult {
        if Task.isCancelled { throw ProcessRunError.cancelled }
        let execution = ProcessExecution(request: request, drainTimeout: outputDrainTimeout)
        return try await withTaskCancellationHandler {
            try await execution.start()
        } onCancel: {
            execution.cancel()
        }
    }
}

/// One launched process and its bookkeeping.
///
/// `@unchecked Sendable`: its state is touched from the Swift task, Foundation's termination queue, the pipes'
/// readability queues and the timer queue. Every mutable field is guarded by `lock`; `Process`/`Pipe` themselves
/// are only configured before launch and afterwards only used via the pid (signals) and the handles' callbacks.
private final class ProcessExecution: @unchecked Sendable {
    private let request: ProcessRequest
    private let drainTimeout: TimeInterval
    private let process = Process()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()

    private let lock = NSLock()
    // Guarded by `lock`:
    private var continuation: CheckedContinuation<ProcessResult, any Error>?
    private var stdoutData = Data()
    private var stderrData = Data()
    private var stdoutEOF = false
    private var stderrEOF = false
    private var pid: pid_t = 0
    private var launched = false
    private var exited = false
    private var finished = false
    private var timedOut = false
    private var cancelRequested = false
    private var terminating = false
    private var exitCode: Int32 = 0
    private var startedAt = ContinuousClock.now
    private var exitedAt = ContinuousClock.now
    private var pendingTimers: [DispatchWorkItem] = []

    init(request: ProcessRequest, drainTimeout: TimeInterval) {
        self.request = request
        self.drainTimeout = drainTimeout
    }

    func start() async throws -> ProcessResult {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            self.continuation = continuation
            let cancelledEarly = cancelRequested
            lock.unlock()
            if cancelledEarly {
                finish(with: .failure(ProcessRunError.cancelled))
                return
            }
            launch()
        }
    }

    private func launch() {
        process.executableURL = request.executable
        process.arguments = request.arguments
        if let environment = request.environment { process.environment = environment }
        if let cwd = request.workingDirectory { process.currentDirectoryURL = cwd }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            self?.consume(handle.availableData, isStdout: true)
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            self?.consume(handle.availableData, isStdout: false)
        }
        // Set before `run()` so an instantly-exiting child can't be missed.
        process.terminationHandler = { [weak self] process in
            // `.uncaughtSignal`: terminationStatus is the signal number; report it the way shells do (128 + n).
            let code = process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
            self?.processExited(code: code)
        }

        lock.lock()
        startedAt = .now
        lock.unlock()
        do {
            try process.run()
        } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            finish(with: .failure(ProcessRunError.launchFailed(error.localizedDescription)))
            return
        }

        lock.lock()
        pid = process.processIdentifier
        launched = true
        let cancelNow = cancelRequested && !exited
        lock.unlock()

        if cancelNow { beginTermination() }
        schedule(after: request.timeout) { [weak self] in self?.timeoutFired() }
    }

    // MARK: Events

    private func consume(_ data: Data, isStdout: Bool) {
        lock.lock()
        if data.isEmpty {
            if isStdout { stdoutEOF = true } else { stderrEOF = true }
        } else if isStdout {
            stdoutData.append(data)
        } else {
            stderrData.append(data)
        }
        let done = exited && stdoutEOF && stderrEOF
        lock.unlock()
        if data.isEmpty {
            (isStdout ? stdoutPipe : stderrPipe).fileHandleForReading.readabilityHandler = nil
        }
        if done { finishWithResult() }
    }

    private func processExited(code: Int32) {
        lock.lock()
        exited = true
        exitCode = code
        exitedAt = .now
        let drained = stdoutEOF && stderrEOF
        lock.unlock()
        if drained {
            finishWithResult()
        } else {
            schedule(after: drainTimeout) { [weak self] in self?.finishWithResult() }
        }
    }

    private func timeoutFired() {
        lock.lock()
        let shouldTerminate = launched && !exited && !finished
        if shouldTerminate { timedOut = true }
        lock.unlock()
        if shouldTerminate {
            Log.actions.notice("Process \(self.request.executable.path, privacy: .public) timed out after \(self.request.timeout)s; terminating")
            beginTermination()
        }
    }

    func cancel() {
        lock.lock()
        cancelRequested = true
        let running = launched && !exited
        lock.unlock()
        if running { beginTermination() }
    }

    /// SIGTERM now, SIGKILL after the grace period if it's still alive.
    private func beginTermination() {
        lock.lock()
        guard !terminating else { lock.unlock(); return }
        terminating = true
        lock.unlock()
        signalIfRunning(SIGTERM)
        schedule(after: request.terminationGrace) { [weak self] in self?.signalIfRunning(SIGKILL) }
    }

    /// Signals by pid, but only while we haven't seen the exit, so we never signal a reaped (possibly reused) pid.
    private func signalIfRunning(_ signal: Int32) {
        lock.lock()
        defer { lock.unlock() }
        guard launched, !exited, pid > 0 else { return }
        kill(pid, signal)
    }

    // MARK: Completion

    private func finishWithResult() {
        lock.lock()
        let result = ProcessResult(
            exitCode: exitCode,
            stdout: String(decoding: stdoutData, as: UTF8.self),
            stderr: String(decoding: stderrData, as: UTF8.self),
            timedOut: timedOut,
            duration: Self.seconds(exitedAt - startedAt)
        )
        let wasCancelled = cancelRequested
        lock.unlock()
        finish(with: wasCancelled ? .failure(ProcessRunError.cancelled) : .success(result))
    }

    /// Resumes the continuation exactly once and stops all callbacks.
    private func finish(with result: Result<ProcessResult, any Error>) {
        lock.lock()
        guard !finished, let continuation else { lock.unlock(); return }
        finished = true
        self.continuation = nil
        let timers = pendingTimers
        pendingTimers = []
        lock.unlock()

        timers.forEach { $0.cancel() }
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        continuation.resume(with: result)
    }

    private func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable () -> Void) {
        let item = DispatchWorkItem(block: work)
        lock.lock()
        let alreadyFinished = finished
        if !alreadyFinished { pendingTimers.append(item) }
        lock.unlock()
        guard !alreadyFinished else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + max(0, seconds), execute: item)
    }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        let (s, attoseconds) = duration.components
        return TimeInterval(s) + TimeInterval(attoseconds) / 1e18
    }
}
