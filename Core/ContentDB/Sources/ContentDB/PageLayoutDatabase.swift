import Foundation
import GRDB

/// One word (or ayah-end marker) on a Madani mushaf page, with its QCF v1
/// glyph, Uthmani text, and English word-by-word translation.
public struct PageWord: Codable, Hashable, Sendable, FetchableRecord {
    public let page: Int
    public let line: Int
    public let surahId: Int
    public let ayah: Int
    public let position: Int
    public let glyph: String
    public let glyphV2: String
    public let text: String
    public let translation: String
    public let charType: String

    public var isAyahEnd: Bool { charType == "end" }

    enum CodingKeys: String, CodingKey {
        case page, line, ayah, position, glyph, text, translation
        case glyphV2 = "glyph_v2"
        case surahId = "surah_id"
        case charType = "char_type"
    }
}

/// A rendered line of a mushaf page: glyphs concatenated in reading order,
/// plus which ayat appear on the line (for tap targeting). The layout data
/// only carries verse words — surah-header and basmala lines are injected
/// as synthetic lines (kind).
public struct PageLine: Identifiable, Hashable, Sendable {
    public struct Ref: Hashable, Sendable {
        public let surahId: Int
        public let ayah: Int
    }

    public enum Kind: Hashable, Sendable {
        case words
        case surahHeader(surahId: Int)
        /// Single reserved line: header frame and basmala share it (e.g.
        /// An-Nisa on page 77 in the Madani print).
        case surahHeaderWithBasmala(surahId: Int)
        case basmala
    }

    public let line: Int
    public let kind: Kind
    public let glyphs: String
    /// QCF v2 glyphs (the exact printed Madani mushaf typeface).
    public let glyphsV2: String
    /// The same v2 glyphs split per word, in reading order. The reader lays
    /// words out itself to justify each line edge to edge like the print;
    /// one joined run would render at its natural advance and leave short
    /// lines floating narrow and centered.
    public let wordsV2: [String]
    /// The v1 equivalent. v1 fonts consume v1 codes and v2 fonts v2 codes;
    /// feeding one variant's codes to the other font renders gibberish.
    public let words: [String]
    public let ayahRefs: [Ref]
    /// Parallel to `ayahRefs`: the word position (1-based, within its ayah)
    /// at which each ayah starts ON THIS LINE — 1 where the ayah begins
    /// here, more where it continues from the line above.
    public let refStarts: [Int]
    /// Parallel to `words` / `wordsV2`: which ayah each glyph group belongs
    /// to and its word number there, so a tap on the printed page can be
    /// resolved to a word.
    public let wordRefs: [WordRef]
    public var id: Int { line }

    /// One glyph group of a printed line.
    public struct WordRef: Hashable, Sendable {
        public let surahId: Int
        public let ayah: Int
        /// 1-based word number within the ayah.
        public let position: Int
        /// False for the ayah-end sign and other non-word glyphs.
        public let isWord: Bool

        public init(surahId: Int, ayah: Int, position: Int, isWord: Bool) {
            self.surahId = surahId
            self.ayah = ayah
            self.position = position
            self.isWord = isWord
        }
    }

    public init(line: Int, kind: Kind, glyphs: String, glyphsV2: String,
                wordsV2: [String] = [], words: [String] = [], ayahRefs: [Ref],
                refStarts: [Int] = [], wordRefs: [WordRef] = []) {
        self.wordRefs = wordRefs
        self.refStarts = refStarts
        self.line = line
        self.kind = kind
        self.glyphs = glyphs
        self.glyphsV2 = glyphsV2
        self.wordsV2 = wordsV2
        self.words = words
        self.ayahRefs = ayahRefs
    }
}

/// Read-only access to the bundled page-layout DB (built by
/// Tools/build_page_layout.py from the quran.com layout data).
public final class PageLayoutDatabase: Sendable {
    private let queue: DatabaseQueue

    public init() throws {
        guard let url = Bundle.module.url(forResource: "page_layout", withExtension: "sqlite") else {
            throw QuranDatabaseError.missingDatabase
        }
        var config = Configuration()
        config.readonly = true
        queue = try DatabaseQueue(path: url.path, configuration: config)
    }

