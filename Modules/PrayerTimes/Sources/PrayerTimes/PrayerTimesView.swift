import Adhan
import DesignSystem
import AVFoundation
import SwiftUI

/// Prayer Times per design 1f: city line, week strip, vertical timeline with
/// the next prayer enlarged (countdown + notification-sound choice), and the
/// calculation-settings row. Updates minute-level, calmly.
public struct PrayerTimesView: View {
    @AppStorage("prayer.city") private var cityName = "Makkah"
    // Observed so the timeline refreshes when the offline picker writes
    // the cached city fields (PrayerLocation.current() reads them).
    @AppStorage("prayer.cityId") private var cityId = 0
    @AppStorage("prayer.customLabel") private var customLabel = ""
    @AppStorage("prayer.useCustom") private var useCustomLocation = false
    @AppStorage("prayer.method") private var methodRaw = CalculationMethodChoice.moonsightingCommittee.rawValue
    @AppStorage("prayer.madhab") private var madhabRaw = MadhabChoice.shafi.rawValue
    @AppStorage("prayer.sound") private var soundRaw = AdhanSound.adhanMadinah.rawValue

    // Per-prayer notification toggles (design 6.4: inline on the timeline).
    @AppStorage("notif.fajr") private var notifFajr = true
    @AppStorage("notif.dhuhr") private var notifDhuhr = true
    @AppStorage("notif.asr") private var notifAsr = true
    @AppStorage("notif.maghrib") private var notifMaghrib = true
    @AppStorage("notif.isha") private var notifIsha = true
    /// Shorouk alert (end of Fajr) — not an adhan, plain notification sound.
    @AppStorage("notif.sunrise") private var notifSunrise = true

    @State private var dayOffset = 0
    @State private var showSettings = false
    /// Screenshot/UI-test hook: NOOR_SHOW_CITY=1 presents the city picker.
    @State private var showCityPicker =
        ProcessInfo.processInfo.environment["NOOR_SHOW_CITY"] == "1"
    @State private var showNawafil = false
    @State private var showAdhanSounds = false
    /// Screenshot/UI-test hook: NOOR_SHOW_PRAYER_LOG=1 presents the prayer log.
    @State private var showPrayerLog =
        ProcessInfo.processInfo.environment["NOOR_SHOW_PRAYER_LOG"] == "1"
    /// Injected: the same store feeds the Today screen's dot row.
    let logStore: PrayerLogStore
    @AppStorage("prayer.prealert") private var preAlertMinutes = 0
    @AppStorage("prayer.adj.fajr") private var adjFajr = 0
    @AppStorage("prayer.adj.dhuhr") private var adjDhuhr = 0
    @AppStorage("prayer.adj.asr") private var adjAsr = 0
    @AppStorage("prayer.adj.maghrib") private var adjMaghrib = 0
    @AppStorage("prayer.adj.isha") private var adjIsha = 0
    @AppStorage("liveactivity.on") private var liveActivityOn = false
    @State private var locationFetcher = OneShotLocationFetcher()
    @State private var fetchingLocation = false
    @State private var locationFailed = false
    @Environment(\.locale) private var locale
    @Environment(\.layoutDirection) private var appDirection

