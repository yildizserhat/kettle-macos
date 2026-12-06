import Foundation
import IOKit.ps

/// "Keep awake" (popover): stop the Mac from idle-sleeping, either always or while an AI CLI is working.
enum KeepAwakeMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case off, whileAIWorks, always

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .off: "Off"
        case .whileAIWorks: "While AI works"
        case .always: "Always"
        }
    }
}

/// Detects AI CLIs that are *working* (not just open) from two `ps` snapshots: a claude / codex / gemini
/// process (native binary or `node …` install) counts when it, plus the commands it's running, used ≥ 1 %
/// CPU since the last snapshot.
/// An open-but-idle Claude Code session uses ~0 % CPU; a working one (streaming, running tools, even just
/// showing its spinner) uses a few percent. No hooks or setup needed.
enum AIActivityDetector {
    struct Sample: Equatable, Sendable {
        var pid: Int32
        var cpuSeconds: Double
        var tool: String
    }

    static let toolNames: Set<String> = ["claude", "codex", "gemini"]
    /// Packages that identify a `node …` install of the same tools.
    static let nodePackages = ["@anthropic-ai/claude-code": "claude", "@openai/codex": "codex", "@google/gemini-cli": "gemini"]
    /// Helper processes that share the binary but aren't a working session.
    static let ignoredArguments = ["--chrome-native-host", "--version"]

    /// One line of `ps -axww -o pid=,ppid=,time=,args=`.
    struct Row: Equatable, Sendable {
        var pid: Int32
        var ppid: Int32
        var cpuSeconds: Double
        var args: String
    }

    static let psArguments = ["-axww", "-o", "pid=,ppid=,time=,args="]

    static func parseRows(_ output: String) -> [Row] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let f = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard f.count == 4, let pid = Int32(f[0]), let ppid = Int32(f[1]),
                  let cpu = cpuSeconds(String(f[2])) else { return nil }
            return Row(pid: pid, ppid: ppid, cpuSeconds: cpu, args: String(f[3]))
        }
    }

    /// AI CLI processes only (pid, CPU, tool).
    static func parse(_ output: String) -> [Sample] {
        parseRows(output).compactMap { row in
            tool(forArguments: row.args).map { Sample(pid: row.pid, cpuSeconds: row.cpuSeconds, tool: $0) }
        }
    }

    /// A shell started to run one command (`zsh -c …`, `bash -lc …`): how Claude Code, Codex and Gemini run
    /// commands. Long-lived helpers they start (MCP servers, language servers) aren't started this way, so
    /// they don't count; otherwise an indexing language server would keep the Mac awake while Claude is idle.
    static func isCommandShell(_ args: String) -> Bool {
        let tokens = args.split(separator: " ").prefix(4).map(String.init)
        guard let first = tokens.first,
              ["zsh", "bash", "sh", "dash", "fish"].contains((first as NSString).lastPathComponent.trimmingCharacters(in: CharacterSet(charactersIn: "-")))
        else { return false }
        return tokens.dropFirst().contains { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.hasSuffix("c") }
    }

    /// "claude", "codex", "gemini", or nil when the command line isn't one of them.
    static func tool(forArguments args: String) -> String? {
        if ignoredArguments.contains(where: { args.contains($0) }) { return nil }
        let tokens = args.split(separator: " ").map(String.init)
        guard let first = tokens.first else { return nil }
        // The executable path may contain spaces (the Claude desktop app runs Claude Code from
        // "~/Library/Application Support/Claude/claude-code/<version>/…/claude.app/Contents/MacOS/claude"),
        // so also try the first 2, 3, … tokens joined back together, up to the first option.
        var candidate = ""
        for (index, token) in tokens.enumerated() {
            if index > 0 && (token.hasPrefix("-") || !first.hasPrefix("/")) { break }
            candidate += (index == 0 ? "" : " ") + token
            let name = (candidate as NSString).lastPathComponent
            if toolNames.contains(name) { return name }
        }
        let name = (first as NSString).lastPathComponent
        guard name == "node" || name.hasPrefix("node") else { return nil }
        for (package, tool) in nodePackages where args.contains(package) { return tool }
        // `node /opt/homebrew/bin/claude …` (npm shim)
        if tokens.count > 1 {
            let script = (tokens[1] as NSString).lastPathComponent
            if toolNames.contains(script) { return script }
        }
        return nil
    }

    /// `ps` TIME: "[[dd-]hh:]mm:ss.cc" → seconds.
    static func cpuSeconds(_ text: String) -> Double? {
        var days = 0.0
        var rest = Substring(text)
        if let dash = rest.firstIndex(of: "-") {
            guard let d = Double(rest[..<dash]) else { return nil }
            days = d
            rest = rest[rest.index(after: dash)...]
        }
        let parts = rest.split(separator: ":").map { Double($0) }
        guard !parts.isEmpty, parts.count <= 3, parts.allSatisfy({ $0 != nil }) else { return nil }
        let seconds = parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
        return days * 86_400 + seconds
    }

    /// Tools that used at least `threshold` of one core between two snapshots, counting the tool's own
    /// process plus the commands it runs (`isCommandShell` children and everything under them).
    /// `previous` holds every process's CPU total from the last snapshot; a process missing from it started
    /// since then, so all its CPU time is new.
    static func workingTools(previous: [Int32: Double], rows: [Row], interval: TimeInterval,
                             threshold: Double = 0.01) -> Set<String> {
        guard interval > 0 else { return [] }
        var children: [Int32: [Row]] = [:]
        for row in rows { children[row.ppid, default: []].append(row) }
        func used(_ row: Row) -> Double { max(0, row.cpuSeconds - (previous[row.pid] ?? 0)) }
        func subtree(_ row: Row) -> Double {
            used(row) + (children[row.pid] ?? []).reduce(0) { $0 + subtree($1) }
        }
        var working: Set<String> = []
        for root in rows {
            guard let tool = tool(forArguments: root.args), previous[root.pid] != nil else { continue }
            let commands = (children[root.pid] ?? []).filter { isCommandShell($0.args) }
            let total = used(root) + commands.reduce(0) { $0 + subtree($1) }
            if total / interval >= threshold { working.insert(tool) }
        }
        return working
    }
}

