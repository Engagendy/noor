import Foundation
import Learn

/// Where the user stopped in a hadith book: the last hadith they had open in
/// the detail pager. Stored as one small JSON string under `resume.hadith`,
/// the same key and shape Android uses:
///
///     {"at":1767225600,"book":3,"collection":"bukhari","number":"1234"}
///
/// (`at` = epoch seconds; `number` is the hadith's number as the pack prints
/// it, so it round-trips non-numeric numbers too.)
struct HadithResume: Codable, Equatable {
    static let defaultsKey = "resume.hadith"

    let collection: String
    let book: Int
    let number: String
    let at: Double

    /// nil for anything that is not a usable position.
    static func decode(_ raw: String?) -> HadithResume? {
        guard let raw, !raw.isEmpty, let data = raw.data(using: .utf8),
              let value = try? JSONDecoder().decode(HadithResume.self, from: data),
              HadithCollectionID(rawValue: value.collection) != nil,
              value.book >= 0, !value.number.isEmpty, value.at > 0
        else { return nil }
        return value
    }

    func encoded() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    static func load(_ defaults: UserDefaults = .standard) -> HadithResume? {
        decode(defaults.string(forKey: defaultsKey))
    }

    /// Called when a hadith is shown in the detail pager (appear / swipe) —
    /// view handlers, never a property observer or a body.
    static func save(collection: HadithCollectionID, book: Int, number: String,
                     now: Date = Date(), _ defaults: UserDefaults = .standard) {
        defaults.set(HadithResume(collection: collection.rawValue, book: book, number: number,
                                  at: now.timeIntervalSince1970).encoded(),
                     forKey: defaultsKey)
    }
}

/// One card of Today's "Continue" strip, with the moment it was last used.
/// Reading and listening carry no payload: the strip resolves them from the
/// reader's / player's own defaults, exactly as the old cards did.
enum ResumeItem: Equatable, Identifiable {
    case reading(at: Double)
    case listening(surah: Int, ayah: Int, at: Double)
    case hadith(HadithResume)
    case matn(MatnResume)

    var at: Double {
        switch self {
        case .reading(let at): at
        case .listening(_, _, let at): at
        case .hadith(let value): value.at
        case .matn(let value): value.at
        }
    }

    /// Tie-break when two timestamps are equal (or both unknown, 0): the
    /// order the strip has always listed things in.
    var priority: Int {
        switch self {
        case .reading: 0
        case .listening: 1
        case .hadith: 2
        case .matn: 3
        }
    }

    var id: String {
        switch self {
        case .reading: "reading"
        case .listening: "listening"
        case .hadith: "hadith"
        case .matn: "matn"
        }
    }
}

/// Pure ordering rules for the strip.
enum ResumeStrip {
    static let cap = 4

    /// Most recent first, ties by `priority`, at most `cap`.
    static func ordered(_ items: [ResumeItem], cap: Int = ResumeStrip.cap) -> [ResumeItem] {
        let sorted = items.sorted {
            $0.at != $1.at ? $0.at > $1.at : $0.priority < $1.priority
        }
        return Array(sorted.prefix(cap))
    }

    /// Builds the strip from the raw saved values, dropping whatever cannot
    /// be opened: a hadith whose pack is gone, a matn that no longer ships,
    /// a listening position with no ayah.
    static func build(
        readingAt: Double?,
        listeningSurah: Int, listeningAyah: Int, listeningAt: Double,
        hadith: HadithResume?, hadithPackReady: (HadithCollectionID) -> Bool,
        matn: MatnResume?, matnExists: (String) -> Bool,
        cap: Int = ResumeStrip.cap
    ) -> [ResumeItem] {
        var items: [ResumeItem] = []
        if let readingAt { items.append(.reading(at: readingAt)) }
        if listeningSurah > 0, listeningAyah > 0 {
            items.append(.listening(surah: listeningSurah, ayah: listeningAyah, at: listeningAt))
        }
        if let hadith, let collection = HadithCollectionID(rawValue: hadith.collection),
           hadithPackReady(collection) {
            items.append(.hadith(hadith))
        }
        if let matn, matnExists(matn.id) { items.append(.matn(matn)) }
        return ordered(items, cap: cap)
    }
}
