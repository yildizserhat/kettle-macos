import Foundation
import Testing
@testable import AppCore

@Suite("Keep awake: AI activity")
struct KeepAwakeTests {
    @Test func recognizesAICommandLines() {
        let t = AIActivityDetector.tool(forArguments:)
        #expect(t("claude") == "claude")
        #expect(t("/Users/me/.local/bin/claude --resume") == "claude")
        #expect(t("/Users/me/Library/Application Support/Claude/claude-code/2.1.331/5cdc/claude.app/Contents/MacOS/claude --output-format stream-json") == "claude")
        #expect(t("/opt/homebrew/bin/codex exec hi") == "codex")
        #expect(t("node /opt/homebrew/lib/node_modules/@google/gemini-cli/dist/index.js") == "gemini")
        #expect(t("/opt/homebrew/Cellar/node/26/bin/node /opt/homebrew/bin/claude") == "claude")
        #expect(t("/Users/me/.local/bin/claude --chrome-native-host") == nil)
        #expect(t("/Applications/Claude.app/Contents/MacOS/Claude") == nil)
        #expect(t("/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper --type=gpu") == nil)
        #expect(t("/opt/homebrew/bin/node server.js") == nil)
        #expect(t("vim claude.md") == nil)
    }

    @Test func parsesPsTime() {
        #expect(AIActivityDetector.cpuSeconds("0:00.29") == 0.29)
        #expect(AIActivityDetector.cpuSeconds("5:44.78") == 344.78)
        #expect(AIActivityDetector.cpuSeconds("1:02:03.50") == 3723.5)
        #expect(AIActivityDetector.cpuSeconds("2-00:00:01.00") == 172_801)
        #expect(AIActivityDetector.cpuSeconds("x") == nil)
    }

    @Test func parsesPsOutput() {
        let output = """
          33416 32754   5:44.78 claude
          27522     1  26:25.37 /Applications/Claude.app/Contents/MacOS/Claude
          53592 53562   0:19.23 /Users/me/.local/bin/claude --chrome-native-host
            901   900   0:01.00 /opt/homebrew/bin/codex
        """
        #expect(AIActivityDetector.parse(output) == [
            .init(pid: 33416, cpuSeconds: 344.78, tool: "claude"),
            .init(pid: 901, cpuSeconds: 1, tool: "codex"),
        ])
        #expect(AIActivityDetector.parseRows(output).first == .init(pid: 33416, ppid: 32754, cpuSeconds: 344.78, args: "claude"))
    }

    @Test func recognizesCommandShells() {
        #expect(AIActivityDetector.isCommandShell("/bin/zsh -c source ~/.claude/shell-snapshots/x.sh && eval 'make test'"))
        #expect(AIActivityDetector.isCommandShell("bash -lc npm test"))
        #expect(!AIActivityDetector.isCommandShell("npm exec chrome-devtools-mcp@1.11.0"))
        #expect(!AIActivityDetector.isCommandShell("/Applications/Xcode.app/Contents/Developer/usr/bin/sourcekit-lsp"))
        #expect(!AIActivityDetector.isCommandShell("/bin/zsh"))
    }

    typealias Row = AIActivityDetector.Row

    @Test func busyClaudeIsWorking() {
        let rows = [Row(pid: 1, ppid: 0, cpuSeconds: 100.3, args: "claude"),         // 3 % over 10 s
                    Row(pid: 2, ppid: 0, cpuSeconds: 50.01, args: "codex")]          // 0.1 %
        #expect(AIActivityDetector.workingTools(previous: [1: 100, 2: 50], rows: rows, interval: 10) == ["claude"])
    }

    @Test func longCommandCountsEvenWhenClaudeIsQuiet() {
        let rows = [
            Row(pid: 1, ppid: 0, cpuSeconds: 100, args: "/x/claude.app/Contents/MacOS/claude --output-format stream-json"),
            Row(pid: 2, ppid: 1, cpuSeconds: 1, args: "/bin/zsh -c source snap.sh && eval 'make test'"),
            Row(pid: 3, ppid: 2, cpuSeconds: 8, args: "xcodebuild test"),           // new since last snapshot
        ]
        #expect(AIActivityDetector.workingTools(previous: [1: 100, 2: 1], rows: rows, interval: 10) == ["claude"])
    }

    @Test func busyHelperServersDontCount() {
        let rows = [
            Row(pid: 1, ppid: 0, cpuSeconds: 100, args: "claude"),
            Row(pid: 2, ppid: 1, cpuSeconds: 60, args: "/Applications/Xcode.app/Contents/Developer/usr/bin/sourcekit-lsp"),
            Row(pid: 3, ppid: 1, cpuSeconds: 30, args: "npm exec chrome-devtools-mcp@1.11.0"),
        ]
        #expect(AIActivityDetector.workingTools(previous: [1: 100, 2: 50, 3: 20], rows: rows, interval: 10).isEmpty)
    }

    @Test func toolFirstSeenNeedsABaseline() {
        let rows = [Row(pid: 9, ppid: 0, cpuSeconds: 500, args: "claude")]
        #expect(AIActivityDetector.workingTools(previous: [:], rows: rows, interval: 10).isEmpty)
    }

    @Test func oldSettingsDefaultToWhileAIWorks() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(settings.keepAwake == .whileAIWorks)
    }
}

@Suite("Keep awake: lid closed")
struct KeepAwakeLidTests {
    @Test func lidSleepOffOnlyWhenAllConditionsHold() {
        let f = KeepAwakeManager.shouldDisableLidSleep
        #expect(f(true, true, true))
        #expect(!f(false, true, true))   // not keeping awake
        #expect(!f(true, false, true))   // option off
        #expect(!f(true, true, false))   // on battery
    }

    @Test func lidCommandsMatchTheSudoersRule() throws {
        let rule = try #require(WakeAccess.sudoersRule(user: "me"))
        for disabled in [true, false] {
            let command = WakeAccess.disableSleepArguments(disabled).dropFirst().joined(separator: " ")  // drop "-n"
            #expect(rule.contains(command))
        }
    }

    @Test func lidOptionDefaultsOff() throws {
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).keepAwakeWithLidClosed == false)
    }
}
