import ContentDB
import Athkar
import DesignSystem
import Learn
import Library
import Notifications
import PrayerTimes
import Qibla
import QuranAudio
import QuranReader
import Tafsir
import SwiftUI
import Translations
import UserNotifications
import WidgetKit

struct MainTabView: View {
    enum Tab: Hashable {
        case today, quran, prayer, athkar, hadith
    }

    let database: QuranDatabase
    // NOOR_TAB launch env var selects the initial tab (UI tests, screenshots).
    // Read through a function, NOT an inline switch expression: the @State
    // macro re-emits its initial value in a statement position the Swift 6.3
    // compiler rejects there ("'switch' may only be used as expression in
    // return, throw, or as the source of an assignment").
    @State private var tab: Tab = MainTabView.launchTab()

    private static func launchTab() -> Tab {
        switch ProcessInfo.processInfo.environment["NOOR_TAB"] {
        case "quran": .quran
        case "prayer": .prayer
        case "athkar": .athkar
        case "hadith": .hadith
        default: .today
        }
    }
    /// Owned by RootView, ABOVE its `.id(language|font)`: as @State here the
    /// player was rebuilt on every language or font change, which cut off a
    /// running recitation and dropped its pill.
    let player: QuranAudioPlayer
    /// Screenshot/UI-test hook: NOOR_RECITER_SHEET=1 opens the reciter
    /// picker (with its pinned "Translation audio" row) at launch.
    @State private var showReciterSheetHook =
        ProcessInfo.processInfo.environment["NOOR_RECITER_SHEET"] == "1"
    @Environment(\.locale) private var locale
    @State private var quranOpenRequest: Int?
    /// Open the reader at an exact mushaf page (continue / khatmah).
    @State private var quranOpenPage: Int?
    @State private var quranOpenTarget: ReaderTarget?
    /// Athkar category to push after a reminder tap (exact json title).
    @State private var athkarOpenCategory: String?
    /// Push the tasbih / the qibla compass (deep links).
    @State private var athkarOpenTasbih = false
    @State private var showQibla = false
    /// One-search screen (Today header) and the destinations it can set.
    @State private var searchModel: UniversalSearchModel?
    @State private var hadithOpenHit: HadithLibrary.SearchHit?
    @State private var quranOpenLearn: LearnRoute?
    /// Open the hifz tracker (Today's review card, `noor://hifz`).
    @State private var quranOpenHifz = false
    /// The memorization tracker's one store (nil if the bundled database
    /// could not be read, which hides every hifz entry point).
    @State private var hifz = HifzStore.sharedInstance()
    /// Shared by the Learn hub and the one-search tafsir section, so the
    /// folded tafsir indexes (and pack downloads) are built once.
    @State private var learnSearch = LearnTafsirSearch()
    @State private var translations = TranslationStore(
        edition: TranslationStore.selectedEdition(interfaceLanguage: NoorLanguage.current.rawValue))
    /// Observed (with `appLanguage` below) so `resolvedEdition` is
    /// re-evaluated: nil means the edition follows the interface language.
    @AppStorage(TranslationStore.defaultsKey) private var translationId: String?
    @State private var library = LibraryStore.sharedInstance
    /// One prayer log shared by the Prayer tab and the Today dot row.
    @State private var prayerLog = PrayerLogStore()

    // Prayer settings — observed so adhan notifications reschedule on change.
    @AppStorage("prayer.city") private var cityName = "Makkah"
    @AppStorage("prayer.method") private var methodRaw = CalculationMethodChoice.moonsightingCommittee.rawValue
    @AppStorage("prayer.madhab") private var madhabRaw = MadhabChoice.shafi.rawValue
    @AppStorage("prayer.sound") private var soundRaw = AdhanSound.adhanMadinah.rawValue
    @AppStorage("notifications.enabled") private var notificationsEnabled = false
    @AppStorage("prayer.useCustom") private var useCustomLocation = false
    @AppStorage("notif.fajr") private var notifFajr = true
    @AppStorage("notif.dhuhr") private var notifDhuhr = true
    @AppStorage("notif.asr") private var notifAsr = true
    @AppStorage("notif.maghrib") private var notifMaghrib = true
    @AppStorage("notif.isha") private var notifIsha = true
    @AppStorage("notif.sunrise") private var notifSunrise = true
    @AppStorage("app.language") private var appLanguage = "system"
    @AppStorage("prayer.customLabel") private var customLabel = ""
    @AppStorage("fasting.reminders") private var fastingReminders = false
    /// Shifts the white-days fasting reminders, so it is watched below.
    @AppStorage(HijriCalendar.offsetKey) private var hijriOffset = 0
    @AppStorage("prayer.prealert") private var preAlertMinutes = 0
    // Manual per-prayer minute offsets: PrayerDay.compute applies them, so
    // a change must reschedule or the adhan fires at the unadjusted time.
    @AppStorage("prayer.adj.fajr") private var adjFajr = 0
    @AppStorage("prayer.adj.dhuhr") private var adjDhuhr = 0
    @AppStorage("prayer.adj.asr") private var adjAsr = 0
    @AppStorage("prayer.adj.maghrib") private var adjMaghrib = 0
    @AppStorage("prayer.adj.isha") private var adjIsha = 0
    // Offline city-database selection (cached fields mirrored to widgets).
    @AppStorage("prayer.cityId") private var cityId = 0
    @AppStorage("prayer.cityName") private var selectedCityName = ""
    @AppStorage("prayer.cityNameAr") private var selectedCityNameAr = ""
    @AppStorage("prayer.cityCountry") private var selectedCityCountry = ""
    @AppStorage("prayer.cityLat") private var selectedCityLat = 0.0
    @AppStorage("prayer.cityLon") private var selectedCityLon = 0.0
    @AppStorage("prayer.cityTz") private var selectedCityTz = ""
    @AppStorage("prayer.customLabelAr") private var customLabelAr = ""
    // After-salah athkar reminder — independent of the adhan toggle.
    @AppStorage(AthkarReminderScheduler.enabledKey) private var athkarAfterSalah = false
    @AppStorage(AthkarReminderScheduler.minutesKey) private var athkarAfterSalahMinutes
        = AthkarReminderScheduler.defaultMinutes
    // "Did you pray?" log reminder — independent of the adhan toggle too.
    @AppStorage(PrayerLogReminder.enabledKey) private var prayerLogReminder = false
    @AppStorage(PrayerLogReminder.minutesKey) private var prayerLogReminderMinutes
        = PrayerLogReminder.defaultDelay
    @Environment(\.scenePhase) private var scenePhase
    // Daily reading reminder — independent of the adhan toggle too.
    @AppStorage(ReadingReminderScheduler.enabledKey) private var readingReminder = false
    @AppStorage(ReadingReminderScheduler.minutesKey) private var readingReminderMinutes
        = ReadingReminderScheduler.defaultMinutes
    /// Written by the reader on the first page of each reading day; the
    /// change drops today's reading reminder (iOS can't check at fire time).
    @AppStorage(ReadingReminderScheduler.lastReadDayKey) private var lastReadDay = 0.0

