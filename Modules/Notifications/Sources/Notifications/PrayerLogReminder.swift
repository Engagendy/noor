import Adhan
import Foundation
import PrayerTimes
import UserNotifications

/// Optional "Did you pray?" reminder: a quiet notification some minutes after
/// each of the five fard prayers whose "Prayed" action marks the prayer log
/// without opening the app. Off by default; same keys and semantics on
/// Android (`PrayerLogReminder.kt`).
///
/// iOS cannot check the log when a scheduled notification fires, so the
/// planner leaves out every prayer that is already marked, and the app
/// re-plans whenever the log changes (see `MainTabView`).
public enum PrayerLogReminder {
    /// UserDefaults keys (identical on Android).
    public static let enabledKey = "prayerlog.reminder"
    public static let minutesKey = "prayerlog.reminderMinutes"
    public static let delayChoices = [30, 45, 60, 90]
    public static let defaultDelay = 45
    /// When the chosen delay would land after the next prayer, fire this
    /// long before that prayer instead.
    public static let minutesBeforeNextPrayer = 10

    public static let idPrefix = "logremind-"

    /// Slots the reminders are GUARANTEED out of iOS's 64 pending requests
    /// while the setting is on: three days (15), so they keep firing when the
    /// app is not opened daily. The adhan/pre-alert/athkar plan gives these
    /// up (`AdhanNotificationPlanner.defaultLimit`) and refills on every app
    /// open. The reserve shrinks (never below one day) rather than push the
    /// adhan plan under `adhanFloor`, which is two full days of the heaviest
    /// configuration (5 adhans + sunrise + 5 pre-alerts + 5 athkar = 16/day).
    public static let reservedDays = 3
    public static let adhanFloor = 32
    public static func reservedSlots(defaults: UserDefaults = .standard) -> Int {
        guard defaults.bool(forKey: enabledKey) else { return 0 }
        let room = AdhanNotificationPlanner.pendingRequestCap - FastingReminderScheduler.maxPending
            - ReadingReminderScheduler.reservedSlots(defaults: defaults) - adhanFloor
        return min(reservedDays * 5, max(5, room))
    }
    public static let categoryIdentifier = "noor.prayerlog.reminder"
    public static let prayedActionIdentifier = "noor.prayerlog.prayed"
    public static let notYetActionIdentifier = "noor.prayerlog.notyet"
    public static let openRoute = "noor://prayer"

    /// userInfo keys: the day and prayer are fixed when the reminder is
    /// scheduled, never derived from "now" when it is acted on.
    public static let dayKeyInfoKey = "logDay"
    public static let prayerInfoKey = "logPrayer"

    /// The delay is `delayMinutes` after the prayer; if that is past the next
    /// prayer (`nextPrayerTime`, nil for Isha — the next one is tomorrow's
    /// Fajr, which the reminder must not be held back for), fire
    /// `minutesBeforeNextPrayer` before the next prayer.
    public static func fireDate(prayerTime: Date, nextPrayerTime: Date?, delayMinutes: Int) -> Date {
        let delayed = prayerTime.addingTimeInterval(TimeInterval(delayMinutes * 60))
        guard let next = nextPrayerTime, delayed >= next else { return delayed }
        let early = next.addingTimeInterval(TimeInterval(-minutesBeforeNextPrayer * 60))
        return max(early, prayerTime)
    }

    public static func identifier(dayKey: String, prayer: FardPrayer) -> String {
        "\(idPrefix)\(dayKey)-\(prayer.rawValue)"
    }

    public static func userInfo(dayKey: String, prayer: FardPrayer) -> [AnyHashable: Any] {
        ["open": openRoute, dayKeyInfoKey: dayKey, prayerInfoKey: prayer.rawValue]
    }

    /// Reads the day key and prayer back out of a delivered notification.
    public static func payload(from userInfo: [AnyHashable: Any]) -> (dayKey: String, prayer: FardPrayer)? {
        guard let dayKey = userInfo[dayKeyInfoKey] as? String,
              PrayerLog.isValidDayKey(dayKey),
              let raw = userInfo[prayerInfoKey] as? Int,
              let prayer = FardPrayer(rawValue: raw) else { return nil }
        return (dayKey, prayer)
    }

    /// Handles a notification action. "Prayed" marks that prayer prayed on
    /// the payload's day; nothing here ever marks "missed", and "Not yet"
    /// changes nothing. Returns whether the log was written.
    @MainActor
    @discardableResult
    public static func handle(
        actionIdentifier: String, userInfo: [AnyHashable: Any], store: PrayerLogStore
    ) -> Bool {
        guard actionIdentifier == prayedActionIdentifier,
              let (dayKey, prayer) = payload(from: userInfo),
              store.log.mark(prayer, on: dayKey) != .prayed else { return false }
        store.set(.prayed, for: prayer, on: dayKey)
        return true
    }

    /// The category the reminder uses. Neither action brings the app to the
    /// foreground. Titles come from the app's language, so the caller passes them.
    public static func category(prayedTitle: String, notYetTitle: String) -> UNNotificationCategory {
        UNNotificationCategory(
            identifier: categoryIdentifier,
            actions: [
                UNNotificationAction(identifier: prayedActionIdentifier, title: prayedTitle, options: []),
                UNNotificationAction(identifier: notYetActionIdentifier, title: notYetTitle, options: []),
            ],
            intentIdentifiers: [], options: [])
    }
}