    /// String(localized:) resolves in the PROCESS language; the app switches
    /// language through the environment locale, so resolve in that instead.
    private func appLocalized(_ resource: LocalizedStringResource) -> String {
        var resource = resource
        resource.locale = locale
        return String(localized: resource)
    }

    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }

    private func notificationBinding(for prayer: Prayer) -> Binding<Bool>? {
        switch prayer {
        case .fajr: $notifFajr
        case .dhuhr: $notifDhuhr
        case .asr: $notifAsr
        case .maghrib: $notifMaghrib
        case .isha: $notifIsha
        case .sunrise: $notifSunrise
        }
    }

    private func bellToggle(for prayer: Prayer) -> some View {
        Group {
            if let binding = notificationBinding(for: prayer) {
                Button {
                    binding.wrappedValue.toggle()
                } label: {
                    Image(systemName: binding.wrappedValue ? "bell" : "bell.slash")
                        .font(.noorSystemScaled(15))
                        .foregroundStyle(binding.wrappedValue ? NoorColor.accentPrimary : NoorColor.inkSecondary.opacity(0.5))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Notification")
                .accessibilityValue(binding.wrappedValue ? Text("On") : Text("Off"))
            }
        }
    }

    public init(logStore: PrayerLogStore) { self.logStore = logStore }

    private var location: PrayerLocation { PrayerLocation.current() }
    private var method: CalculationMethodChoice {
        CalculationMethodChoice(rawValue: methodRaw) ?? .moonsightingCommittee
    }
    private var madhab: MadhabChoice { MadhabChoice(rawValue: madhabRaw) ?? .shafi }

    public var body: some View {
        PrayerClock { now in
            let shownDate = Calendar.current.date(byAdding: .day, value: dayOffset, to: now) ?? now
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    cityLine
                    weekStrip(now: now)
                    if let day = PrayerDay.compute(location: location, method: method, madhab: madhab, date: shownDate) {
                        timeline(day: day, now: now, isToday: dayOffset == 0)
                    }
                    liveActivityRow
                    adhanSoundRow
                    nawafilRow
                    prayerLogRow
                    settingsRow
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
            .background(NoorColor.bgPrimary)
            .navigationTitle(Text("Prayer Times"))
            // Text(date, format:) renders in the ENVIRONMENT time zone and
            // ignores the style's own: show the city's clock, not the phone's.
            .environment(\.timeZone, TimeZone(identifier: location.timeZoneIdentifier) ?? .current)
        }
        .sheet(isPresented: $showCityPicker) {
            NavigationStack { CityPickerView() }
                .environment(\.locale, locale)
                .environment(\.layoutDirection, appDirection)
        }
        .sheet(isPresented: $showSettings) {
            // Presentations don't inherit layout direction — re-apply.
            settingsSheet
                .environment(\.locale, locale)
                .environment(\.layoutDirection, appDirection)
        }
        // Hear the adhan whenever the choice changes, wherever it was made.
        .onChange(of: soundRaw) {
            AdhanPreviewPlayer.shared.play(AdhanSound.stored(soundRaw))
        }
        .onDisappear { AdhanPreviewPlayer.shared.stop() }
        .sheet(isPresented: $showAdhanSounds) {
            AdhanSoundPickerView(soundRaw: $soundRaw)
                .environment(\.locale, locale)
                .environment(\.layoutDirection, appDirection)
        }
        .sheet(isPresented: $showPrayerLog) {
            PrayerLogView(store: logStore)
                .environment(\.locale, locale)
                .environment(\.layoutDirection, appDirection)
        }
        .sheet(isPresented: $showNawafil) {
            NawafilView(isArabicUI: isArabicUI)
                .environment(\.locale, locale)
                .environment(\.layoutDirection, appDirection)
        }
    }

    private var cityLine: some View {
        HStack(spacing: 6) {
            Image(systemName: useCustomLocation ? "location.fill" : "mappin.and.ellipse")
                .font(.noorSystemScaled(12))
                .accessibilityHidden(true)
            Group {
                if useCustomLocation {
                    Text("Near \(location.displayName(arabicUI: isArabicUI))")
                } else {
                    Text(verbatim: location.displayName(arabicUI: isArabicUI))
                }
            }
            .font(NoorFont.caption)
        }
        .foregroundStyle(NoorColor.inkSecondary)
    }

    private func weekStrip(now: Date) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<7, id: \.self) { offset in
                let date = Calendar.current.date(byAdding: .day, value: offset, to: now) ?? now
                let isSelected = offset == dayOffset
                let complete = logStore.log.isComplete(PrayerLog.dayKey(for: date))
                VStack(spacing: 2) {
                    Text(verbatim: date.formatted(.dateTime.weekday(.abbreviated).locale(locale)))
                        .font(.noorScaled(12))
                        // Arabic "abbreviated" weekdays are the full names;
                        // "الخميس" wrapped mid-word in a narrow chip.
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(verbatim: date.formatted(.dateTime.day().locale(locale)))
                        .font(.noorScaled(14, weight: isSelected ? .bold : .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(isSelected ? NoorColor.accentPrimary : Color.clear)
                )
                .foregroundStyle(isSelected ? NoorColor.bgPrimary : NoorColor.inkSecondary)
                // Completion mark (5/5 prayed) overlaid in the chip's bottom
                // padding so the strip's layout is unchanged.
                .overlay(alignment: .bottom) {
                    if complete {
                        Circle()
                            .fill(isSelected ? NoorColor.bgPrimary : NoorColor.accentPrimary)
                            .frame(width: 4, height: 4)
                            .padding(.bottom, 2)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { dayOffset = offset }
                .accessibilityElement(children: .combine)
                .accessibilityValue(complete ? Text("All five prayed") : Text(verbatim: ""))
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
    }

    @ViewBuilder
    private func timeline(day: PrayerDay, now: Date, isToday: Bool) -> some View {
        let next = isToday ? day.next(at: now) : nil
        VStack(spacing: 0) {
            ForEach(day.timelineEntries) { entry in
                if entry.prayer == next?.prayer {
                    nextPrayerCard(entry, now: now)
                        .padding(.vertical, 8)
                } else {
                    let passed = isToday && entry.time <= now
                    let isSunrise = entry.prayer == .sunrise
                    HStack(spacing: 14) {
                        ZStack {
                            if isSunrise {
                                // Shorouk is a boundary, not a prayer: a sun
                                // glyph instead of the timeline dot.
                                Image(systemName: "sunrise")
                                    .font(.system(size: 11))
                                    .foregroundStyle(passed ? NoorColor.accentPrimary
                                                            : NoorColor.inkSecondary.opacity(0.7))
                            } else if passed {
                                Circle().fill(NoorColor.accentPrimary)
                            } else {
                                Circle().strokeBorder(NoorColor.inkSecondary.opacity(0.4), lineWidth: 1.5)
                            }
                        }
                        .frame(width: 10, height: 10)
                        .accessibilityHidden(true)
                        // VoiceOver: "Dhuhr, 12:15" as one stop; the bell
                        // stays its own button after it.
                        Text(entry.name)
                            .font(.noorScaled(isSunrise ? 15 : 16))
                            .foregroundStyle(isSunrise ? NoorColor.inkSecondary : NoorColor.inkPrimary)
                            .accessibilityLabel(Text(entry.name) + Text(verbatim: ", ")
                                                + Text(entry.time, format: timeFormat))
                        Spacer()
                        Text(entry.time, format: timeFormat)
                            .font(.noorScaled(15).monospacedDigit())
                            .foregroundStyle(NoorColor.inkSecondary)
                            .accessibilityHidden(true)
                        if isToday { markControl(for: entry, now: now) }
                        bellToggle(for: entry.prayer)
                    }
                    .padding(.vertical, 13)
                    .padding(.horizontal, 4)
                    .opacity(passed ? 0.6 : 1)
                    .overlay(alignment: .top) {
                        Divider().opacity(0.4)
                    }
                }
            }
        }
    }

    /// Trailing mark on today's fard rows: tap toggles prayed / not marked;
    /// long-press (context menu) and VoiceOver actions offer Prayed, Missed
    /// and Clear. Disabled until the prayer's time has started.
    @ViewBuilder
    private func markControl(for entry: PrayerDay.Entry, now: Date) -> some View {
        if let fard = FardPrayer(entry.prayer) {
            let key = PrayerLog.dayKey(for: now)
            let mark = logStore.log.mark(fard, on: key)
            let started = entry.time <= now
            Button {
                logStore.set(mark == .prayed ? .unmarked : .prayed, for: fard, on: key)
            } label: {
                Group {
                    switch mark {
                    case .prayed:
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(NoorColor.accentPrimary)
                    case .missed:
                        Image(systemName: "minus.circle.fill")
                            .foregroundStyle(NoorColor.accentGold.opacity(0.8))
                    case .unmarked:
                        Image(systemName: "circle")
                            .foregroundStyle(NoorColor.inkSecondary.opacity(0.5))
                    }
                }
                .font(.noorSystemScaled(20))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(!started)
            .opacity(started ? 1 : 0.35)
            .contextMenu {
                if started {
                    Button { logStore.set(.prayed, for: fard, on: key) } label: { Text("Prayed") }
                    Button { logStore.set(.missed, for: fard, on: key) } label: { Text("Missed") }
                    Button { logStore.set(.unmarked, for: fard, on: key) } label: { Text("Clear") }
                }
            }
            .accessibilityIdentifier("prayer.mark.\(fard.rawValue)")
            .accessibilityLabel(Text("Prayer status") + Text(verbatim: ": ") + Text(entry.name))
            .accessibilityValue(Text(mark.title))
            .accessibilityAction(named: Text("Prayed")) {
                if started { logStore.set(.prayed, for: fard, on: key) }
            }
            .accessibilityAction(named: Text("Missed")) {
                if started { logStore.set(.missed, for: fard, on: key) }
            }
            .accessibilityAction(named: Text("Clear")) {
                if started { logStore.set(.unmarked, for: fard, on: key) }
            }
        }
    }

    private func nextPrayerCard(_ entry: PrayerDay.Entry, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle()
                    .fill(NoorColor.accentPrimary)
                    .frame(width: 10, height: 10)
                    .shadow(color: NoorColor.accentPrimary.opacity(0.4), radius: 4)
                    .accessibilityHidden(true)
                // VoiceOver: "Dhuhr, 12:15, next · in 2 hours" as one stop.
                Text(entry.name)
                    .font(.noorScaled(19, weight: .semibold))
                    .foregroundStyle(NoorColor.inkPrimary)
                    .accessibilityLabel(Text(entry.name) + Text(verbatim: ", ")
                                        + Text(entry.time, format: timeFormat) + Text(verbatim: ", ")
                                        + Text("next · \(entry.time, format: .relative(presentation: .numeric))"))
                    .accessibilityAddTraits(.isHeader)
                Text("next · \(entry.time, format: .relative(presentation: .numeric))")
                    .font(.noorScaled(13, weight: .semibold))
                    .foregroundStyle(NoorColor.accentPrimary)
                    .accessibilityHidden(true)
                Spacer()
                Text(entry.time, format: timeFormat)
                    .font(.noorScaled(19, weight: .semibold).monospacedDigit())
                    .foregroundStyle(NoorColor.inkPrimary)
                    .accessibilityHidden(true)
                bellToggle(for: entry.prayer)
            }
            soundChips
        }
        .padding(18)
        .noorCard()
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(NoorColor.accentPrimary.opacity(0.35), lineWidth: 1)
        )
    }

    /// Sound choice is stored now and honored when adhan notifications
    /// land. Tapping a chip also plays a preview so you choose by ear.
    private var soundChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AdhanSound.allCases) { sound in
                    let isOn = soundRaw == sound.rawValue
                    HStack(spacing: 5) {
                        if sound.fileName != nil {
                            Image(systemName: "speaker.wave.2")
                                .font(.noorSystemScaled(10))
                                .accessibilityHidden(true)
                        }
                        Text(sound.displayName)
                    }
                    .font(.noorScaled(12, weight: .semibold))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(
                        Capsule().fill(isOn ? NoorColor.stateReciting : Color.clear)
                    )
                    .overlay(
                        Capsule().stroke(
                            isOn ? NoorColor.accentPrimary.opacity(0.5) : NoorColor.inkSecondary.opacity(0.25),
                            lineWidth: 1)
                    )
                    .foregroundStyle(isOn ? NoorColor.accentPrimary : NoorColor.inkSecondary)
                    .contentShape(Capsule())
                    .onTapGesture {
                        soundRaw = sound.rawValue
                        AdhanPreviewPlayer.shared.play(sound)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
                }
            }
        }
        .onDisappear { AdhanPreviewPlayer.shared.stop() }
    }

    /// Always-visible entry to the adhan sound picker (the inline chips
    /// only exist on the next-prayer card, which vanishes after Isha).
    /// Live Activity: countdown on the lock screen / Dynamic Island.
    /// The activity targets the next prayer; refreshed on each start.
    @ViewBuilder
    private var liveActivityRow: some View {
        #if os(iOS)
        Button {
            NotificationCenter.default.post(name: .noorToggleLiveActivity, object: nil)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: liveActivityOn ? "clock.badge.checkmark" : "clock.badge")
                    .font(.noorSystemScaled(15))
                    .accessibilityHidden(true)
                    .foregroundStyle(liveActivityOn ? NoorColor.accentGold : NoorColor.accentPrimary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Live countdown")
                        .font(.noorScaled(15, weight: .semibold))
                        .foregroundStyle(NoorColor.inkPrimary)
                    Text(liveActivityOn ? "Active — tap to turn off"
                                        : "Live countdown to the next prayer")
                        .font(NoorFont.caption)
                        .foregroundStyle(liveActivityOn ? NoorColor.accentGold : NoorColor.inkSecondary)
                }
                Spacer()
                Toggle("", isOn: .constant(liveActivityOn))
                    .labelsHidden()
                    .allowsHitTesting(false)
                    .tint(NoorColor.accentPrimary)
                    .accessibilityHidden(true)
            }
            .padding(16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(liveActivityOn ? Text("On") : Text("Off"))
        .noorCard()
        #endif
    }

    private var adhanSoundRow: some View {
        Button {
            showAdhanSounds = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "speaker.wave.2")
                    .font(.noorSystemScaled(15))
                    .accessibilityHidden(true)
                    .foregroundStyle(NoorColor.accentPrimary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Adhan sound")
                        .font(.noorScaled(15, weight: .semibold))
                        .foregroundStyle(NoorColor.inkPrimary)
                    Text(AdhanSound.stored(soundRaw).displayName)
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                }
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

    /// Voluntary prayers reference (rawatib, duha, qiyam, witr).
    private var nawafilRow: some View {
        Button {
            showNawafil = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "moon.stars")
                    .font(.noorSystemScaled(15))
                    .accessibilityHidden(true)
                    .foregroundStyle(NoorColor.accentGold)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nawafil")
                        .font(.noorScaled(15, weight: .semibold))
                        .foregroundStyle(NoorColor.inkPrimary)
                    Text("Voluntary prayers and their times")
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                }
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

    /// Prayer log + make-up (qada) counts.
    private var prayerLogRow: some View {
        Button {
            showPrayerLog = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "checklist")
                    .font(.noorSystemScaled(15))
                    .accessibilityHidden(true)
                    .foregroundStyle(NoorColor.accentPrimary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Prayer log")
                        .font(.noorScaled(15, weight: .semibold))
                        .foregroundStyle(NoorColor.inkPrimary)
                    Text("Your prayers and make-up counts")
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                }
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
        .accessibilityIdentifier("prayer.log.open")
    }

    private var settingsRow: some View {
        Button {
            showSettings = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "gearshape")
                    .font(.noorSystemScaled(15))
                    .accessibilityHidden(true)
                    .foregroundStyle(NoorColor.accentPrimary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Prayer settings")
                        .font(.noorScaled(15, weight: .semibold))
                        .foregroundStyle(NoorColor.inkPrimary)
                    Text("\(appLocalized(method.displayName)) · \(appLocalized(madhab.displayName))")
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                }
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
        .overlay(alignment: .top) { Divider().opacity(0.4) }
    }

    private func adjustmentStepper(_ title: LocalizedStringKey,
                                   value: Binding<Int>) -> some View {
        Stepper(value: value, in: -30...30) {
            HStack {
                Text(title)
                Spacer()
                Text(verbatim: value.wrappedValue > 0 ? "+\(value.wrappedValue)" : "\(value.wrappedValue)")
                    .foregroundStyle(value.wrappedValue == 0 ? NoorColor.inkSecondary : NoorColor.accentPrimary)
                    .monospacedDigit()
            }
        }
    }

    private var settingsSheet: some View {
        NavigationStack {
            Form {
                Button {
                    fetchingLocation = true
                    Task {
                        defer { fetchingLocation = false }
                        if let coordinate = await locationFetcher.fetch() {
                            // Named offline from the bundled city database.
                            PrayerLocation.saveCustom(
                                latitude: coordinate.latitude,
                                longitude: coordinate.longitude)
                            useCustomLocation = true
                        } else {
                            locationFailed = true
                        }
                    }
                } label: {
                    HStack {
                        Label(useCustomLocation ? "Using current location" : "Use my current location",
                              systemImage: useCustomLocation ? "location.fill" : "location")
                        if fetchingLocation {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(fetchingLocation)
                Section {
                    Picker(selection: $preAlertMinutes) {
                        Text("Off").tag(0)
                        Text(verbatim: "5").tag(5)
                        Text(verbatim: "10").tag(10)
                        Text(verbatim: "15").tag(15)
                        Text(verbatim: "30").tag(30)
                    } label: {
                        Text("Alert before prayer (minutes)")
                    }
                } footer: {
                    Text("A gentle reminder before each adhan — time for wudu and the walk to the masjid.")
                }

                Section {
                    adjustmentStepper("Fajr", value: $adjFajr)
                    adjustmentStepper("Dhuhr", value: $adjDhuhr)
                    adjustmentStepper("Asr", value: $adjAsr)
                    adjustmentStepper("Maghrib", value: $adjMaghrib)
                    adjustmentStepper("Isha", value: $adjIsha)
                } header: {
                    Text("Manual adjustments (minutes)")
                } footer: {
                    Text("Match your local masjid exactly. Applies everywhere: timeline, widgets, and notifications.")
                }

                NavigationLink {
                    CityPickerView()
                } label: {
                    HStack {
                        Text("City")
                        Spacer()
                        Text(verbatim: PrayerLocation.current(defaults: .standard)
                            .displayName(arabicUI: isArabicUI))
                            .foregroundStyle(.secondary)
                    }
                }
                Picker(selection: $methodRaw) {
                    ForEach(CalculationMethodChoice.allCases) { choice in
                        Text(choice.displayName).tag(choice.rawValue)
                    }
                } label: {
                    Text("Calculation method")
                }
                Picker(selection: $madhabRaw) {
                    ForEach(MadhabChoice.allCases) { choice in
                        Text(choice.displayName).tag(choice.rawValue)
                    }
                } label: {
                    Text("Asr madhab")
                }
            }
            .navigationTitle(Text("Prayer Settings"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showSettings = false }
                }
            }
            .alert(Text("Couldn't get your location"), isPresented: $locationFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Allow location access in Settings, or pick a city manually.")
            }
        }
        // The sheet grew (pre-alerts + manual adjustments): open at medium,
        // pull up to full height.
        .presentationDetents([.medium, .large])
    }

    /// Times shown in the selected location's time zone, not the device's.
    private var timeFormat: Date.FormatStyle {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = TimeZone(identifier: location.timeZoneIdentifier) ?? .current
        return style
    }
}

public enum AdhanSound: String, CaseIterable, Identifiable {
    case adhanMadinah, adhanMelodic, adhanAzeez, adhanMakkah, bell, silent

    /// UserDefaults key holding the chosen adhan.
    public static let defaultsKey = "prayer.sound"

    public var id: String { rawValue }
    public var displayName: LocalizedStringResource {
        switch self {
        case .adhanMadinah: "Adhan (Madinah)"
        case .adhanMelodic: "Adhan (melodic)"
        case .adhanAzeez: "Adhan (Azeez)"
        case .adhanMakkah: "Adhan (Makkah)"
        case .bell: "Bell"
        case .silent: "Silent"
        }
    }

    /// Bundled notification sound file (≤30s, caf); nil = system/none.
    public var fileName: String? {
        switch self {
        case .adhanMadinah: "adhan_madinah.caf"
        case .adhanMelodic: "adhan_melodic.caf"
        case .adhanAzeez: "adhan_azeez.caf"
        case .adhanMakkah: "adhan_makkah.caf"
        case .bell, .silent: nil
        }
    }

    /// Decodes a value read back from UserDefaults, mapping retired cases.
    ///
    /// `adhanMakkahMaghrib` (Masjid al-Haram, Maghrib 2012) was withdrawn:
    /// the recording was wrong. `init(rawValue:)` returns nil for it, so
    /// every read site must come through here — falling back to the default
    /// would silently move the user to a different muadhin, and a scheduled
    /// `UNNotificationSound` naming a file no longer in the bundle plays the
    /// system default or nothing at all. Land them on the OTHER Makkah adhan.
    /// Mirrors Android's `AdhanSound.named` (MAKKAH_MAGHRIB → MAKKAH).
    public static func stored(_ raw: String) -> AdhanSound {
        if let sound = AdhanSound(rawValue: raw) { return sound }
        if raw == "adhanMakkahMaghrib" { return .adhanMakkah }
        return .adhanMadinah
    }

    /// Rewrites a retired stored value in place at launch, so the picker
    /// highlights the right row and the reschedule watcher (which compares
    /// raw strings) sees a value that still exists.
    @discardableResult
    public static func migrateStoredValue(defaults: UserDefaults = .standard) -> Bool {
        guard let raw = defaults.string(forKey: defaultsKey),
              AdhanSound(rawValue: raw) == nil else { return false }
        defaults.set(stored(raw).rawValue, forKey: defaultsKey)
        return true
    }
}

/// Per-prayer notification enablement, stored in UserDefaults
/// ("notif.fajr" … "notif.isha" plus "notif.sunrise", default on).
/// `.sunrise` is the Shorouk alert — it never plays the adhan sound.
public enum PrayerNotificationPrefs {
    public static let keys: [Prayer: String] = [
        .fajr: "notif.fajr", .dhuhr: "notif.dhuhr", .asr: "notif.asr",
        .maghrib: "notif.maghrib", .isha: "notif.isha", .sunrise: "notif.sunrise",
    ]

    public static func isEnabled(_ prayer: Prayer, defaults: UserDefaults = .standard) -> Bool {
        guard let key = keys[prayer] else { return false }
        return defaults.object(forKey: key) == nil ? true : defaults.bool(forKey: key)
    }

    public static func setEnabled(_ enabled: Bool, for prayer: Prayer, defaults: UserDefaults = .standard) {
        guard let key = keys[prayer] else { return }
        defaults.set(enabled, forKey: key)
    }

    public static func enabledPrayers(defaults: UserDefaults = .standard) -> Set<Prayer> {
        Set(keys.keys.filter { isEnabled($0, defaults: defaults) })
    }
}

#Preview {
    NavigationStack { PrayerTimesView(logStore: PrayerLogStore(defaults: UserDefaults(suiteName: "preview.prayerlog")!)) }
}

#Preview("Tahajjud dark") {
    NavigationStack { PrayerTimesView(logStore: PrayerLogStore(defaults: UserDefaults(suiteName: "preview.prayerlog")!)) }
        .preferredColorScheme(.dark)
}