/// Holds a "prevent idle display sleep" power assertion according to the Keep awake mode.
///
/// The display stays on too: with a system-only assertion the screen went dark (and locked) after the
/// display-sleep timeout, which looks exactly like the Mac falling asleep mid-task. This only blocks *idle*
/// sleep: closing the lid (without an external display, unless the lid option is on) or choosing Sleep still
/// sleeps the Mac.
@Observable
@MainActor
final class KeepAwakeManager {
    /// True while the assertion is held.
    private(set) var isKeepingAwake = false
    /// AI tools seen working in the last poll (for the popover), e.g. ["claude"].
    private(set) var workingTools: Set<String> = []

    /// Keep the Mac awake this long after the last sign of work (covers pauses, e.g. waiting for an answer).
    static let grace: TimeInterval = 10 * 60
    static let pollInterval: Duration = .seconds(10)

    @ObservationIgnored private let runner: any ProcessRunning
    @ObservationIgnored private let power: any PowerAssertionProviding
    @ObservationIgnored private let mode: @MainActor () -> KeepAwakeMode
    @ObservationIgnored private let lidOption: @MainActor () -> Bool
    @ObservationIgnored private var powerSource: CFRunLoopSource?
    @ObservationIgnored private var isApplyingLid = false
    /// Set while the app has lid-close sleep turned off, so a crash can be undone at the next launch.
    @ObservationIgnored private let lidMarkerKey = "lidSleepDisabledByApp"

    /// True while closing the lid won't sleep the Mac (we set `pmset disablesleep 1`).
    private(set) var isLidSleepDisabled = false
    /// Mirrors the power adapter state for the popover.
    private(set) var isOnACPower = KeepAwakeManager.readIsOnACPower()
    private(set) var lidProblem: String?
    /// Called when turning lid sleep off fails for lack of permission, so the switch can go back off.
    @ObservationIgnored var onLidPermissionMissing: (@MainActor () -> Void)?
    @ObservationIgnored private var assertion: (any PowerAssertionHandle)?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var previous: [Int32: Double] = [:]
    @ObservationIgnored private var previousAt: Date?
    @ObservationIgnored private var lastWorkAt: Date?

    init(runner: any ProcessRunning, power: any PowerAssertionProviding, mode: @escaping @MainActor () -> KeepAwakeMode,
         lidOption: @escaping @MainActor () -> Bool = { false }) {
        self.runner = runner
        self.power = power
        self.mode = mode
        self.lidOption = lidOption
    }

    /// Call once at launch: undoes a lid setting left behind by a crash, watches the power adapter, applies the mode.
    func start() {
        if UserDefaults.standard.bool(forKey: lidMarkerKey) {
            Log.app.notice("Lid-close sleep was left off by a previous run; turning it back on")
            isLidSleepDisabled = true   // so `applyLid` actually runs `disablesleep 0`
            Task { await applyLid(false) }
        }
        observePowerSource()
        update()
    }

    /// Call whenever the mode or lid option changes.
    func update() {
        lidProblem = nil
        defer { evaluateLid() }
        switch mode() {
        case .off:
            stopPolling()
            setAwake(false)
        case .always:
            stopPolling()
            setAwake(true)
        case .whileAIWorks:
            startPolling()
        }
    }