    /// The edition to load: pinned in Settings, else the interface
    /// language's default (`NoorLanguage.current` honours NOOR_LANG too).
    private var resolvedEdition: TranslationStore.Edition {
        TranslationStore.selectedEdition(interfaceLanguage: NoorLanguage.current.rawValue)
    }

    var body: some View {
        mainTabs
            .tint(NoorColor.accentPrimary)
            .sheet(isPresented: $showReciterSheetHook) {
                let arabicUI = locale.language.languageCode?.identifier == "ar"
                ReciterPickerSheet(
                    selection: Binding(
                        get: { player.reciter.rawValue },
                        set: { player.reciter = Reciter(rawValue: $0) ?? .alafasy }),
                    translationSelection: Binding(
                        get: { player.translationVoice.rawValue },
                        set: { player.translationVoice = TranslationVoice(rawValue: $0) ?? .none }),
                    isArabicUI: arabicUI)
                    .noorInterfaceDirection()
            }
            .sheet(isPresented: Binding(get: { searchModel != nil },
                                        set: { if !$0 { searchModel = nil } })) {
                if let searchModel {
                    UniversalSearchView(model: searchModel, onOpen: routeSearch)
                        .environment(\.locale, locale)
                        .noorInterfaceDirection()
                }
            }
            // Spotlight, well after launch and off the main thread: surahs
            // once per version/language, bookmarks again (debounced by the
            // task id + sleep) whenever they or their notes change.
            .task(id: spotlightSignature) {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                let language = NoorLanguage.current.rawValue
                let arabic = language == "ar"
                await SpotlightIndexer.indexSurahsIfNeeded(
                    database: database, language: language, arabicUI: arabic)
                await SpotlightIndexer.reindexBookmarks(
                    library?.bookmarks ?? [], database: database, language: language, arabicUI: arabic)
            }
            .task {
                // Screenshot/UI-test hook: NOOR_SEARCH=<query> opens the search.
                if let query = ProcessInfo.processInfo.environment["NOOR_SEARCH"] {
                    try? await Task.sleep(for: .seconds(3))
                    openSearch(initialQuery: query)
                }
            }
            // A backup was restored: the Prayer log re-reads its stored value.
            .task {
                for await _ in NotificationCenter.default.notifications(named: .noorBackupRestored) {
                    prayerLog.reload()
                }
            }
            // The "Prayed" notification action writes the log without the
            // app in front; show the mark as soon as the app is back.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { prayerLog.reload() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .noorPrayerLogChanged)) { _ in
                prayerLog.reload()
            }
            // iOS can't check the log when a reminder fires, so a mark made
            // (or undone) in the app re-plans the reminders.
            .onChange(of: prayerLog.log) { _, _ in
                guard prayerLogReminder else { return }
                Task { await rescheduleLogReminders() }
            }
            .onChange(of: resolvedEdition.id) { _, _ in
                // Swap the loaded edition and fetch it right away — whether
                // the user pinned a different one or, with none pinned,
                // changed the interface language.
                translations = TranslationStore(edition: resolvedEdition)
                Task { await translations.download() }
            }
            .modifier(TabLifecycle(
                player: player, tab: $tab,
                openPendingPage: openPendingPage,
                syncWidgets: syncWidgets,
                reschedule: { await rescheduleNotifications() },
                watched: [cityName, methodRaw, madhabRaw, soundRaw,
                          String(notificationsEnabled), String(useCustomLocation),
                          String(notifFajr), String(notifDhuhr), String(notifAsr),
                          String(notifMaghrib), String(notifIsha), String(notifSunrise),
                          appLanguage, customLabel, String(fastingReminders),
                          String(preAlertMinutes),
                          String(prayerLogReminder), String(prayerLogReminderMinutes),
                          String(adjFajr), String(adjDhuhr), String(adjAsr),
                          String(adjMaghrib), String(adjIsha),
                          String(cityId), selectedCityName, selectedCityNameAr,
                          selectedCityCountry, String(selectedCityLat),
                          String(selectedCityLon), selectedCityTz, customLabelAr,
                          String(athkarAfterSalah), String(athkarAfterSalahMinutes),
                          String(hijriOffset),
                          String(readingReminder), String(readingReminderMinutes)]))
            .onChange(of: lastReadDay) { _, day in
                let read = Date(timeIntervalSince1970: day)
                if readingReminder, Calendar.current.isDateInToday(read) {
                    ReadingReminderScheduler().cancel(on: read)
                }
            }
    }

    private var mainTabs: some View {
        TabView(selection: $tab) {
            NavigationStack {
                TodayView(
                    database: database,
                    logStore: prayerLog,
                    openReader: openContinueReading,
                    openPage: { page in
                        tab = .quran
                        quranOpenPage = page
                    },
                    openListening: { surah, ayah in
                        tab = .quran
                        quranOpenTarget = ReaderTarget(surahId: surah, ayah: ayah)
                    },
                    openHadith: { openHadithResume($0) },
                    openMatn: { openMatnResume($0) },
                    openAthkar: { tab = .athkar },
                    openPrayer: { tab = .prayer },
                    openSearch: { openSearch() },
                    hifz: hifz,
                    openHifz: {
                        tab = .quran
                        quranOpenHifz = true
                    })
                    .safeAreaInset(edge: .bottom, spacing: 8) { globalPill }
            }
            .tabItem { Label("Today", systemImage: "sun.max") }
            .tag(Tab.today)

            QuranTab(database: database, player: player, translations: translations,
                     library: library, openRequest: $quranOpenRequest,
                     openPageRequest: $quranOpenPage,
                     openTarget: $quranOpenTarget,
                     openLearn: $quranOpenLearn,
                     openHifz: $quranOpenHifz,
                     hifz: hifz,
                     learnSearch: learnSearch)
                .tabItem { Label("Quran", systemImage: "book") }
                .tag(Tab.quran)

            NavigationStack {
                PrayerTimesView(logStore: prayerLog)
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            NavigationLink {
                                QiblaView()
                            } label: {
                                Image(systemName: "safari")
                                    .foregroundStyle(NoorColor.accentPrimary)
                            }
                            .accessibilityLabel("Qibla")
                        }
                    }
                    .navigationDestination(isPresented: $showQibla) { QiblaView() }
                    .safeAreaInset(edge: .bottom, spacing: 8) { globalPill }
            }
            .tabItem { Label("Prayer", systemImage: "clock") }
            .tag(Tab.prayer)

            NavigationStack {
                AthkarView(openCategory: $athkarOpenCategory, openTasbih: $athkarOpenTasbih)
                    .safeAreaInset(edge: .bottom, spacing: 8) { globalPill }
            }
                .tabItem { Label("Athkar", systemImage: "sparkles") }
                .tag(Tab.athkar)
                // "Never two voices" is wired between the players
                // themselves — see `AudioVoices` in NoorApp.swift. It used
                // to live here as onAppear/onChange, which SwiftUI does not
                // run in the background.

            NavigationStack {
                HadithTab(openHit: $hadithOpenHit)
                    .safeAreaInset(edge: .bottom, spacing: 8) { globalPill }
            }
                .tabItem { Label("Hadith", systemImage: "text.book.closed") }
                .tag(Tab.hadith)
        }
    }

    /// Continue reading: the Quran tab at the last page read (else the
    /// last surah). Today's card and the reading-reminder tap share it.
    private func openContinueReading() {
        tab = .quran
        let page = UserDefaults.standard.integer(forKey: "reader.lastPage")
        if page > 0 {
            quranOpenPage = page
        } else {
            quranOpenRequest = max(1, UserDefaults.standard.integer(forKey: "reader.lastSurah"))
        }
    }

    /// Siri "read my wird" / notification taps: consume pending routes.
    /// Also runs on first appearance so a cold start from a notification
    /// (delegate fires before this view exists) still lands on the target.
    private func openPendingPage() {
        let defaults = UserDefaults.standard
        if let link = defaults.string(forKey: DeepLinkInbox.key) {
            defaults.removeObject(forKey: DeepLinkInbox.key)
            route(DeepLink.parse(link, ayahCount: ayahCount))
        }
        if defaults.string(forKey: "pending.openRoute") == AthkarReminderScheduler.openRoute {
            defaults.removeObject(forKey: "pending.openRoute")
            tab = .athkar
            athkarOpenCategory = AthkarView.afterSalahCategory
        }
        if defaults.string(forKey: "pending.openRoute") == ReadingReminderScheduler.openRoute {
            defaults.removeObject(forKey: "pending.openRoute")
            openContinueReading()
        }
        let page = defaults.integer(forKey: "pending.openPage")
        guard page > 0 else { return }
        defaults.set(0, forKey: "pending.openPage")
        tab = .quran
        quranOpenPage = page
    }

    /// Changes whenever the bookmark set, a note or the language does.
    private var spotlightSignature: String {
        SpotlightIndexer.bookmarkStamp(library?.bookmarks ?? [], language: NoorLanguage.current.rawValue)
    }

    private func openSearch(initialQuery: String = "") {
        searchModel = UniversalSearchModel(
            database: database, library: library, tafsir: learnSearch,
            arabicUI: locale.language.languageCode?.identifier == "ar",
            initialQuery: initialQuery)
    }

    /// A one-search result tap: close the sheet, then land on the real
    /// destination through each tab's own open-target state.
    private func routeSearch(_ route: UniversalSearchRoute) {
        searchModel = nil
        switch route {
        case .quran(let surah, let ayah):
            tab = .quran
            quranOpenTarget = ReaderTarget(surahId: surah, ayah: ayah)
        case .athkar(let category):
            tab = .athkar
            athkarOpenCategory = category
        case .learn(let learn):
            tab = .quran
            quranOpenLearn = learn
        case .hadith(let hit):
            // The hadith opens as a sheet of its own — let the search sheet
            // finish dismissing first or SwiftUI drops the second.
            tab = .hadith
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                hadithOpenHit = hit
            }
        }
    }

    /// Today's Continue card (and `noor://hadith/continue`): the Hadith tab,
    /// that hadith in its sheet. Silently does nothing more than switch tabs
    /// when the pack was removed or the hadith no longer resolves.
    private func openHadithResume(_ saved: HadithResume) {
        tab = .hadith
        guard let collection = HadithCollectionID(rawValue: saved.collection),
              HadithLibrary.isDownloaded(collection) else { return }
        let arabicUI = locale.language.languageCode?.identifier == "ar"
        Task {
            guard let found = await HadithLibrary.shared.lookup(
                collection: collection, number: saved.number) else { return }
            let hit = HadithLibrary.SearchHit(
                collection: collection,
                bookTitle: arabicUI ? found.bookAr : found.bookEn,
                hadith: found.hadith)
            try? await Task.sleep(for: .milliseconds(300))
            hadithOpenHit = hit
        }
    }

    /// Today's Continue card (and `noor://learn/continue`): the matn, opened
    /// at the saved line through the same Learn route search results use.
    private func openMatnResume(_ saved: MatnResume) {
        guard MatnStore.matn(id: saved.id) != nil else { return }
        tab = .quran
        quranOpenLearn = .matnLine(id: saved.id, line: saved.line)
    }

    private func ayahCount(_ surah: Int) -> Int? {
        (try? database.allSurahs())?.first(where: { $0.id == surah })?.ayahCount
    }

    /// Sends a validated deep link to its tab and destination.
    private func route(_ link: DeepLink?) {
        guard let link else { return }
        switch link {
        case .today: tab = .today
        case .quranSurah(let surah, let ayah):
            tab = .quran
            quranOpenTarget = ReaderTarget(surahId: surah, ayah: ayah)
        case .quranPage(let page):
            tab = .quran
            quranOpenPage = page
        case .quranContinue: openContinueReading()
        case .prayer: tab = .prayer
        case .qibla:
            tab = .prayer
            showQibla = true
        case .athkar: tab = .athkar
        case .tasbih:
            tab = .athkar
            athkarOpenTasbih = true
        case .hadith, .hadithDaily: tab = .hadith
        case .hadithContinue:
            if let saved = HadithResume.load() { openHadithResume(saved) } else { tab = .hadith }
        case .hifz:
            tab = .quran
            quranOpenHifz = true
        case .learnContinue:
            if let saved = MatnResume.load() { openMatnResume(saved) } else {
                tab = .quran
                quranOpenLearn = .home
            }
        }
    }

    /// Player pill shown above the tab bar while recitation runs (the
    /// reader has its own copy inside the Quran tab).
    @ViewBuilder
    private var globalPill: some View {
        if player.current != nil {
            AudioPillView(player: player)
                .environment(\.layoutDirection, .leftToRight)
                .padding(.bottom, 4)
        }
    }

    /// Mirrors settings into the app group and refreshes the widgets.
    private func syncWidgets() {
        NoorShared.syncFromApp()
        WidgetCenter.shared.reloadAllTimelines()
        CloudSync.pushLocal()
    }

    private var isArabicNotifications: Bool {
        appLanguage == "ar"
            || (appLanguage == "system"
                && Locale.current.language.languageCode?.identifier == "ar")
    }

    private func rescheduleNotifications() async {
        let scheduler = AdhanNotificationScheduler()
        let location = PrayerLocation.current()
        let method = CalculationMethodChoice(rawValue: methodRaw) ?? .moonsightingCommittee
        let madhab = MadhabChoice(rawValue: madhabRaw) ?? .shafi
        // Adhan, fasting, after-salah athkar, and the reading reminder are
        // independent toggles: each scheduler only ever removes its own
        // prefix (`adhan-`/`pre-adhan-`, `fasting-`, `athkar-`,
        // `reading.reminder.`), so turning one off never drops the others.
        if !notificationsEnabled {
            await scheduler.cancelAll()
        }
        // Cancelling the fasting/athkar requests must run even when EVERY
        // toggle is off — these calls are the only paths that remove them.
        // (An early `guard` here once skipped the fasting cancel; keep the
        // disable calls ahead of any return.)
        guard notificationsEnabled || fastingReminders || athkarAfterSalah
                || readingReminder || prayerLogReminder else {
            await FastingReminderScheduler().reschedule(
                arabic: isArabicNotifications, enabled: false)
            await PrayerLogReminderScheduler().cancelAll()
            await rescheduleReadingReminder(enabled: false)
            await AthkarReminderScheduler().reschedule(
                enabled: false, minutes: athkarAfterSalahMinutes,
                location: location, method: method, madhab: madhab,
                adhanEnabled: false, arabic: isArabicNotifications)
            return
        }
        // Disabling must never depend on authorization succeeding: with
        // permission revoked in iOS Settings the guard below returns early,
        // and a reminder switched off here would otherwise survive and fire
        // the moment permission is granted again.
        if !fastingReminders {
            await FastingReminderScheduler().reschedule(
                arabic: isArabicNotifications, enabled: false)
        }
        if !athkarAfterSalah {
            await AthkarReminderScheduler().reschedule(
                enabled: false, minutes: athkarAfterSalahMinutes,
                location: location, method: method, madhab: madhab,
                adhanEnabled: false, arabic: isArabicNotifications)
        }
        if !readingReminder {
            await rescheduleReadingReminder(enabled: false)
        }
        if !prayerLogReminder {
            await PrayerLogReminderScheduler().cancelAll()
        }
        #if DEBUG
        // Debug hook (simulator has no way to tap the permission alert).
        let authorized = ProcessInfo.processInfo.environment["NOOR_SKIP_AUTH"] == "1"
            ? true : await scheduler.requestAuthorization()
        #else
        let authorized = await scheduler.requestAuthorization()
        #endif
        guard authorized else {
            notificationsEnabled = false
            prayerLogReminder = false
            return
        }
        PrayerLogReminderCopy.registerCategory()
        // One `now` for both schedulers: each plans against the same 56-item
        // budget, and a prayer passing between the two calls would otherwise
        // shift one plan by a prayer and let the pair exceed it by one.
        let now = Date()
        // Both adhan and athkar plan from the same day loop with one shared
        // budget (56 + fasting's 8 = iOS's 64), so pass the athkar offset
        // to the adhan scheduler even though it only schedules adhans.
        let athkarMinutes = athkarAfterSalah ? athkarAfterSalahMinutes : nil
        if notificationsEnabled {
            await scheduler.reschedule(
                location: location, method: method, madhab: madhab,
                sound: AdhanSound.stored(soundRaw),
                arabic: isArabicNotifications,
                preAlertMinutes: preAlertMinutes,
                athkarMinutes: athkarMinutes, now: now)
        }
        await AthkarReminderScheduler().reschedule(
            enabled: athkarAfterSalah, minutes: athkarAfterSalahMinutes,
            location: location, method: method, madhab: madhab,
            adhanEnabled: notificationsEnabled, preAlertMinutes: preAlertMinutes,
            arabic: isArabicNotifications, now: now)
        await FastingReminderScheduler().reschedule(
            arabic: isArabicNotifications, enabled: fastingReminders)
        // Its 14-day window is reserved out of the adhan budget above
        // (AdhanNotificationPlanner.defaultLimit) while it is on.
        await rescheduleReadingReminder(enabled: readingReminder, now: now)
        // Last: it takes only what the plans above leave of the 64.
        await rescheduleLogReminders(now: now)
        #if DEBUG
        // Debug hook: NOOR_DUMP_PENDING=1 prints what is scheduled.
        if ProcessInfo.processInfo.environment["NOOR_DUMP_PENDING"] == "1" {
            let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
            let reminders = pending.filter { $0.identifier.hasPrefix(PrayerLogReminder.idPrefix) }
            let plan = AdhanNotificationPlanner.planLogReminders(
                location: PrayerLocation.current(),
                method: CalculationMethodChoice(rawValue: methodRaw) ?? .moonsightingCommittee,
                madhab: MadhabChoice(rawValue: madhabRaw) ?? .shafi,
                adhanPrayers: notificationsEnabled ? PrayerNotificationPrefs.enabledPrayers() : nil,
                preAlertMinutes: preAlertMinutes,
                athkarMinutes: athkarAfterSalah ? athkarAfterSalahMinutes : nil,
                delayMinutes: prayerLogReminderMinutes, log: prayerLog.log,
                fastingReserved: fastingReminders ? FastingReminderScheduler.maxPending : 0,
                arabic: isArabicNotifications)
            print("NOOR_PLAN logReminders=\(plan.count)")
            for item in plan.prefix(6) {
                print("NOOR_PLAN \(item.id) fire=\(item.fireDate) title=\(PrayerLogReminderCopy.title(for: item.prayer!))")
            }
            print("NOOR_PENDING total=\(pending.count) logReminders=\(reminders.count)")
            for request in reminders.sorted(by: { $0.identifier < $1.identifier }).prefix(8) {
                let fire = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
                print("NOOR_PENDING \(request.identifier) fire=\(fire.map { "\($0)" } ?? "?") title=\(request.content.title) cat=\(request.content.categoryIdentifier)")
            }
        }
        #endif
    }

    /// The "Did you pray?" reminders. They plan into whatever the adhan,
    /// pre-alert, athkar, fasting and reading plans leave free, so adhan
    /// days never shrink for them. Marked prayers get none.
    private func rescheduleLogReminders(now: Date = Date()) async {
        guard prayerLogReminder else { return }
        let method = CalculationMethodChoice(rawValue: methodRaw) ?? .moonsightingCommittee
        let madhab = MadhabChoice(rawValue: madhabRaw) ?? .shafi
        await PrayerLogReminderScheduler().reschedule(
            enabled: true, delayMinutes: prayerLogReminderMinutes,
            location: PrayerLocation.current(), method: method, madhab: madhab,
            adhanPrayers: notificationsEnabled ? PrayerNotificationPrefs.enabledPrayers() : nil,
            preAlertMinutes: preAlertMinutes,
            athkarMinutes: athkarAfterSalah ? athkarAfterSalahMinutes : nil,
            fastingOn: fastingReminders, log: prayerLog.log,
            arabic: isArabicNotifications,
            title: { PrayerLogReminderCopy.title(for: $0) },
            body: PrayerLogReminderCopy.body, now: now)
    }

    /// Copy in the interface language (all ten, not just ar/en): looked up
    /// in that language's compiled catalog, since `String(localized:)` alone
    /// follows the process language rather than the in-app choice.
    private func rescheduleReadingReminder(enabled: Bool, now: Date = Date()) async {
        let bundle = Bundle.main.path(forResource: NoorLanguage.current.rawValue, ofType: "lproj")
            .flatMap(Bundle.init(path:)) ?? .main
        await ReadingReminderScheduler().reschedule(
            enabled: enabled, minutes: readingReminderMinutes,
            title: String(localized: "Time to read", bundle: bundle),
            body: String(localized: "A few ayat today keep your khatmah on track.", bundle: bundle),
            now: now)
    }
}

