import Foundation

/// Commonly confused ("similar", mutashabihat) ayat, as REFERENCES ONLY.
///
/// The data is `mutashabihat.json`, built by `Tools/build_mutashabihat.py`
/// from Waqar144/Quran_Mutashabihat_Data (CC0 1.0, hand-curated, "based on the
/// work of Qari Idrees Al Asim (late)"). It carries surah/ayah numbers and
/// nothing else: the ayah text is only ever read from the verified Quran DB
/// and drawn by the reader's own renderer. The same file ships on Android;
/// `SimilarAyatTests` pins its SHA-256 so the two copies cannot drift.
///
/// The list is NOT exhaustive (it touches roughly a quarter of the ayat).
public struct SimilarAyat: Sendable {
    /// A run of one or more consecutive ayat inside one surah.
    public struct Block: Hashable, Sendable {
        public let surahId: Int
        public let from: Int
        public let to: Int
        /// The original data wants the ayah that FOLLOWS this block shown
        /// too, for context (only meaningful on a similar block).
        public let ctx: Bool

        public init(surahId: Int, from: Int, to: Int, ctx: Bool = false) {
            self.surahId = surahId
            self.from = from
            self.to = to
            self.ctx = ctx
        }

        public var isSingle: Bool { from == to }
        public func contains(surah: Int, ayah: Int) -> Bool {
            surahId == surah && (from...to).contains(ayah)
        }
        /// The ayah after this block, or nil at the surah's last ayah.
        public func nextAyah(surahAyahCount: Int) -> Int? {
            to < surahAyahCount ? to + 1 : nil
        }
    }

    /// Everything the sheet needs for one ayah.
    public struct Lookup: Hashable, Sendable {
        /// The block shown at the top: the union of every source block that
        /// contains the ayah (a single ayah, or the run it belongs to).
        public let span: Block
        /// Similar blocks, deduplicated, ordered by surah then ayah.
        public let similar: [Block]
    }

    public static let version = 1

    /// Source blocks per surah.
    private let bySurah: [Int: [(block: Block, similar: [Block])]]
    /// "Waqar144/Quran_Mutashabihat_Data@<sha>".
    public let sourceTag: String
    /// Number of source blocks / similar-block edges, for tests.
    public let blockCount: Int
    public let edgeCount: Int

    public enum LoadError: Error { case malformed(String) }

    public init(data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["version"] as? Int == Self.version,
              let source = root["source"] as? String,
              let ayat = root["ayat"] as? [String: [[String: Any]]] else {
            throw LoadError.malformed("root")
        }
        var table: [Int: [(Block, [Block])]] = [:]
        var edges = 0
        var blocks = 0
        for key in ayat.keys.sorted() {
            guard let block = Self.parseKey(key), let rows = ayat[key] else {
                throw LoadError.malformed(key)
            }
            var similar: [Block] = []
            for row in rows {
                guard let s = row["s"] as? Int, let from = row["from"] as? Int,
                      let to = row["to"] as? Int, from <= to else {
                    throw LoadError.malformed(key)
                }
                similar.append(Block(surahId: s, from: from, to: to,
                                     ctx: row["ctx"] as? Bool ?? false))
            }
            table[block.surahId, default: []].append((block, similar))
            edges += similar.count
            blocks += 1
        }
        bySurah = table
        sourceTag = source
        blockCount = blocks
        edgeCount = edges
    }

    /// "2:58-58" → block.
    static func parseKey(_ key: String) -> Block? {
        let halves = key.split(separator: ":")
        guard halves.count == 2, let surah = Int(halves[0]) else { return nil }
        let range = halves[1].split(separator: "-")
        guard range.count == 2, let from = Int(range[0]), let to = Int(range[1]),
              from <= to else { return nil }
        return Block(surahId: surah, from: from, to: to)
    }

    /// The bundled table (nil only if the resource is missing or corrupt).
    public static let shared: SimilarAyat? = {
        guard let url = Bundle.module.url(forResource: "mutashabihat", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? SimilarAyat(data: data)
    }()

    /// Every source block as (block, similar blocks), for validation.
    public var allEntries: [(block: Block, similar: [Block])] {
        bySurah.keys.sorted().flatMap { bySurah[$0] ?? [] }
    }

    /// Similar ayat for one ayah, found by ANY ayah of a block (the middle of
    /// a run included). nil when the ayah has no entries.
    public func lookup(surah: Int, ayah: Int) -> Lookup? {
        let hits = (bySurah[surah] ?? []).filter { $0.block.contains(surah: surah, ayah: ayah) }
        guard !hits.isEmpty else { return nil }
        var seen: [Block: Bool] = [:]  // identity (without ctx) → ctx
        for hit in hits {
            for b in hit.similar {
                let id = Block(surahId: b.surahId, from: b.from, to: b.to)
                seen[id] = (seen[id] ?? false) || b.ctx
            }
        }
        let similar = seen.map { Block(surahId: $0.key.surahId, from: $0.key.from,
                                       to: $0.key.to, ctx: $0.value) }
            .sorted { ($0.surahId, $0.from, $0.to) < ($1.surahId, $1.from, $1.to) }
        let span = Block(surahId: surah,
                         from: hits.map(\.block.from).min() ?? ayah,
                         to: hits.map(\.block.to).max() ?? ayah)
        return Lookup(span: span, similar: similar)
    }

    /// "Similar ayat (n)": how many similar blocks an ayah has (0 = none).
    public func count(surah: Int, ayah: Int) -> Int {
        lookup(surah: surah, ayah: ayah)?.similar.count ?? 0
    }
}
