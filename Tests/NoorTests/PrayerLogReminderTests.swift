import Adhan
import XCTest
@testable import Notifications
@testable import PrayerTimes

/// The optional "Did you pray?" reminder: times, clamp, suppression of
/// marked prayers, the shared 64-request budget, and the action handler.
@MainActor
final class PrayerLogReminderTests: XCTestCase {
    private let cairo = CityPreset.named("Cairo").location
    private let allFive: Set<Adhan.Prayer> = [.fajr, .dhuhr, .asr, .maghrib, .isha]

    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    private func suite(_ name: String) -> UserDefaults {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    // MARK: Times

    func testEachDelayIsAddedWhenItFitsBeforeTheNextPrayer() {
        let prayer = date("2026-11-28T10:00:00Z")
        let next = date("2026-11-28T14:00:00Z")
        for minutes in PrayerLogReminder.delayChoices {
            let fire = PrayerLogReminder.fireDate(prayerTime: prayer, nextPrayerTime: next, delayMinutes: minutes)
            XCTAssertEqual(fire.timeIntervalSince(prayer), TimeInterval(minutes * 60))
        }
    }

    func testDelayPastTheNextPrayerFiresTenMinutesBeforeIt() {
        let prayer = date("2026-11-28T10:00:00Z")
        let next = date("2026-11-28T11:00:00Z")   // 60 min gap
        XCTAssertEqual(  // 45 fits
            PrayerLogReminder.fireDate(prayerTime: prayer, nextPrayerTime: next, delayMinutes: 45),
            date("2026-11-28T10:45:00Z"))
        XCTAssertEqual(  // 90 does not
            PrayerLogReminder.fireDate(prayerTime: prayer, nextPrayerTime: next, delayMinutes: 90),
            date("2026-11-28T10:50:00Z"))
        XCTAssertEqual(  // landing exactly on the next prayer is also "after"
            PrayerLogReminder.fireDate(prayerTime: prayer, nextPrayerTime: next, delayMinutes: 60),
            date("2026-11-28T10:50:00Z"))
    }

    func testIshaUsesTheChosenDelayAsIs() {
        let isha = date("2026-11-28T18:00:00Z")
        let fire = PrayerLogReminder.fireDate(prayerTime: isha, nextPrayerTime: nil, delayMinutes: 90)
        XCTAssertEqual(fire, date("2026-11-28T19:30:00Z"))
    }

    // MARK: Planner

    func testPlannedRemindersFollowEachFardPrayerAndNeverSunrise() {
        let now = date("2026-11-28T00:00:00Z")
        let plan = AdhanNotificationPlanner.planLogReminders(
            location: cairo, method: .egyptian, madhab: .shafi, adhanPrayers: nil,
            delayMinutes: 45, log: PrayerLog(), from: now, days: 3)
        XCTAssertFalse(plan.isEmpty)
        XCTAssertTrue(plan.allSatisfy { $0.kind == .logReminder && $0.fireDate > now })
        XCTAssertTrue(plan.allSatisfy { $0.id.hasPrefix(PrayerLogReminder.idPrefix) })
        XCTAssertEqual(Set(plan.map(\.id)).count, plan.count)
        // Fajr's next PRAYER is Dhuhr, so sunrise never clamps it: 45 min after.
        let day = PrayerDay.compute(location: cairo, method: .egyptian, madhab: .shafi, date: now)!
        let fajr = day.entries.first { $0.prayer == .fajr }!.time
        let key = PrayerLog.dayKey(for: now)
        let item = plan.first { $0.id == PrayerLogReminder.identifier(dayKey: key, prayer: .fajr) }
        if let item { XCTAssertEqual(item.fireDate.timeIntervalSince(fajr), 45 * 60, accuracy: 60) }
    }

    func testMarkedPrayersGetNoReminder() {
        let now = date("2026-11-28T00:00:00Z")
        let key = PrayerLog.dayKey(for: now)
        var log = PrayerLog()
        log.set(.prayed, for: .dhuhr, on: key)
        log.set(.missed, for: .asr, on: key)
        let plan = AdhanNotificationPlanner.planLogReminders(
            location: cairo, method: .egyptian, madhab: .shafi, adhanPrayers: nil,
            log: log, from: now, days: 1)
        let ids = Set(plan.map(\.id))
        XCTAssertFalse(ids.contains(PrayerLogReminder.identifier(dayKey: key, prayer: .dhuhr)))
        XCTAssertFalse(ids.contains(PrayerLogReminder.identifier(dayKey: key, prayer: .asr)))
        // Unmarking brings it back.
        log.set(.unmarked, for: .dhuhr, on: key)
        let again = AdhanNotificationPlanner.planLogReminders(
            location: cairo, method: .egyptian, madhab: .shafi, adhanPrayers: nil,
            log: log, from: now, days: 1)
        XCTAssertTrue(again.map(\.id).contains(PrayerLogReminder.identifier(dayKey: key, prayer: .dhuhr)))
    }

    /// Worst case: every adhan, the sunrise alert, pre-alerts, athkar,
    /// fasting and the reading reminder. The total stays within 64, the
    /// adhan plan is untouched, and reminders are what gives way.
    func testBudgetNeverExceeds64AndAdhanDaysAreUnchanged() {
        let now = Date()
        let configs: [(adhan: Set<Adhan.Prayer>?, pre: Int, athkar: Int?, fasting: Bool, reading: Bool)] = [
            (allFive.union([.sunrise]), 10, 15, true, true),
            (allFive, 0, nil, false, false),
            (allFive, 0, nil, true, false),
            (nil, 0, 20, false, false),
            (nil, 0, nil, false, false),
            (allFive, 10, nil, true, true),
        ]
        for config in configs {
            let reading = config.reading ? ReadingReminderScheduler.maxPending : 0
            let fasting = config.fasting ? FastingReminderScheduler.maxPending : 0
            let baseLimit = AdhanNotificationPlanner.pendingRequestCap
                - FastingReminderScheduler.maxPending - reading
            let base = AdhanNotificationPlanner.planAll(
                location: cairo, method: .egyptian, madhab: .shafi, adhanPrayers: config.adhan,
                preAlertMinutes: config.pre, athkarMinutes: config.athkar, from: now, limit: baseLimit)
            let reminders = AdhanNotificationPlanner.planLogReminders(
                location: cairo, method: .egyptian, madhab: .shafi, adhanPrayers: config.adhan,
                preAlertMinutes: config.pre, athkarMinutes: config.athkar, log: PrayerLog(),
                fastingReserved: fasting, readingReserved: reading, from: now, baseLimit: baseLimit)
            XCTAssertLessThanOrEqual(
                base.count + fasting + reading + reminders.count,
                AdhanNotificationPlanner.pendingRequestCap, "\(config)")
            // The adhan plan is computed exactly as without reminders.
            let again = AdhanNotificationPlanner.planAll(
                location: cairo, method: .egyptian, madhab: .shafi, adhanPrayers: config.adhan,
                preAlertMinutes: config.pre, athkarMinutes: config.athkar, from: now, limit: baseLimit)
            XCTAssertEqual(base, again)
        }
        // Tight budget (adhan 6/day + pre-alert + athkar + fasting + reading): none left.
        let tight = AdhanNotificationPlanner.planLogReminders(
            location: cairo, method: .egyptian, madhab: .shafi, adhanPrayers: allFive.union([.sunrise]),
            preAlertMinutes: 10, athkarMinutes: 15, log: PrayerLog(),
            fastingReserved: 8, readingReserved: 14, from: now, baseLimit: 42)
        XCTAssertTrue(tight.isEmpty)
        // Loose budget (no adhan): reminders get days of their own.
        let loose = AdhanNotificationPlanner.planLogReminders(
            location: cairo, method: .egyptian, madhab: .shafi, adhanPrayers: nil,
            log: PrayerLog(), fastingReserved: 8, readingReserved: 14, from: now)
        XCTAssertEqual(loose.count, 64 - 8 - 14)
    }

    /// While the setting is on the adhan plan gives up a reserve so reminders
    /// are guaranteed days of their own: three days normally, two when the
    /// reading reminder is on too, and never at the cost of the adhan floor.
    func testReserveGuaranteesReminderDaysWithoutStarvingAdhan() throws {
        let suite = "PrayerLogReminderTests.reserve"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.removePersistentDomain(forName: suite)
        XCTAssertEqual(PrayerLogReminder.reservedSlots(defaults: defaults), 0)
        defaults.set(true, forKey: PrayerLogReminder.enabledKey)
        XCTAssertEqual(PrayerLogReminder.reservedSlots(defaults: defaults), 15)
        defaults.set(true, forKey: ReadingReminderScheduler.enabledKey)
        XCTAssertEqual(PrayerLogReminder.reservedSlots(defaults: defaults), 10)

        // Heaviest configuration with the reserve applied to the adhan limit.
        let now = Date()
        let reserve = 10, fasting = FastingReminderScheduler.maxPending
        let reading = ReadingReminderScheduler.maxPending
        let baseLimit = AdhanNotificationPlanner.pendingRequestCap - fasting - reading - reserve
        XCTAssertGreaterThanOrEqual(baseLimit, PrayerLogReminder.adhanFloor)
        let base = AdhanNotificationPlanner.planAll(
            location: cairo, method: .egyptian, madhab: .shafi, adhanPrayers: allFive.union([.sunrise]),
            preAlertMinutes: 10, athkarMinutes: 15, from: now, limit: baseLimit)
        let reminders = AdhanNotificationPlanner.planLogReminders(
            location: cairo, method: .egyptian, madhab: .shafi, adhanPrayers: allFive.union([.sunrise]),
            preAlertMinutes: 10, athkarMinutes: 15, log: PrayerLog(),
            fastingReserved: fasting, readingReserved: reading, from: now, baseLimit: baseLimit)
        XCTAssertGreaterThanOrEqual(reminders.count, reserve)
        XCTAssertLessThanOrEqual(base.count + fasting + reading + reminders.count,
                                 AdhanNotificationPlanner.pendingRequestCap)
    }

    /// Spring-forward day in New York: the delay is wall-clock minutes of
    /// elapsed time, and every day still gets its five reminders.
    func testDSTDayKeepsTheDelayAndFiveReminders() {
        let ny = CityPreset.named("New York").location
        let now = date("2026-03-07T05:00:00Z")
        let plan = AdhanNotificationPlanner.planLogReminders(
            location: ny, method: .northAmerica, madhab: .shafi, adhanPrayers: nil,
            delayMinutes: 30, log: PrayerLog(), from: now, days: 3)
        let perDay = Dictionary(grouping: plan, by: { $0.dayKey! }).mapValues(\.count)
        for (key, count) in perDay where key >= "2026-03-08" && key <= "2026-03-09" {
            XCTAssertEqual(count, 5, key)
        }
        for item in plan {
            let day = PrayerDay.compute(location: ny, method: .northAmerica, madhab: .shafi,
                                        date: Calendar.current.date(from: DateComponents(
                                            year: Int(item.dayKey!.prefix(4)),
                                            month: Int(item.dayKey!.dropFirst(5).prefix(2)),
                                            day: Int(item.dayKey!.suffix(2)), hour: 12))!)!
            let prayer = day.entries.first { FardPrayer($0.prayer) == item.prayer }!
            XCTAssertEqual(item.fireDate.timeIntervalSince(prayer.time), 30 * 60, accuracy: 1)
        }
    }

    // MARK: Payload and action

    func testPayloadCarriesTheDayKeyChosenAtSchedulingTime() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let isha = date("2026-11-28T23:30:00Z")
        let fire = PrayerLogReminder.fireDate(prayerTime: isha, nextPrayerTime: nil, delayMinutes: 90)
        XCTAssertEqual(PrayerLog.dayKey(for: isha, calendar: utc), "2026-11-28")
        XCTAssertEqual(PrayerLog.dayKey(for: fire, calendar: utc), "2026-11-29", "fires after midnight")
        let info = PrayerLogReminder.userInfo(dayKey: "2026-11-28", prayer: .isha)
        let payload = PrayerLogReminder.payload(from: info)
        XCTAssertEqual(payload?.dayKey, "2026-11-28")
        XCTAssertEqual(payload?.prayer, .isha)
        XCTAssertNil(PrayerLogReminder.payload(from: ["logDay": "bogus", "logPrayer": 4]))
        XCTAssertNil(PrayerLogReminder.payload(from: ["logDay": "2026-11-28", "logPrayer": 9]))
    }