/// Cross-cutting app lifecycle: iCloud sync, widget mirroring,
/// notification rescheduling, Siri pending-page handling. Extracted so
/// MainTabView.body stays type-checkable.
private struct TabLifecycle: ViewModifier {
    let player: QuranAudioPlayer
    @Binding var tab: MainTabView.Tab
    let openPendingPage: () -> Void
    let syncWidgets: () -> Void
    let reschedule: () async -> Void
    let watched: [String]
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .noorOpenPendingPage)) { _ in
                openPendingPage()
            }
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: .noorToggleLiveActivity)) { _ in
                Task { await PrayerLiveActivityController.toggle() }
            }
            #endif
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    openPendingPage()
                    // Roll a running Live Activity past an adhan that already
                    // fired; end it when nothing is left to count down to.
                    #if os(iOS)
                    Task { await PrayerLiveActivityController.refresh() }
                    #endif
                }
                // Push reading progress to iCloud when leaving the front.
                if phase == .background || phase == .inactive { CloudSync.pushLocal() }
            }
            .task {
                if ProcessInfo.processInfo.environment["NOOR_TEST_LA"] == "1" {
                    NotificationCenter.default.post(name: .noorToggleLiveActivity, object: nil)
                }
                CloudSync.start()
                syncWidgets()
                // Cold start from a notification tap: the route was stored
                // before this view existed.
                openPendingPage()
                await reschedule()
            }
            .onChange(of: watched) {
                syncWidgets()
                Task { await reschedule() }
            }
    }
}

