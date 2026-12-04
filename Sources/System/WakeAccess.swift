import Foundation

/// One-time setup that lets the app schedule one-off wakes without a password prompt.
///
/// Background: `pmset schedule wake …` needs root. Instead of a privileged helper daemon, the setup installs a
/// sudoers rule (via macOS's own admin prompt, once) that allows exactly `/usr/bin/pmset schedule …` for this
/// user without a password. The app then runs `sudo -n /usr/bin/pmset schedule wake "<date>" Kettle`.
/// `-n` = never prompt: if the rule is missing, the command fails instead of hanging.
///
/// The same rule also allows `pmset -a disablesleep 0|1` (exactly those two commands), used by Keep awake's
/// "also with the lid closed" option.
///
/// Trade-off (accepted by the user): any process running as this user can also add/cancel one-off power events
/// and turn lid-close sleep off/on without a password. Nothing else is granted. Revoke with `sudo rm /etc/sudoers.d/kettle-pmset`.
struct WakeAccess: Sendable {
    static let pmsetPath = "/usr/bin/pmset"
    static let sudoPath = "/usr/bin/sudo"

    let runner: any ProcessRunning
    let privileged: any PrivilegedCommandRunning
    var userName: String = NSUserName()

    /// e.g. /etc/sudoers.d/kettle-pmset (macOS's /etc/sudoers includes /private/etc/sudoers.d).
    static var sudoersFile: String { "/etc/sudoers.d/\(AppInfo.name.lowercased())-pmset" }
    /// The same rule as installed before the app was renamed; replaced (removed) when the rule is installed.
    static var previousSudoersFile: String { "/etc/sudoers.d/\(AppInfo.previousName.lowercased())-pmset" }

    /// The rule line, or nil if the user name has unexpected characters (never write a rule we can't vouch for).
    static func sudoersRule(user: String) -> String? {
        guard !user.isEmpty, user.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }) else {
            return nil
        }
        return "\(user) ALL=(root) NOPASSWD: \(pmsetPath) schedule *, \(pmsetPath) -a disablesleep 0, \(pmsetPath) -a disablesleep 1\n"
    }

    /// The two lid commands, as argv for `sudo -n`.
    static func disableSleepArguments(_ disabled: Bool) -> [String] {
        ["-n", pmsetPath, "-a", "disablesleep", disabled ? "1" : "0"]
    }

    static let wakeEntries: Set<String> = ["\(pmsetPath) schedule *"]
    static let lidEntries: Set<String> = ["\(pmsetPath) -a disablesleep 0", "\(pmsetPath) -a disablesleep 1"]

    /// True if `sudo -n` may run `pmset schedule` without a password (i.e. the rule is installed and active).
    func isAuthorized() async -> Bool {
        Self.wakeEntries.isSubset(of: await passwordlessEntries())
    }

    /// True if the installed rule also covers `pmset -a disablesleep 0|1` (rules installed before that option
    /// existed don't; turning the option on reinstalls the rule).
    func canDisableLidSleep() async -> Bool {
        Self.lidEntries.isSubset(of: await passwordlessEntries())
    }

    /// The user's NOPASSWD commands, from `sudo -n -l` (never prompts; read-only).
    ///
    /// Why not `sudo -n -l <command>`: for an admin it succeeds for *any* command, because `(ALL) ALL` allows
    /// it, just with a password. Only the NOPASSWD entries tell whether `sudo -n` will work.
    private func passwordlessEntries() async -> Set<String> {
        let probe = ProcessRequest(executable: URL(fileURLWithPath: Self.sudoPath), arguments: ["-n", "-l"], timeout: 10)
        guard let result = try? await runner.run(probe), result.exitCode == 0, !result.timedOut else { return [] }
        return Self.passwordlessEntries(inSudoList: result.stdout)
    }

    /// Parses `sudo -l` output lines like `    (root) NOPASSWD: /usr/bin/pmset schedule *, /usr/bin/pmset -a …`.
    static func passwordlessEntries(inSudoList output: String) -> Set<String> {
        var entries: Set<String> = []
        for line in output.split(whereSeparator: \.isNewline) {
            guard let range = line.range(of: "NOPASSWD:") else { continue }
            for entry in line[range.upperBound...].split(separator: ",") {
                entries.insert(entry.trimmingCharacters(in: .whitespaces))
            }
        }
        return entries
    }

    /// Root shell command that validates the rule file with `visudo` and installs it (mode 0440, root:wheel).
    /// Also removes the rule file from before the Warmup → Kettle rename, if present.
    static func installCommand(ruleFile: String) -> String? {
        guard ruleFile.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "/._-".contains($0)) }) else { return nil }
        var command = "/usr/sbin/visudo -cf '\(ruleFile)' && /usr/bin/install -m 0440 -o root -g wheel '\(ruleFile)' '\(sudoersFile)'"
        if previousSudoersFile != sudoersFile { command += " && /bin/rm -f '\(previousSudoersFile)'" }
        return command
    }

    /// Shows macOS's admin prompt once and installs the rule.
    func install() async -> PrivilegedCommandOutcome {
        guard let rule = Self.sudoersRule(user: userName) else {
            return .failed("Unexpected user name “\(userName)”; not creating a sudoers rule.")
        }
        let file = FileManager.default.temporaryDirectory.appending(path: "\(AppInfo.name.lowercased())-sudoers-\(UUID().uuidString)")
        do {
            try rule.write(to: file, atomically: true, encoding: .utf8)
        } catch {
            return .failed("Couldn't write the rule file: \(error.localizedDescription)")
        }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let command = Self.installCommand(ruleFile: file.path) else {
            return .failed("Unexpected temporary path \(file.path).")
        }
        return await privileged.runWithAdministratorPrivileges(command)
    }
}
