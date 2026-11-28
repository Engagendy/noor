import Foundation

/// Where the user stopped in a matn: the matn and the line at the top of the
/// screen when they left it, plus when (epoch seconds).
///
/// Learn cannot import the app, so it owns this tiny store and the app (the
/// Today "Continue" strip) reads it. One small JSON string under
/// `resume.matn`, the same shape and key Android writes:
///
///     {"id":"matn-bayquniyyah","line":17,"at":1767225600}
public struct MatnResume: Codable, Equatable, Sendable {
    public static let defaultsKey = "resume.matn"

    public let id: String
    public let line: Int
    /// Epoch seconds.
    public let at: Double

    public init(id: String, line: Int, at: Double) {
        self.id = id
        self.line = line
        self.at = at
    }

    /// nil for anything that is not a usable position (bad JSON, empty id,
    /// non-positive line or timestamp).
    public static func decode(_ raw: String?) -> MatnResume? {
        guard let raw, !raw.isEmpty, let data = raw.data(using: .utf8),
              let value = try? JSONDecoder().decode(MatnResume.self, from: data),
              !value.id.isEmpty, value.line >= 1, value.at > 0
        else { return nil }
        return value
    }

    public func encoded() -> String {
        // Sorted keys keep the value byte-stable across platforms and runs.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    public static func load(_ defaults: UserDefaults = .standard) -> MatnResume? {
        decode(defaults.string(forKey: defaultsKey))
    }

    /// Called from the reader's explicit leave / backgrounding handlers —
    /// never from a property observer or a view body.
    public static func save(id: String, line: Int, now: Date = Date(),
                            _ defaults: UserDefaults = .standard) {
        guard line >= 1 else { return }
        defaults.set(MatnResume(id: id, line: line, at: now.timeIntervalSince1970).encoded(),
                     forKey: defaultsKey)
    }

    /// Drops the saved place if it belongs to `id` (the reader went back to
    /// the very start, so there is nothing to continue).
    public static func clear(id: String, _ defaults: UserDefaults = .standard) {
        if load(defaults)?.id == id { defaults.removeObject(forKey: defaultsKey) }
    }
}