/// Reader destination: a surah, optionally scrolled to an ayah.
struct ReaderTarget: Identifiable, Hashable {
    let surahId: Int
    let ayah: Int?
    var id: String { "\(surahId)-\(ayah ?? 0)" }
}

/// Two-pane on iPad/Mac; explicit push navigation on iPhone (programmatic
/// List selection does not reliably push in a collapsed split view).
struct QuranTab: View {
    let database: QuranDatabase
    let player: QuranAudioPlayer
    let translations: TranslationStore
    let library: LibraryStore?
    @Binding var openRequest: Int?
    @Binding var openPageRequest: Int?
    @Binding var openTarget: ReaderTarget?
    /// A Learn destination (matn line, tafsir entry) to push behind the hub.
    @Binding var openLearn: LearnRoute?
    /// Push the hifz tracker (Today's review card, `noor://hifz`).
    @Binding var openHifz: Bool
    let hifz: HifzStore?
    /// Shared with the one-search screen — owned by `MainTabView`.
    let learnSearch: LearnTafsirSearch

    @State private var surahs: [Surah] = []
    @State private var structure: QuranStructure?
    @State private var pageLayout = try? PageLayoutDatabase()
    @AppStorage("reader.lastSurah") private var lastSurah = 1
    @State private var selection: Int?
    @State private var targetAyah: Int?
    /// Screenshot hook: NOOR_SIMILAR=<surah>:<ayah> opens the similar-ayat sheet.
    @State private var similarPreview: ReaderTarget?
    @Environment(\.locale) private var locale
    /// Type-erased so the Quran stack can push both the reader and the
    /// learning area from one path. One stack at every width on iOS — see
    /// `body`.
    @State private var path = NavigationPath()
    #if !os(iOS)
    /// Mac: the learning area is a sheet — the split view's detail pane
    /// belongs to the reader.
    @State private var showLearn = false
    @State private var showHifz = false
    #endif
    /// Written by `SurahReaderView` as the user toggles the chrome.
    private let readerChrome = ReaderChrome.shared
    // `learnSearch` (above): Learn folds its own matns, this adds the
    // tafsir/غريب القرآن the Tafsir module owns. Owned by MainTabView so its
    // indexes — and any pack download started from a result — outlive the
    // search field.

