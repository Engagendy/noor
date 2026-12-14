import Athkar
import ContentDB
import QuranReader
import DesignSystem
import Learn
import PrayerTimes
import QuranAudio
import SwiftUI

/// Home / Today per design 1e — quick-glance posture, max 4 cards.
/// The Daily Hadith card joins when the Sunnah module lands.
struct TodayView: View {
    let database: QuranDatabase
    /// Today's prayer marks (the five-dot row under the hero).
    let logStore: PrayerLogStore
    /// Switches the tab bar to the Quran tab (Continue Reading card).
    let openReader: () -> Void
    /// Opens the reader at an exact mushaf page (khatmah frontier).
    let openPage: (Int) -> Void
    /// Opens the reader at (surah, ayah) to resume listening.
    let openListening: (Int, Int) -> Void

    /// Opens a saved hadith place (Hadith tab, that hadith's sheet).
    var openHadith: (HadithResume) -> Void = { _ in }
    /// Opens a saved matn place (Learn, the matn at that line).
    var openMatn: (MatnResume) -> Void = { _ in }

    private func openListeningNoAutoplay(_ surah: Int) {
        UserDefaults.standard.set(false, forKey: "pending.autoplay")
        openListening(surah, 1)
    }
    /// Switches to the Athkar tab (Daily Dhikr card).
    let openAthkar: () -> Void
    /// Switches to the Prayer tab (next-prayer hero card).
    var openPrayer: () -> Void = {}
    /// Opens the one-search screen (magnifier in the header).
    var openSearch: () -> Void = {}
    /// The memorization tracker; the review card shows only when something
    /// is memorized and at least one page is due.
    var hifz: HifzStore?
    var openHifz: () -> Void = {}
    @State private var athkar: [DhikrCategory] = []
    @State private var hadiths: [HadithItem] = []
    @State private var dailySahih: (hadith: LibraryHadith, collection: HadithCollectionID)?
    @State private var showHadithList = false
    /// The daily Sahih hadith's own sheet. Tapping the card used to open the
    /// whole list, which loses the hadith the card was showing (Android has
    /// always opened the hadith itself).
    @State private var showDailySahih = false
    @State private var dailyHadithDetail: HadithItem?
    @State private var showHijriCalendar = false
    @State private var showSettings = false
    @State private var showAllEvents = false
    @State private var cardPage = 0
    /// Today's "Continue" strip, most recent first. Refreshed when the tab
    /// appears (the saved positions change while other tabs are on screen).
    @State private var resumeItems: [ResumeItem] = []
    @State private var resumeMatns: [Matn] = []
    @Environment(\.scenePhase) private var scenePhase
    private let cardTimer = Timer.publish(every: 12, on: .main, in: .common).autoconnect()

    enum ShareItem: Identifiable {
        case ayah(Verse, Surah)
        case dhikr(Dhikr)
        case event(IslamicEvent)
        case hadith(HadithItem)
        case sahihHadith(LibraryHadith, HadithCollectionID)
        var id: String {
            switch self {
            case .ayah(let verse, _): "a\(verse.id)"
            case .dhikr(let dhikr): "d\(dhikr.id.hashValue)"
            case .event(let event): "e\(event.day)-\(event.month)-\(event.arabic.hashValue)"
            case .hadith(let hadith): "h\(hadith.id)"
            case .sahihHadith(let hadith, let collection): "s\(collection.rawValue)-\(hadith.number)"
            }
        }
    }
    @State private var shareItem: ShareItem?
    @State private var detailEvent: IslamicEvent?
    @State private var showKhatmahGoal = false
    /// Bumped when the plan changes so the card recomputes.
    @State private var khatmahPlanVersion = 0

