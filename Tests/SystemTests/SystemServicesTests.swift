import Foundation
import IOKit.pwr_mgt
import ServiceManagement
import Testing
@testable import AppCore

@Suite("Power assertion")
struct PowerAssertionTests {
    /// Creating an assertion is harmless (it only blocks idle sleep while held) and it is released right away.
    @Test func acquireAndReleaseExactlyOnce() throws {
        let handle = PowerAssertion().preventIdleSleep(reason: "\(AppInfo.name) unit test")
        let token = try #require(handle as? PowerAssertionToken)
        #expect(token.isHeld)
        let id = try #require(token.assertionID)
        // IOKit knows the assertion while it is held.
        let properties = IOPMAssertionCopyProperties(id)?.takeRetainedValue()
        #expect(properties != nil)

        token.release()
        #expect(!token.isHeld)
        token.release() // second release is a no-op
        #expect(!token.isHeld)
    }

    /// Keep awake holds the display on (so the screen doesn't go dark mid-task); task runs only block system sleep.
    @Test func displayAssertionKeepsTheScreenOn() throws {
        let display = try #require(PowerAssertion().preventDisplaySleep(reason: "\(AppInfo.name) unit test") as? PowerAssertionToken)
        let system = try #require(PowerAssertion().preventIdleSleep(reason: "\(AppInfo.name) unit test") as? PowerAssertionToken)
        defer { display.release(); system.release() }
        func type(_ token: PowerAssertionToken) throws -> String? {
            let id = try #require(token.assertionID)
            let properties = IOPMAssertionCopyProperties(id)?.takeRetainedValue() as? [String: Any]
            return properties?[kIOPMAssertionTypeKey] as? String
        }
        #expect(try type(display) == kIOPMAssertionTypePreventUserIdleDisplaySleep)
        #expect(try type(system) == kIOPMAssertionTypePreventUserIdleSystemSleep)
    }

    @Test func failedCreationIsANoOpHandle() {
        let token = PowerAssertionToken(assertionID: nil, reason: "none")
        #expect(!token.isHeld)
        token.release()
    }
}

@Suite("Network monitor")
struct NetworkMonitorTests {
    // `NetworkMonitor(monitor: nil)` never touches the real network; status comes from `receive(isSatisfied:)`.

    @Test func returnsImmediatelyWhenSatisfied() async {
        let monitor = NetworkMonitor(monitor: nil)
        monitor.receive(isSatisfied: true)
        #expect(await monitor.waitForNetwork(timeout: 60))
        #expect(monitor.pendingWaiterCount == 0)
    }

    @Test func resumesOnFirstSatisfiedUpdate() async {
        let monitor = NetworkMonitor(monitor: nil)
        async let result = monitor.waitForNetwork(timeout: 60)
        while monitor.pendingWaiterCount == 0 { await Task.yield() }
        monitor.receive(isSatisfied: false) // unsatisfied updates don't resume
        #expect(monitor.pendingWaiterCount == 1)
        monitor.receive(isSatisfied: true)
        #expect(await result)
        #expect(monitor.pendingWaiterCount == 0)
    }

    @Test func timesOut() async {
        let monitor = NetworkMonitor(monitor: nil)
        let start = Date()
        #expect(await monitor.waitForNetwork(timeout: 0.2) == false)
        #expect(Date().timeIntervalSince(start) < 5)
        #expect(monitor.pendingWaiterCount == 0)
        monitor.receive(isSatisfied: true) // late update after timeout must not double-resume
    }

    @Test func zeroTimeoutReturnsCurrentState() async {
        let monitor = NetworkMonitor(monitor: nil)
        #expect(await monitor.waitForNetwork(timeout: 0) == false)
    }

    @Test func cancellationResumesWithFalse() async {
        let monitor = NetworkMonitor(monitor: nil)
        let task = Task { await monitor.waitForNetwork(timeout: 60) }
        while monitor.pendingWaiterCount == 0 { await Task.yield() }
        task.cancel()
        #expect(await task.value == false)
        #expect(monitor.pendingWaiterCount == 0)
    }

    @Test func alreadyCancelledTaskReturnsFalse() async {
        let monitor = NetworkMonitor(monitor: nil)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await monitor.waitForNetwork(timeout: 60)
        }
        #expect(await task.value == false)
        #expect(monitor.pendingWaiterCount == 0)
    }

    @Test func manyWaitersAllResume() async {
        let monitor = NetworkMonitor(monitor: nil)
        await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<20 { group.addTask { await monitor.waitForNetwork(timeout: 60) } }
            while monitor.pendingWaiterCount < 20 { await Task.yield() }
            monitor.receive(isSatisfied: true)
            for await result in group { #expect(result) }
        }
    }
}

@Suite("Login item")
struct LoginItemStatusTests {
    // Never calls register()/unregister(): only the status mapping is tested.
    @Test func mapsEveryServiceManagementStatus() {
        #expect(LoginItemStatus(SMAppService.Status.enabled) == .enabled)
        #expect(LoginItemStatus(SMAppService.Status.notRegistered) == .notRegistered)
        #expect(LoginItemStatus(SMAppService.Status.requiresApproval) == .requiresApproval)
        #expect(LoginItemStatus(SMAppService.Status.notFound) == .notFound)
        #expect(LoginItemStatus.requiresApproval.isOn)
        #expect(!LoginItemStatus.notFound.isOn)
    }
}
