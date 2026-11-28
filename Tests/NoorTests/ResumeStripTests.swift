import Learn
import XCTest
@testable import Noor

/// Pure rules behind Today's "Continue" strip and the two saved positions.
/// No Quran text anywhere: only ids, numbers and timestamps.
final class ResumeStripTests: XCTestCase {
    private func hadith(at: Double, collection: String = "bukhari") -> HadithResume {
        HadithResume(collection: collection, book: 3, number: "1234", at: at)
    }

    private func build(
        readingAt: Double? = nil, surah: Int = 0, ayah: Int = 0, listeningAt: Double = 0,
        hadith: HadithResume? = nil, packReady: Bool = true,
        matn: MatnResume? = nil, matnIds: Set<String> = ["m1"], cap: Int = 4
    ) -> [ResumeItem] {
        ResumeStrip.build(readingAt: readingAt, listeningSurah: surah, listeningAyah: ayah,
                          listeningAt: listeningAt, hadith: hadith,
                          hadithPackReady: { _ in packReady },
                          matn: matn, matnExists: { matnIds.contains($0) }, cap: cap)
    }

    func testMostRecentFirst() {
        let items = build(readingAt: 100, surah: 2, ayah: 5, listeningAt: 300,
                          hadith: hadith(at: 200), matn: MatnResume(id: "m1", line: 17, at: 400))
        XCTAssertEqual(items.map(\.id), ["matn", "listening", "hadith", "reading"])
    }

    func testTiesAndUnknownTimestampsKeepTheOldOrder() {
        // Reading/listening saved before timestamps existed read as 0.
        let items = build(readingAt: 0, surah: 1, ayah: 1, listeningAt: 0,
                          hadith: hadith(at: 50))
        XCTAssertEqual(items.map(\.id), ["hadith", "reading", "listening"])
    }

    func testCap() {
        let all: [ResumeItem] = [
            .reading(at: 1), .listening(surah: 1, ayah: 1, at: 2),
            .hadith(hadith(at: 3)), .matn(MatnResume(id: "m1", line: 2, at: 4)),
        ]
        XCTAssertEqual(ResumeStrip.ordered(all).count, 4)
        XCTAssertEqual(ResumeStrip.ordered(all, cap: 2).map(\.id), ["matn", "hadith"])
    }

    func testDropsWhatCannotBeOpened() {
        let items = build(surah: 0, ayah: 0,
                          hadith: hadith(at: 9), packReady: false,
                          matn: MatnResume(id: "gone", line: 3, at: 8))
        XCTAssertTrue(items.isEmpty)
        // A listening position needs both a surah and an ayah.
        XCTAssertTrue(build(surah: 2, ayah: 0).isEmpty)
        // An unknown collection id is dropped too.
        XCTAssertTrue(build(hadith: hadith(at: 9, collection: "tirmidhi")).isEmpty)
    }

    func testHadithRoundTrip() {
        let saved = hadith(at: 1_767_225_600)
        XCTAssertEqual(HadithResume.decode(saved.encoded()), saved)
        XCTAssertEqual(saved.encoded(),
                       #"{"at":1767225600,"book":3,"collection":"bukhari","number":"1234"}"#)
    }

    func testMatnRoundTrip() {
        let saved = MatnResume(id: "m1", line: 17, at: 1_767_225_600)
        XCTAssertEqual(MatnResume.decode(saved.encoded()), saved)
        XCTAssertEqual(saved.encoded(), #"{"at":1767225600,"id":"m1","line":17}"#)
    }

    func testInvalidValuesDecodeToNil() {
        XCTAssertNil(HadithResume.decode(nil))
        XCTAssertNil(HadithResume.decode(""))
        XCTAssertNil(HadithResume.decode("not json"))
        XCTAssertNil(HadithResume.decode(#"{"at":5,"book":1,"collection":"nope","number":"1"}"#))
        XCTAssertNil(HadithResume.decode(#"{"at":5,"book":1,"collection":"muslim","number":""}"#))
        XCTAssertNil(HadithResume.decode(#"{"at":0,"book":1,"collection":"muslim","number":"1"}"#))
        XCTAssertNil(MatnResume.decode(#"{"at":5,"id":"","line":3}"#))
        XCTAssertNil(MatnResume.decode(#"{"at":5,"id":"m1","line":0}"#))
        XCTAssertNil(MatnResume.decode(#"{"id":"m1","line":3}"#))
    }

    func testMatnSaveLoadClear() {
        let suite = "resume-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        MatnResume.save(id: "m1", line: 9, now: Date(timeIntervalSince1970: 1000), defaults)
        XCTAssertEqual(MatnResume.load(defaults), MatnResume(id: "m1", line: 9, at: 1000))
        MatnResume.clear(id: "other", defaults)
        XCTAssertNotNil(MatnResume.load(defaults))
        MatnResume.clear(id: "m1", defaults)
        XCTAssertNil(MatnResume.load(defaults))
        MatnResume.save(id: "m1", line: 0, defaults)
        XCTAssertNil(MatnResume.load(defaults))
    }

    func testHadithSaveLoad() {
        let suite = "resume-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        HadithResume.save(collection: .muslim, book: 2, number: "77",
                          now: Date(timeIntervalSince1970: 55), defaults)
        XCTAssertEqual(HadithResume.load(defaults),
                       HadithResume(collection: "muslim", book: 2, number: "77", at: 55))
    }
}