    /// Screenshot/UI-test hook: NOOR_OPEN=<surahId> pushes the reader.
    private var autoOpenSurah: Int? {
        ProcessInfo.processInfo.environment["NOOR_OPEN"].flatMap(Int.init)
    }

    private func open(_ surahId: Int, _ ayah: Int?) {
        lastSurah = surahId
        targetAyah = ayah
        selection = surahId
        path = NavigationPath()
        path.append(ReaderTarget(surahId: surahId, ayah: ayah))
    }

    /// Notes / highlights / folders, wired to the Library store.
    private var bookmarkActions: BookmarkActions? {
        guard let library else { return nil }
        return BookmarkActions(
            folders: library.folders,
            setNote: { library.setNote($2, surahId: $0, ayah: $1) },
            setHighlight: { library.setHighlight($2, surahId: $0, ayah: $1) },
            setFolder: { library.setFolder($2, surahId: $0, ayah: $1) },
            createFolder: { library.createFolder($0) },
            renameFolder: { library.renameFolder($0, to: $1) },
            deleteFolder: { library.deleteFolder($0) })
    }

    /// Tracker rows for the reader's ayah actions.
    private var hifzActions: HifzActions? {
        guard let hifz else { return nil }
        return HifzActions(
            isMemorized: { hifz.state.isMemorized(surah: $0, ayah: $1) },
            toggle: { hifz.toggle(surah: $0, ayah: $1) },
            markUpTo: { hifz.mark(surah: $0, from: 1, to: $1) })
    }

