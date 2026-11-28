import XCTest
@testable import PrayerTimes

final class PrayerDayTests: XCTestCase {
    private let cairo = CityPreset.named("Cairo").location

    /// Shorouk is listed between Fajr and Dhuhr, but stays out of the five
    /// `entries` that drive "next prayer", progress, adhans and reminders.
    func testSunriseIsOnTheTimelineButNotAPrayer() throws {
        let day = try XCTUnwrap(PrayerDay.compute(
            location: cairo, method: .egyptian, madhab: .shafi))
        XCTAssertEqual(day.entries.map(\.prayer), [.fajr, .dhuhr, .asr, .maghrib, .isha])
        XCTAssertEqual(day.timelineEntries.map(\.prayer),
                       [.fajr, .sunrise, .dhuhr, .asr, .maghrib, .isha])
        XCTAssertEqual(day.sunrise.prayer, .sunrise)
        XCTAssertGreaterThan(day.sunrise.time, day.entries[0].time)
        XCTAssertLessThan(day.sunrise.time, day.entries[1].time)
        // Sunrise never becomes "next" and never counts toward progress.
        let justAfterFajr = day.entries[0].time.addingTimeInterval(60)
        XCTAssertEqual(day.next(at: justAfterFajr)?.prayer, .dhuhr)
        XCTAssertEqual(day.passedCount(at: day.sunrise.time.addingTimeInterval(60)), 1)
    }

    /// Muslim Association of Canada: checked against MAC Masjid Toronto's own
    /// published adhan times (centres.macnet.ca/masjidtoronto, read
    /// 2026-11-28). Fajr 15°, Isha exactly 80 minutes after Maghrib.
    func testMuslimAssociationOfCanadaMatchesMasjidTorontoTimetable() throws {
        let toronto = PrayerLocation(latitude: 43.6551, longitude: -79.3855,
                                     timeZoneIdentifier: "America/Toronto",
                                     label: "Toronto", isCustom: true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Toronto"))
        // (month, day, fajr, maghrib, isha) as published, local wall-clock.
        let published: [(Int, Int, (Int, Int), (Int, Int), (Int, Int))] = [
            (6, 1, (3, 54), (20, 52), (22, 12)),
            (6, 21, (3, 46), (21, 3), (22, 23)),
            (11, 1, (5, 35), (17, 9), (18, 29)),
            (11, 28, (6, 4), (16, 44), (18, 4)),
        ]
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "PrayerDayTests.mac"))
        defaults.removePersistentDomain(forName: "PrayerDayTests.mac")
        for (month, dayOfMonth, fajr, maghrib, isha) in published {
            let noon = try XCTUnwrap(calendar.date(from: DateComponents(
                year: 2026, month: month, day: dayOfMonth, hour: 12)))
            let day = try XCTUnwrap(PrayerDay.compute(
                location: toronto, method: .muslimAssociationOfCanada, madhab: .shafi,
                date: noon, defaults: defaults))
            func at(_ time: (Int, Int)) throws -> Date {
                try XCTUnwrap(calendar.date(from: DateComponents(
                    year: 2026, month: month, day: dayOfMonth, hour: time.0, minute: time.1)))
            }
            // Within two minutes of the printed minute (rounding + coordinates).
            XCTAssertEqual(day.entries[0].time.timeIntervalSince(try at(fajr)), 0, accuracy: 120,
                           "Fajr \(month)/\(dayOfMonth)")
            XCTAssertEqual(day.entries[3].time.timeIntervalSince(try at(maghrib)), 0, accuracy: 120,
                           "Maghrib \(month)/\(dayOfMonth)")
            XCTAssertEqual(day.entries[4].time.timeIntervalSince(try at(isha)), 0, accuracy: 120,
                           "Isha \(month)/\(dayOfMonth)")
            XCTAssertEqual(day.entries[4].time.timeIntervalSince(day.entries[3].time), 80 * 60,
                           accuracy: 61, "Isha is Maghrib + 80 min")
        }
        // Other methods are untouched by the MAC parameters.
        XCTAssertEqual(CalculationMethodChoice.northAmerica.parameters.fajrAngle, 15)
        XCTAssertEqual(CalculationMethodChoice.northAmerica.parameters.ishaInterval, 0)
    }

    /// Manual offsets move the prayer, never the astronomical sunrise.
    func testManualOffsetsDoNotShiftSunrise() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "PrayerDayTests"))
        defaults.removePersistentDomain(forName: "PrayerDayTests")
        let base = try XCTUnwrap(PrayerDay.compute(
            location: cairo, method: .egyptian, madhab: .shafi, defaults: defaults))
        defaults.set(10, forKey: "prayer.adj.fajr")
        let shifted = try XCTUnwrap(PrayerDay.compute(
            location: cairo, method: .egyptian, madhab: .shafi, defaults: defaults))
        XCTAssertEqual(shifted.entries[0].time.timeIntervalSince(base.entries[0].time), 600, accuracy: 1)
        XCTAssertEqual(shifted.sunrise.time, base.sunrise.time)
        defaults.removePersistentDomain(forName: "PrayerDayTests")
    }

    func testPrayerNotificationPrefsIncludeSunrise() {
        let defaults = UserDefaults(suiteName: "PrayerDayTests.prefs")!
        defaults.removePersistentDomain(forName: "PrayerDayTests.prefs")
        XCTAssertTrue(PrayerNotificationPrefs.isEnabled(.sunrise, defaults: defaults), "on by default")
        XCTAssertTrue(PrayerNotificationPrefs.enabledPrayers(defaults: defaults).contains(.sunrise))
        PrayerNotificationPrefs.setEnabled(false, for: .sunrise, defaults: defaults)
        XCTAssertFalse(PrayerNotificationPrefs.enabledPrayers(defaults: defaults).contains(.sunrise))
        XCTAssertEqual(PrayerNotificationPrefs.keys[.sunrise], "notif.sunrise")
        defaults.removePersistentDomain(forName: "PrayerDayTests.prefs")
    }
}
