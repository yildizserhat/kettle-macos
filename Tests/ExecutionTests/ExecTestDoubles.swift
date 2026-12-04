import Foundation
@testable import AppCore

/// Records every request and answers with a canned result (never launches anything).
actor ExecRecordingRunner: ProcessRunning {
    private(set) var requests: [ProcessRequest] = []
    private let respond: @Sendable (ProcessRequest) throws -> ProcessResult

    init(respond: @escaping @Sendable (ProcessRequest) throws -> ProcessResult = { _ in .execOK() }) {
        self.respond = respond
    }

    func run(_ request: ProcessRequest) async throws -> ProcessResult {
        requests.append(request)
        return try respond(request)
    }
}

extension ProcessResult {
    static func execOK(stdout: String = "", stderr: String = "") -> ProcessResult {
        ProcessResult(exitCode: 0, stdout: stdout, stderr: stderr, timedOut: false, duration: 0.1)
    }
}

/// Thread-safe log for fakes. `@unchecked Sendable`: all access goes through `lock`.
final class ExecCallLog<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Element] = []

    func append(_ item: Element) { lock.lock(); items.append(item); lock.unlock() }
    var all: [Element] { lock.lock(); defer { lock.unlock() }; return items }
}

struct ExecFakeWorkspace: WorkspaceOpening {
    let openedURLs = ExecCallLog<URL>()
    let openedApps = ExecCallLog<URL>()
    var openResult = true
    var appError: (any Error & Sendable)?

    func open(_ url: URL) async -> Bool { openedURLs.append(url); return openResult }

    func openApplication(at url: URL) async throws {
        openedApps.append(url)
        if let appError { throw appError }
    }
}

struct ExecFakeNotifier: NotificationPosting {
    struct Post: Sendable, Equatable { var title: String; var body: String; var userInfo: [String: String] }
    let posts = ExecCallLog<Post>()
    var error: (any Error & Sendable)?

    func post(title: String, body: String, userInfo: [String: String]) async throws {
        posts.append(Post(title: title, body: body, userInfo: userInfo))
        if let error { throw error }
    }
}

struct ExecTestError: Error, LocalizedError, Sendable {
    var message = "boom"
    var errorDescription: String? { message }
}

enum ExecFixtures {
    static let home = "/Users/tester"

    static func task(_ action: TaskAction, timeout: Int = 120) -> ScheduledTask {
        ScheduledTask(name: "Test task", schedule: Schedule(time: TimeOfDay(hour: 9, minute: 0)), action: action,
                      timeoutSeconds: timeout, createdAt: Date(timeIntervalSince1970: 0))
    }
}