    /// App is quitting: release everything, and turn lid-close sleep back on synchronously (no time for async).
    func stop() {
        stopPolling()
        setAwake(false)
        if isLidSleepDisabled || UserDefaults.standard.bool(forKey: lidMarkerKey) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: WakeAccess.sudoPath)
            process.arguments = WakeAccess.disableSleepArguments(false)
            if (try? process.run()) != nil {
                let deadline = Date().addingTimeInterval(3)
                while process.isRunning && Date() < deadline { usleep(20_000) }
                if process.terminationStatus == 0 { UserDefaults.standard.removeObject(forKey: lidMarkerKey) }
            }
            isLidSleepDisabled = false
        }
    }

    // MARK: Lid

    /// Lid-close sleep is turned off only while keeping awake, with the option on, on the power adapter.
    nonisolated static func shouldDisableLidSleep(keepingAwake: Bool, lidOption: Bool, onACPower: Bool) -> Bool {
        keepingAwake && lidOption && onACPower
    }

    nonisolated static func readIsOnACPower() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return true }
        return (type as String) == kIOPMACPowerKey
    }

    /// Re-evaluates the lid setting right away when the power adapter is plugged in or out, so unplugging
    /// restores normal lid sleep immediately rather than at the next poll.
    private func observePowerSource() {
        guard powerSource == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            MainActor.assumeIsolated {
                let manager = Unmanaged<KeepAwakeManager>.fromOpaque(context).takeUnretainedValue()
                manager.isOnACPower = KeepAwakeManager.readIsOnACPower()
                manager.evaluateLid()
            }
        }, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        powerSource = source
    }

    private func evaluateLid() {
        let want = Self.shouldDisableLidSleep(keepingAwake: isKeepingAwake, lidOption: lidOption(), onACPower: isOnACPower)
        guard want != isLidSleepDisabled, !isApplyingLid, !(want && lidProblem != nil) else { return }
        Task { await applyLid(want) }
    }

    private func applyLid(_ disable: Bool) async {
        isApplyingLid = true
        defer { isApplyingLid = false }
        if disable { UserDefaults.standard.set(true, forKey: lidMarkerKey) }
        let request = ProcessRequest(executable: URL(fileURLWithPath: WakeAccess.sudoPath),
                                     arguments: WakeAccess.disableSleepArguments(disable), timeout: 10)
        let result = try? await runner.run(request)
        if let result, result.exitCode == 0, !result.timedOut {
            isLidSleepDisabled = disable
            lidProblem = nil
            if !disable { UserDefaults.standard.removeObject(forKey: lidMarkerKey) }
            Log.app.info("Lid-close sleep \(disable ? "off" : "on", privacy: .public)")
        } else {
            if disable { UserDefaults.standard.removeObject(forKey: lidMarkerKey) }
            lidProblem = "Couldn't change lid sleep: permission missing."
            if disable { onLidPermissionMissing?() }
            Log.app.error("pmset disablesleep \(disable ? 1 : 0) failed: \(result?.stderr ?? "didn't run", privacy: .public)")
        }
        // The wanted state may have changed while the command ran.
        let want = Self.shouldDisableLidSleep(keepingAwake: isKeepingAwake, lidOption: lidOption(), onACPower: isOnACPower)
        if want != isLidSleepDisabled && lidProblem == nil { await applyLid(want) }
    }

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.poll()
                try? await Task.sleep(for: Self.pollInterval)
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
        previous = [:]
        previousAt = nil
        lastWorkAt = nil
        workingTools = []
    }

    private func poll() async {
        let request = ProcessRequest(executable: URL(fileURLWithPath: "/bin/ps"), arguments: AIActivityDetector.psArguments,
                                     timeout: 5, terminationGrace: 1)
        guard let result = try? await runner.run(request), result.exitCode == 0, mode() == .whileAIWorks else { return }
        let now = Date()
        let rows = AIActivityDetector.parseRows(result.stdout)
        let working = previousAt.map {
            AIActivityDetector.workingTools(previous: previous, rows: rows, interval: now.timeIntervalSince($0))
        } ?? []
        previous = Dictionary(rows.map { ($0.pid, $0.cpuSeconds) }, uniquingKeysWith: max)
        previousAt = now
        workingTools = working
        if !working.isEmpty { lastWorkAt = now }
        setAwake(lastWorkAt.map { now.timeIntervalSince($0) < Self.grace } ?? false)
    }

    private func setAwake(_ awake: Bool) {
        defer { evaluateLid() }
        guard awake != isKeepingAwake else { return }
        isKeepingAwake = awake
        if awake {
            assertion = power.preventDisplaySleep(reason: "\(AppInfo.name): Keep awake")
            Log.app.info("Keep awake: on")
        } else {
            assertion?.release()
            assertion = nil
            Log.app.info("Keep awake: off")
        }
    }
}
