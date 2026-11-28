import XCTest
@testable import Noor

/// Pure logic of the one-search screen. No Quran text anywhere in here.
final class UniversalSearchTests: XCTestCase {
    private let counts = [1: 7, 2: 286, 114: 6]

    private func parse(_ s: String) -> (Int, Int?)? {
        SearchReference.parse(s, ayahCount: { counts[$0] }).map { ($0.surahId, $0.ayah) }
    }

    func testReferenceForms() {
        XCTAssertTrue(parse("2:255")! == (2, 255))
        XCTAssertTrue(parse("2 255")! == (2, 255))
        XCTAssertTrue(parse("2.255")! == (2, 255))
        XCTAssertTrue(parse("114")! == (114, nil))
    }

    func testArabicIndicDigits() {
        XCTAssertTrue(parse("٢:٢٥٥")! == (2, 255))
        XCTAssertTrue(parse("٢ ٢٥٥")! == (2, 255))
        XCTAssertTrue(parse("١١٤")! == (114, nil))
    }

    func testOutOfRangeAndNonReferencesAreNil() {
        XCTAssertNil(parse("115"))
        XCTAssertNil(parse("0"))
        XCTAssertNil(parse("2:287"))
        XCTAssertNil(parse("2:0"))
        XCTAssertNil(parse("1:8"))
        XCTAssertNil(parse("hello"))
        XCTAssertNil(parse(""))
        XCTAssertNil(parse("2:255:1"))
    }

    func testSectionSlicing() {
        let ten = Array(1...10)
        XCTAssertEqual(SearchSlicing.visible(ten, expanded: false), [1, 2, 3])
        XCTAssertEqual(SearchSlicing.visible(ten, expanded: true), ten)
        XCTAssertEqual(SearchSlicing.hiddenCount(shown: 10, expanded: false), 7)
        XCTAssertEqual(SearchSlicing.hiddenCount(shown: 10, expanded: true), 0)
        // 3 or fewer: no "Show all" row.
        XCTAssertEqual(SearchSlicing.visible([1, 2], expanded: false), [1, 2])
        XCTAssertEqual(SearchSlicing.hiddenCount(shown: 3, expanded: false), 0)
        XCTAssertEqual(SearchSlicing.hiddenCount(shown: 0, expanded: false), 0)
    }

    func testSectionOrder() {
        XCTAssertEqual(UniversalSearchSection.allCases,
                       [.surahs, .ayat, .bookmarks, .hadith, .athkar, .learn, .tafsir])
    }

    func testRecentsMostRecentFirstAndDeduped() {
        var list: [String] = []
        for q in ["alpha", "beta", "gamma"] { list = RecentQueries.adding(q, to: list) }
        XCTAssertEqual(list, ["gamma", "beta", "alpha"])
        list = RecentQueries.adding("  Alpha ", to: list)
        XCTAssertEqual(list, ["Alpha", "gamma", "beta"])
    }

    func testRecentsCapAndBlankIgnored() {
        var list: [String] = []
        for i in 1...12 { list = RecentQueries.adding("query \(i)", to: list) }
        XCTAssertEqual(list.count, RecentQueries.cap)
        XCTAssertEqual(RecentQueries.cap, 8)
        XCTAssertEqual(list.first, "query 12")
        XCTAssertEqual(list.last, "query 5")
        XCTAssertEqual(RecentQueries.adding("   ", to: list), list)
    }

    func testRecentsPersistence() {
        let defaults = UserDefaults(suiteName: "UniversalSearchTests")!
        defer { defaults.removePersistentDomain(forName: "UniversalSearchTests") }
        RecentQueries.save(["b", "a"], defaults)
        XCTAssertEqual(RecentQueries.load(defaults), ["b", "a"])
        RecentQueries.save([], defaults)
        XCTAssertEqual(RecentQueries.load(defaults), [])
    }
}
