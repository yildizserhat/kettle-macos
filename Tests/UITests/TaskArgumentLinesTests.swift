import Foundation
import Testing
@testable import AppCore

@Suite("Extra arguments parsing")
struct TaskArgumentLinesTests {
    @Test func splitsLikeACommandLine() {
        #expect(TaskArgumentLines.parse("--model sonnet") == ["--model", "sonnet"])
        #expect(TaskArgumentLines.parse("--model\nsonnet\n") == ["--model", "sonnet"])
        #expect(TaskArgumentLines.parse("  ") == [])
    }

    @Test func quotesKeepSpaces() {
        #expect(TaskArgumentLines.parse(#"--append-system-prompt "be brief please" -x"#) == ["--append-system-prompt", "be brief please", "-x"])
        #expect(TaskArgumentLines.parse("--name 'a \"b\"'") == ["--name", "a \"b\""])
    }

    @Test func undoesSmartDashes() {
        #expect(TaskArgumentLines.parse("\u{2014}model sonnet") == ["--model", "sonnet"])
        #expect(TaskArgumentLines.parse("\u{2013}model") == ["--model"])
        #expect(TaskArgumentLines.parse("a\u{2014}b") == ["a\u{2014}b"])   // only a leading dash is touched
    }

    @Test func formatRoundTrips() {
        for args in [["--model", "sonnet"], ["--x", "with space"], ["--y", "say \"hi\""], ["--z", ""]] {
            #expect(TaskArgumentLines.parse(TaskArgumentLines.format(args)) == args)
        }
    }
}

@Suite("Repairing joined arguments")
struct ClaudeArgumentRepairTests {
    @Test func splitsFlagAndValueSavedAsOneItem() throws {
        let json = #"{"prompt":"hi","extraArguments":["--model sonnet","--verbose","plain text"]}"#
        let config = try JSONDecoder().decode(ClaudeActionConfig.self, from: Data(json.utf8))
        #expect(config.extraArguments == ["--model", "sonnet", "--verbose", "plain text"])
    }

    @Test func leavesQuotedAndNonFlagItemsAlone() {
        #expect(ClaudeActionConfig.splitFlagValues(["--append-system-prompt \"be brief\"", "two words"])
                == ["--append-system-prompt \"be brief\"", "two words"])
    }
}

@Suite("AI tools")
struct AIToolTests {
    @Test func commandLinePerTool() {
        #expect(AITool.claude.arguments(prompt: "hi", extra: ["--model", "sonnet"]) == ["-p", "hi", "--model", "sonnet"])
        #expect(AITool.codex.arguments(prompt: "hi", extra: ["-m", "o3"]) == ["exec", "--skip-git-repo-check", "-m", "o3", "hi"])
        #expect(AITool.gemini.arguments(prompt: "hi", extra: []) == ["-p", "hi"])
    }

    @Test func olderTasksDefaultToClaude() throws {
        let config = try JSONDecoder().decode(ClaudeActionConfig.self, from: Data(#"{"prompt":"hi","extraArguments":[]}"#.utf8))
        #expect(config.tool == .claude)
    }

    @Test func findsOtherToolsOnPath() {
        let locator = ClaudeLocator(homeDirectory: "/Users/t", runner: ProcessRunner(), isExecutable: { $0 == "/opt/node/bin/codex" })
        #expect(locator.resolve(override: nil, environment: ["PATH": "/opt/node/bin"], executable: "codex")?.path == "/opt/node/bin/codex")
        #expect(locator.resolve(override: nil, environment: ["PATH": "/opt/node/bin"], executable: "gemini") == nil)
    }
}
