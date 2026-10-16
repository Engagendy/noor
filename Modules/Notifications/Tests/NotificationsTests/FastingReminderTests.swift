import PrayerTimes
import XCTest
@testable import Notifications

final class FastingReminderTests: XCTestCase {
    func testRemindersFireTheEveningBeforeAtHalfPastEight() {
        let planned = FastingReminderScheduler.plan(from: Date(), days: 10)
        XCTAssertFalse(planned.isEmpty, "10 days always contain a Monday and Thursday")
        let calendar = Calendar.current
        for (fire, reasonAr, reasonEn) in planned {
            XCTAssertGreaterThan(fire, Date())
            XCTAssertEqual(calendar.component(.hour, from: fire), 20)
            XCTAssertEqual(calendar.component(.minute, from: fire), 30)
            XCTAssertFalse(reasonAr.isEmpty)
            XCTAssertFalse(reasonEn.isEmpty)
            // The fasting day is the day AFTER the reminder.
            let fastingDay = calendar.date(byAdding: .day, value: 1, to: fire)!
            let weekday = calendar.component(.weekday, from: fastingDay)
            let hijriDay = Calendar(identifier: .islamicUmmAlQura).component(.day, from: fastingDay)
            XCTAssertTrue(weekday == 2 || weekday == 5 || (13...15).contains(hijriDay),
                          "reminder must precede a Monday, Thursday, or white day")
        }
    }

    /// The user's Hijri day adjustment ("hijri.offset") shifts the white
    /// days: with +1 the app's Hijri date for today is Umm al-Qura's date
    /// for tomorrow, and the inverse mapping lands back on the same civil day.
    func testHijriOffsetShiftsTheHijriDate() {
        let defaults = UserDefaults.standard
        defer { defaults.removeObject(forKey: HijriCalendar.offsetKey) }
        let now = Date()
        let gregorian = Calendar.current
        defaults.set(1, forKey: HijriCalendar.offsetKey)
        let shifted = HijriCalendar.dayAndMonth(for: now)
        let tomorrow = gregorian.date(byAdding: .day, value: 1, to: now)!
        let raw = Calendar(identifier: .islamicUmmAlQura).dateComponents([.day, .month], from: tomorrow)
        XCTAssertEqual(shifted.day, raw.day)
        XCTAssertEqual(shifted.month, raw.month)
        XCTAssertEqual(gregorian.startOfDay(for: HijriCalendar.gregorian(HijriCalendar.adjusted(now))),
                       gregorian.startOfDay(for: now))
        // Out-of-range stored values are clamped to the supported ±2 days.
        defaults.set(9, forKey: HijriCalendar.offsetKey)
        XCTAssertEqual(HijriCalendar.offsetDays, 2)
        defaults.set(-9, forKey: HijriCalendar.offsetKey)
        XCTAssertEqual(HijriCalendar.offsetDays, -2)
        // Every planned white-day reminder precedes a white day BY THE
        // ADJUSTED calendar, not Umm al-Qura's.
        defaults.set(1, forKey: HijriCalendar.offsetKey)
        for (fire, _, _) in FastingReminderScheduler.plan(from: now, days: 40) {
            let fastingDay = gregorian.date(byAdding: .day, value: 1, to: fire)!
            let weekday = gregorian.component(.weekday, from: fastingDay)
            let hijriDay = HijriCalendar.dayAndMonth(for: fastingDay).day
            XCTAssertTrue(weekday == 2 || weekday == 5 || (13...15).contains(hijriDay))
        }
    }

    func testPlanIsSortedAndUnique() {
        let planned = FastingReminderScheduler.plan(from: Date(), days: 10)
        let dates = planned.map(\.0)
        XCTAssertEqual(dates, dates.sorted())
        XCTAssertEqual(Set(dates).count, dates.count)
    }
}