    @AppStorage("prayer.city") private var cityName = "Makkah"
    @AppStorage("prayer.cityId") private var cityId = 0
    @AppStorage("prayer.useCustom") private var useCustomLocation = false
    @AppStorage("prayer.method") private var methodRaw = CalculationMethodChoice.moonsightingCommittee.rawValue
    @AppStorage("prayer.madhab") private var madhabRaw = MadhabChoice.shafi.rawValue
    @AppStorage("reader.lastSurah") private var lastSurah = 1
    /// The reader's draggable marker; Continue Reading opens there when set.
    @AppStorage(ReadingMarker.defaultsKey) private var markerRaw = ""
    @AppStorage("khatmah.maxPage") private var khatmahMaxPage = 0
    @Environment(\.locale) private var locale
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// iPad (and any regular-width window) gets the dashboard layout; the
    /// phone keeps the single column exactly as it was.
    private var isRegularWidth: Bool { horizontalSizeClass == .regular }
    #else
    private var isRegularWidth: Bool { true }
    #endif

    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }

    /// String(localized:) uses the process language; resolve in the app's.
    private func localizedName(_ resource: LocalizedStringResource) -> String {
        var resource = resource
        resource.locale = locale
        return String(localized: resource)
    }

    /// Where a filling card's content sits: centred inside the phone's
    /// carousel slot (it fills the slot), pinned to the top in the iPad's
    /// columns, where a card is much taller than its text.
    private var fillAlignment: Alignment { isRegularWidth ? .topLeading : .center }

    /// How much of a long text a card shows. The iPad's columns are tall, so
    /// the room goes to the text rather than to white space.
    private func cardLines(_ compact: Int, _ regular: Int) -> Int {
        isRegularWidth ? regular : compact
    }

    /// Clearly visible page dots in app colors.
    private var carouselDots: some View {
        HStack(spacing: 7) {
            ForEach(0..<4, id: \.self) { index in
                Circle()
                    .fill(index == cardPage ? NoorColor.accentPrimary : NoorColor.inkSecondary.opacity(0.3))
                    .frame(width: index == cardPage ? 8 : 6, height: index == cardPage ? 8 : 6)
                    .animation(.easeInOut(duration: 0.25), value: cardPage)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
        .padding(.bottom, 6)

    }

    /// One carousel page: card pinned to the top, page dots below.
    private func carouselPage<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
    }

    /// Whether it is Ramadan (adds the countdown page).
    private func inRamadan(_ now: Date) -> Bool {
        HijriCalendar.dayAndMonth(for: now).month == 9
    }

    private func pageCount(now: Date) -> Int { inRamadan(now) ? 7 : 6 }

    var body: some View {
        PrayerClock { now in
            Group {
                if isRegularWidth {
                    regularLayout(now: now)
                } else {
                    compactLayout(now: now)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(NoorColor.bgPrimary)
        }
        .onAppear { refreshResume() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { refreshResume() } }
        .onChange(of: markerRaw) { _, _ in refreshResume() }
        // A backup was just restored: the saved positions changed.
        .task {
            for await _ in NotificationCenter.default.notifications(named: .noorBackupRestored) {
                refreshResume()
            }
        }
        .task {
            if athkar.isEmpty { athkar = AthkarStore.load() }
            if hadiths.isEmpty { hadiths = HadithStore.load() }
            dailySahih = await HadithLibrary.shared.dailySahih(date: Date())
            // Screenshot/UI-test hook: NOOR_SETTINGS=1 opens Settings.
            if ProcessInfo.processInfo.environment["NOOR_SETTINGS"] == "1" {
                showSettings = true
            }
            // Screenshot/repro hook: simulate tapping the khatmah card.
            if ProcessInfo.processInfo.environment["NOOR_TAP_KHATMAH"] == "1" {
                try? await Task.sleep(for: .seconds(3))
                openPage(KhatmahPlan.frontier())
            }
        }
        .sheet(isPresented: $showAllEvents) {
            AllEventsView(isArabicUI: isArabicUI)
                .environment(\.locale, locale)
                .noorInterfaceDirection()
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showSettings = false }
                        }
                    }
            }
            .environment(\.locale, locale)
            .noorInterfaceDirection()
        }
        .sheet(isPresented: $showHijriCalendar) {
            HijriCalendarView(isArabicUI: isArabicUI)
                .environment(\.locale, locale)
                .noorInterfaceDirection()
        }
        .sheet(isPresented: $showDailySahih) {
            if let daily = dailySahih {
                LibraryHadithDetail(
                    hadiths: [daily.hadith],
                    initialId: daily.hadith.id,
                    collection: daily.collection,
                    bookTitle: isArabicUI
                        ? daily.collection.arabicName : daily.collection.englishName,
                    isArabicUI: isArabicUI,
                    recordsResume: false)
            }
        }
        .sheet(isPresented: $showHadithList) {
            HadithListView(items: hadiths, isArabicUI: isArabicUI)
                .environment(\.locale, locale)
                .noorInterfaceDirection()
        }
        .sheet(item: $dailyHadithDetail) { hadith in
            HadithDetailView(hadith: hadith, isArabicUI: isArabicUI)
                .environment(\.locale, locale)
                .noorInterfaceDirection()
        }
        .sheet(isPresented: $showKhatmahGoal) {
            KhatmahGoalSheet(onChanged: { khatmahPlanVersion += 1 })
                .environment(\.locale, locale)
                .noorInterfaceDirection()
        }
        .sheet(item: $detailEvent) { event in
            EventDetailSheet(event: event, isArabicUI: isArabicUI)
                .environment(\.locale, locale)
                .noorInterfaceDirection()
        }
        .sheet(item: $shareItem) { item in
            switch item {
            case .ayah(let verse, let surah):
                NoorShareSheet(
                    arabicText: verse.text,
                    reference: "\(surah.displayName(arabicUI: isArabicUI)) · \(verse.surahId):\(verse.ayah)",
                    attribution: "نور Noor · Quran text: Tanzil.net",
                    useQuranFont: true,
                    videoOption: AyahVideoComposer.shareOption(
                        surah: verse.surahId, ayah: verse.ayah, arabicUI: isArabicUI))
                    .presentationDetents([.medium, .large])
            case .dhikr(let dhikr):
                NoorShareSheet(
                    arabicText: dhikr.text,
                    reference: isArabicUI ? "حصن المسلم" : "Hisn al-Muslim",
                    attribution: "نور Noor · Hisn al-Muslim",
                    useQuranFont: false)
                    .presentationDetents([.medium, .large])
            case .event(let event):
                NoorShareSheet(
                    arabicText: isArabicUI ? event.arabic : event.english,
                    reference: eventReference(event),
                    attribution: "نور Noor",
                    useQuranFont: false)
                    .presentationDetents([.medium, .large])
            case .sahihHadith(let hadith, let collection):
                NoorShareSheet(
                    arabicText: hadith.arabic,
                    reference: isArabicUI
                        ? "\(collection.arabicName) · \(hadith.number)"
                        : "\(collection.englishName) · \(hadith.number)",
                    attribution: "نور Noor",
                    useQuranFont: false)
                    .presentationDetents([.medium, .large])
            case .hadith(let hadith):
                NoorShareSheet(
                    arabicText: hadith.arabic,
                    reference: isArabicUI
                        ? "\(hadith.collectionArabic) · الحديث \(hadith.number.arabicIndic)"
                        : "\(hadith.collectionEnglish) · Hadith \(hadith.number)",
                    attribution: "نور Noor",
                    useQuranFont: false)
                    .presentationDetents([.medium, .large])
            }
        }
    }

    /// Phone: the important cards stay fixed; the daily extras share one
    /// compact swipeable slot that rotates slowly with page dots.
    ///
    /// The slot takes whatever height is left, and on a day with extra
    /// cards (Friday's Jumuah card, Ramadan) that used to be less than a
    /// card needs — the card was drawn anyway and clipped top and bottom.
    /// So the slot has a floor, and when the column no longer fits the
    /// screen it scrolls; when it does fit, it fills the screen as before.
    private func compactLayout(now: Date) -> some View {
        GeometryReader { geometry in
            ScrollView {
                compactColumn(now: now)
                    .frame(minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// The least height the swipeable daily card is laid out in.
    private static let carouselMinHeight: CGFloat = 250

    private func compactColumn(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(now: now)
            if let day = prayerDay(date: now) {
                nextPrayerHero(day: day, now: now)
                todayPrayerDots(now: now)
            }
            if inRamadan(now) {
                ramadanCard(now: now)
            }
            jumuahCard(now: now)
            continueStrip
            hifzCard
            khatmahCard(now: now)
            TabView(selection: $cardPage) {
                carouselPage { dailyAyahCard(now: now) }.tag(0)
                carouselPage { dailyDhikrCard(now: now) }.tag(1)
                carouselPage { dailyHadithCard(now: now) }.tag(2)
                carouselPage { onThisDayCard(now: now) }.tag(3)
            }
            #if os(iOS)
            .tabViewStyle(.page(indexDisplayMode: .never))
            #endif
            .onReceive(cardTimer) { _ in
                withAnimation(.easeInOut(duration: 0.6)) {
                    cardPage = (cardPage + 1) % 4
                }
            }
            .frame(minHeight: Self.carouselMinHeight, maxHeight: .infinity)
            carouselDots
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    /// iPad / regular width: one dashboard instead of a stretched phone
    /// column. The next-prayer hero is a full-width banner across the top
    /// (it is the one thing read at a glance), and everything the phone
    /// hides behind the swipeable slot is on screen at once in two
    /// columns — so the daily ayah, dhikr, hadith and "on this day" cards
    /// need no carousel here. Same cards, same actions, no paging.
    ///
    /// Column ORDER is left to the layout direction on purpose: a plain
    /// `HStack` puts its first child on the right in Arabic, which is the
    /// correct mirroring (verified in both languages on a 13-inch iPad).
    private func regularLayout(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            header(now: now)
            if let day = prayerDay(date: now) {
                nextPrayerHero(day: day, now: now, large: true)
                todayPrayerDots(now: now)
            }
            // Full width: up to four cards side by side read better than
            // squeezed into the left column.
            continueStrip
            hifzCard
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 16) {
                    if inRamadan(now) {
                        ramadanCard(now: now)
                    }
                    jumuahCard(now: now)
                    khatmahCard(now: now)
                    // The long-text cards are the ones that stretch: they
                    // have text to put in the room, so the column fills
                    // without leaving white inside a short card.
                    dailyHadithCard(now: now)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                VStack(spacing: 16) {
                    // Natural height: one ayah in a 600pt-tall card is a
                    // sea of white, so it takes only what it needs.
                    dailyAyahCard(now: now)
                        .fixedSize(horizontal: false, vertical: true)
                    dailyDhikrCard(now: now)
                    onThisDayCard(now: now)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 12)
        .padding(.bottom, 20)
    }

    /// Time-aware dhikr: morning after Fajr, evening from Dhuhr, sleep
    /// after Isha — keyed to the user's actual prayer times.
    private func dhikrSlot(now: Date) -> (title: LocalizedStringKey, pool: [Dhikr]) {
        let morningEvening = athkar.first { $0.category.contains("الصباح") }?.items ?? []
        let sleep = athkar.first { $0.category == "أذكار النوم" }?.items ?? []
        guard let day = prayerDay(date: now) else { return ("MORNING ATHKAR", morningEvening) }
        let times = Dictionary(uniqueKeysWithValues: day.entries.map { ($0.prayer, $0.time) })
        if let isha = times[.isha], now >= isha { return ("SLEEP ATHKAR", sleep) }
        if let dhuhr = times[.dhuhr], now >= dhuhr { return ("EVENING ATHKAR", morningEvening) }
        if let fajr = times[.fajr], now < fajr { return ("SLEEP ATHKAR", sleep) }
        return ("MORNING ATHKAR", morningEvening)
    }

    private func dailyDhikrCard(now: Date) -> some View {
        let dayOfYear = Calendar.current.ordinality(of: .day, in: .year, for: now) ?? 1
        let slot = dhikrSlot(now: now)
        let pool = slot.pool
        let dhikr = pool.isEmpty ? nil : pool[(dayOfYear &* 31) % pool.count]
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(slot.title)
                    .font(.noorScaled(12, weight: .semibold))
                    .noorTracking(0.8)
                    .foregroundStyle(NoorColor.inkSecondary)
                Spacer()
                if let dhikr {
                    Button {
                        shareItem = .dhikr(dhikr)
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(NoorColor.accentPrimary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Share")
                }
            }
            if let dhikr {
                Text(verbatim: dhikr.text)
                    .font(.noorScaled(isRegularWidth ? 18 : 16))
                    .foregroundStyle(NoorColor.inkPrimary)
                    .lineSpacing(isRegularWidth ? 9 : 6)
                    .lineLimit(cardLines(4, 14))
                    .arabicBlock()
                if dhikr.count > 1 {
                    Text("Repeat \(dhikr.count)×")
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.accentGold)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: fillAlignment)
        .contentShape(Rectangle())
        .onTapGesture(perform: openAthkar)
        .noorCard()
    }

    /// Daily hadith: from a downloaded Sahih when available, else the
    /// bundled Forty collections.
    @ViewBuilder
    private func dailyHadithCard(now: Date) -> some View {
        if let daily = dailySahih {
            Button {
                showDailySahih = true
            } label: {
                VStack(spacing: 10) {
                    HStack {
                        Text("DAILY HADITH")
                            .font(.noorScaled(12, weight: .semibold))
                            .noorTracking(0.8)
                            .foregroundStyle(NoorColor.inkSecondary)
                        Spacer()
                        Text(verbatim: isArabicUI
                             ? daily.collection.arabicName : daily.collection.englishName)
                            .font(NoorFont.caption)
                            .foregroundStyle(NoorColor.accentGold)
                        Button {
                            shareItem = .sahihHadith(daily.hadith, daily.collection)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(NoorColor.accentPrimary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Share")
                    }
                    // iPad: the text sits under its label and the CTA keeps
                    // the bottom, instead of a centred block with white
                    // above and below it in a very tall card.
                    if !isRegularWidth { Spacer(minLength: 0) }
                    Text(verbatim: daily.hadith.arabic)
                        .font(.noorScaled(16))
                        .foregroundStyle(NoorColor.inkPrimary)
                        .lineSpacing(isRegularWidth ? 9 : 7)
                        .lineLimit(cardLines(4, 16))
                        .arabicBlock()
                    Spacer(minLength: 0)
                    Text(isArabicUI ? "اقرأ الحديث كاملًا" : "Read the full hadith")
                        .font(.noorScaled(12.5, weight: .semibold))
                        .foregroundStyle(NoorColor.bgPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(NoorColor.accentPrimary))
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .noorCard()
        } else if let hadith = HadithStore.daily(from: hadiths, date: now) {
            Button { dailyHadithDetail = hadith } label: {
                VStack(spacing: 10) {
                    HStack {
                        Text("DAILY HADITH")
                            .font(.noorScaled(12, weight: .semibold))
                            .noorTracking(0.8)
                            .foregroundStyle(NoorColor.inkSecondary)
                        Spacer()
                        Text(verbatim: isArabicUI ? hadith.collectionArabic : hadith.collectionEnglish)
                            .font(NoorFont.caption)
                            .foregroundStyle(NoorColor.accentGold)
                        Button {
                            shareItem = .hadith(hadith)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(NoorColor.accentPrimary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Share")
                    }
                    if !isRegularWidth { Spacer(minLength: 0) }
                    Text(verbatim: hadith.arabic)
                        .font(.noorScaled(16))
                        .foregroundStyle(NoorColor.inkPrimary)
                        .lineSpacing(isRegularWidth ? 9 : 7)
                        .lineLimit(cardLines(4, 16))
                        .arabicBlock()
                    Spacer(minLength: 0)
                    HStack(spacing: 14) {
                        Text(isArabicUI ? "اقرأ الحديث كاملًا" : "Read the full hadith")
                            .font(.noorScaled(12.5, weight: .semibold))
                            .foregroundStyle(NoorColor.bgPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(NoorColor.accentPrimary))
                        Button {
                            showHadithList = true
                        } label: {
                            Text(isArabicUI ? "كل الأحاديث" : "All hadith")
                                .font(.noorScaled(12.5, weight: .semibold))
                                .foregroundStyle(NoorColor.accentPrimary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Capsule().stroke(NoorColor.accentPrimary, lineWidth: 1))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .noorCard()
        }
    }

    private func eventReference(_ event: IslamicEvent) -> String {
        let month = event.monthName(arabicUI: isArabicUI)
        let date = isArabicUI ? "\(event.day.arabicIndic) \(month)" : "\(event.day) \(month)"
        if let year = event.yearHijri {
            return isArabicUI ? "\(date) · سنة \(year.arabicIndic) هـ"
                              : "\(date) · \(year) AH"
        }
        return date
    }

    /// Next event in the Hijri year when today has none — the card always
    /// has something to show.
    private func upcomingEvent(day: Int, month: Int) -> (event: IslamicEvent, inDays: Int)? {
        let today = month * 30 + day
        return IslamicEvent.all
            .map { event -> (IslamicEvent, Int) in
                let target = event.month * 30 + event.day
                let delta = target >= today ? target - today : target + 360 - today
                return (event, delta)
            }
            .min { $0.1 < $1.1 }
            .map { (event: $0.0, inDays: $0.1) }
    }

    /// "On this day" in Islamic history, matched by the Hijri date; falls
    /// back to the next upcoming event.
    @ViewBuilder
    private func onThisDayCard(now: Date) -> some View {
        let hijri = HijriCalendar.dayAndMonth(for: now)
        let todays = IslamicEvent.events(day: hijri.day, month: hijri.month)
        let upcoming = todays.isEmpty
            ? upcomingEvent(day: hijri.day, month: hijri.month) : nil
        let events = todays.isEmpty ? (upcoming.map { [$0.event] } ?? []) : todays
        if !events.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(upcoming == nil ? "ON THIS DAY" : "COMING UP IN ISLAMIC HISTORY")
                        .font(.noorScaled(12, weight: .semibold))
                        .noorTracking(0.8)
                        .foregroundStyle(NoorColor.inkSecondary)
                    Spacer()
                    Button {
                        shareItem = .event(events[0])
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(NoorColor.accentPrimary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Share")
                }
                if !isRegularWidth { Spacer(minLength: 0) }
                ForEach(Array(events.enumerated()), id: \.offset) { _, event in
                    Button {
                        detailEvent = event
                    } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: isArabicUI ? event.arabic : event.english)
                            .font(.noorScaled(isRegularWidth ? 17 : 15))
                            .foregroundStyle(NoorColor.inkPrimary)
                            .lineSpacing(isRegularWidth ? 7 : 5)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .noorInterfaceDirection()
                        HStack(spacing: 8) {
                            if let year = event.yearHijri {
                                Text(verbatim: isArabicUI ? "سنة \(year.arabicIndic) هـ" : "\(year) AH")
                            }
                            if let upcoming {
                                Text(verbatim: isArabicUI
                                     ? "بعد \(upcoming.inDays.arabicIndic) يومًا تقريبًا"
                                     : "in about \(upcoming.inDays) days")
                            }
                        }
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.accentGold)
                    }
                    .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                HStack(spacing: 14) {
                    Button {
                        detailEvent = events[0]
                    } label: {
                        Text(isArabicUI ? "التفاصيل" : "Details")
                            .font(.noorScaled(12.5, weight: .semibold))
                            .foregroundStyle(NoorColor.bgPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(NoorColor.accentPrimary))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    Button {
                        showAllEvents = true
                    } label: {
                        Text(isArabicUI ? "كل الأحداث" : "All events")
                            .font(.noorScaled(12.5, weight: .semibold))
                            .foregroundStyle(NoorColor.accentPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Capsule().stroke(NoorColor.accentPrimary, lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .noorCard()
        }
    }

    private func header(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            var hijriStyle = Date.FormatStyle(date: .long, calendar: HijriCalendar.calendar())
            let _ = hijriStyle.locale = locale
            var gregStyle = Date.FormatStyle().weekday(.wide).month(.abbreviated).day()
            let _ = gregStyle.locale = locale
            HStack {
                Text("\(HijriCalendar.adjusted(now).formatted(hijriStyle)) · \(now.formatted(gregStyle))")
                    .font(NoorFont.caption)
                    .foregroundStyle(NoorColor.inkSecondary)
                Spacer()
                Button(action: openSearch) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(NoorColor.inkSecondary)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(NoorColor.inkPrimary.opacity(0.06)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("today.search")
                .accessibilityLabel("Search everything")
                Button { showHijriCalendar = true } label: {
                    Image(systemName: "calendar")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(NoorColor.accentPrimary)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(NoorColor.accentPrimary.opacity(0.12)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hijri Calendar")
                Button { showSettings = true } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(NoorColor.inkSecondary)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(NoorColor.inkPrimary.opacity(0.06)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("today.settings")
                .accessibilityLabel("Settings")
            }
            Text("As-salamu alaykum")
                .font(NoorFont.screenTitle)
                .foregroundStyle(NoorColor.inkPrimary)
        }
        .padding(.bottom, 4)
    }

    private func prayerDay(date: Date) -> PrayerDay? {
        PrayerDay.compute(
            location: PrayerLocation.current(),
            method: CalculationMethodChoice(rawValue: methodRaw) ?? .moonsightingCommittee,
            madhab: MadhabChoice(rawValue: madhabRaw) ?? .shafi,
            date: date)
    }

    private func nextPrayerHero(day: PrayerDay, now: Date, large: Bool = false) -> some View {
        // After Isha, roll over to tomorrow's Fajr so the countdown never stalls
        // (mirrors the widget's fallback in NoorWidgets.swift).
        let today = day.next(at: now)
        let next = today ?? prayerDay(date: now.addingTimeInterval(86400))?.entries.first
        let isTomorrow = today == nil && next != nil
        let passed = day.passedCount(at: now)
        return Button(action: openPrayer) {
            nextPrayerHeroContent(next: next, isTomorrow: isTomorrow, passed: passed,
                                  day: day, large: large)
        }
        // .plain: no tint on the content; the whole card is the target
        // (well above the 44pt minimum).
        .buttonStyle(.plain)
        // Text(date, format:) renders in the ENVIRONMENT time zone and
        // ignores the style's own, so the city's zone must be set here —
        // otherwise a city outside the phone's zone shows shifted times.
        .environment(\.timeZone, cityTimeFormat.timeZone)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(next.map {
            "\(localizedName($0.name)) \(isTomorrow ? "tomorrow" : "") \($0.time.formatted(cityTimeFormat))"
        } ?? String(localized: "All prayers done for today"))
        // The column of times is combined away above; read it as the value.
        .accessibilityValue(day.entries.map {
            "\(localizedName($0.name)) \($0.time.formatted(cityTimeFormat.locale(locale)))"
        }.joined(separator: ", "))
        .accessibilityHint("Opens prayer times")
        .accessibilityAddTraits(.isButton)
    }

    /// Quiet five-dot row for today's marked prayers; opens the Prayer tab.
    private func todayPrayerDots(now: Date) -> some View {
        let marks = logStore.log.marks(on: PrayerLog.dayKey(for: now))
        let prayed = marks.filter { $0 == .prayed }.count
        return Button(action: openPrayer) {
            // Labelled: five bare circles on their own read as a page
            // indicator, not as today's prayer log.
            HStack(spacing: 8) {
                Text("Today's prayers")
                    .font(NoorFont.caption)
                    .foregroundStyle(NoorColor.inkSecondary)
                Spacer()
                PrayerDotsRow(marks: marks, size: 10, spacing: 8)
            }
            .padding(.horizontal, 4)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("today.prayerDots")
        .accessibilityLabel(Text("Today's prayers"))
        .accessibilityValue(Text("\(prayed) of 5 prayed"))
        .accessibilityHint("Opens prayer times")
        .accessibilityAddTraits(.isButton)
    }

    private func nextPrayerHeroContent(next: PrayerDay.Entry?, isTomorrow: Bool,
                                       passed: Int, day: PrayerDay,
                                       large: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: next.map { localizedName($0.name).uppercased() } ?? localizedName("Isha").uppercased())
                    .font(.noorScaled(large ? 15 : 13, weight: .semibold))
                    .noorTracking(1.5)
                    .opacity(0.85)
                if isTomorrow {
                    Text(isArabicUI ? "غدًا" : "Tomorrow")
                        .font(.noorScaled(11, weight: .semibold))
                        .opacity(0.75)
                }
                Spacer()
                if let next {
                    Text(next.time, format: cityTimeFormat)
                        .font(.noorScaled(large ? 15 : 13).monospacedDigit())
                        .opacity(0.85)
                }
            }
            if let next {
                Text(next.time, format: .relative(presentation: .numeric))
                    .font(.noorScaled(large ? 46 : 34, weight: .semibold))
            } else {
                Text("All prayers done for today")
                    .font(.noorScaled(large ? 30 : 22, weight: .semibold))
            }
            HStack(spacing: 6) {
                ForEach(0..<5, id: \.self) { index in
                    Capsule()
                        .fill(.white.opacity(index < passed ? 0.9 : 0.35))
                        .frame(height: 3)
                }
            }
            .padding(.top, 12)
            // Each prayer's name with today's time beneath it, so the
            // whole day reads at a glance. The next prayer is emphasised;
            // passed ones are dimmed like their progress bars.
            HStack(alignment: .top, spacing: 2) {
                ForEach(Array(day.entries.enumerated()), id: \.element.id) { index, entry in
                    let isNext = !isTomorrow && entry.prayer == next?.prayer
                    VStack(spacing: 2) {
                        Text(entry.name)
                            .font(.noorScaled(large ? 15 : 13, weight: isNext ? .bold : .medium))
                        Text(entry.time, format: heroColumnTimeFormat)
                            .font(.noorScaled(large ? 19 : 16, weight: .semibold).monospacedDigit())
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    // The next prayer is a white pill with green text; the
                    // others stay white, passed ones dimmed like their bars.
                    .foregroundStyle(isNext ? NoorColor.accentPrimary : .white)
                    .background {
                        if isNext {
                            RoundedRectangle(cornerRadius: 10).fill(.white)
                        }
                    }
                    .opacity(isNext ? 1 : (index < passed ? 0.6 : 0.9))
                }
            }
            .padding(.top, 2)
        }
        .foregroundStyle(.white)
        .padding(large ? 28 : 20)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(NoorColor.accentPrimary)
                .overlay(
                    IslamicLattice(tint: .white.opacity(0.06), tile: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                )
                .shadow(color: NoorColor.accentPrimary.opacity(0.22), radius: 9, y: 6)
        )
        .contentShape(RoundedRectangle(cornerRadius: 18))
    }

    /// Current reading streak in days (0 if the chain broke before today).
    private func streakDays(now: Date) -> Int {
        let defaults = UserDefaults.standard
        let calendar = Calendar.current
        let last = defaults.double(forKey: "streak.lastDay")
        let today = calendar.startOfDay(for: now).timeIntervalSince1970
        let yesterday = calendar.date(byAdding: .day, value: -1,
            to: calendar.startOfDay(for: now))?.timeIntervalSince1970
        guard last == today || last == yesterday else { return 0 }
        return defaults.integer(forKey: "streak.count")
    }

    @ViewBuilder
    private func streakBadge(now: Date) -> some View {
        let streak = streakDays(now: now)
        if streak > 1 {
            HStack(spacing: 3) {
                Image(systemName: "flame.fill")
                    .font(.noorSystemScaled(11))
                    .accessibilityHidden(true)
                Text(verbatim: isArabicUI ? streak.arabicIndic : "\(streak)")
                    .font(.noorScaled(12, weight: .bold).monospacedDigit())
            }
            .foregroundStyle(NoorColor.accentGold)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(NoorColor.accentGold.opacity(0.12)))
            .accessibilityLabel("Reading streak: \(streak) days")
        }
    }

    /// Friday: Surat al-Kahf + salawat reminder (sunnah of the day).
    @ViewBuilder
    private func jumuahCard(now: Date) -> some View {
        if Calendar(identifier: .gregorian).component(.weekday, from: now) == 6 {
            Button {
                openListeningNoAutoplay(18)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.noorSystemScaled(16))
                        .accessibilityHidden(true)
                        .foregroundStyle(NoorColor.accentGold)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: isArabicUI ? "جمعة مباركة" : "Blessed Jumu'ah")
                            .font(.noorScaled(14, weight: .bold))
                            .foregroundStyle(NoorColor.accentGold)
                        Text(verbatim: isArabicUI
                             ? "سورة الكهف وكثرة الصلاة على النبي ﷺ"
                             : "Surat al-Kahf and abundant salawat upon the Prophet ﷺ")
                            .font(.noorScaled(13.5))
                            .foregroundStyle(NoorColor.inkPrimary)
                    }
                    Spacer()
                    Text(isArabicUI ? "اقرأ الكهف" : "Read al-Kahf")
                        .font(.noorScaled(12.5, weight: .semibold))
                        .foregroundStyle(NoorColor.bgPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(NoorColor.accentPrimary))
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(IslamicLattice(tint: NoorColor.accentGold.opacity(0.05), tile: 54)
                .clipShape(RoundedRectangle(cornerRadius: 18)))
            .noorCard()
        }
    }

    /// Ramadan: suhoor/iftar countdown, visible only during the month.
    @ViewBuilder
    private func ramadanCard(now: Date) -> some View {
        let hijri = HijriCalendar.dayAndMonth(for: now).month
        if hijri == 9, let day = prayerDay(date: now) {
            let times = Dictionary(uniqueKeysWithValues: day.entries.map { ($0.prayer, $0.time) })
            if let fajr = times[.fajr], let maghrib = times[.maghrib] {
                let beforeIftar = now < maghrib && now >= fajr
                let target: Date = beforeIftar ? maghrib
                    : (now < fajr ? fajr : Calendar.current.date(byAdding: .day, value: 1, to: fajr) ?? fajr)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(verbatim: isArabicUI ? "رمضان كريم 🌙" : "Ramadan Kareem 🌙")
                            .font(.noorScaled(14, weight: .bold))
                            .foregroundStyle(NoorColor.accentGold)
                        Spacer()
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: beforeIftar
                             ? (isArabicUI ? "الإفطار بعد" : "Iftar in")
                             : (isArabicUI ? "السحور ينتهي بعد" : "Suhoor ends in"))
                            .font(.noorScaled(15, weight: .semibold))
                            .foregroundStyle(NoorColor.inkPrimary)
                        Text(target, style: .timer)
                            .font(.noorScaled(20, weight: .bold).monospacedDigit())
                            .foregroundStyle(NoorColor.accentPrimary)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(IslamicLattice(tint: NoorColor.accentGold.opacity(0.06), tile: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 18)))
                .noorCard()
            }
        }
    }

    /// Khatmah plan: daily portion, behind/ahead, start/change goal.
    @ViewBuilder
    private func khatmahCard(now: Date) -> some View {
        let _ = khatmahPlanVersion
        if let plan = KhatmahPlan.load() {
            let lastRead = KhatmahPlan.lastRead()
            let left = plan.pagesLeftToday(now: now, currentPage: lastRead)
            let behind = plan.pagesBehind(now: now, currentPage: lastRead)
            let target = plan.targetPage(now: now)
            Button { openPage(KhatmahPlan.frontier()) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("KHATMAH PLAN")
                            .font(.noorScaled(12, weight: .semibold))
                            .noorTracking(0.8)
                            .foregroundStyle(NoorColor.inkSecondary)
                        streakBadge(now: now)
                        Spacer()
                        Text(verbatim: {
                            let base = isArabicUI
                                ? "اليوم \(plan.dayNumber(now: now).arabicIndic) من \(plan.goalDays.arabicIndic)"
                                : "Day \(plan.dayNumber(now: now)) of \(plan.goalDays)"
                            let done = KhatmahPlan.completions()
                            guard done > 0 else { return base }
                            return isArabicUI ? "\(base) · ختمة \((done + 1).arabicIndic)"
                                              : "\(base) · khatmah #\(done + 1)"
                        }())
                            .font(NoorFont.caption)
                            .foregroundStyle(NoorColor.accentGold)
                        Button {
                            showKhatmahGoal = true
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 14))
                                .foregroundStyle(NoorColor.inkSecondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Edit plan")
                    }
                    if plan.isFinished(currentPage: lastRead) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(isArabicUI ? "ما شاء الله، أتممت الختمة 🎉" : "Masha'Allah — khatmah complete 🎉")
                                .font(.noorScaled(16, weight: .semibold))
                                .foregroundStyle(NoorColor.accentPrimary)
                            Text(verbatim: isArabicUI
                                 ? "تقبّل الله — هذه ختمتك رقم \((KhatmahPlan.completions() + 1).arabicIndic)"
                                 : "May Allah accept — khatmah #\(KhatmahPlan.completions() + 1)")
                                .font(NoorFont.caption)
                                .foregroundStyle(NoorColor.accentGold)
                            Button {
                                KhatmahPlan.recordCompletion()
                                KhatmahPlan.start(days: plan.goalDays)
                                khatmahPlanVersion += 1
                            } label: {
                                Text(isArabicUI ? "ابدأ ختمة جديدة" : "Start a new khatmah")
                                    .font(.noorScaled(13, weight: .semibold))
                                    .foregroundStyle(NoorColor.bgPrimary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(Capsule().fill(NoorColor.accentPrimary))
                            }
                            .buttonStyle(.plain)
                        }
                    } else if left == 0 {
                        Text(isArabicUI ? "أنجزت وِرد اليوم، تقبّل الله" : "Today's portion done — may Allah accept")
                            .font(.noorScaled(15, weight: .semibold))
                            .foregroundStyle(NoorColor.accentPrimary)
                    } else {
                        Text(verbatim: isArabicUI
                             ? "اقرأ إلى صفحة \(target.arabicIndic) · بقيت \(left.arabicIndic) صفحات اليوم"
                             : "Read to page \(target) · \(left) pages left today")
                            .font(.noorScaled(15, weight: .semibold))
                            .foregroundStyle(NoorColor.inkPrimary)
                        if behind > 0 {
                            Text(verbatim: isArabicUI
                                 ? "متأخر بـ \(behind.arabicIndic) صفحات عن الخطة"
                                 : "\(behind) pages behind schedule")
                                .font(NoorFont.caption)
                                .foregroundStyle(NoorColor.accentGold)
                        }
                    }
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule().fill(NoorColor.inkPrimary.opacity(0.07))
                            Capsule().fill(NoorColor.accentPrimary)
                                .frame(width: geometry.size.width * CGFloat(min(lastRead, 604)) / 604)
                        }
                    }
                    .frame(height: 5)
                    Text(verbatim: isArabicUI
                         ? "تابع من صفحة \(KhatmahPlan.frontier().arabicIndic) ←"
                         : "Continue from page \(KhatmahPlan.frontier()) →")
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.accentPrimary)
                }
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .noorCard()
        } else {
            Button { showKhatmahGoal = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "flag.checkered")
                        .font(.noorSystemScaled(15))
                        .accessibilityHidden(true)
                        .foregroundStyle(NoorColor.accentPrimary)
                    Text("Start a khatmah plan")
                        .font(.noorScaled(15, weight: .semibold))
                        .foregroundStyle(NoorColor.inkPrimary)
                    streakBadge(now: now)
                    Spacer()
                    Image(systemName: "chevron.forward")
                        .font(.noorSystemScaled(13, weight: .semibold))
                        .accessibilityHidden(true)
                        .foregroundStyle(NoorColor.inkSecondary.opacity(0.6))
                }
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .noorCard()
        }
    }

    // MARK: - Hifz review

    /// One small card, only when the user has memorized something and some
    /// page is due. Reads the observed store, never writes.
    @ViewBuilder
    private var hifzCard: some View {
        if let hifz, hifz.hasMemorized {
            let due = hifz.due().count
            if due > 0 {
                resumeCardShell(
                    icon: "checkmark.seal", tint: NoorColor.accentPrimary,
                    title: localizedName("Hifz review: \(due) due"),
                    detail: localizedName("Pages to revisit today"),
                    action: openHifz, identifier: "today.hifzCard")
            }
        }
    }

    // MARK: - Continue strip

    /// Reads every saved position and rebuilds the strip. Cheap (a few
    /// defaults + two small bundled JSON files), and only run from the
    /// appear / foreground / marker handlers above — never from `body`.
    private func refreshResume() {
        let defaults = UserDefaults.standard
        resumeMatns = MatnStore.load()
        let matnIds = Set(resumeMatns.map(\.id))
        let surahCount = (try? database.allSurahs().count) ?? 114
        var surah = defaults.integer(forKey: "audio.lastSurah")
        var ayah = defaults.integer(forKey: "audio.lastAyah")
        if surah < 1 || surah > surahCount { surah = 0; ayah = 0 }
        resumeItems = ResumeStrip.build(
            // Always present, as the old reading card was: a new user still
            // needs the way into the mushaf from Today.
            readingAt: defaults.double(forKey: "reader.lastReadAt"),
            listeningSurah: surah, listeningAyah: ayah,
            listeningAt: defaults.double(forKey: "audio.lastAt"),
            hadith: HadithResume.load(defaults),
            hadithPackReady: { HadithLibrary.isDownloaded($0) },
            matn: MatnResume.load(defaults),
            matnExists: { matnIds.contains($0) })
    }

    private func surahName(_ id: Int) -> String {
        let surah = (try? database.allSurahs().first { $0.id == id }) ?? nil
        return surah?.displayName(arabicUI: isArabicUI) ?? ""
    }

    private func number(_ value: Int) -> String { isArabicUI ? value.arabicIndic : "\(value)" }

    /// The strip: a label, then the cards — a horizontal scroller on the
    /// phone (so a fourth card never squeezes the others), an even row of
    /// equal cards on the iPad. Absent entirely when nothing can be resumed.
    @ViewBuilder
    private var continueStrip: some View {
        if !resumeItems.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Continue")
                    .textCase(.uppercase)
                    .font(.noorScaled(12, weight: .semibold))
                    .noorTracking(0.8)
                    .foregroundStyle(NoorColor.inkSecondary)
                    .accessibilityAddTraits(.isHeader)
                if isRegularWidth {
                    HStack(spacing: 12) {
                        ForEach(resumeItems) { item in
                            resumeCard(item).frame(maxWidth: .infinity)
                        }
                    }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(resumeItems) { item in
                                resumeCard(item)
                                    .frame(width: item.id == "reading" ? 300 : 250)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    // Start at the leading card. Without this the strip opened
                    // at the wrong end in Arabic: the cards load after first
                    // layout and the RTL offset was never re-anchored, so the
                    // first card sat clipped off the right edge.
                    .defaultScrollAnchor(.leading)
                    // Lets the cards run to the screen edge while the column
                    // keeps its own margin at rest.
                    .padding(.horizontal, -20)
                    .contentMargins(.horizontal, 20, for: .scrollContent)
                }
            }
        }
    }

    @ViewBuilder
    private func resumeCard(_ item: ResumeItem) -> some View {
        switch item {
        case .reading:
            let marker = ReadingMarker(raw: markerRaw)
            let page = UserDefaults.standard.integer(forKey: "reader.lastPage")
            resumeCardShell(
                icon: "book", tint: NoorColor.accentGold,
                title: surahName(marker?.surahId ?? lastSurah),
                detail: marker.map { isArabicUI ? "علامة القراءة · صفحة \(number($0.page))"
                                                : "Reading marker · page \($0.page)" }
                    ?? (page > 0 ? (isArabicUI ? "صفحة \(number(page))" : "Page \(page)") : ""),
                action: {
                    // With a marker, open AT its ayah (its page in the Madani
                    // reader) without starting the recitation.
                    if let marker {
                        UserDefaults.standard.set(false, forKey: "pending.autoplay")
                        openListening(marker.surahId, marker.ayah)
                    } else {
                        openReader()
                    }
                },
                identifier: "resume.reading",
                trailing: AnyView(
                    Button {
                        let start = continueReadingStart
                        UserDefaults.standard.set(true, forKey: "pending.autoplay")
                        openListening(start.surah, start.ayah)
                    } label: {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(NoorColor.accentGold)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Listen")))
        case .listening(let surah, let ayah, _):
            resumeCardShell(
                icon: "headphones", tint: NoorColor.accentPrimary,
                title: surahName(surah),
                detail: isArabicUI ? "آية \(number(ayah))" : "Ayah \(ayah)",
                action: {
                    // Opens at the ayah; it does not start playing by itself.
                    UserDefaults.standard.set(false, forKey: "pending.autoplay")
                    openListening(surah, ayah)
                }, identifier: "resume.listening")
        case .hadith(let saved):
            let collection = HadithCollectionID(rawValue: saved.collection)
            resumeCardShell(
                icon: "text.book.closed", tint: NoorColor.accentGold,
                title: isArabicUI ? (collection?.arabicName ?? "") : (collection?.englishName ?? ""),
                detail: isArabicUI
                    ? "الحديث \(Int(saved.number).map(number) ?? saved.number)"
                    : "Hadith \(saved.number)",
                action: { openHadith(saved) }, identifier: "resume.hadith")
        case .matn(let saved):
            let matn = resumeMatns.first { $0.id == saved.id }
            resumeCardShell(
                icon: "text.quote", tint: NoorColor.accentPrimary,
                title: matn?.navigationTitle(arabicUI: isArabicUI) ?? "",
                detail: isArabicUI ? "البيت \(number(saved.line))" : "Line \(saved.line)",
                action: { openMatn(saved) }, identifier: "resume.matn")
        }
    }

    /// One small card: icon, title, one-line position, forward chevron
    /// (`chevron.forward` flips by itself in RTL).
    private func resumeCardShell(icon: String, tint: Color, title: String, detail: String,
                                 action: @escaping () -> Void,
                                 identifier: String = "",
                                 trailing: AnyView? = nil) -> some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: 16))
                        .foregroundStyle(tint)
                        .frame(width: 36, height: 36)
                        .background(RoundedRectangle(cornerRadius: 10).fill(tint.opacity(0.12)))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: title)
                            .font(.noorScaled(14, weight: .semibold))
                            .foregroundStyle(NoorColor.inkPrimary)
                            .lineLimit(1)
                        Text(verbatim: detail)
                            .font(.noorScaled(12))
                            .foregroundStyle(NoorColor.inkSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.noorSystemScaled(12, weight: .semibold))
                        .foregroundStyle(NoorColor.inkSecondary.opacity(0.7))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier)
            if let trailing { trailing.padding(.trailing, 6) }
        }
        .noorCard()
    }

    /// Where the reading card's play button starts reciting: the first ayah
    /// of the page reading stopped on, so listening picks up where the eye
    /// left off. Falls back to the top of the remembered surah.
    private var continueReadingStart: (surah: Int, ayah: Int) {
        // The reading marker is the reader's own "I stopped here".
        if let marker = ReadingMarker(raw: markerRaw) { return (marker.surahId, marker.ayah) }
        let page = UserDefaults.standard.integer(forKey: "reader.lastPage")
        if page > 0,
           let start = SurahReaderViewModel.sharedStructure(database)?
            .pageStarts.first(where: { $0.idx == page }) {
            return (start.surahId, start.ayah)
        }
        return (lastSurah, 1)
    }


    private func dailyAyahCard(now: Date) -> some View {
        let dayOfYear = Calendar.current.ordinality(of: .day, in: .year, for: now) ?? 1
        let year = Calendar.current.component(.year, from: now)
        let total = (try? database.verseCount()) ?? 6236
        let index = (dayOfYear &* 271 &+ year) % max(total, 1)
        let daily = try? database.verse(globalIndex: index)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("DAILY AYAH")
                    .font(.noorScaled(12, weight: .semibold))
                    .noorTracking(0.8)
                    .foregroundStyle(NoorColor.inkSecondary)
                Spacer()
                if let daily {
                    Button {
                        shareItem = .ayah(daily.verse, daily.surah)
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(NoorColor.accentPrimary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Share")
                }
            }
            if let daily {
                Text(verbatim: daily.verse.text)
                    .font(NoorFont.quran(size: isRegularWidth ? 27 : 21))
                    .foregroundStyle(NoorColor.inkPrimary)
                    .lineSpacing(isRegularWidth ? 18 : 12)
                    .arabicBlock()
                Text(verbatim: "\u{200F}\(daily.surah.displayName(arabicUI: isArabicUI)) \(daily.verse.surahId):\(daily.verse.ayah)")
                    .font(NoorFont.caption)
                    .foregroundStyle(NoorColor.inkSecondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: fillAlignment)
        .noorCard()
    }

    private var cityTimeFormat: Date.FormatStyle {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = TimeZone(identifier: PrayerLocation.current().timeZoneIdentifier) ?? .current
        return style
    }

    /// The hero's per-prayer column: city time, AM/PM dropped so five
    /// columns fit a phone (12/24-hour still follows the user's setting).
    private var heroColumnTimeFormat: Date.FormatStyle {
        var style = Date.FormatStyle().hour(.defaultDigits(amPM: .omitted)).minute()
        style.timeZone = cityTimeFormat.timeZone
        return style
    }
}


/// Full story of an Islamic-history event, with its own share button.
struct EventDetailSheet: View {
    let event: IslamicEvent
    let isArabicUI: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var sharing = false

    private var dateLine: String {
        let month = event.monthName(arabicUI: isArabicUI)
        if isArabicUI {
            let year = event.yearHijri.map { " سنة \($0.arabicIndic) هـ" } ?? ""
            return "\(event.day.arabicIndic) \(month)\(year)"
        }
        let year = event.yearHijri.map { ", \($0) AH" } ?? ""
        return "\(event.day) \(month)\(year)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(verbatim: isArabicUI ? event.arabic : event.english)
                        .font(.noorScaled(19, weight: .semibold))
                        .foregroundStyle(NoorColor.inkPrimary)
                        .lineSpacing(6)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 8) {
                        Image(systemName: "calendar")
                            .font(.noorSystemScaled(13))
                            .accessibilityHidden(true)
                        Text(verbatim: dateLine)
                            .font(.noorScaled(14, weight: .semibold))
                    }
                    .foregroundStyle(NoorColor.accentGold)
                    Rectangle()
                        .fill(NoorColor.accentGold.opacity(0.3))
                        .frame(height: 0.7)
                    Text(verbatim: isArabicUI ? event.detailArabic : event.detailEnglish)
                        .font(.noorScaled(16.5))
                        .foregroundStyle(NoorColor.inkPrimary)
                        .lineSpacing(9)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "text.book.closed")
                            .font(.noorSystemScaled(12))
                            .accessibilityHidden(true)
                        Text(verbatim: isArabicUI
                             ? "المصدر: \(event.sourceArabic)"
                             : "Source: \(event.sourceEnglish)")
                            .font(.noorScaled(13))
                            .multilineTextAlignment(.leading)
                    }
                    .foregroundStyle(NoorColor.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                }
                .padding(20)
            }
            .background(NoorColor.bgPrimary)
            .navigationTitle(Text("ON THIS DAY"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        sharing = true
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share")
                }
            }
            .sheet(isPresented: $sharing) {
                NoorShareSheet(
                    arabicText: isArabicUI ? event.arabic : event.english,
                    translation: isArabicUI ? nil : nil,
                    reference: dateLine,
                    attribution: "نور Noor",
                    useQuranFont: false)
                    .noorInterfaceDirection()
                    .presentationDetents([.medium, .large])
            }
        }
    }
}


/// Choose the khatmah duration; shows the resulting daily portion live.
struct KhatmahGoalSheet: View {
    var onChanged: () -> Void
    @State private var days = 30
    @State private var reachedPage = KhatmahPlan.lastRead()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }
    private var pagesPerDay: Int {
        Int((Double(KhatmahPlan.totalPages) / Double(days)).rounded(.up))
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text("Finish the Quran in")
                    .font(.noorScaled(15, weight: .semibold))
                    .foregroundStyle(NoorColor.inkSecondary)
                HStack(spacing: 8) {
                    ForEach([15, 30, 60, 90], id: \.self) { preset in
                        Button {
                            days = preset
                        } label: {
                            Text(verbatim: isArabicUI ? preset.arabicIndic : "\(preset)")
                                .font(.noorScaled(15, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(days == preset ? NoorColor.accentPrimary : NoorColor.bgElevated))
                                .foregroundStyle(days == preset ? NoorColor.bgPrimary : NoorColor.inkPrimary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Stepper(value: $days, in: 3...365) {
                    Text(verbatim: isArabicUI ? "\(days.arabicIndic) يومًا" : "\(days) days")
                        .font(.noorScaled(16, weight: .semibold))
                }
                if KhatmahPlan.load() != nil {
                    Stepper(value: $reachedPage, in: 0...604) {
                        Text(verbatim: isArabicUI
                             ? "وصلت إلى صفحة \(reachedPage.arabicIndic)"
                             : "I reached page \(reachedPage)")
                            .font(.noorScaled(15))
                    }
                    .onChange(of: reachedPage) { _, new in
                        UserDefaults.standard.set(min(new + 1, 604), forKey: "khatmah.page")
                        onChanged()
                    }
                }
                Text(verbatim: isArabicUI
                     ? "وِردك اليومي: نحو \(pagesPerDay.arabicIndic) صفحات"
                     : "Daily portion: about \(pagesPerDay) pages")
                    .font(.noorScaled(14))
                    .foregroundStyle(NoorColor.accentGold)
                Button {
                    KhatmahPlan.start(days: days)
                    onChanged()
                    dismiss()
                } label: {
                    Text("Start plan")
                        .font(.noorScaled(16, weight: .semibold))
                        .foregroundStyle(NoorColor.bgPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(RoundedRectangle(cornerRadius: 14).fill(NoorColor.accentPrimary))
                }
                .buttonStyle(.plain)
                if KhatmahPlan.load() != nil {
                    Button {
                        KhatmahPlan.clear()
                        onChanged()
                        dismiss()
                    } label: {
                        Text("Stop plan")
                            .font(.noorScaled(15))
                            .foregroundStyle(.red.opacity(0.85))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(20)
            .background(NoorColor.bgPrimary)
            .navigationTitle(Text("KHATMAH PLAN"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                if let plan = KhatmahPlan.load() { days = plan.goalDays }
            }
        }
        .presentationDetents([.medium])
    }
}


/// Every curated Islamic-history event, grouped by hijri month.
struct AllEventsView: View {
    let isArabicUI: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var detail: IslamicEvent?

    private var byMonth: [(month: Int, events: [IslamicEvent])] {
        Dictionary(grouping: IslamicEvent.all, by: \.month)
            .map { (month: $0.key, events: $0.value.sorted { $0.day < $1.day }) }
            .sorted { $0.month < $1.month }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(byMonth, id: \.month) { group in
                    Section {
                        ForEach(group.events) { event in
                            Button {
                                detail = event
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text(verbatim: isArabicUI ? event.day.arabicIndic : "\(event.day)")
                                        .font(.noorScaled(14, weight: .bold).monospacedDigit())
                                        .foregroundStyle(NoorColor.accentGold)
                                        .frame(width: 28)
                                    Text(verbatim: isArabicUI ? event.arabic : event.english)
                                        .font(.noorScaled(15))
                                        .foregroundStyle(NoorColor.inkPrimary)
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .listRowBackground(Color.clear)
                        }
                    } header: {
                        Text(verbatim: (1...12).contains(group.month)
                             ? (isArabicUI ? IslamicEvent.hijriMonthsArabic
                                           : IslamicEvent.hijriMonthsEnglish)[group.month - 1]
                             : "")
                            .font(.noorScaled(14, weight: .semibold))
                            .foregroundStyle(NoorColor.accentPrimary)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NoorColor.bgPrimary)
            .navigationTitle(Text("ON THIS DAY"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $detail) { event in
                EventDetailSheet(event: event, isArabicUI: isArabicUI)
                    .environment(\.locale, locale)
                    .noorInterfaceDirection()
            }
        }
    }
}

#Preview("Today EN-LTR (Arabic cards stay RTL)") {
    if let db = try? QuranDatabase() {
        NavigationStack {
            TodayView(database: db, logStore: PrayerLogStore(defaults: UserDefaults(suiteName: "preview.prayerlog")!), openReader: {}, openPage: { _ in },
                      openListening: { _, _ in }, openAthkar: {})
        }
        .environment(\.locale, Locale(identifier: "en"))
        .environment(\.layoutDirection, .leftToRight)
    }
}
