import Foundation

/// The Umm al-Qura calendar with the user's day adjustment applied.
///
/// Umm al-Qura is Saudi Arabia's official calendar; countries that rely on
/// local moon sighting (Egypt, Morocco, Pakistan, …) can run a day ahead or
/// behind it. "hijri.offset" (−2…+2 days, Settings › Prayer) shifts every
/// Hijri conversion in the app — the Today header, the calendar grid,
/// Ramadan detection and the white-days fasting reminders — so what Noor
/// shows matches the user's local announcement. Mirrored on Android by
/// `Hijri.offsetDays`.
public enum HijriCalendar {
    public static let offsetKey = "hijri.offset"
    public static let offsetRange = -2...2

    public static var offsetDays: Int {
        min(max(UserDefaults.standard.integer(forKey: offsetKey), offsetRange.lowerBound),
            offsetRange.upperBound)
    }

    /// The Gregorian instant whose Umm al-Qura date is the user's Hijri date
    /// for `date`. Shifts by civil days (DST-safe), never by 24-hour spans.
    public static func adjusted(_ date: Date = .now) -> Date {
        Calendar.current.date(byAdding: .day, value: offsetDays, to: date) ?? date
    }

    /// Inverse of `adjusted`: the civil date on which the user's calendar
    /// shows the Hijri date that Umm al-Qura assigns to `hijriDate`.
    public static func gregorian(_ hijriDate: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: -offsetDays, to: hijriDate) ?? hijriDate
    }

    public static func calendar(locale: Locale? = nil) -> Calendar {
        var calendar = Calendar(identifier: .islamicUmmAlQura)
        if let locale { calendar.locale = locale }
        return calendar
    }

    /// (day, month) of the user's Hijri date for `date`.
    public static func dayAndMonth(for date: Date = .now) -> (day: Int, month: Int) {
        let components = calendar().dateComponents([.day, .month], from: adjusted(date))
        return (components.day ?? 0, components.month ?? 0)
    }
}
