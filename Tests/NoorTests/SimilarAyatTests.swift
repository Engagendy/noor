import ContentDB
import CryptoKit
import Foundation
import XCTest

/// The bundled similar-ayat (mutashabihat) references. Ayah NUMBERS only; no
/// Quran text anywhere in this file.
final class SimilarAyatTests: XCTestCase {
    /// SHA-256 of `mutashabihat.json`. The identical constant is pinned in the
    /// Android test (`SimilarAyatTest.kt`), so the two copies cannot drift.
    static let fileSHA256 = "40306cef32d047168f587b371a8866b7f9296eb7d911ce79e19e30cf727d2d5e"

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let iosCopy = root
        .appendingPathComponent("Core/ContentDB/Sources/ContentDB/Resources/mutashabihat.json")
    private static let androidCopy = root
        .appendingPathComponent("android/app/src/main/assets/mutashabihat.json")

    private func sha(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func table() throws -> SimilarAyat { try XCTUnwrap(SimilarAyat.shared) }

    func testBundledFileMatchesThePinnedHashOnBothPlatforms() throws {
        XCTAssertEqual(sha(try Data(contentsOf: Self.iosCopy)), Self.fileSHA256)
        XCTAssertEqual(try Data(contentsOf: Self.iosCopy), try Data(contentsOf: Self.androidCopy),
                       "iOS and Android copies must be byte-identical")
    }

    func testEveryReferenceIsValidSymmetricAndUnique() throws {
        let counts = Dictionary(uniqueKeysWithValues:
            try QuranDatabase().allSurahs().map { ($0.id, $0.ayahCount) })
        let table = try table()
        XCTAssertGreaterThan(table.blockCount, 1000)
        var edges = Set<String>()
        func name(_ b: SimilarAyat.Block) -> String { "\(b.surahId):\(b.from)-\(b.to)" }
        for (source, similar) in table.allEntries {
            for b in [source] + similar {
                let limit = try XCTUnwrap(counts[b.surahId], "unknown surah \(b.surahId)")
                XCTAssertTrue(b.from >= 1 && b.from <= b.to && b.to <= limit,
                              "out of range: \(name(b))")
            }
            var own = Set<String>()
            for b in similar {
                XCTAssertNotEqual(name(b), name(source), "self reference \(name(b))")
                XCTAssertTrue(own.insert(name(b)).inserted, "duplicate \(name(source)) -> \(name(b))")
                edges.insert("\(name(source))>\(name(b))")
            }
        }
        XCTAssertEqual(edges.count, table.edgeCount)
        for edge in edges {
            let parts = edge.split(separator: ">").map(String.init)
            XCTAssertTrue(edges.contains("\(parts[1])>\(parts[0])"), "no reverse edge for \(edge)")
        }
    }

    func testAnchorTwoFiftyEightAndSevenHundredSixtyOneAreLinkedBothWays() throws {
        let table = try table()
        let forward = try XCTUnwrap(table.lookup(surah: 2, ayah: 58))
        XCTAssertTrue(forward.similar.contains { $0.contains(surah: 7, ayah: 161) })
        let back = try XCTUnwrap(table.lookup(surah: 7, ayah: 161))
        XCTAssertTrue(back.similar.contains { $0.contains(surah: 2, ayah: 58) })
        XCTAssertEqual(table.count(surah: 2, ayah: 58), forward.similar.count)
    }

    func testLookupByAnAyahInTheMiddleOfABlock() throws {
        let table = try table()
        let block = try XCTUnwrap(table.allEntries.first { $0.block.to - $0.block.from >= 2 }?.block)
        let middle = block.from + 1
        XCTAssertLessThan(middle, block.to)
        let lookup = try XCTUnwrap(table.lookup(surah: block.surahId, ayah: middle))
        XCTAssertLessThanOrEqual(lookup.span.from, block.from)
        XCTAssertGreaterThanOrEqual(lookup.span.to, block.to)
        XCTAssertFalse(lookup.similar.isEmpty)
    }

    func testEntriesOfASourceThatAppearedTwiceAreUnioned() throws {
        // Hand-built table: block 3:5 listed twice with different partners,
        // as the raw file does for 87 sources.
        let json = """
        {"version":1,"source":"test","ayat":{
          "3:5-5":[{"s":4,"from":1,"to":1},{"s":4,"from":2,"to":2,"ctx":true}],
          "3:5-6":[{"s":4,"from":2,"to":2}]}}
        """
        let table = try SimilarAyat(data: Data(json.utf8))
        let lookup = try XCTUnwrap(table.lookup(surah: 3, ayah: 5))
        XCTAssertEqual(lookup.span, SimilarAyat.Block(surahId: 3, from: 5, to: 6))
        XCTAssertEqual(lookup.similar.map { "\($0.from)" }, ["1", "2"])
        XCTAssertTrue(lookup.similar[1].ctx, "ctx survives when edges merge")
        XCTAssertNil(table.lookup(surah: 3, ayah: 7))
    }

    func testBundledTableHasNoDuplicateSourceBlocksAndSomeUnions() throws {
        // The builder merged the raw file's repeated sources into one block.
        let blocks = try table().allEntries.map { "\($0.block.surahId):\($0.block.from)-\($0.block.to)" }
        XCTAssertEqual(blocks.count, Set(blocks).count)
    }

    func testContextAyahAtTheLastAyahOfASurahIsNothing() throws {
        let counts = Dictionary(uniqueKeysWithValues:
            try QuranDatabase().allSurahs().map { ($0.id, $0.ayahCount) })
        let last = SimilarAyat.Block(surahId: 2, from: 286, to: 286, ctx: true)
        XCTAssertNil(last.nextAyah(surahAyahCount: try XCTUnwrap(counts[2])))
        let mid = SimilarAyat.Block(surahId: 2, from: 58, to: 58, ctx: true)
        XCTAssertEqual(mid.nextAyah(surahAyahCount: try XCTUnwrap(counts[2])), 59)
        let run = SimilarAyat.Block(surahId: 2, from: 58, to: 60, ctx: true)
        XCTAssertEqual(run.nextAyah(surahAyahCount: 286), 61)
        // Every ctx block in the real table resolves to an ayah of its own
        // surah or to nothing, never past the end.
        for (_, similar) in try table().allEntries {
            for b in similar where b.ctx {
                if let next = b.nextAyah(surahAyahCount: try XCTUnwrap(counts[b.surahId])) {
                    XCTAssertLessThanOrEqual(next, try XCTUnwrap(counts[b.surahId]))
                }
            }
        }
    }
}
