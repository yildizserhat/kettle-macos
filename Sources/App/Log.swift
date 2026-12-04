import os

/// Unified logging. View live with:
///   log stream --level debug --predicate 'subsystem == "com.serhat.kettle"'
enum Log {
    static let subsystem = AppInfo.bundleIdentifier

    static let app = Logger(subsystem: subsystem, category: "app")
    static let scheduler = Logger(subsystem: subsystem, category: "scheduler")
    static let actions = Logger(subsystem: subsystem, category: "actions")
    static let wake = Logger(subsystem: subsystem, category: "wake")
    static let ui = Logger(subsystem: subsystem, category: "ui")
    static let persistence = Logger(subsystem: subsystem, category: "persistence")
}
