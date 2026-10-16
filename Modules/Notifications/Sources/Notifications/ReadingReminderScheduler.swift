import Foundation
import UserNotifications

/// Daily Quran reading reminder at a user-chosen local time, skipped on any
/// day the user has already read.
///
/// iOS cannot evaluate a condition when a local notification fires, so the
/// next `maxPending` days are scheduled as one-shot requests
/// (`reading.reminder.<yyyy-MM-dd>`) and today's request is removed as soon
/// as reading is recorded (`cancel(on:)`, driven by the reader's
/// `streak.lastDay` write). The plan itself also leaves today out when the
/// reader has already counted it. Android checks at fire time instead
/// (AdhanAlarmReceiver) — same keys, same copy.
public struct ReadingReminderScheduler: Sendable {
    public init() {}

    /// UserDefaults keys (identical on Android).
    public static let enabledKey = "reading.reminder"
    public static let minutesKey = "reading.reminderMinutes"
    /// 21:00 local, in minutes after midnight.
    public static let defaultMinutes = 21 * 60
    /// Days scheduled ahead. Reserved out of iOS's 64 pending requests by
    /// the adhan planner while the reminder is on (`reservedSlots`).
    public static let maxPending = 14
    /// `userInfo["open"]` value the app routes on tap (continue reading).
    public static let openRoute = "reading-reminder"
    public static let idPrefix = "reading.reminder."
    /// Written by the reader on every reading day: start of that local day,
    /// as seconds since 1970 (SurahReaderView.persistPosition).
    public static let lastReadDayKey = "streak.lastDay"

    /// Pending-request slots the adhan/athkar budget must leave free: the
    /// full window while the reminder is on, nothing while it is off (so
    /// users who never turn it on keep the full adhan horizon).
    public static func reservedSlots(defaults: UserDefaults = .standard) -> Int {
        defaults.bool(forKey: enabledKey) ? maxPending : 0
    }

    /// The last day the reader recorded reading, or nil if never.
    public static func lastReadDay(defaults: UserDefaults = .standard) -> Date? {
        let stamp = defaults.double(forKey: lastReadDayKey)
        return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    /// Request id for the reminder on `day`'s civil date.
    public static func identifier(for day: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return idPrefix + String(format: "%04d-%02d-%02d",
                                 locale: Locale(identifier: "en_US_POSIX"),
                                 parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// One reminder per day at `minutes` past local midnight, for up to
    /// `days` days starting today. Today is left out when its time has
    /// passed or the user already read today (`lastReadDay` on today).
    /// Sorted, unique by day, never more than `days` entries.
    public static func plan(
        minutes: Int,
        lastReadDay: Date?,
        from now: Date = .now,
        days: Int = maxPending,
        calendar: Calendar = .current
    ) -> [(id: String, fireDate: Date)] {
        let clamped = min(max(minutes, 0), 24 * 60 - 1)
        let today = calendar.startOfDay(for: now)
        let readToday = lastReadDay.map { calendar.isDate($0, inSameDayAs: now) } ?? false
        var result: [(id: String, fireDate: Date)] = []
        var offset = 0
        // Today plus `days` more covers the window even when today is skipped.
        while result.count < days, offset <= days {
            defer { offset += 1 }
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let fire = calendar.date(bySettingHour: clamped / 60, minute: clamped % 60,
                                           second: 0, of: day),
                  fire > now else { continue }
            if offset == 0, readToday { continue }
            result.append((identifier(for: day, calendar: calendar), fire))
        }
        return result
    }

    /// Cancels every `reading.reminder.` request, then — when enabled —
    /// re-adds the window. Copy is passed in already localised to the
    /// interface language (the app resolves it; this module has no catalog).
    public func reschedule(
        enabled: Bool,
        minutes: Int,
        title: String,
        body: String,
        now: Date = .now
    ) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
            .map(\.identifier).filter { $0.hasPrefix(Self.idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        guard enabled else { return }
        for item in Self.plan(minutes: minutes, lastReadDay: Self.lastReadDay(), from: now) {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            content.threadIdentifier = "reading-reminder"
            content.userInfo = ["open": Self.openRoute]
            let components = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: item.fireDate)
            try? await center.add(UNNotificationRequest(
                identifier: item.id, content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)))
        }
    }

    /// The user read on `day`: drop that day's reminder, if still pending.
    public func cancel(on day: Date = .now) {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [Self.identifier(for: day)])
    }
}
