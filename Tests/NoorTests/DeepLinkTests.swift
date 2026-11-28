import XCTest
@testable import Noor

final class DeepLinkTests: XCTestCase {
    private func parse(_ s: String) -> DeepLink? {
        DeepLink.parse(s, ayahCount: { [1: 7, 2: 286, 114: 6][$0] })
    }

    func testSimpleRoutes() {
        XCTAssertEqual(parse("noor://today"), .today)
        XCTAssertEqual(parse("noor://prayer"), .prayer)
        XCTAssertEqual(parse("noor://qibla"), .qibla)
        XCTAssertEqual(parse("noor://athkar"), .athkar)
        XCTAssertEqual(parse("noor://athkar/tasbih"), .tasbih)
        XCTAssertEqual(parse("noor://hadith"), .hadith)
        XCTAssertEqual(parse("noor://hadith/daily"), .hadithDaily)
        XCTAssertEqual(parse("noor://quran/continue"), .quranContinue)
        XCTAssertEqual(parse("noor://hadith/continue"), .hadithContinue)
        XCTAssertEqual(parse("noor://learn/continue"), .learnContinue)
        XCTAssertEqual(parse("noor://hifz"), .hifz)
        XCTAssertEqual(parse("NOOR://Hifz"), .hifz)
        XCTAssertNil(parse("noor://hifz/review"))
        XCTAssertNil(parse("noor://learn"))
        XCTAssertNil(parse("noor://learn/continue/x"))
        XCTAssertEqual(parse("NOOR://Prayer"), .prayer)
    }

    func testQuranRoutes() {
        XCTAssertEqual(parse("noor://quran/2/255"), .quranSurah(2, ayah: 255))
        XCTAssertEqual(parse("noor://quran/1"), .quranSurah(1, ayah: nil))
        XCTAssertEqual(parse("noor://quran/114/6"), .quranSurah(114, ayah: 6))
        XCTAssertEqual(parse("noor://quran/page/1"), .quranPage(1))
        XCTAssertEqual(parse("noor://quran/page/604"), .quranPage(604))
    }

    func testOutOfRange() {
        XCTAssertNil(parse("noor://quran/0"))
        XCTAssertNil(parse("noor://quran/115"))
        XCTAssertNil(parse("noor://quran/2/287"))
        XCTAssertNil(parse("noor://quran/2/0"))
        XCTAssertNil(parse("noor://quran/1/8"))
        XCTAssertNil(parse("noor://quran/page/0"))
        XCTAssertNil(parse("noor://quran/page/605"))
        // Without a count table only ayah >= 1 is enforced.
        XCTAssertEqual(DeepLink.parse("noor://quran/2/287"), .quranSurah(2, ayah: 287))
    }

    func testGarbage() {
        for s in ["", "noor://", "noor://unknown", "http://prayer", "noor://quran",
                  "noor://quran/abc", "noor://quran/-1", "noor://quran/2/x",
                  "noor://quran/2/255/9", "noor://quran/page", "noor://quran/page/x",
                  "noor://today/extra", "noor://athkar/other", "noor://hadith/12",
                  "noor://quran/٢", "noor://quran/99999999999999999999", "not a url"] {
            XCTAssertNil(parse(s), s)
        }
    }
}
