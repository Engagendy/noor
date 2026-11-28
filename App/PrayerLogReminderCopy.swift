import DesignSystem
import Foundation
import Notifications
import PrayerTimes
import UserNotifications

/// Interface-language copy for the "Did you pray?" reminder. Looked up in
/// the chosen language's compiled catalog, since `String(localized:)` alone
/// follows the process language rather than the in-app choice.
enum PrayerLogReminderCopy {
    private static var bundle: Bundle {
        Bundle.main.path(forResource: NoorLanguage.current.rawValue, ofType: "lproj")
            .flatMap(Bundle.init(path:)) ?? .main
    }

    static func title(for prayer: FardPrayer) -> String {
        let bundle = Self.bundle
        let name: String
        switch prayer {
        case .fajr: name = String(localized: "Fajr", bundle: bundle)
        case .dhuhr: name = String(localized: "Dhuhr", bundle: bundle)
        case .asr: name = String(localized: "Asr", bundle: bundle)
        case .maghrib: name = String(localized: "Maghrib", bundle: bundle)
        case .isha: name = String(localized: "Isha", bundle: bundle)
        }
        return String(format: String(localized: "Did you pray %@?", bundle: bundle), name)
    }

    static var body: String {
        String(localized: "A quiet moment to mark your prayer in the log.", bundle: bundle)
    }

    /// Registers the Prayed / Not yet actions. Called at launch and with
    /// every reschedule so a language change is picked up.
    static func registerCategory() {
        let bundle = Self.bundle
        UNUserNotificationCenter.current().setNotificationCategories([
            PrayerLogReminder.category(
                prayedTitle: String(localized: "Prayed", bundle: bundle),
                notYetTitle: String(localized: "Not yet", bundle: bundle))
        ])
    }
}

extension Notification.Name {
    /// The prayer log was written outside the UI (notification action).
    static let noorPrayerLogChanged = Notification.Name("com.engagendy.noor.prayerLogChanged")
}
