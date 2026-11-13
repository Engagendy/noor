import Foundation
import Observation

/// One gloss of the غريب القرآن edition: the word or phrase it explains
/// and what it means, anchored to the words of its ayah so the reader can
/// show exactly one meaning for the word that was tapped.
public struct WordMeaning: Equatable, Sendable {
    public let surah: Int
    public let ayah: Int
    /// The phrase as the edition prints it. Kept for matching only — what
    /// the reader DISPLAYS is the verified DB text of `words`.
    public let phrase: String
    public let meaning: String
    /// 1-based word numbers of the ayah this gloss covers (the numbering of
    /// `QuranFlowItem.wordIndex` and the page layout's `position`).
    public let words: ClosedRange<Int>
}

/// The edition's per-ayah text is a list of `﴿phrase﴾: meaning` paragraphs.
public enum WordMeaningParser {
    public struct Gloss: Equatable, Sendable {
        public let phrase: String
        public var meaning: String
    }

    public static func parse(_ text: String) -> [Gloss] {
        var result: [Gloss] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("﴿"), let close = line.firstIndex(of: "﴾") {
                let phrase = line[line.index(after: line.startIndex)..<close]
                    .trimmingCharacters(in: .whitespaces)
                var rest = line[line.index(after: close)...].trimmingCharacters(in: .whitespaces)
                if rest.hasPrefix(":") {
                    rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
                }
                result.append(Gloss(phrase: phrase, meaning: rest))
            } else if !result.isEmpty {
                // A meaning that runs over several lines.
                result[result.count - 1].meaning += "\n" + line
            }
        }
        return result
    }
}

/// Finds which words of an ayah a gloss's phrase covers.
///
/// The edition spells the Quran in a different Uthmani encoding from the
/// bundled text (other sukun and tanwin code points, tatweel carriers,
/// hamza written as a combining mark), so the two are compared FOLDED: down
/// to their bare letters. Folding is used for this comparison only — nothing
/// folded is ever displayed, and no Quran text is produced here.
public enum WordMeaningMatcher {
    /// Bare-letter skeleton of a word. `loose` also drops the long-vowel
    /// letters, which the two encodings sometimes write and sometimes leave
    /// as marks.
    public static func fold(_ word: String, loose: Bool = false) -> String {
        var out = String.UnicodeScalarView()
        for scalar in word.unicodeScalars {
            switch scalar.value {
            case 0x0621, 0x0640, 0x06E5, 0x06E6: continue      // hamza, tatweel, small waw/yeh
            default: break
            }
            guard isLetter(scalar) else { continue }
            let mapped: Unicode.Scalar
            switch scalar.value {
            case 0x0671, 0x0623, 0x0625, 0x0622: mapped = "\u{0627}"   // alef forms
            case 0x0649, 0x0626: mapped = "\u{064A}"                   // alef maqsura, yeh hamza
            case 0x0624: mapped = "\u{0648}"                           // waw hamza
            case 0x0629: mapped = "\u{0647}"                           // teh marbuta
            default: mapped = scalar
            }
            if loose, mapped.value == 0x0627 || mapped.value == 0x0648 || mapped.value == 0x064A {
                continue
            }
            out.append(mapped)
        }
        return String(out)
    }

    static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
            return true
        default:
            return false
        }
    }

    /// Splits a phrase the way the reader numbers an ayah's words: on
    /// spaces, counting only tokens that carry a letter.
    static func tokens(_ text: String) -> [String] {
        text.split(separator: " ").map(String.init)
            .filter { $0.unicodeScalars.contains(where: isLetter) }
    }

    /// The word range each phrase covers in `words` (the ayah's words in
    /// order, as displayed), or nil where it could not be placed. Phrases
    /// come in ayah order, so each search prefers a match at or after the
    /// previous one — the same word can occur twice in an ayah.
    public static func anchor(phrases: [String], words: [String]) -> [ClosedRange<Int>?] {
        let strict = words.map { fold($0) }
        let loose = words.map { fold($0, loose: true) }
        var cursor = 0
        return phrases.map { phrase in
            let parts = tokens(phrase)
            let strictParts = parts.map { fold($0) }.filter { !$0.isEmpty }
            let looseParts = parts.map { fold($0, loose: true) }.filter { !$0.isEmpty }
            let found = sequence(strictParts, in: strict, from: cursor)
                ?? substring(strictParts.joined(), in: strict, from: cursor)
                ?? sequence(looseParts, in: loose, from: cursor)
                ?? (looseParts.joined().count >= 2
                    ? substring(looseParts.joined(), in: loose, from: cursor) : nil)
            guard let found else { return nil }
            cursor = found.lowerBound
            return (found.lowerBound + 1)...(found.upperBound + 1)
        }
    }

    /// Whole-word run equal to `needle` (0-based indices).
    private static func sequence(_ needle: [String], in haystack: [String],
                                 from cursor: Int) -> ClosedRange<Int>? {
        guard !needle.isEmpty, needle.count <= haystack.count else { return nil }
        let starts = Array(0...(haystack.count - needle.count))
        for start in starts.filter({ $0 >= cursor }) + starts.filter({ $0 < cursor })
        where Array(haystack[start..<(start + needle.count)]) == needle {
            return start...(start + needle.count - 1)
        }
        return nil
    }

    /// `needle` anywhere in the words run together — for phrases the
    /// edition spaces differently, or that name only part of a word.
    private static func substring(_ needle: String, in haystack: [String],
                                  from cursor: Int) -> ClosedRange<Int>? {
        guard !needle.isEmpty else { return nil }
        let target = Array(needle.unicodeScalars)
        var joined: [Unicode.Scalar] = []
        var owner: [Int] = []          // word index of every scalar in `joined`
        for (index, word) in haystack.enumerated() {
            for scalar in word.unicodeScalars {
                joined.append(scalar)
                owner.append(index)
            }
        }
        guard target.count <= joined.count else { return nil }
        var fallback: ClosedRange<Int>?
        for start in 0...(joined.count - target.count)
        where Array(joined[start..<(start + target.count)]) == target {
            let range = owner[start]...owner[start + target.count - 1]
            if range.lowerBound >= cursor { return range }
            if fallback == nil { fallback = range }
        }
        return fallback
    }
}

