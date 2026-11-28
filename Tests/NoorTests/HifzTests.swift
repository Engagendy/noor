import Athkar
import ContentDB
import CryptoKit
import Foundation
import PrayerTimes
import XCTest
@testable import Noor

/// The hifz tracker: range algebra, stats, review scheduling, JSON and the
/// backup section. Ayah NUMBERS only; no Quran text anywhere.
@MainActor
final class HifzTests: XCTestCase {
    static let fixtureSHA256 = "bbf29ff3f5dc9449d131a90d4741b54da321aaba641fda0182a4f7accf6764e1"
    private static let fixtureURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("Fixtures/noor-backup-v1-hifz.json")

    /// The real ayah counts, 604 pages of 10 ayat each (the last takes the
    /// remainder) and 30 juz of 208 ayat: easy to reason about, same table
    /// in the Android tests.
    private let geo: HifzGeometry = {
        let counts = BackupTests.ayahCounts
        var prefix = [0]
        for count in counts { prefix.append(prefix.last! + count) }
        func position(_ global: Int) -> (surah: Int, ayah: Int) {
            let surah = (0..<114).last { prefix[$0] <= global }! + 1
            return (surah, global - prefix[surah - 1] + 1)
        }
        return HifzGeometry(ayahCounts: counts,
                            pageStarts: (0..<604).map { position($0 * 10) },
                            juzStarts: (0..<30).map { position($0 * 208) })!
    }()

    private func ranges(_ state: HifzState, _ surah: Int) -> [[Int]] {
        (state.surahs[surah] ?? []).map { [$0.from, $0.to] }
    }

    // MARK: Ranges

    func testAdjacentRangesMerge() {
        var state = HifzState()
        state.mark(surah: 2, from: 1, to: 5, geo)
        state.mark(surah: 2, from: 6, to: 10, geo)
        XCTAssertEqual(ranges(state, 2), [[1, 10]])
        state.mark(surah: 2, from: 255, to: 255, geo)
        XCTAssertEqual(ranges(state, 2), [[1, 10], [255, 255]])
        state.mark(surah: 2, from: 12, to: 20, geo)
        XCTAssertEqual(ranges(state, 2), [[1, 10], [12, 20], [255, 255]])
        state.mark(surah: 2, from: 11, to: 11, geo)
        XCTAssertEqual(ranges(state, 2), [[1, 20], [255, 255]])
    }

    func testOverlappingRangesMerge() {
        var state = HifzState()
        state.mark(surah: 3, from: 10, to: 20, geo)
        state.mark(surah: 3, from: 15, to: 30, geo)
        state.mark(surah: 3, from: 2, to: 12, geo)
        XCTAssertEqual(ranges(state, 3), [[2, 30]])
        state.mark(surah: 3, from: 5, to: 6, geo)
        XCTAssertEqual(ranges(state, 3), [[2, 30]])
    }

    func testUnmarkFromTheMiddleSplits() {
        var state = HifzState()
        state.mark(surah: 2, from: 1, to: 10, geo)
        state.unmark(surah: 2, from: 4, to: 6, geo)
        XCTAssertEqual(ranges(state, 2), [[1, 3], [7, 10]])
        state.unmark(surah: 2, from: 1, to: 1, geo)
        XCTAssertEqual(ranges(state, 2), [[2, 3], [7, 10]])
        state.unmark(surah: 2, from: 9, to: 50, geo)
        XCTAssertEqual(ranges(state, 2), [[2, 3], [7, 8]])
        XCTAssertTrue(state.isMemorized(surah: 2, ayah: 8))
        XCTAssertFalse(state.isMemorized(surah: 2, ayah: 9))
    }

    func testUnmarkingEverythingRemovesTheSurahKey() {
        var state = HifzState()
        state.mark(surah: 112, from: 1, to: 4, geo, now: 1_000)
        state.unmark(surah: 112, from: 1, to: 4, geo)
        XCTAssertNil(state.surahs[112])
        XCTAssertTrue(state.isEmpty)
        XCTAssertEqual(state.startedAt, 0)
        // A wider cut clears it too, and cutting an absent surah is a no-op.
        state.mark(surah: 112, from: 2, to: 3, geo)
        state.unmark(surah: 112, from: 1, to: 4, geo)
        state.unmark(surah: 5, from: 1, to: 4, geo)
        XCTAssertTrue(state.isEmpty)
    }