    @ViewBuilder
    private func hifzScreen() -> some View {
        if let hifz {
            HifzView(store: hifz, database: database, surahs: surahs,
                     onOpenAyah: { open($0, $1) })
        }
    }

    private func listView(onLearn: @escaping () -> Void, onHifz: @escaping () -> Void) -> some View {
        SurahListView(
            surahs: surahs,
            structure: structure,
            selection: $selection,
            openReference: open,
            searchVerses: { query in
                (try? database.searchVerseResults(query)) ?? .empty
            },
            bookmarks: (library?.bookmarks ?? []).map {
                BookmarkRef(surahId: $0.surahId, ayah: $0.ayah, createdAt: $0.createdAt,
                            note: $0.note, highlight: $0.highlight, folder: $0.folder)
            },
            onRemoveBookmark: { ref in
                library?.remove(BookmarkItem(surahId: ref.surahId, ayah: ref.ayah, createdAt: ref.createdAt))
            },
            bookmarkActions: bookmarkActions,
            onOpenLearn: onLearn,
            onOpenHifz: hifz == nil ? nil : onHifz)
            #if os(iOS)
            // Bars are declared per screen (stack-level modifiers don't
            // reach pushed destinations): index = own header + tabs.
            .toolbar(.hidden, for: .navigationBar)
            // The index is the Quran tab's ROOT now (no sidebar), so on an
            // iPad it would otherwise be one phone-width row stretched
            // across 13 inches.
            .noorReadableWidth(880)
            #endif
    }

