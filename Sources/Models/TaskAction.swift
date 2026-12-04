import Foundation

/// What a task does. One case per action type; each runner lives in `Sources/Actions/`.
///
/// JSON shape (stable, hand-written so it stays readable):
///   { "type": "claude", "config": { "prompt": "hi", … } }
enum TaskAction: Codable, Hashable, Sendable {
    case claude(ClaudeActionConfig)
    case shell(ShellActionConfig)
    case openURL(OpenURLActionConfig)
    case openApp(OpenAppActionConfig)
    case notify(NotifyActionConfig)

    var kind: TaskActionKind {
        switch self {
        case .claude: .claude
        case .shell: .shell
        case .openURL: .openURL
        case .openApp: .openApp
        case .notify: .notify
        }
    }

    /// A fresh default action of the given kind (used by the editor's type picker).
    static func defaultAction(for kind: TaskActionKind) -> TaskAction {
        switch kind {
        case .claude: .claude(ClaudeActionConfig())
        case .shell: .shell(ShellActionConfig())
        case .openURL: .openURL(OpenURLActionConfig())
        case .openApp: .openApp(OpenAppActionConfig())
        case .notify: .notify(NotifyActionConfig())
        }
    }

    private enum CodingKeys: String, CodingKey { case type, config }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(TaskActionKind.self, forKey: .type) {
        case .claude: self = .claude(try c.decode(ClaudeActionConfig.self, forKey: .config))
        case .shell: self = .shell(try c.decode(ShellActionConfig.self, forKey: .config))
        case .openURL: self = .openURL(try c.decode(OpenURLActionConfig.self, forKey: .config))
        case .openApp: self = .openApp(try c.decode(OpenAppActionConfig.self, forKey: .config))
        case .notify: self = .notify(try c.decode(NotifyActionConfig.self, forKey: .config))
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .type)
        switch self {
        case .claude(let config): try c.encode(config, forKey: .config)
        case .shell(let config): try c.encode(config, forKey: .config)
        case .openURL(let config): try c.encode(config, forKey: .config)
        case .openApp(let config): try c.encode(config, forKey: .config)
        case .notify(let config): try c.encode(config, forKey: .config)
        }
    }
}

enum TaskActionKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude, shell, openURL, openApp, notify

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: "AI prompt"
        case .shell: "Shell command"
        case .openURL: "Open URL"
        case .openApp: "Open application"
        case .notify: "Notification"
        }
    }

    /// SF Symbol for lists and pickers.
    var symbolName: String {
        switch self {
        case .claude: "sparkles"
        case .shell: "terminal"
        case .openURL: "link"
        case .openApp: "app.badge"
        case .notify: "bell"
        }
    }

    /// `requiresNetwork` defaults to true for Claude, false otherwise.
    var requiresNetworkByDefault: Bool { self == .claude }
}

/// Runs `claude -p <prompt> <extraArguments…>` (argument array, never through a shell).
/// The command-line AI tool an "AI prompt" task runs.
enum AITool: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude, codex, gemini

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .gemini: "Gemini"
        }
    }
    /// Executable name looked up on PATH.
    var executableName: String { rawValue }

    /// argv (after the executable) for a one-shot, non-interactive run.
    /// - claude: `claude -p <prompt> <extra…>`
    /// - codex:  `codex exec --skip-git-repo-check <extra…> <prompt>` (codex refuses to run outside a git
    ///   repo without that flag; the default working directory is your home folder)
    /// - gemini: `gemini <extra…> -p <prompt>`
    func arguments(prompt: String, extra: [String]) -> [String] {
        switch self {
        case .claude: ["-p", prompt] + extra
        case .codex: ["exec", "--skip-git-repo-check"] + extra + [prompt]
        case .gemini: extra + ["-p", prompt]
        }
    }

    /// Shown under the prompt field.
    var commandSummary: String {
        switch self {
        case .claude: "claude -p \"<prompt>\""
        case .codex: "codex exec \"<prompt>\""
        case .gemini: "gemini -p \"<prompt>\""
        }
    }
}

/// Config of an "AI prompt" task (the JSON type stays "claude" so older files keep loading).
struct ClaudeActionConfig: Codable, Hashable, Sendable {
    var tool: AITool = .claude
    var prompt: String = "hi"
    /// Extra CLI arguments, one element per argument (no shell parsing at run time).
    var extraArguments: [String] = []
    /// Absolute path; nil = the user's home directory.
    var workingDirectory: String?

    init(tool: AITool = .claude, prompt: String = "hi", extraArguments: [String] = [], workingDirectory: String? = nil) {
        self.tool = tool
        self.prompt = prompt
        self.extraArguments = Self.splitFlagValues(extraArguments)
        self.workingDirectory = workingDirectory
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ClaudeActionConfig()
        tool = try c.decodeIfPresent(AITool.self, forKey: .tool) ?? .claude
        prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? d.prompt
        extraArguments = Self.splitFlagValues(try c.decodeIfPresent([String].self, forKey: .extraArguments) ?? [])
        workingDirectory = try c.decodeIfPresent(String.self, forKey: .workingDirectory)
    }

    /// Repairs tasks saved by an earlier editor that stored a whole line as one argument: an item like
    /// "--model sonnet" (starts with "-", contains spaces, no quotes) becomes "--model", "sonnet".
    /// Claude rejects the joined form ("unknown option '--model sonnet'").
    static func splitFlagValues(_ arguments: [String]) -> [String] {
        arguments.flatMap { arg -> [String] in
            guard arg.hasPrefix("-"), arg.contains(where: \.isWhitespace),
                  !arg.contains("\""), !arg.contains("'") else { return [arg] }
            return arg.split(whereSeparator: \.isWhitespace).map(String.init)
        }
    }
}

/// Runs `/bin/zsh -lc <command>`.
struct ShellActionConfig: Codable, Hashable, Sendable {
    var command: String = ""
    var workingDirectory: String?
}

struct OpenURLActionConfig: Codable, Hashable, Sendable {
    var url: String = "https://"
}

struct OpenAppActionConfig: Codable, Hashable, Sendable {
    /// Absolute path of the `.app` bundle, e.g. "/Applications/Safari.app".
    var appPath: String = ""

    var appName: String {
        appPath.isEmpty ? "" : URL(fileURLWithPath: appPath).deletingPathExtension().lastPathComponent
    }
}

struct NotifyActionConfig: Codable, Hashable, Sendable {
    var title: String = "Reminder"
    var body: String = ""
}