    func testRangesAreClampedToTheSurahsAyahCount() {
        var state = HifzState()
        state.mark(surah: 1, from: 1, to: 50, geo)
        XCTAssertEqual(ranges(state, 1), [[1, 7]])
        state.mark(surah: 1, from: 8, to: 20, geo)       // entirely outside
        state.mark(surah: 0, from: 1, to: 2, geo)        // no such surah
        state.mark(surah: 115, from: 1, to: 2, geo)
        state.mark(surah: 112, from: 0, to: 2, geo)      // from < 1
        XCTAssertEqual(ranges(state, 112), [[1, 2]])
        state.mark(surah: 114, from: 5, to: 2, geo)      // swapped bounds
        XCTAssertEqual(ranges(state, 114), [[2, 5]])
        XCTAssertEqual(state.surahs.keys.sorted(), [1, 112, 114])
    }

    // MARK: Stats

    func testStatsTotalsAndFractions() {
        XCTAssertEqual(geo.total, 6236)
        var state = HifzState()
        state.mark(surah: 1, from: 1, to: 7, geo)
        state.mark(surah: 112, from: 1, to: 4, geo)
        state.mark(surah: 2, from: 1, to: 30, geo)
        XCTAssertEqual(state.memorizedCount, 41)
        XCTAssertEqual(state.memorizedCount(surah: 2), 30)
        XCTAssertEqual(state.fraction(surah: 1, geo), 1.0)
        XCTAssertEqual(state.fraction(surah: 2, geo), 30.0 / 286.0, accuracy: 1e-12)
        XCTAssertEqual(state.fraction(surah: 3, geo), 0)
        XCTAssertEqual(state.percent(geo), 0)
        // Juz 1 = global ayat 0...207: surah 1 (7) + 2:1-30 (30).
        let juz = state.juzFractions(geo)
        XCTAssertEqual(juz.count, 30)
        XCTAssertEqual(juz[0], 37.0 / 208.0, accuracy: 1e-12)
        XCTAssertEqual(juz[1], 0)
        // Surah 112 sits in the last juz's range.
        XCTAssertGreaterThan(juz[29], 0)
        for surah in 1...114 { state.mark(surah: surah, from: 1, to: geo.count(surah: surah), geo) }
        XCTAssertEqual(state.memorizedCount, 6236)
        XCTAssertEqual(state.percent(geo), 100)
        XCTAssertEqual(state.juzFractions(geo), Array(repeating: 1.0, count: 30))
    }

    func testReviewPagesAreThePagesHoldingMemorizedAyat() {
        var state = HifzState()
        state.mark(surah: 1, from: 1, to: 7, geo)            // global 0...6  -> page 1
        XCTAssertEqual(state.reviewPages(geo), [1])
        state.mark(surah: 2, from: 1, to: 4, geo)            // global 7...10 -> pages 1, 2
        XCTAssertEqual(state.reviewPages(geo), [1, 2])
        state.mark(surah: 2, from: 255, to: 255, geo)        // global 261 -> page 27
        XCTAssertEqual(state.reviewPages(geo), [1, 2, 27])
        let onPage2 = state.memorizedAyat(onPage: 2, geo)
        XCTAssertEqual(onPage2.map { "\($0.surah):\($0.ayah)" }, ["2:4"])
        XCTAssertEqual(geo.globalRange(page: 604).upperBound, geo.total - 1)
    }

