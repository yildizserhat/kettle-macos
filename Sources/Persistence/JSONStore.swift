import Foundation

/// Small helpers shared by the JSON-file-backed stores (tasks.json, settings.json, history.jsonl).
///
/// Conventions:
/// - Dates are ISO-8601 strings in UTC with millisecond precision ("2026-12-04T05:30:00.123Z"). Plain
///   ISO-8601 without fractional seconds is also accepted when decoding, so hand-edited files work.
///   (Foundation's built-in `.iso8601` strategy drops sub-second precision, which would turn a 300 ms run
///   into a 0 s or 1 s one after a reload.)
/// - Files are written atomically: `Data.write(options: .atomic)` writes a temporary file in the same
///   directory and `rename(2)`s it over the target, so a crash mid-write never leaves a half-written file.
/// - A file that exists but can't be decoded is never overwritten: it is moved aside to
///   `<name>.corrupt-<timestamp>.json` and the store starts from defaults.
enum JSONStore {
    // MARK: Coding

    /// Encoder for human-readable files: pretty-printed, keys sorted (stable diffs), no `\/` escaping.
    static func makeEncoder(pretty: Bool = true) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty
            ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            : [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(fractionalISO8601))
        }
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = parseDate(string) { return date }
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Expected an ISO-8601 date, got \"\(string)\"")
        }
        return decoder
    }

    /// Parses ISO-8601 with or without fractional seconds.
    static func parseDate(_ string: String) -> Date? {
        if let date = try? fractionalISO8601.parse(string) { return date }
        return try? plainISO8601.parse(string)
    }

    private static let fractionalISO8601 = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let plainISO8601 = Date.ISO8601FormatStyle()

    // MARK: Files

    /// Encodes `value` (pretty) and writes it atomically, creating the parent directory if needed.
    static func write<T: Encodable>(_ value: T, to url: URL) throws {
        let data = try makeEncoder().encode(value)
        try writeAtomically(data, to: url)
    }

    static func writeAtomically(_ data: Data, to url: URL) throws {
        try createParentDirectory(of: url)
        try data.write(to: url, options: .atomic)
    }

    static func createParentDirectory(of url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    /// Result of reading a JSON file.
    enum LoadResult<Value> {
        /// No file yet (first launch).
        case missing
        case loaded(Value)
        /// The file existed but couldn't be read or decoded. It was moved to `movedTo`
        /// (nil if even the move failed: callers must then NOT write to the original path).
        case corrupt(movedTo: URL?, error: any Error)
    }

    /// Reads and decodes `url`. On a decoding/read failure the file is moved aside (see `moveAside`).
    static func load<T: Decodable>(_ type: T.Type, from url: URL, now: Date = Date()) -> LoadResult<T> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        do {
            let data = try Data(contentsOf: url)
            return .loaded(try makeDecoder().decode(T.self, from: data))
        } catch {
            return .corrupt(movedTo: quarantine(url, error: error, now: now), error: error)
        }
    }

    /// Convenience: the decoded value, or `defaultValue` if the file is missing or corrupt.
    static func loadOrDefault<T: Decodable>(_ type: T.Type, from url: URL, default defaultValue: @autoclosure () -> T,
                                            now: Date = Date()) -> T {
        if case .loaded(let value) = load(type, from: url, now: now) { return value }
        return defaultValue()
    }

    /// Logs the problem and moves an unreadable file aside. Returns the new location (nil if the move failed).
    @discardableResult
    static func quarantine(_ url: URL, error: any Error, now: Date = Date()) -> URL? {
        let name = url.lastPathComponent
        Log.persistence.error("Couldn't decode \(name, privacy: .public): \(String(describing: error), privacy: .public)")
        do {
            let destination = try moveAside(url, now: now)
            Log.persistence.error("Moved unreadable \(name, privacy: .public) to \(destination.lastPathComponent, privacy: .public)")
            return destination
        } catch {
            Log.persistence.fault("Couldn't move \(name, privacy: .public) aside: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Renames `dir/tasks.json` to `dir/tasks.corrupt-20261204T053000Z.json` (a numeric suffix is added if taken).
    static func moveAside(_ url: URL, now: Date = Date()) throws -> URL {
        let directory = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension.isEmpty ? "json" : url.pathExtension
        let stamp = timestamp(now)
        var destination = directory.appending(path: "\(base).corrupt-\(stamp).\(ext)")
        var counter = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = directory.appending(path: "\(base).corrupt-\(stamp)-\(counter).\(ext)")
            counter += 1
        }
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }

    /// Compact UTC timestamp safe for file names, e.g. "20261204T053000Z".
    static func timestamp(_ date: Date) -> String {
        date.formatted(
            Date.ISO8601FormatStyle(dateSeparator: .omitted, dateTimeSeparator: .standard,
                                    timeSeparator: .omitted, timeZone: .gmt))
    }
}
