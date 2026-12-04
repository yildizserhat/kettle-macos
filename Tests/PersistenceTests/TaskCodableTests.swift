import Foundation
import Testing
@testable import AppCore

@Suite("Task JSON coding")
struct TaskCodableTests {
    static let allActions: [TaskAction] = [
        .claude(ClaudeActionConfig(prompt: "say hi", extraArguments: ["--model", "sonnet"], workingDirectory: "/tmp")),
        .shell(ShellActionConfig(command: "echo 'a b' | wc -c", workingDirectory: nil)),
        .openURL(OpenURLActionConfig(url: "https://example.com/path?q=1")),
        .openApp(OpenAppActionConfig(appPath: "/Applications/Safari.app")),
        .notify(NotifyActionConfig(title: "Stretch", body: "Stand up ✨")),
    ]

    @Test func everyActionKindIsCovered() {
        #expect(Set(Self.allActions.map(\.kind)) == Set(TaskActionKind.allCases))
    }

    @Test(arguments: allActions)
    func roundTripsEveryActionKind(action: TaskAction) throws {
        var task = PersistFixtures.task(action: action)
        task.schedule.weekdays = [.monday, .friday]
        task.updatedAt = PersistFixtures.date("2026-02-03T04:05:06Z")
        let file = TasksFile(tasks: [task])

        let data = try JSONStore.makeEncoder().encode(file)
        let decoded = try JSONStore.makeDecoder().decode(TasksFile.self, from: data)

        #expect(decoded.tasks == [task])
        #expect(decoded.schemaVersion == TasksFile.currentSchemaVersion)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"type\" : \"\(action.kind.rawValue)\""))
    }

    @Test func fileContainsSchemaVersion() throws {
        let data = try JSONStore.makeEncoder().encode(TasksFile(tasks: []))
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"schemaVersion\" : 1"))
    }

    @Test func weekdaysAreEncodedSorted() throws {
        var task = PersistFixtures.task()
        task.schedule.weekdays = [.sunday, .wednesday, .monday, .saturday]
        let data = try JSONStore.makeEncoder().encode(task)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let schedule = try #require(object["schedule"] as? [String: Any])
        #expect(schedule["weekdays"] as? [Int] == [1, 3, 6, 7])
    }

    @Test func datesAreISO8601WithMillisecondPrecision() throws {
        let date = Date(timeIntervalSince1970: 1_780_000_000.25)
        let task = PersistFixtures.task(created: date)
        let data = try JSONStore.makeEncoder().encode(task)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"createdAt\" : \"2026-05-28T20:26:40.250Z\""))
        let decoded = try JSONStore.makeDecoder().decode(ScheduledTask.self, from: data)
        #expect(abs(decoded.createdAt.timeIntervalSince(date)) < 0.001)
    }

    @Test func decodesHandWrittenFileWithAllFields() throws {
        let json = """
        {
          "schemaVersion": 1,
          "tasks": [
            {
              "id": "6F9619FF-8B86-D011-B42D-00C04FC964FF",
              "name": "Morning warmup",
              "isEnabled": false,
              "schedule": { "time": { "hour": 5, "minute": 30 }, "weekdays": [5, 1, 3] },
              "action": {
                "type": "claude",
                "config": { "prompt": "hi", "extraArguments": ["--verbose"], "workingDirectory": "~/code" }
              },
              "timeoutSeconds": 300,
              "retryCount": 3,
              "retryDelaySeconds": 45,
              "requiresNetwork": true,
              "notifyOnSuccess": true,
              "notifyOnFailure": false,
              "createdAt": "2026-01-02T03:04:05Z",
              "updatedAt": "2026-01-02T03:04:05.500Z"
            },
            {
              "id": "00000000-0000-0000-0000-000000000002",
              "name": "Open dashboard",
              "isEnabled": true,
              "schedule": { "time": { "hour": 9, "minute": 0 }, "weekdays": [1, 2, 3, 4, 5] },
              "action": { "type": "openURL", "config": { "url": "https://example.com" } },
              "timeoutSeconds": 120,
              "retryCount": 0,
              "retryDelaySeconds": 30,
              "requiresNetwork": false,
              "notifyOnSuccess": false,
              "notifyOnFailure": true,
              "createdAt": "2026-01-02T03:04:05+01:00",
              "updatedAt": "2026-01-02T03:04:05+01:00"
            }
          ]
        }
        """
        let file = try JSONStore.makeDecoder().decode(TasksFile.self, from: Data(json.utf8))
        #expect(file.schemaVersion == 1)
        #expect(file.tasks.count == 2)

        let t = file.tasks[0]
        #expect(t.id == UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
        #expect(t.name == "Morning warmup")
        #expect(t.isEnabled == false)
        #expect(t.schedule.time == TimeOfDay(hour: 5, minute: 30))
        #expect(t.schedule.weekdays == [.monday, .wednesday, .friday])
        #expect(t.action == .claude(ClaudeActionConfig(prompt: "hi", extraArguments: ["--verbose"], workingDirectory: "~/code")))
        #expect(t.timeoutSeconds == 300)
        #expect(t.retryCount == 3)
        #expect(t.retryDelaySeconds == 45)
        #expect(t.requiresNetwork == true)
        #expect(t.notifyOnSuccess == true)
        #expect(t.notifyOnFailure == false)
        #expect(t.createdAt == PersistFixtures.date("2026-01-02T03:04:05Z"))
        #expect(t.updatedAt == PersistFixtures.date("2026-01-02T03:04:05Z").addingTimeInterval(0.5))

        let u = file.tasks[1]
        #expect(u.action == .openURL(OpenURLActionConfig(url: "https://example.com")))
        #expect(u.schedule.weekdays == Weekday.weekdays)
        #expect(u.createdAt == PersistFixtures.date("2026-01-02T02:04:05Z"))
    }
}
