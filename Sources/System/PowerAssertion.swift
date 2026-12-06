import Foundation
import IOKit.pwr_mgt
import os

/// Creates IOKit power assertions that keep the Mac from idle-sleeping while a task runs.
///
/// What a `PreventUserIdleSystemSleep` assertion does and doesn't do:
/// - While held, the system won't go to sleep because of user inactivity (the "Turn display off / sleep after
///   N minutes" timers). The display may still turn off; only *system* sleep is blocked.
/// - It does NOT prevent sleep the user or hardware forces: closing the lid (without an external display),
///   Apple menu → Sleep, low battery or thermal emergencies. Those still sleep the Mac immediately.
/// - After a `pmset repeat wakeorpoweron` wake, macOS keeps the Mac awake only briefly before idle sleep
///   kicks in again. Taking this assertion right after the wake is what keeps it up until the task finishes.
///   A `wakeorpoweron` wake is a full wake (display and user session come up), not a "dark wake"
///   (Power Nap-style maintenance wake). In a dark wake GUI apps may not be scheduled at all, which is why the
///   wake schedule uses `wakeorpoweron` rather than relying on maintenance wakes.
/// - Assertions are per-process: if the app quits or crashes, the kernel drops them automatically.
///
/// Inspect live assertions with `pmset -g assertions` (look for the app's name and the `reason` string).
struct PowerAssertion: PowerAssertionProviding {
    func preventIdleSleep(reason: String) -> any PowerAssertionHandle {
        create(kIOPMAssertionTypePreventUserIdleSystemSleep, reason: reason)
    }

    /// `PreventUserIdleDisplaySleep`: the screen stays on (and doesn't lock), which also keeps the system awake.
    /// For Keep awake: with only the system assertion the screen still went dark after the display-sleep
    /// timeout, which looks like the Mac fell asleep while an AI tool was working.
    func preventDisplaySleep(reason: String) -> any PowerAssertionHandle {
        create(kIOPMAssertionTypePreventUserIdleDisplaySleep, reason: reason)
    }

    private func create(_ type: String, reason: String) -> any PowerAssertionHandle {
        var assertionID = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            type as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason as CFString,
            &assertionID
        )
        guard result == kIOReturnSuccess else {
            // Not fatal: the task still runs, the Mac just might idle-sleep during a long run.
            Log.scheduler.error("IOPMAssertionCreateWithName(\(type, privacy: .public)) failed (\(result, privacy: .public)) for '\(reason, privacy: .public)'")
            return PowerAssertionToken(assertionID: nil, reason: reason)
        }
        Log.scheduler.debug("Power assertion \(assertionID) (\(type, privacy: .public)) taken: \(reason, privacy: .public)")
        return PowerAssertionToken(assertionID: assertionID, reason: reason)
    }
}

/// A held assertion. `release()` is thread-safe and idempotent; `deinit` releases as a safety net so a
/// forgotten handle can't keep the Mac awake forever.
///
/// Sendable without `@unchecked`: the only mutable state (the assertion id) lives inside an
/// `OSAllocatedUnfairLock`, which is itself `Sendable`.
final class PowerAssertionToken: PowerAssertionHandle {
    /// nil once released (or if creation failed).
    private let state: OSAllocatedUnfairLock<IOPMAssertionID?>
    let reason: String

    init(assertionID: IOPMAssertionID?, reason: String) {
        self.state = OSAllocatedUnfairLock(initialState: assertionID)
        self.reason = reason
    }

    /// True until `release()` is called (false if the assertion couldn't be created).
    var isHeld: Bool { state.withLock { $0 != nil } }

    /// The IOKit id while held; exposed for tests.
    var assertionID: IOPMAssertionID? { state.withLock { $0 } }

    func release() {
        // Take the id out under the lock so exactly one caller releases it.
        guard let id = state.withLock({ current -> IOPMAssertionID? in
            defer { current = nil }
            return current
        }) else { return }
        let result = IOPMAssertionRelease(id)
        if result != kIOReturnSuccess {
            Log.scheduler.error("IOPMAssertionRelease(\(id)) failed: \(result, privacy: .public)")
        } else {
            Log.scheduler.debug("Power assertion \(id) released: \(self.reason, privacy: .public)")
        }
    }

    deinit {
        release()
    }
}
