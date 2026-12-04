import Foundation
import Testing
@testable import AppCore

@Suite("Run notifications")
struct NotificationDecisionTests {
    static func task(success: Bool, failure: Bool) -> ScheduledTask {
        var t = ExecFixtures.task(.shell(ShellActionConfig(command: "true")))
        t.notifyOnSuccess = success
        t.notifyOnFailure = failure
        return t
    }

    @Test(arguments: RunStatus.allCases)
    func shouldNotify(status: RunStatus) {
        let expectedOnFailureOnly = status.isFailure
        let expectedOnSuccessOnly = status == .success
        #expect(RunNotificationContent.shouldNotify(status: status, task: Self.task(success: false, failure: true)) == expectedOnFailureOnly)
        #expect(RunNotificationContent.shouldNotify(status: status, task: Self.task(success: true, failure: false)) == expectedOnSuccessOnly)
        #expect(!RunNotificationContent.shouldNotify(status: status, task: Self.task(success: false, failure: false)))
    }

    @Test func skippedMissedAndPausedNeverNotify() {
        let both = Self.task(success: true, failure: true)
        #expect(!RunNotificationContent.shouldNotify(status: .skippedMissed, task: both))
        #expect(!RunNotificationContent.shouldNotify(status: .skippedPaused, task: both))
        #expect(RunNotificationContent.shouldNotify(status: .skippedNoNetwork, task: both))
        #expect(RunNotificationContent.shouldNotify(status: .timedOut, task: both))
    }

    @Test func contentUsesTaskNameStatusAndFirstLine() {
        let start = Date(timeIntervalSince1970: 0)
        let record = RunRecord(taskId: UUID(), taskName: "Morning warmup", trigger: .scheduled, startedAt: start,
                               finishedAt: start.addingTimeInterval(3), status: .failed, attempts: 3, exitCode: 1,
                               stdout: "ignored", stderr: "\n  error: not logged in\nmore", errorMessage: nil)
        let content = RunNotificationContent(record: record)
        #expect(content.title == "Morning warmup — Failed")
        #expect(content.body == "error: not logged in")
        #expect(content.userInfo == ["runId": record.id.uuidString, "taskId": record.taskId.uuidString])

        var quiet = record
        quiet.status = .success
        quiet.stdout = nil
        quiet.stderr = nil
        #expect(RunNotificationContent(record: quiet).body == "Success")
    }

    @MainActor
    @Test func serviceIsInertInTests() async throws {
        let service = NotificationService()
        service.install()
        #expect(await service.requestAuthorizationIfNeeded() == false)
        try await service.post(title: "x", body: "y", userInfo: [:])
        let record = RunRecord(taskId: UUID(), taskName: "t", trigger: .manual, startedAt: Date(), finishedAt: Date(),
                               status: .failed, attempts: 1)
        await service.notifyRunFinished(record, task: Self.task(success: false, failure: true))
    }
}