    func testRealDatabaseGeometry() throws {
        let real = try XCTUnwrap(HifzGeometry(database: try QuranDatabase()))
        XCTAssertEqual(real.total, 6236)
        XCTAssertEqual(real.pageStarts.count, 604)
        XCTAssertEqual(real.juzStarts.count, 30)
        XCTAssertEqual(real.page(surah: 1, ayah: 1), 1)
        XCTAssertEqual(real.page(surah: 2, ayah: 1), 2)
        XCTAssertEqual(real.page(surah: 114, ayah: 6), 604)
        var state = HifzState()
        state.mark(surah: 1, from: 1, to: 7, real)
        XCTAssertEqual(state.reviewPages(real), [1])
        // Every page and every juz covers at least one ayah.
        for page in 1...604 { XCTAssertFalse(real.globalRange(page: page).isEmpty) }
        for juz in 1...30 { XCTAssertFalse(real.globalRange(juz: juz).isEmpty) }
    }

    // MARK: Review scheduling

    func testIntervalsPerLevel() {
        XCTAssertEqual((0...5).map(HifzState.interval(level:)), [1, 2, 4, 7, 15, 30])
    }

    func testDueDayForEveryLevel() {
        for (level, interval) in [1, 2, 4, 7, 15, 30].enumerated() {
            var state = HifzState()
            state.mark(surah: 1, from: 1, to: 7, geo)
            state.reviews[1] = HifzReview(last: 1_000, level: level)
            XCTAssertEqual(state.dueDay(page: 1), 1_000 + interval)
            XCTAssertTrue(state.due(today: 1_000 + interval - 1, geo).isEmpty, "level \(level) early")
            XCTAssertEqual(state.due(today: 1_000 + interval, geo).map(\.page), [1], "level \(level) on the day")
            XCTAssertEqual(state.due(today: 1_000 + interval + 40, geo).map(\.page), [1], "level \(level) late")
        }
    }

    func testAPageWithNoRecordIsDueImmediatelyAndOrderingIsMostOverdueFirst() {
        var state = HifzState()
        state.mark(surah: 1, from: 1, to: 7, geo)            // page 1
        state.mark(surah: 2, from: 1, to: 4, geo)            // pages 1, 2
        state.mark(surah: 2, from: 255, to: 255, geo)        // page 27
        state.mark(surah: 3, from: 1, to: 1, geo)            // global 286+7=293 -> page 30
        XCTAssertEqual(state.due(today: 5, geo).map(\.page), [1, 2, 27, 30])
        XCTAssertEqual(state.due(today: 5, geo).map(\.dueDay), [nil, nil, nil, nil])
        state.reviews[27] = HifzReview(last: 90, level: 0)   // due 91
        state.reviews[2] = HifzReview(last: 80, level: 1)    // due 82
        state.reviews[30] = HifzReview(last: 99, level: 0)   // due 100
        let due = state.due(today: 100, geo)
        // Reviewed pages most overdue first, then pages never reviewed.
        XCTAssertEqual(due.map(\.page), [2, 27, 30, 1])
        XCTAssertEqual(due.map(\.dueDay), [82, 91, 100, nil])
        XCTAssertEqual(due.map(\.lastDay), [80, 90, 99, nil])
        XCTAssertEqual(state.due(today: 90, geo).map(\.page), [2, 1])
    }

    func testRatings() {
        var state = HifzState()
        state.mark(surah: 1, from: 1, to: 7, geo)
        // Solid climbs one level per review, up to 5.
        var levels: [Int] = []
        for _ in 0..<7 {
            state.record(page: 1, rating: .solid, today: 200)
            levels.append(state.reviews[1]!.level)
        }
        XCTAssertEqual(levels, [1, 2, 3, 4, 5, 5, 5])
        XCTAssertEqual(state.reviews[1]?.last, 200)
        XCTAssertEqual(state.dueDay(page: 1), 230)
        state.record(page: 1, rating: .shaky, today: 231)
        XCTAssertEqual(state.reviews[1], HifzReview(last: 231, level: 5))
        state.reviews[1] = HifzReview(last: 231, level: 3)
        state.record(page: 1, rating: .shaky, today: 240)
        XCTAssertEqual(state.reviews[1], HifzReview(last: 240, level: 3))
        state.record(page: 1, rating: .forgot, today: 250)
        XCTAssertEqual(state.reviews[1], HifzReview(last: 250, level: 0))
        XCTAssertEqual(state.dueDay(page: 1), 251)
        // A first review starts from level 0.
        state.reviews = [:]
        state.record(page: 1, rating: .shaky, today: 5)
        XCTAssertEqual(state.reviews[1], HifzReview(last: 5, level: 0))
        state.reviews = [:]
        state.record(page: 1, rating: .solid, today: 5)
        XCTAssertEqual(state.reviews[1], HifzReview(last: 5, level: 1))
        state.record(page: 0, rating: .solid, today: 5)
        state.record(page: 605, rating: .solid, today: 5)
        XCTAssertEqual(state.reviews.keys.sorted(), [1])
    }

