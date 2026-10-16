import XCTest
@testable import Notifications

final class ReadingReminderTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Africa/Cairo")!
        return calendar
    }

    /// 2026-10-16 10:00 Cairo time.
    private var morning: Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 16, hour: 10))!
    }

    func testFiresDailyAtTheChosenMinuteStartingToday() {
        let planned = ReadingReminderScheduler.plan(
            minutes: 21 * 60 + 15, lastReadDay: nil, from: morning, calendar: calendar)
        XCTAssertEqual(planned.count, ReadingReminderScheduler.maxPending)
        for item in planned {
            XCTAssertGreaterThan(item.fireDate, morning)
            XCTAssertEqual(calendar.component(.hour, from: item.fireDate), 21)
            XCTAssertEqual(calendar.component(.minute, from: item.fireDate), 15)
        }
        XCTAssertTrue(calendar.isDate(planned[0].fireDate, inSameDayAs: morning))
        XCTAssertEqual(planned[0].id, "reading.reminder.2026-10-16")
        XCTAssertEqual(planned[1].id, "reading.reminder.2026-10-17")
    }

    func testSkipsTodayWhenAlreadyRead() {
        let readToday = calendar.startOfDay(for: morning)
        let planned = ReadingReminderScheduler.plan(
            minutes: ReadingReminderScheduler.defaultMinutes, lastReadDay: readToday,
            from: morning, calendar: calendar)
        XCTAssertFalse(planned.contains { calendar.isDate($0.fireDate, inSameDayAs: morning) })
        XCTAssertEqual(planned.first?.id, "reading.reminder.2026-10-17")
        // The window still holds a full two weeks.
        XCTAssertEqual(planned.count, ReadingReminderScheduler.maxPending)
    }

    func testReadingYesterdayDoesNotSkipToday() {
        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: morning))
        let planned = ReadingReminderScheduler.plan(
            minutes: ReadingReminderScheduler.defaultMinutes, lastReadDay: yesterday,
            from: morning, calendar: calendar)
        XCTAssertEqual(planned.first?.id, "reading.reminder.2026-10-16")
    }

    func testSkipsTodayOnceTheTimeHasPassed() {
        let late = calendar.date(byAdding: .hour, value: 12, to: morning)!  // 22:00
        let planned = ReadingReminderScheduler.plan(
            minutes: ReadingReminderScheduler.defaultMinutes, lastReadDay: nil,
            from: late, calendar: calendar)
        XCTAssertEqual(planned.first?.id, "reading.reminder.2026-10-17")
        XCTAssertLessThanOrEqual(planned.count, ReadingReminderScheduler.maxPending)
    }

    func testPlanIsSortedUniqueAndCapped() {
        for minutes in [0, 1, 6 * 60 + 30, 21 * 60, 23 * 60 + 59, 5000, -10] {
            let planned = ReadingReminderScheduler.plan(
                minutes: minutes, lastReadDay: nil, from: morning, calendar: calendar)
            let dates = planned.map(\.fireDate)
            XCTAssertLessThanOrEqual(planned.count, ReadingReminderScheduler.maxPending)
            XCTAssertEqual(dates, dates.sorted())
            XCTAssertEqual(Set(dates).count, dates.count)
            XCTAssertEqual(Set(planned.map(\.id)).count, planned.count)
            XCTAssertTrue(planned.allSatisfy { $0.id.hasPrefix(ReadingReminderScheduler.idPrefix) })
        }
    }

    /// The reminder's window comes out of the shared budget only while on.
    func testBudgetReservesTheWindowOnlyWhenEnabled() {
        let defaults = UserDefaults.standard
        let key = ReadingReminderScheduler.enabledKey
        let saved = defaults.object(forKey: key)
        defer { defaults.set(saved, forKey: key) }
        defaults.set(false, forKey: key)
        XCTAssertEqual(AdhanNotificationPlanner.defaultLimit,
                       AdhanNotificationPlanner.pendingRequestCap - FastingReminderScheduler.maxPending)
        defaults.set(true, forKey: key)
        XCTAssertEqual(AdhanNotificationPlanner.defaultLimit
                       + FastingReminderScheduler.maxPending + ReadingReminderScheduler.maxPending,
                       AdhanNotificationPlanner.pendingRequestCap)
    }
}