extension PrayerLog {
    /// `yyyy-MM-dd` shape check for payloads.
    static func isValidDayKey(_ key: String) -> Bool {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 3 && parts[0].count == 4 && parts[1].count == 2 && parts[2].count == 2
            && parts.allSatisfy { $0.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 } }
    }
}

extension AdhanNotificationPlanner {
    /// Plans the "Did you pray?" reminders into whatever is left of the 64
    /// pending requests AFTER the adhan/pre-alert/athkar plan (which this
    /// never alters: it recomputes it only to count it), fasting's 8 while
    /// fasting reminders are on, and the reading reminder's reserved slots.
    /// While the setting is on, `defaultLimit` already holds back
    /// `PrayerLogReminder.reservedSlots()` from that plan, so reminders get
    /// at least that many slots; beyond the reserve they only use what is
    /// free. Prayers already marked (prayed or missed) get none.
    ///
    /// The window starts yesterday so Isha of last night, whose reminder
    /// falls after midnight, is still planned.
    public static func planLogReminders(
        location: PrayerLocation,
        method: CalculationMethodChoice,
        madhab: MadhabChoice,
        adhanPrayers: Set<Adhan.Prayer>?,
        preAlertMinutes: Int = 0,
        athkarMinutes: Int? = nil,
        delayMinutes: Int = PrayerLogReminder.defaultDelay,
        log: PrayerLog,
        fastingReserved: Int = 0,
        readingReserved: Int = ReadingReminderScheduler.reservedSlots(),
        from now: Date = .now,
        days: Int = defaultDays,
        baseLimit: Int = defaultLimit,
        arabic: Bool = false
    ) -> [PlannedNotification] {
        let base = planAll(
            location: location, method: method, madhab: madhab, adhanPrayers: adhanPrayers,
            preAlertMinutes: preAlertMinutes, athkarMinutes: athkarMinutes,
            from: now, days: days, limit: baseLimit, arabic: arabic)
        let budget = max(0, pendingRequestCap - base.count - fastingReserved - readingReserved)
        guard budget > 0 else { return [] }

        var formatStyle = Date.FormatStyle(date: .omitted, time: .shortened)
        formatStyle.timeZone = TimeZone(identifier: location.timeZoneIdentifier) ?? .current
        var result: [PlannedNotification] = []
        for dayOffset in -1..<days {
            guard let date = Calendar.current.date(byAdding: .day, value: dayOffset, to: now),
                  let day = PrayerDay.compute(location: location, method: method, madhab: madhab, date: date)
            else { continue }
            let dayKey = PrayerLog.dayKey(for: date)
            let entries = day.entries
            for (index, entry) in entries.enumerated() {
                guard let prayer = FardPrayer(entry.prayer) else { continue }
                let next = index + 1 < entries.count ? entries[index + 1].time : nil
                let fire = PrayerLogReminder.fireDate(
                    prayerTime: entry.time, nextPrayerTime: next, delayMinutes: delayMinutes)
                guard fire > now, log.mark(prayer, on: dayKey) == .unmarked else { continue }
                guard result.count < budget else { return result }
                let name = arabic ? (arabicNames[entry.prayer] ?? String(localized: entry.name))
                                  : String(localized: entry.name)
                result.append(PlannedNotification(
                    id: PrayerLogReminder.identifier(dayKey: dayKey, prayer: prayer),
                    prayerName: name, fireDate: fire,
                    timeString: entry.time.formatted(formatStyle),
                    kind: .logReminder, dayKey: dayKey, prayer: prayer))
            }
        }
        return result
    }
}

/// Applies the reminder plan to UNUserNotificationCenter.
public struct PrayerLogReminderScheduler: Sendable {
    public init() {}

    /// Removes every pending reminder.
    public func cancelAll() async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests()
            .map(\.identifier).filter { $0.hasPrefix(PrayerLogReminder.idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    /// Removes every pending reminder (only `logremind-` ones) and, when
    /// `enabled`, re-adds the planned ones. `title(prayer)` and `body` are
    /// resolved by the caller in the interface language.
    public func reschedule(
        enabled: Bool,
        delayMinutes: Int,
        location: PrayerLocation,
        method: CalculationMethodChoice,
        madhab: MadhabChoice,
        adhanPrayers: Set<Adhan.Prayer>?,
        preAlertMinutes: Int,
        athkarMinutes: Int?,
        fastingOn: Bool,
        log: PrayerLog,
        arabic: Bool,
        title: @Sendable (FardPrayer) -> String,
        body: String,
        now: Date = .now
    ) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
            .map(\.identifier).filter { $0.hasPrefix(PrayerLogReminder.idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        guard enabled else { return }

        let planned = AdhanNotificationPlanner.planLogReminders(
            location: location, method: method, madhab: madhab, adhanPrayers: adhanPrayers,
            preAlertMinutes: preAlertMinutes, athkarMinutes: athkarMinutes,
            delayMinutes: delayMinutes, log: log,
            fastingReserved: fastingOn ? FastingReminderScheduler.maxPending : 0,
            from: now, arabic: arabic)
        for item in planned {
            guard let prayer = item.prayer, let dayKey = item.dayKey else { continue }
            let content = UNMutableNotificationContent()
            content.title = title(prayer)
            content.body = body
            content.sound = .default
            content.categoryIdentifier = PrayerLogReminder.categoryIdentifier
            content.userInfo = PrayerLogReminder.userInfo(dayKey: dayKey, prayer: prayer)
            let components = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: item.fireDate)
            try? await center.add(UNNotificationRequest(
                identifier: item.id, content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)))
        }
    }
}