    func testReviewRecordIsDroppedWhenItsPageEmpties() {
        var state = HifzState()
        state.mark(surah: 1, from: 1, to: 7, geo)            // page 1
        state.mark(surah: 2, from: 255, to: 255, geo)        // page 27
        state.record(page: 1, rating: .solid, today: 10)
        state.record(page: 27, rating: .solid, today: 10)
        state.unmark(surah: 1, from: 1, to: 3, geo)          // page 1 still holds 4...7
        XCTAssertEqual(state.reviews.keys.sorted(), [1, 27])
        state.unmark(surah: 2, from: 255, to: 255, geo)
        XCTAssertEqual(state.reviews.keys.sorted(), [1])
        state.unmark(surah: 1, from: 4, to: 7, geo)
        XCTAssertTrue(state.reviews.isEmpty)
        XCTAssertTrue(state.isEmpty)
    }

    func testEpochDays() {
        XCTAssertEqual(HifzDay.epochDay(year: 1970, month: 1, day: 1), 0)
        XCTAssertEqual(HifzDay.epochDay(year: 1969, month: 12, day: 31), -1)
        XCTAssertEqual(HifzDay.epochDay(year: 2000, month: 3, day: 1), 11_017)
        XCTAssertEqual(HifzDay.epochDay(year: 2024, month: 2, day: 29), 19_782)
        XCTAssertEqual(HifzDay.epochDay(year: 2026, month: 11, day: 28), 20_785)
        XCTAssertEqual(HifzDay.epochDay(year: 2100, month: 3, day: 1), 47_541)
        // The LOCAL day, whatever the device calendar: 05:00 UTC on day
        // 20785 is still the evening of day 20784 in UTC-8.
        let instant = Date(timeIntervalSince1970: TimeInterval(20_785 * 86_400 + 5 * 3_600))
        var utc = Calendar(identifier: .islamicUmmAlQura)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        var pacific = Calendar(identifier: .islamicUmmAlQura)
        pacific.timeZone = TimeZone(secondsFromGMT: -8 * 3_600)!
        XCTAssertEqual(HifzDay.epochDay(for: instant, calendar: utc), 20_785)
        XCTAssertEqual(HifzDay.epochDay(for: instant, calendar: pacific), 20_784)
    }

    // MARK: JSON