    /// `exit` is nil in the split view, where the reader is the detail pane
    /// and there is nothing to pop.
    private func reader(surahId: Int, ayah: Int?, exit: (() -> Void)? = nil) -> some View {
        SurahReaderView(
            database: database,
            surahId: surahId,
            scrollToAyah: ayah,
            player: player,
            translations: translations,
            layout: pageLayout,
            bookmarkedRefs: Set((library?.bookmarks ?? []).map(\.id)),
            onToggleBookmark: { bookmarkSurah, bookmarkAyah in
                library?.toggle(surahId: bookmarkSurah, ayah: bookmarkAyah)
            },
            marks: Dictionary(
                (library?.bookmarks ?? []).map {
                    ($0.id, AyahMark(note: $0.note, highlight: $0.highlight, folder: $0.folder))
                }, uniquingKeysWith: { first, _ in first }),
            markActions: bookmarkActions,
            hifz: hifzActions,
            onOpenAyah: { open($0, $1) },
            onExitReader: exit)
            .id("\(surahId)-\(ayah ?? 0)")
    }

    var body: some View {
        Group {
            #if os(iOS)
            // ONE column at every width. The iPad used to get a
            // `NavigationSplitView`, whose sidebar is permanently open at
            // regular width and took a third of the reading surface — a
            // mushaf page is the content here, so the page gets the whole
            // window and the surah index is reached from the reader's own
            // drawer button (`SurahListButton` → `SurahDrawerView`), which
            // the reader already carries. The split view could have been
            // kept with `columnVisibility == .detailOnly`, but its
            // re-open affordance lives in the navigation bar the reader
            // hides, and its detail pane has nothing to pop, so the
            // drawer's "Back to Quran" row (a `dismiss()` there) would
            // have stranded the reader. The stack keeps one code path,
            // one verified drawer edge, and a real way out.
            NavigationStack(path: $path) {
                listView(onLearn: { path.append(LearnRoute.home) },
                         onHifz: { path.append(HifzRoute.home) })
                    .navigationDestination(for: ReaderTarget.self) { target in
                        reader(surahId: target.surahId, ayah: target.ayah,
                               exit: { path = NavigationPath() })
                    }
                    .navigationDestination(for: HifzRoute.self) { _ in hifzScreen() }
                    .learnDestinations { topic in tafsirScreen(topic) }
            }
            // On the STACK, not on its root: a pushed `LearnView` reads
            // the stack's environment, and set inside it the provider
            // never reached the destination.
            .learnSearch(learnSearch)
            // The reader is immersive, but its tab bar follows the
            // reader's CHROME rather than the whole session — a
            // deliberate divergence from Android, which hides its bar
            // for the entire session because it has a system back
            // button. iOS has none, and with the navigation bar hidden
            // the interactive edge-swipe back is gone too, so the fully
            // immersive state would leave the drawer's "Back to Quran"
            // row as the only way out. Tap the page and the top strip
            // and the tab bar come back together; tap again and both go.
            // Do not "fix" the two platforms back into symmetry.
            //
            // `.toolbar(…, for: .tabBar)` declared INSIDE the pushed
            // reader never took effect (the index below it declares
            // .visible in the same stack, and iOS 26's floating tab bar
            // keeps winning), so the tab's own root drives it.
            // `ReaderChrome` is the single source of truth the reader
            // itself writes — the iOS twin of Android's `ReaderChrome`.
            // `readerOpen` guards the hidden case: a `.hidden`
            // preference declared here applies to the TabView as a
            // whole, even while another tab is selected, so tapping a
            // tab from inside the reader would otherwise leave EVERY
            // tab without a bar.
            .toolbar(path.isEmpty || !readerChrome.readerOpen
                     || readerChrome.chromeVisible ? .visible : .hidden,
                     for: .tabBar)
            #else
            splitView
            #endif
        }
        .onAppear {
            surahs = (try? database.allSurahs()) ?? []
            structure = try? database.structure()
            if selection == nil { selection = lastSurah }
            consumeOpenRequest()
            if let auto = autoOpenSurah { open(auto, nil) }
            openLearnForScreenshots()
            if let raw = ProcessInfo.processInfo.environment["NOOR_SIMILAR"] {
                let parts = raw.split(separator: ":").compactMap { Int($0) }
                if parts.count == 2 { similarPreview = ReaderTarget(surahId: parts[0], ayah: parts[1]) }
            }
            // Screenshot/UI-test hook: NOOR_HIFZ=1 (or review / surah:<id>,
            // handled by HifzView) pushes the memorization tracker.
            #if os(iOS)
            if ProcessInfo.processInfo.environment["NOOR_HIFZ"] != nil, path.isEmpty, hifz != nil {
                path.append(HifzRoute.home)
            }
            #endif
        }
        .sheet(item: $similarPreview) { target in
            SimilarAyatSheet(database: database, surahId: target.surahId, ayah: target.ayah ?? 1,
                             onGoToAyah: { open($0, $1) })
                .environment(\.locale, locale)
                .noorInterfaceDirection()
        }
        .onChange(of: openRequest) { _, _ in consumeOpenRequest() }
        .onChange(of: openPageRequest) { _, _ in consumeOpenRequest() }
        .onChange(of: openTarget) { _, _ in consumeOpenRequest() }
        .onChange(of: openLearn) { _, _ in consumeOpenRequest() }
        .onChange(of: openHifz) { _, _ in consumeOpenRequest() }
    }

