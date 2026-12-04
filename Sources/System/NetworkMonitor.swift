import Foundation
import Network
import os

/// Answers "is there a usable network path?" for tasks with `requiresNetwork`.
///
/// `NWPathMonitor` (Network.framework) is the modern replacement for SCNetworkReachability: it pushes a new
/// `NWPath` whenever interfaces/routes change. `.satisfied` means the system has a route that should work;
/// it doesn't prove a specific host is reachable (captive portals still count as satisfied), which is fine
/// here: the action itself fails and retries if the request doesn't get through.
///
/// One monitor is started for the app's lifetime (on its own serial queue) and shared by all waiters.
///
/// Sendable strategy (checked by the compiler, no `@unchecked`): all mutable state (latest status + pending
/// waiters) lives in one `OSAllocatedUnfairLock`; every other stored property is an immutable `let` of a
/// Sendable type (`NWPathMonitor` and `DispatchQueue` are Sendable). Continuations are resumed outside the lock.
final class NetworkMonitor: NetworkWaiting {
    private struct State {
        var isSatisfied = false
        /// Waiters that haven't been resumed yet. A continuation is removed from here before it is resumed,
        /// which is what guarantees "resume exactly once" across update/timeout/cancellation races.
        var waiters: [UUID: CheckedContinuation<Bool, Never>] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let queue = DispatchQueue(label: "\(AppInfo.bundleIdentifier).network-monitor")
    private let monitor: NWPathMonitor?

    /// Starts monitoring immediately. The first path update arrives within milliseconds of `start`.
    convenience init() {
        self.init(monitor: NWPathMonitor())
    }

    /// Test seam: pass nil to get a monitor that only changes state via `receive(isSatisfied:)`.
    init(monitor: NWPathMonitor?) {
        self.monitor = monitor
        monitor?.pathUpdateHandler = { [weak self] path in
            self?.receive(isSatisfied: path.status == .satisfied)
        }
        monitor?.start(queue: queue)
    }

    deinit {
        monitor?.cancel()
        // Nobody can be awaiting a deallocated monitor (waiters hold a strong reference), so this is empty
        // in practice; resume defensively anyway so no continuation can ever leak.
        let pending = state.withLock { s in
            defer { s.waiters.removeAll() }
            return Array(s.waiters.values)
        }
        pending.forEach { $0.resume(returning: false) }
    }

    /// Latest known status (false until the first path update arrives).
    var isSatisfied: Bool { state.withLock { $0.isSatisfied } }

    func waitForNetwork(timeout: TimeInterval) async -> Bool {
        if isSatisfied { return true }
        guard timeout > 0 else { return false }

        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                // Check status and cancellation and register the waiter in ONE critical section, so an update
                // or a cancellation can't slip in between the check and the insert.
                let immediate: Bool? = state.withLock { s in
                    if s.isSatisfied { return true }
                    if Task.isCancelled { return false }
                    s.waiters[id] = continuation
                    return nil
                }
                if let immediate {
                    continuation.resume(returning: immediate)
                    return
                }
                queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                    self?.finishWaiter(id, result: false)
                }
            }
        } onCancel: {
            finishWaiter(id, result: false)
        }
    }

    /// Feeds a new path status. Called on `queue` by the real monitor; tests call it directly.
    func receive(isSatisfied: Bool) {
        let toResume = state.withLock { s -> [CheckedContinuation<Bool, Never>] in
            s.isSatisfied = isSatisfied
            guard isSatisfied else { return [] }
            defer { s.waiters.removeAll() }
            return Array(s.waiters.values)
        }
        // Resume outside the lock: resuming can run arbitrary code synchronously.
        toResume.forEach { $0.resume(returning: true) }
    }

    /// Resumes one waiter if it is still pending (no-op if an update/timeout/cancel already resumed it).
    private func finishWaiter(_ id: UUID, result: Bool) {
        let continuation = state.withLock { $0.waiters.removeValue(forKey: id) }
        continuation?.resume(returning: result)
    }

    /// Number of pending waiters; exposed for tests (checks nothing leaks).
    var pendingWaiterCount: Int { state.withLock { $0.waiters.count } }
}