/// The reader's source of word meanings: one surah of the غريب القرآن
/// edition at a time, read from the tafsir cache (offline) and fetched once
/// when it is not there yet — the same per-surah bundle and the same cache
/// the tafsir browser and the offline pack use.
@Observable
@MainActor
public final class WordMeaningStore {
    public static let edition = TafsirEdition.gharib

    /// Surahs whose glosses are in memory. Observed by the reader so the
    /// hints appear the moment a surah lands.
    public private(set) var loadedSurahs: Set<Int> = []

    /// Raw edition text per `surah * 1000 + ayah`.
    @ObservationIgnored private var raw: [Int: String] = [:]
    /// Anchored glosses per `surah * 1000 + ayah` (built on first use).
    @ObservationIgnored private var anchored: [Int: [WordMeaning]] = [:]
    @ObservationIgnored private var glossed: [Int: Set<Int>] = [:]
    @ObservationIgnored private var loading: Set<Int> = []
    /// Surahs whose fetch failed this session — not retried on every page
    /// turn of an offline device.
    @ObservationIgnored private var failed: Set<Int> = []

    public init() {}

    /// Makes `surah` available: cache first, one quiet fetch otherwise. A
    /// failure simply leaves the surah without hints.
    public func ensure(surah: Int) async {
        guard (1...114).contains(surah), !loadedSurahs.contains(surah),
              !loading.contains(surah), !failed.contains(surah) else { return }
        loading.insert(surah)
        defer { loading.remove(surah) }
        let edition = Self.edition
        let entries: [TafsirService.Entry]? = await Task.detached(priority: .utility) {
            if TafsirService.isSurahCached(edition: edition, surah: surah) {
                return TafsirService.cachedSurah(edition: edition, surah: surah)
            }
            return try? await TafsirService.fetchAndCacheSurah(edition: edition, surah: surah)
        }.value
        guard let entries else {
            failed.insert(surah)
            return
        }
        for entry in entries { raw[surah * 1000 + entry.ayah] = entry.text }
        loadedSurahs.insert(surah)
    }

    /// Surahs that could not be fetched are worth another try — called once
    /// the whole edition has been downloaded.
    public func forgetFailures() {
        failed.removeAll()
    }

    /// Test seam / previews: install an ayah's edition text directly.
    func install(surah: Int, ayah: Int, text: String) {
        raw[surah * 1000 + ayah] = text
        anchored[surah * 1000 + ayah] = nil
        glossed[surah * 1000 + ayah] = nil
        loadedSurahs.insert(surah)
    }

    /// The glosses of one ayah that could be placed on its words.
    /// `words` supplies the ayah's words in order, exactly as the reader
    /// numbers them; it is only called the first time an ayah is asked for.
    public func meanings(surah: Int, ayah: Int, words: () -> [String]) -> [WordMeaning] {
        let key = surah * 1000 + ayah
        if let cached = anchored[key] { return cached }
        guard loadedSurahs.contains(surah) else { return [] }
        guard let text = raw[key] else {
            anchored[key] = []
            return []
        }
        let glosses = WordMeaningParser.parse(text)
        let ranges = WordMeaningMatcher.anchor(phrases: glosses.map(\.phrase), words: words())
        let result = zip(glosses, ranges).compactMap { gloss, range -> WordMeaning? in
            guard let range, !gloss.meaning.isEmpty else { return nil }
            return WordMeaning(surah: surah, ayah: ayah, phrase: gloss.phrase,
                               meaning: gloss.meaning, words: range)
        }
        anchored[key] = result
        return result
    }

    /// THE meaning for one tapped word: the most specific gloss covering it.
    public func meaning(surah: Int, ayah: Int, word: Int, words: () -> [String]) -> WordMeaning? {
        meanings(surah: surah, ayah: ayah, words: words)
            .filter { $0.words.contains(word) }
            .min { $0.words.count < $1.words.count }
    }

    /// Word numbers of the ayah that carry a gloss (for the hints).
    public func glossedWords(surah: Int, ayah: Int, words: () -> [String]) -> Set<Int> {
        let key = surah * 1000 + ayah
        if let cached = glossed[key] { return cached }
        guard loadedSurahs.contains(surah) else { return [] }
        var result: Set<Int> = []
        for meaning in meanings(surah: surah, ayah: ayah, words: words) {
            result.formUnion(meaning.words)
        }
        glossed[key] = result
        return result
    }
}
