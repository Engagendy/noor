import XCTest
@testable import PrayerTimes

/// Pure logic of the prayer log and its qada (make-up) counts.
@MainActor
final class PrayerLogTests: XCTestCase {
    private let day = "2026-11-28"

    func testUnmarkedToMissedAddsOne() {
        var log = PrayerLog()
        log.set(.missed, for: .asr, on: day)
        XCTAssertEqual(log.owed(.asr), 1)
        XCTAssertEqual(log.mark(.asr, on: day), .missed)
        XCTAssertEqual(log.owed(.fajr), 0)
    }

    func testMissedToPrayedRemovesOne() {
        var log = PrayerLog()
        log.set(.missed, for: .fajr, on: day)
        log.set(.prayed, for: .fajr, on: day)
        XCTAssertEqual(log.owed(.fajr), 0)
    }

    func testMissedToUnmarkedRemovesOne() {
        var log = PrayerLog()
        log.set(.missed, for: .isha, on: day)
        log.set(.unmarked, for: .isha, on: day)
        XCTAssertEqual(log.owed(.isha), 0)
        XCTAssertTrue(log.days.isEmpty, "an all-unmarked day is not stored")
    }

    func testPrayedToMissedAddsOneAndPrayedUnmarkedLeaveCountsAlone() {
        var log = PrayerLog()
        log.set(.prayed, for: .dhuhr, on: day)
        XCTAssertEqual(log.owed(.dhuhr), 0)
        log.set(.missed, for: .dhuhr, on: day)
        XCTAssertEqual(log.owed(.dhuhr), 1)
        log.set(.unmarked, for: .dhuhr, on: day)
        log.set(.prayed, for: .dhuhr, on: day)
        log.set(.unmarked, for: .dhuhr, on: day)
        XCTAssertEqual(log.owed(.dhuhr), 0)
    }

    func testRepeatingTheSameMarkDoesNotDoubleCount() {
        var log = PrayerLog()
        log.set(.missed, for: .maghrib, on: day)
        log.set(.missed, for: .maghrib, on: day)
        XCTAssertEqual(log.owed(.maghrib), 1)
    }

    func testManualBaseSurvivesToggling() {
        var log = PrayerLog()
        log.setOwed(10, for: .fajr)
        log.set(.missed, for: .fajr, on: day)
        XCTAssertEqual(log.owed(.fajr), 11)
        log.set(.prayed, for: .fajr, on: day)
        XCTAssertEqual(log.owed(.fajr), 10)
    }

    func testLeavingMissedNeverGoesBelowZero() {
        var log = PrayerLog()
        log.set(.missed, for: .fajr, on: day)
        log.setOwed(0, for: .fajr)       // user zeroed the count by hand
        log.set(.prayed, for: .fajr, on: day)
        XCTAssertEqual(log.owed(.fajr), 0)
    }

    func testMadeUpOneNeverBelowZero() {
        var log = PrayerLog()
        log.setOwed(1, for: .asr)
        log.madeUpOne(.asr)
        log.madeUpOne(.asr)
        XCTAssertEqual(log.owed(.asr), 0)
    }

    func testManualSetClamps() {
        var log = PrayerLog()
        log.setOwed(-5, for: .isha)
        XCTAssertEqual(log.owed(.isha), 0)
        log.setOwed(42, for: .isha)
        XCTAssertEqual(log.owed(.isha), 42)
        log.setOwed(10_000_000, for: .isha)
        XCTAssertEqual(log.owed(.isha), PrayerLog.maxQada)
    }

    func testDayKeyIgnoresLocaleAndCalendar() {
        var arabic = Calendar(identifier: .islamicUmmAlQura)
        arabic.locale = Locale(identifier: "ar_SA")
        arabic.timeZone = TimeZone(identifier: "UTC")!
        let date = Date(timeIntervalSince1970: 1_795_000_000) // 2026-11-18T11:06:40Z
        XCTAssertEqual(PrayerLog.dayKey(for: date, calendar: arabic), "2026-11-18")
        var ar = Calendar(identifier: .gregorian)
        ar.locale = Locale(identifier: "ar")
        ar.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(PrayerLog.dayKey(for: date, calendar: ar), "2026-11-18")
    }

    func testDayKeyUsesLocalDayNotUTC() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Riyadh")!   // UTC+3
        // 23:06 UTC on the 18th is already the 19th in Riyadh.
        let date = Date(timeIntervalSince1970: 1_795_000_000 + 12 * 3600)
        XCTAssertEqual(PrayerLog.dayKey(for: date, calendar: calendar), "2026-11-19")
    }

    func testCompleteDayCount() {
        var log = PrayerLog()
        for prayer in FardPrayer.allCases { log.set(.prayed, for: prayer, on: "2026-11-27") }
        for prayer in FardPrayer.allCases.dropLast() { log.set(.prayed, for: prayer, on: "2026-11-28") }
        for prayer in FardPrayer.allCases { log.set(prayer == .asr ? .missed : .prayed, for: prayer, on: "2026-11-26") }
        XCTAssertEqual(log.completeDays(in: ["2026-11-26", "2026-11-27", "2026-11-28", "2026-11-29"]), 1)
        XCTAssertTrue(log.isComplete("2026-11-27"))
    }

    func testCodableRoundTripAndShape() throws {
        var log = PrayerLog()
        log.set(.prayed, for: .fajr, on: day)
        log.set(.missed, for: .dhuhr, on: day)
        log.setOwed(3, for: .isha)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let text = String(decoding: try encoder.encode(log), as: UTF8.self)
        XCTAssertEqual(text, #"{"days":{"2026-11-28":"12000"},"qada":[0,1,0,0,3]}"#)
        XCTAssertEqual(try JSONDecoder().decode(PrayerLog.self, from: Data(text.utf8)), log)
    }

    func testStorePersistsAcrossInstances() {
        let name = "PrayerLogTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PrayerLogStore(defaults: defaults)
        store.set(.missed, for: .maghrib, on: day)
        let reloaded = PrayerLogStore(defaults: defaults)
        XCTAssertEqual(reloaded.log.owed(.maghrib), 1)
        XCTAssertEqual(reloaded.log.mark(.maghrib, on: day), .missed)
    }
}
