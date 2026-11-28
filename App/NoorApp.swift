import Athkar
import CoreSpotlight
import DesignSystem
import Notifications
import PrayerTimes
import QuranAudio
import QuranReader
import SwiftUI
import UserNotifications

@main
struct NoorApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(NoorAppDelegate.self) private var appDelegate
    #endif

    init() {
        FontRegistrar.registerQuranFont()
        // Migration: we briefly wrote AppleLanguages for in-app language;
        // that mirrors rendering when it disagrees with the environment.
        UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        // Migration: the withdrawn "Adhan (Makkah, Maghrib)" recording. Runs
        // before TabLifecycle's launch reschedule, so pending notifications
        // that still name the deleted sound file are rebuilt with a real one.
        AdhanSound.migrateStoredValue()
        // Adhan must sound even when the app is frontmost.
        UNUserNotificationCenter.current().delegate = NoorNotificationDelegate.shared
        // "Prayed" / "Not yet" actions of the "Did you pray?" reminder.
        PrayerLogReminderCopy.registerCategory()
        AudioVoices.wire()
        PageFontStore.purgeStaleCaches()
        // Kids profiles: one-time migration from the single-child keys (or
        // the default child) BEFORE any view reads the roster.
        _ = KidsMode.roster()
        // Screenshot/UI-test hook, same family as NOOR_TAB / NOOR_OPEN:
        // NOOR_KIDS=<age 4…12> enters kids mode, NOOR_KIDS=off leaves it.
        if let raw = ProcessInfo.processInfo.environment["NOOR_KIDS"] {
            if let age = Int(raw) {
                KidsMode.setAge(age)
                UserDefaults.standard.set(true, forKey: KidsMode.enabledKey)
            } else {
                UserDefaults.standard.set(false, forKey: KidsMode.enabledKey)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .onOpenURL { url in DeepLinkInbox.submit(url.absoluteString) }
                // Spotlight: an item's identifier is its noor:// URL.
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    if let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String {
                        DeepLinkInbox.submit(id)
                    }
                }
                #if os(macOS)
                // A comfortable reading window; the mushaf needs height.
                .frame(minWidth: 900, minHeight: 640)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1150, height: 800)
        #endif

        #if os(macOS)
        // Menu-bar prayer countdown (design 1j / plan §2 Mac strategy).
        MenuBarExtra {
            MenuBarPrayerView()
        } label: {
            MenuBarCountdownLabel()
        }
        #endif
    }
}

#if os(macOS)
struct MenuBarCountdownLabel: View {
    @AppStorage("prayer.city") private var cityName = "Makkah"
    @AppStorage("prayer.method") private var methodRaw = CalculationMethodChoice.moonsightingCommittee.rawValue
    @AppStorage("prayer.madhab") private var madhabRaw = MadhabChoice.shafi.rawValue

    var body: some View {
        TimelineView(.everyMinute) { context in
            if let day = PrayerDay.compute(
                location: PrayerLocation.current(),
                method: CalculationMethodChoice(rawValue: methodRaw) ?? .moonsightingCommittee,
                madhab: MadhabChoice(rawValue: madhabRaw) ?? .shafi,
                date: context.date),
               let next = day.next(at: context.date) {
                let minutes = max(0, Int(next.time.timeIntervalSince(context.date) / 60))
                Text("\(String(localized: next.name)) −\(minutes / 60):\(String(format: "%02d", minutes % 60))")
            } else {
                Image(systemName: "moon.stars")
            }
        }
    }
}

struct MenuBarPrayerView: View {
    @AppStorage("prayer.city") private var cityName = "Makkah"
    @AppStorage("prayer.method") private var methodRaw = CalculationMethodChoice.moonsightingCommittee.rawValue
    @AppStorage("prayer.madhab") private var madhabRaw = MadhabChoice.shafi.rawValue

    var body: some View {
        TimelineView(.everyMinute) { context in
            if let day = PrayerDay.compute(
                location: PrayerLocation.current(),
                method: CalculationMethodChoice(rawValue: methodRaw) ?? .moonsightingCommittee,
                madhab: MadhabChoice(rawValue: madhabRaw) ?? .shafi,
                date: context.date) {
                let next = day.next(at: context.date)
                ForEach(day.entries) { entry in
                    let mark = entry.prayer == next?.prayer ? " ◂" : ""
                    Text("\(String(localized: entry.name))  \(entry.time.formatted(date: .omitted, time: .shortened))\(mark)")
                }
                Divider()
                Text(verbatim: PrayerLocation.current().displayName(arabicUI: false))
            }
        }
    }
}
#endif