    /// The Learn hub's tafsir destinations. They live in the Tafsir module
    /// (Learn must not import a sibling feature), and both go through the one
    /// `TafsirService` — same CDN bundles, same cache as the ayah sheet.
    @ViewBuilder
    private func tafsirScreen(_ topic: LearnRoute.TafsirTopic) -> some View {
        switch topic {
        case .browse:
            TafsirBrowserView()
        case .wordMeanings:
            TafsirBrowserView(edition: .gharib)
        case .surah(let slug, let surah, let ayah):
            // A hub search result: straight into one surah of one edition,
            // scrolled to the ayah that matched.
            TafsirSurahView(surahId: surah, edition: TafsirEdition.named(slug),
                            isWordMeanings: slug == TafsirEdition.gharib.slug,
                            highlightAyah: ayah)
        }
    }

    /// Screenshot/UI-test hook: NOOR_LEARN=1 pushes the learning area,
    /// =matn its first matn (or =<matn id> a named one), =tajweed the guide,
    /// =tafsir the tafsir browser, =gharib the word meanings.
    private func openLearnForScreenshots() {
        guard path.isEmpty,
              let mode = ProcessInfo.processInfo.environment["NOOR_LEARN"]
        else { return }
        path.append(LearnRoute.home)
        switch mode {
        case "matn":
            if let id = MatnStore.load().first?.id { path.append(LearnRoute.matn(id)) }
        case "tajweed":
            path.append(LearnRoute.tajweed)
        case "tafsir", "gharib":
            let wordMeanings = mode == "gharib"
            path.append(LearnRoute.tafsir(wordMeanings ? .wordMeanings : .browse))
            // NOOR_TAFSIR_SURAH=2 also opens that surah, for the screenshots.
            if let surah = ProcessInfo.processInfo.environment["NOOR_TAFSIR_SURAH"]
                .flatMap(Int.init) {
                let slug = wordMeanings
                    ? TafsirEdition.gharib.slug
                    : (ProcessInfo.processInfo.environment["NOOR_TAFSIR_EDITION"]
                       ?? UserDefaults.standard.string(forKey: "tafsir.edition")
                       ?? TafsirEdition.all[0].slug)
                path.append(TafsirSurahRoute(surahId: surah, slug: slug))
            }
        default:
            // Any matn by id, e.g. NOOR_LEARN=bayquniyyah.
            if MatnStore.matn(id: mode) != nil { path.append(LearnRoute.matn(mode)) }
        }
    }

    #if !os(iOS)
    /// macOS only: on the Mac a permanent sidebar is the platform idiom and
    /// there is a real window title bar to toggle it from.
    private var splitView: some View {
        NavigationSplitView {
            listView(onLearn: { showLearn = true }, onHifz: { showHifz = true })
                .sheet(isPresented: $showHifz) {
                    NavigationStack { hifzScreen() }
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { showHifz = false }
                            }
                        }
                }
                .sheet(isPresented: $showLearn) {
                    NavigationStack {
                        LearnView()
                            .learnDestinations { topic in tafsirScreen(topic) }
                            .learnSearch(learnSearch)
                    }
                }
        } detail: {
            if let selection {
                reader(surahId: selection, ayah: targetAyah)
            }
        }
        .onChange(of: selection) { _, new in
            // Sidebar taps write the binding directly.
            if let new { lastSurah = new }
        }
    }
    #endif
}


extension QuranTab {
    /// Today's Continue Reading card requests a direct open at the resume point.
    fileprivate func consumeOpenRequest() {
        if openHifz {
            openHifz = false
            #if os(iOS)
            path = NavigationPath()
            path.append(HifzRoute.home)
            #else
            showHifz = true
            #endif
            return
        }
        if let route = openLearn {
            openLearn = nil
            #if os(iOS)
            path = NavigationPath()
            path.append(LearnRoute.home)
            path.append(route)
            #else
            showLearn = true
            #endif
            return
        }
        if let target = openTarget {
            openTarget = nil
            open(target.surahId, target.ayah)
            return
        }
        // Page requests resolve to the exact (surah, ayah) that page starts
        // with, so the reader lands on that precise mushaf page.
        if let page = openPageRequest {
            // Keep the request until the structure is loaded (onAppear
            // retries) — consuming early dropped taps on cold tab switches.
            guard let structure else { return }
            openPageRequest = nil
            if let start = structure.pageStarts.first(where: { $0.idx == page }) {
                open(start.surahId, start.ayah)
            }
            return
        }
        guard let request = openRequest else { return }
        openRequest = nil
        open(request, nil)
    }
}