    func testPrayedActionMarksThePayloadDayNotToday() {
        let store = PrayerLogStore(defaults: suite("test.logreminder.a"))
        let info = PrayerLogReminder.userInfo(dayKey: "2020-01-01", prayer: .isha)
        XCTAssertTrue(PrayerLogReminder.handle(
            actionIdentifier: PrayerLogReminder.prayedActionIdentifier, userInfo: info, store: store))
        XCTAssertEqual(store.log.mark(.isha, on: "2020-01-01"), .prayed)
        XCTAssertEqual(store.log.days.keys.sorted(), ["2020-01-01"])
        XCTAssertEqual(store.log.mark(.isha, on: PrayerLog.dayKey(for: .now)), .unmarked)
        XCTAssertEqual(store.log.qada, [0, 0, 0, 0, 0])
        // Persisted: a fresh store on the same defaults (the app's) sees it.
        let other = PrayerLogStore(defaults: UserDefaults(suiteName: "test.logreminder.a")!)
        XCTAssertEqual(other.log.mark(.isha, on: "2020-01-01"), .prayed)
    }

    func testNotYetAndTheDefaultTapNeverWriteAndNothingMarksMissed() {
        let store = PrayerLogStore(defaults: suite("test.logreminder.b"))
        let info = PrayerLogReminder.userInfo(dayKey: "2026-11-28", prayer: .fajr)
        for action in [PrayerLogReminder.notYetActionIdentifier,
                       "com.apple.UNNotificationDefaultActionIdentifier",
                       "com.apple.UNNotificationDismissActionIdentifier"] {
            XCTAssertFalse(PrayerLogReminder.handle(actionIdentifier: action, userInfo: info, store: store))
        }
        XCTAssertEqual(store.log, PrayerLog())
        XCTAssertFalse(PrayerLogReminder.handle(
            actionIdentifier: PrayerLogReminder.prayedActionIdentifier,
            userInfo: ["open": "noor://prayer"], store: store), "no payload, no write")
    }
}