    func testJSONRoundTripWithTheExactPinnedString() throws {
        var state = HifzState()
        state.surahs = [112: [HifzRange(from: 1, to: 4)],
                        2: [HifzRange(from: 1, to: 5), HifzRange(from: 255, to: 255)]]
        state.reviews = [12: HifzReview(last: 20_500, level: 2)]
        state.startedAt = 1_767_225_600
        let pinned = #"{"surahs":{"2":[[1,5],[255,255]],"112":[[1,4]]},"reviews":{"12":{"last":20500,"level":2}},"startedAt":1767225600}"#
        XCTAssertEqual(state.encoded(), pinned)
        XCTAssertEqual(HifzState.decode(pinned, ayahCounts: BackupTests.ayahCounts), state)
        XCTAssertEqual(HifzState().encoded(), #"{"surahs":{},"reviews":{},"startedAt":0}"#)
        XCTAssertEqual(HifzState.decode(HifzState().encoded(), ayahCounts: BackupTests.ayahCounts), HifzState())
        XCTAssertNil(HifzState.decode("[1,2]", ayahCounts: BackupTests.ayahCounts))
        XCTAssertNil(HifzState.decode(nil, ayahCounts: BackupTests.ayahCounts))
    }

    func testParseDropsAndCountsInvalidEntries() throws {
        let json = #"""
        {"surahs":{"1":[[1,7]],"2":[[1,5],[6,10],[255,255],[40,30],[280,290],[0,3],[1],[1,2,3],["a",2],[1.5,2]],
                   "0":[[1,1]],"115":[[1,1]],"x":[[1,1]],"٢":[[1,1]],"3":"nope"},
         "reviews":{"1":{"last":5,"level":0},"2":{"last":5,"level":6},"3":{"last":5,"level":-1},
                    "0":{"last":5,"level":0},"605":{"last":5,"level":0},"4":{"last":-1,"level":0},"5":3},
         "startedAt":-4}
        """#
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
        let parsed = try XCTUnwrap(HifzState.parse(object, ayahCounts: BackupTests.ayahCounts))
        XCTAssertEqual(ranges(parsed.state, 1), [[1, 7]])
        XCTAssertEqual(ranges(parsed.state, 2), [[1, 10], [255, 255]])
        XCTAssertEqual(parsed.state.surahs.keys.sorted(), [1, 2])
        XCTAssertEqual(parsed.state.reviews, [1: HifzReview(last: 5, level: 0)])
        XCTAssertEqual(parsed.state.startedAt, 0)
        // [40,30] [280,290] [0,3] [1] [1,2,3] ["a",2] [1.5,2] = 7; keys 0,115,x,٢,3 = 5;
        // reviews 2,3,0,605,4,5 = 6; startedAt = 1.
        XCTAssertEqual(parsed.dropped, 7 + 5 + 6 + 1)
    }

    // MARK: Backup

    private func decode(_ json: String) throws -> BackupFile {
        try BackupFile.decode(Data(json.utf8), ayahCounts: BackupTests.ayahCounts)
    }

    func testHifzFixtureIsUnchangedAndDecodes() throws {
        let raw = try Data(contentsOf: Self.fixtureURL)
        XCTAssertEqual(SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined(), Self.fixtureSHA256)
        let file = try BackupFile.decode(raw, ayahCounts: BackupTests.ayahCounts)
        let hifz = try XCTUnwrap(file.data.hifz)
        // Dropped: [40,30], [280,290], surah "115", surah "x", level 6, page 605.
        XCTAssertEqual(file.skipped, 6)
        XCTAssertEqual(ranges(hifz, 1), [[1, 7]])
        XCTAssertEqual(ranges(hifz, 2), [[1, 10], [255, 255]])
        XCTAssertEqual(ranges(hifz, 112), [[1, 4]])
        XCTAssertEqual(hifz.reviews, [1: HifzReview(last: 20_500, level: 2),
                                      49: HifzReview(last: 20_490, level: 0)])
        XCTAssertEqual(hifz.startedAt, 1_767_225_600)
        XCTAssertNil(file.data.prayerLog)
    }

    func testBackupEncodeDecodeRoundTripAndMalformedSection() throws {
        var state = HifzState()
        state.mark(surah: 2, from: 1, to: 5, geo, now: 77)
        state.record(page: 1, rating: .solid, today: 300)
        let file = BackupFile(createdAt: 1, platform: "ios", appVersion: "1", data: BackupData(hifz: state))
        let bytes = try file.encoded()
        XCTAssertEqual(try BackupFile.decode(bytes, ayahCounts: BackupTests.ayahCounts), file)
        XCTAssertThrowsError(try decode(#"{"format":"noor-backup","version":1,"data":{"hifz":[1]}}"#))
    }

    func testMergeIsUnionAndLaterReviewWins() {
        var local = HifzState()
        local.mark(surah: 2, from: 1, to: 5, geo, now: 500)
        local.mark(surah: 112, from: 1, to: 4, geo, now: 500)
        local.reviews = [1: HifzReview(last: 100, level: 3), 2: HifzReview(last: 100, level: 1)]
        var imported = HifzState()
        imported.mark(surah: 2, from: 6, to: 9, geo, now: 400)
        imported.mark(surah: 2, from: 255, to: 255, geo)
        imported.mark(surah: 1, from: 1, to: 7, geo)
        imported.reviews = [1: HifzReview(last: 90, level: 5),     // older: local stays
                            2: HifzReview(last: 100, level: 5),    // tie: local stays
                            27: HifzReview(last: 120, level: 2),   // new page
                            400: HifzReview(last: 999, level: 0)]  // page holds nothing: pruned
        let merged = HifzState.merged(local: local, imported: imported, geo)
        XCTAssertEqual(ranges(merged, 2), [[1, 9], [255, 255]])
        XCTAssertEqual(ranges(merged, 112), [[1, 4]])
        XCTAssertEqual(ranges(merged, 1), [[1, 7]])
        XCTAssertEqual(merged.reviews, [1: HifzReview(last: 100, level: 3),
                                        2: HifzReview(last: 100, level: 1),
                                        27: HifzReview(last: 120, level: 2)])
        XCTAssertEqual(merged.startedAt, 400)
        // A later imported review replaces the local one.
        imported.reviews[1] = HifzReview(last: 101, level: 0)
        XCTAssertEqual(HifzState.merged(local: local, imported: imported, geo).reviews[1],
                       HifzReview(last: 101, level: 0))
    }

    private func makeStore() throws -> (HifzStore, UserDefaults) {
        let suite = "noor.hifz.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let clock = Date(timeIntervalSince1970: TimeInterval(20_785 * 86_400 + 12 * 3_600))
        return (HifzStore(geometry: geo, defaults: defaults, clock: { clock }), defaults)
    }

    func testStorePersistsUnderOneKeyAndReloads() throws {
        let (store, defaults) = try makeStore()
        XCTAssertNil(defaults.string(forKey: "hifz.v1"))
        store.mark(surah: 1, from: 1, to: 7)
        store.toggle(surah: 112, ayah: 2)
        store.mark(surah: 2, from: 1, to: 1)
        store.record(page: 1, rating: .solid)
        let stored = try XCTUnwrap(defaults.string(forKey: "hifz.v1"))
        XCTAssertEqual(stored, store.state.encoded())
        let reopened = HifzStore(geometry: geo, defaults: defaults)
        XCTAssertEqual(reopened.state, store.state)
        XCTAssertEqual(store.state.reviews[1]?.level, 1)
        store.toggle(surah: 112, ayah: 2)
        XCTAssertFalse(store.state.isMemorized(surah: 112, ayah: 2))
        store.unmark(surah: 1, from: 1, to: 7)
        store.unmark(surah: 2, from: 1, to: 1)
        XCTAssertNil(defaults.string(forKey: "hifz.v1"))
    }

    func testBackupAppliesThroughTheStore() throws {
        let suite = "noor.hifz.backup.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let store = HifzStore(geometry: geo, defaults: defaults)
        let applier = BackupApplier(library: nil, prayerLog: PrayerLogStore(defaults: defaults),
                                    athkar: .init(defaults: defaults, cloud: nil),
                                    hadith: HadithBookmarks(), hifz: store, defaults: defaults)
        store.mark(surah: 112, from: 1, to: 2)
        let file = try decode(#"{"format":"noor-backup","version":1,"data":{"hifz":{"surahs":{"112":[[3,4]],"1":[[1,7]]},"reviews":{"1":{"last":50,"level":2}},"startedAt":9}}}"#)
        applier.apply(file, mode: .merge)
        XCTAssertEqual(ranges(store.state, 112), [[1, 4]])
        XCTAssertEqual(store.state.reviews[1], HifzReview(last: 50, level: 2))
        XCTAssertEqual(applier.makeFile(appVersion: "1").data.hifz, store.state)
        applier.apply(file, mode: .replace)
        XCTAssertEqual(ranges(store.state, 112), [[3, 4]])
        XCTAssertEqual(store.state.surahs.keys.sorted(), [1, 112])
        XCTAssertEqual(defaults.string(forKey: "hifz.v1"), store.state.encoded())
        // A file without the section leaves the tracker alone.
        applier.apply(try decode(#"{"format":"noor-backup","version":1,"data":{}}"#), mode: .replace)
        XCTAssertEqual(ranges(store.state, 112), [[3, 4]])
        XCTAssertEqual(BackupSummary(file).hifzAyat, 9)
    }
}