    /// The QCF glyph lines of one page (line numbers are sparse; surah-header
    /// ornament lines are not word lines and are omitted).
    public func lines(page: Int) throws -> [PageLine] {
        try queue.read { db in
            let words = try PageWord.fetchAll(db, sql: """
                SELECT * FROM page_word WHERE page = ?
                ORDER BY line, surah_id, ayah, position
                """, arguments: [page])
            var lines = Dictionary(grouping: words, by: \.line)
                .map { line, words in
                    var refs: [PageLine.Ref] = []
                    var starts: [Int] = []
                    for word in words {
                        let ref = PageLine.Ref(surahId: word.surahId, ayah: word.ayah)
                        if refs.last != ref {
                            refs.append(ref)
                            starts.append(word.position)
                        }
                    }
                    return PageLine(
                        line: line,
                        kind: .words,
                        glyphs: words.map(\.glyph).joined(),
                        glyphsV2: words.map(\.glyphV2).joined(),
                        wordsV2: words.map(\.glyphV2),
                        words: words.map(\.glyph),
                        ayahRefs: refs,
                        refStarts: starts,
                        wordRefs: words.map {
                            PageLine.WordRef(surahId: $0.surahId, ayah: $0.ayah,
                                             position: $0.position,
                                             isWord: $0.charType == "word")
                        })
                }
                .sorted { $0.line < $1.line }

            // Inject the reserved header/basmala lines before surah starts.
            let present = Set(lines.map(\.line))
            let starts = Dictionary(grouping: words.filter { $0.ayah == 1 && $0.position == 1 },
                                    by: \.surahId)
            for (surahId, startWords) in starts {
                guard let firstLine = startWords.map(\.line).min() else { continue }
                let headerAt = firstLine - 2
                let basmalaAt = firstLine - 1
                if basmalaAt >= 1 && !present.contains(basmalaAt) {
                    // At-Tawbah opens without the basmala; Al-Fatiha's
                    // basmala is its first ayah.
                    let needsBasmala = surahId != 9 && surahId != 1
                    if headerAt >= 1 && !present.contains(headerAt) {
                        lines.append(PageLine(line: headerAt, kind: .surahHeader(surahId: surahId),
                                              glyphs: "", glyphsV2: "", ayahRefs: []))
                        if needsBasmala {
                            lines.append(PageLine(line: basmalaAt, kind: .basmala,
                                                  glyphs: "", glyphsV2: "", ayahRefs: []))
                        }
                    } else {
                        // One reserved line — header and basmala share it.
                        lines.append(PageLine(
                            line: basmalaAt,
                            kind: needsBasmala ? .surahHeaderWithBasmala(surahId: surahId)
                                               : .surahHeader(surahId: surahId),
                            glyphs: "", glyphsV2: "", ayahRefs: []))
                    }
                }
            }
            return lines.sorted { $0.line < $1.line }
        }
    }

    /// Words of one ayah for word-by-word display (markers excluded).
    public func words(surahId: Int, ayah: Int) throws -> [PageWord] {
        try queue.read { db in
            try PageWord.fetchAll(db, sql: """
                SELECT * FROM page_word
                WHERE surah_id = ? AND ayah = ? AND char_type = 'word'
                ORDER BY position
                """, arguments: [surahId, ayah])
        }
    }

    /// Ayat (`surahId * 1000 + ayah`) in which one printed word holds more
    /// than one word of the text (the layout data prints a few pairs as a
    /// single glyph group). There, a printed position is not the text's word
    /// number, and callers must map between the two.
    public func ayatWithMergedWords() throws -> Set<Int> {
        try queue.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT surah_id, ayah, text FROM page_word
                WHERE char_type = 'word' AND text LIKE '% %'
                """)
            var result: Set<Int> = []
            for row in rows {
                let text: String = row["text"]
                let lettered = text.split(separator: " ").filter { token in
                    token.unicodeScalars.contains {
                        switch $0.properties.generalCategory {
                        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter,
                             .modifierLetter, .otherLetter: true
                        default: false
                        }
                    }
                }
                if lettered.count > 1 {
                    let surahId: Int = row["surah_id"]
                    let ayah: Int = row["ayah"]
                    result.insert(surahId * 1000 + ayah)
                }
            }
            return result
        }
    }

    public func wordCount() throws -> Int {
        try queue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM page_word") ?? 0
        }
    }
}