/// Plays a bundled adhan clip when a sound chip is tapped, so the choice
/// can be made by ear. Stops when the screen goes away.
@MainActor
final class AdhanPreviewPlayer {
    static let shared = AdhanPreviewPlayer()
    private var player: AVAudioPlayer?

    func play(_ sound: AdhanSound) {
        stop()
        // Never over a recitation or an athkar recording (see AdhanPreview).
        AdhanPreview.willPlay?()
        guard let file = sound.fileName,
              let url = Bundle.main.url(forResource: (file as NSString).deletingPathExtension,
                                        withExtension: (file as NSString).pathExtension)
        else { return }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        #endif
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
    }

    func stop() {
        player?.stop()
        player = nil
    }
}


/// The app-facing side of the adhan preview, so it takes part in "never two
/// voices": feature modules cannot import one another, so the app points
/// `willPlay` at the recitation and the athkar player, and calls `stop()`
/// when either of those starts.
@MainActor
public enum AdhanPreview {
    /// Called just before a preview clip starts.
    public static var willPlay: (() -> Void)?

    /// Silences a preview that is playing (no-op otherwise).
    public static func stop() { AdhanPreviewPlayer.shared.stop() }
}

/// Adhan sound list: tapping a row selects it AND plays it immediately.
public struct AdhanSoundPickerView: View {
    @Binding var soundRaw: String
    @Environment(\.dismiss) private var dismiss