/// Presents adhan notifications (banner + sound) while the app is open and
/// routes taps (after-salah athkar reminder → Athkar tab, category pushed;
/// reading reminder → the reader at the continue-reading position).
///
/// `@MainActor` is load-bearing, not tidiness. These are the `async` spellings
/// of the delegate methods, and the compiler synthesises the `@objc`
/// completion-handler versions UserNotifications actually calls. That thunk
/// fires the ObjC completion block on whatever executor the async body
/// finished on — a concurrency worker thread for an unisolated class. UIKit
/// then runs `_updateSnapshotAndStateRestorationWithAction:` off the main
/// thread and trips a UIApplication assertion: SIGABRT within half a second
/// of a cold launch from tapping the notification (2.0.2 (98), iOS 18.7).
/// Pinning the class to the main actor makes the thunk resume there.
@MainActor
final class NoorNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NoorNotificationDelegate()

    /// Stores the route in defaults (survives a cold start, where
    /// MainTabView does not exist yet) and pokes the live UI if it does.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        // "Prayed": write the log right here, without bringing the app to the
        // front (the action has no .foreground option). The day and prayer
        // come from the notification's own payload.
        if response.actionIdentifier == PrayerLogReminder.prayedActionIdentifier
            || response.actionIdentifier == PrayerLogReminder.notYetActionIdentifier {
            if PrayerLogReminder.handle(
                actionIdentifier: response.actionIdentifier,
                userInfo: response.notification.request.content.userInfo,
                store: PrayerLogStore()) {
                NotificationCenter.default.post(name: .noorPrayerLogChanged, object: nil)
            }
            return
        }
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let route = response.notification.request.content.userInfo["open"] as? String
        else { return }
        switch route {
        case AthkarReminderScheduler.openRoute, ReadingReminderScheduler.openRoute:
            UserDefaults.standard.set(route, forKey: "pending.openRoute")
            NotificationCenter.default.post(name: .noorOpenPendingPage, object: nil)
        case _ where route.hasPrefix("noor://"):
            DeepLinkInbox.submit(route)
        default:
            break
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // The adhan just fired: move the Live Activity to the next prayer.
        #if os(iOS)
        await PrayerLiveActivityController.refresh()
        #endif
        return [.banner, .sound, .list]
    }
}

#if os(iOS)
/// The mushaf page fonts download in a background `URLSession`; when the
/// transfers finish while the app is suspended (or gone), the system
/// relaunches it here. Recreating the session lets its delegate collect the
/// events; the handler is called once they are all delivered.
final class NoorAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == MushafBackgroundDownloader.sessionIdentifier else {
            completionHandler()
            return
        }
        Task { @MainActor in
            MushafBackgroundDownloader.shared.backgroundCompletionHandler = completionHandler
            MushafBackgroundDownloader.shared.reconnect()
        }
    }
}
#endif


/// "Never two voices": the recitation and the athkar recordings silence each
/// other. Feature modules cannot import one another, so the app joins them —
/// here, player to player, once at launch. It used to be done from SwiftUI
/// (`onAppear` / `onChange` on the Athkar tab), which never runs while the
/// app is in the background: with a recording playing, the lock screen still
/// showed the paused recitation, its pause button did nothing and its play
/// button started the reciter on top of the recording.
@MainActor
enum AudioVoices {
    static func wire() {
        let athkar = AthkarAudioPlayer.shared
        athkar.pauseOthers = {
            AdhanPreview.stop()
            QuranAudioPlayer.yieldToOtherAudio()
        }
        athkar.didRelease = { QuranAudioPlayer.otherAudioEnded() }
        QuranAudioPlayer.willStartPlaying = {
            AdhanPreview.stop()
            AthkarAudioPlayer.shared.stopForOtherAudio()
        }
        // The adhan preview (sound picker) is a few seconds with no lock
        // screen presence: it pauses the recitation, which stays resumable
        // from its pill, and ends an athkar recording.
        AdhanPreview.willPlay = {
            QuranAudioPlayer.pauseActive()
            AthkarAudioPlayer.shared.stopForOtherAudio()
        }
    }
}