    public init(soundRaw: Binding<String>) {
        _soundRaw = soundRaw
    }

    public var body: some View {
        NavigationStack {
            List(AdhanSound.allCases) { sound in
                let isOn = soundRaw == sound.rawValue
                Button {
                    soundRaw = sound.rawValue
                    AdhanPreviewPlayer.shared.play(sound)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: sound.fileName != nil ? "play.circle.fill"
                              : sound == .bell ? "bell" : "bell.slash")
                            .font(.noorScaled(22))
                            .foregroundStyle(sound.fileName != nil
                                             ? NoorColor.accentPrimary : NoorColor.inkSecondary)
                        Text(sound.displayName)
                            .font(.noorScaled(16, weight: isOn ? .semibold : .regular))
                            .foregroundStyle(NoorColor.inkPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if isOn {
                            Image(systemName: "checkmark")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(NoorColor.accentPrimary)
                        }
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NoorColor.bgPrimary)
            .safeAreaInset(edge: .top) {
                Text("Tap a sound to hear it")
                    .font(NoorFont.caption)
                    .foregroundStyle(NoorColor.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(NoorColor.bgPrimary)
            }
            .navigationTitle(Text("Adhan sound"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        AdhanPreviewPlayer.shared.stop()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onDisappear { AdhanPreviewPlayer.shared.stop() }
    }
}


extension Notification.Name {
    /// Posted by the Prayer tab; the app layer owns ActivityKit.
    public static let noorToggleLiveActivity = Notification.Name("noorToggleLiveActivity")
}
