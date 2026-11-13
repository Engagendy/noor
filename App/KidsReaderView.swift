import ContentDB
import DesignSystem
import QuranAudio
import QuranReader
import SwiftUI

/// The kids reader: one surah, ayah by ayah, scaled to the age band, with
/// a single big play/pause control and a clear repetition indicator.
///
/// Deliberately missing (and unreachable): share, video share, bookmark,
/// tafsir, copy, page numbers, juz labels, go-to-page. The ayah actions
/// sheet is never constructed here. The one long press is the PARENT's:
/// it opens the note sheet behind the parent PIN (`KidsParentNoteFlow`).
/// When the parent allows it (`showNotesToChild`), ayat with an open note
/// carry a small dot — nothing else about notes reaches the child.
struct KidsReaderView: View {
    let database: QuranDatabase
    let surahId: Int
    let autoplay: Bool
    let age: Int
    let player: QuranAudioPlayer
    /// Fired after a star is written so the shell refreshes its header.
    let onStarEarned: () -> Void

    @State private var surah: Surah?
    @State private var verses: [Verse] = []
    /// Basmala straight from the DB (surah 1 ayah 1) — never a literal.
    @State private var basmala: String?
    /// Screenshot/UI-test hook: NOOR_KIDS_FLOW=1 / 0 forces the flowing /
    /// ayah-by-ayah layout over the child's stored choice.
    private static let layoutOverride: KidsReaderLayout? =
        ProcessInfo.processInfo.environment["NOOR_KIDS_FLOW"].map { $0 == "1" ? .flow : .ayah }
    @State private var sawLastAyah = false
    @State private var celebrate = false
    @AppStorage("reader.fontSize") private var baseFontSize = 26.0
    /// Listen (straight through) vs memorise (age-band repeats) — the
    /// child's own choice from the shell's Sound sheet.
    /// Per child, read from the active profile (observed via its key).
    @AppStorage(KidsMode.profilesKey) private var profilesRaw = ""
    private var listenMode: Bool {
        _ = profilesRaw
        return KidsMode.isListenMode()
    }
    private var child: KidsProfile {
        _ = profilesRaw
        return KidsMode.activeProfile()
    }
    /// Per child (`KidsProfile.readerLayout`): 10–12 default to flowing
    /// text, the younger bands are always ayah by ayah.
    private var useFlowLayout: Bool {
        guard KidsMode.allowsFlowLayout(age: age) else { return false }
        return (Self.layoutOverride ?? KidsMode.readerLayout(for: child)) == .flow
    }
    /// Written from the picker only (a user action), never from rendering.
    private var flowLayoutBinding: Binding<Bool> {
        Binding(
            get: { useFlowLayout },
            set: { flow in
                KidsMode.updateProfile(id: child.id) { $0.readerLayout = flow ? .flow : .ayah }
            })
    }
    /// Ayat that get the quiet "parent note" dot (empty unless allowed).
    private var markedAyat: Set<Int> {
        let child = child
        return child.showNotesToChild ? child.ayatWithOpenNotes(surahId: surahId) : []
    }
    /// The parent's note sheet target, from a long press on an ayah.
    @State private var noteTarget: KidsNoteTarget?
    @Environment(\.locale) private var locale

    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }
    private var repeatCount: Int {
        _ = profilesRaw
        return KidsMode.repeatCount(age: age, listenMode: listenMode,
                                    override: KidsMode.repeatsOverride())
    }
    private var showsRepeatIndicator: Bool {
        repeatCount > 1
    }
    /// Age-scaled Quran text size, kept inside a sane drawing range.
    private var fontSize: CGFloat {
        min(max(baseFontSize * KidsMode.textScale(age: age), 20), 56)
    }
    private var isThisSurah: Bool { player.current?.surah == surahId }
    private var currentAyah: Int? { isThisSurah ? player.current?.ayah : nil }

    var body: some View {
        VStack(spacing: 0) {
            ayahScroll
            controls
        }
        .background(NoorColor.bgPrimary)
        .navigationTitle(Text(verbatim: isArabicUI
                              ? (surah?.nameArabic ?? "")
                              : (surah?.nameTransliterated ?? "")))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        #endif
        .task {
            load()
            if autoplay, !verses.isEmpty { start() }
        }
        .onDisappear {
            if isThisSurah { player.stop() }
        }
        .onChange(of: player.current) { _, _ in checkCompletion() }
        .overlay {
            if celebrate { celebration }
        }
        .sheet(item: $noteTarget) { target in
            KidsParentNoteFlow(childId: target.childId, surahId: surahId, ayah: target.ayah,
                               needsPin: target.needsPin, onDone: { noteTarget = nil })
                .environment(\.locale, locale)
                .noorInterfaceDirection()
        }
    }

    /// A PIN, when set, is asked once per ten minutes of the app session.
    private func requestNote(ayah: Int) {
        let needsPin = KidsPin.isSet() && !KidsParentUnlock.session.isUnlocked()
        noteTarget = KidsNoteTarget(childId: child.id, ayah: ayah, needsPin: needsPin)
    }

    // MARK: Content

    private var ayahScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if useFlowLayout {
                    flowText
                } else {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if let basmala, surahId != 1 {
                            Text(verbatim: basmala)
                                .font(NoorFont.quran(size: fontSize * 0.9))
                                .foregroundStyle(NoorColor.accentPrimary)
                                .arabicBlock(alignment: .center)
                                .padding(.bottom, 10)
                        }
                        let marked = markedAyat
                        ForEach(verses) { verse in
                            ayahCard(verse, marked: marked.contains(verse.ayah))
                                .id("k\(verse.ayah)")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 18)
                }
            }
            .onChange(of: currentAyah) { _, ayah in
                guard let ayah, !useFlowLayout else { return }
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo("k\(ayah)", anchor: .center)
                }
            }
        }
    }

    /// Flowing layout — offered only to the oldest band (10–12).
    ///
    /// Uses the main reader's known-good per-word RTL flow (`QuranFlowText`)
    /// rather than concatenating `Text` runs: the concatenated form produced
    /// a wrong base writing direction and mangled Arabic (2026-09).
    ///
    /// Per-ayah features use the main reader's flow technique
    /// (`SurahReaderView.tappableFlow`): every word fragment carries its own
    /// ayah, so a long press anywhere on an ayah maps straight to it, and
    /// VoiceOver gets one synthetic element per ayah instead of the words.
    private var flowText: some View {
        let marked = markedAyat
        return VStack(spacing: 14) {
            if let basmala, surahId != 1 {
                Text(verbatim: basmala)
                    .font(NoorFont.quran(size: fontSize * 0.9))
                    .foregroundStyle(NoorColor.accentPrimary)
                    .arabicBlock(alignment: .center)
            }
            QuranFlowText(items: flowItems,
                          fontSize: fontSize,
                          highlightKey: currentAyah.map { surahId * 1000 + $0 },
                          markedKeys: Set(marked.map { surahId * 1000 + $0 }),
                          // The one long press is the parent's note (PIN
                          // first); the ayah actions sheet stays unreachable.
                          onLongPressAyah: { key in requestNote(ayah: key % 1000) })
                .accessibilityElement(children: .contain)
                .accessibilityChildren {
                    VStack(spacing: 0) {
                        ForEach(verses) { verse in
                            flowAyahAccessibility(verse, marked: marked.contains(verse.ayah))
                        }
                    }
                }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 18)
    }

    /// One VoiceOver stop per ayah of the flowing layout, in mushaf order.
    private func flowAyahAccessibility(_ verse: Verse, marked: Bool) -> some View {
        let name = isArabicUI ? (surah?.nameArabic ?? "") : (surah?.nameTransliterated ?? "")
        var text = AttributedString(displayText(verse))
        text.languageIdentifier = "ar"
        return Rectangle()
            .fill(Color.clear)
            .accessibilityElement()
            // The note marker joins the LABEL, so the Quran text stays one
            // untouched value (never concatenated with anything).
            .accessibilityLabel(marked
                                ? Text("\(name), ayah \(verse.ayah)") + Text(verbatim: ", ")
                                    + Text("Parent note")
                                : Text("\(name), ayah \(verse.ayah)"))
            .accessibilityValue(Text(text))
            .accessibilityAddTraits(currentAyah == verse.ayah ? .isSelected : [])
            .accessibilityAction(named: Text("Add a parent note")) { requestNote(ayah: verse.ayah) }
    }

    /// Flow fragments for the whole surah (the basmala line is drawn
    /// separately, so its copy inside ayah 1 is stripped for display).
    private var flowItems: [QuranFlowItem] {
        QuranFlow.items(verses: verses,
                        basmalaToStrip: surahId == 1 ? nil : basmala)
    }

    private func ayahCard(_ verse: Verse, marked: Bool) -> some View {
        let isReciting = currentAyah == verse.ayah
        return VStack(alignment: .leading, spacing: 8) {
            // Same per-word RTL flow as the flowing layout and the main
            // reader — never `Text + Text` concatenation on Quranic text.
            QuranFlowText(items: QuranFlow.items(
                            verses: [verse],
                            basmalaToStrip: surahId == 1 ? nil : basmala),
                          fontSize: fontSize,
                          highlightKey: isReciting ? verse.surahId * 1000 + verse.ayah : nil)
            if isReciting, showsRepeatIndicator {
                repetitionDots
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(isReciting ? NoorColor.stateReciting : Color.clear)
        )
        .overlay(alignment: .topTrailing) {
            if marked {
                Circle()
                    .fill(NoorColor.accentPrimary)
                    .frame(width: 8, height: 8)
                    .padding(8)
                    .accessibilityLabel(Text("Parent note"))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: isReciting)
        // No tap; the long press is the parent's note (PIN first). The
        // ayah actions sheet stays unreachable.
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.6) { requestNote(ayah: verse.ayah) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: displayText(verse)))
        .accessibilityValue(marked ? Text("Parent note") : Text(verbatim: ""))
        .accessibilityAction(named: Text("Add a parent note")) { requestNote(ayah: verse.ayah) }
    }

    /// Which repetition of the current ayah is playing, as dots + words.
    private var repetitionDots: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                ForEach(1...max(repeatCount, 1), id: \.self) { index in
                    Circle()
                        .fill(index <= player.memorizeRepeat
                              ? NoorColor.accentPrimary
                              : NoorColor.accentPrimary.opacity(0.22))
                        .frame(width: 9, height: 9)
                }
            }
            Text("Repetition \(player.memorizeRepeat) of \(repeatCount)")
                .font(NoorFont.caption)
                .foregroundStyle(NoorColor.inkSecondary)
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Repetition \(player.memorizeRepeat) of \(repeatCount)"))
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 10) {
            if KidsMode.allowsFlowLayout(age: age) {
                Picker(selection: flowLayoutBinding) {
                    Text("Ayah by ayah").tag(false)
                    Text("Flowing text").tag(true)
                } label: {
                    Text("Reading mode")
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)
                .accessibilityLabel(Text("Reading mode"))
            }
            Button {
                if isThisSurah {
                    player.togglePlayPause()
                } else {
                    start()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: isThisSurah && player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 22, weight: .bold))
                    (isThisSurah && player.isPlaying ? Text("Pause") : Text("Play"))
                        .font(.system(size: 19, weight: .semibold))
                }
                .foregroundStyle(NoorColor.bgPrimary)
                .padding(.horizontal, 34)
                .frame(minHeight: 60)
                .background(Capsule().fill(NoorColor.accentPrimary))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isThisSurah && player.isPlaying ? Text("Pause") : Text("Play surah"))
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(NoorColor.bgPrimary)
    }

    private var celebration: some View {
        VStack(spacing: 18) {
            StarRow(earned: KidsMode.stars(surahId: surahId), size: 44)
            Text("Well done!")
                .font(NoorFont.screenTitle)
                .foregroundStyle(NoorColor.inkPrimary)
        }
        .padding(36)
        .background(RoundedRectangle(cornerRadius: 26).fill(NoorColor.bgElevated))
        .shadow(color: NoorColor.inkPrimary.opacity(0.12), radius: 24)
        .transition(.scale.combined(with: .opacity))
        .allowsHitTesting(false)
    }

    // MARK: Logic

    private func load() {
        surah = (try? database.allSurahs())?.first { $0.id == surahId }
        verses = (try? database.verses(surahId: surahId)) ?? []
        // At-Tawbah has no basmala; Al-Fatiha's ayah 1 IS the basmala.
        basmala = surahId == 9 ? nil : (try? database.verses(surahId: 1))?.first?.text
    }

    /// The stored ayah-1 text carries the basmala for 111 surahs and this
    /// view draws its own line — strip the leading copy FOR DISPLAY only
    /// (see BasmalaPrefix; the DB is never modified).
    private func displayText(_ verse: Verse) -> String {
        guard verse.ayah == 1, surahId != 1, let basmala else { return verse.text }
        return BasmalaPrefix.strippingLeadingBasmala(from: verse.text, basmala: basmala)
    }

    private func start() {
        guard !verses.isEmpty, let surah else { return }
        sawLastAyah = false
        // Lock screen / Control Center show the ayah being recited. Kids mode
        // never leaves this surah, so its own loaded verses are enough.
        player.ayahText = { ayahSurah, ayah in
            guard ayahSurah == surahId,
                  let verse = verses.first(where: { $0.ayah == ayah }) else { return nil }
            return displayText(verse)
        }
        if repeatCount > 1 {
            // Memorize mode gives us "each ayah N times, in order" for
            // free; it wraps back to ayah 1 at the end, which is one of
            // the two completion signals handled below.
            player.mode = .memorize
            player.play(surah: surahId, ayahCount: verses.count, from: 1,
                        title: surah.nameTransliterated, arabicTitle: surah.nameArabic)
            player.startMemorize(start: 1, end: verses.count, perAyah: repeatCount,
                                 remember: false)
        } else {
            // Listening: each ayah once, gaplessly, stopping at the end of
            // THIS surah (pageOnly bounded by the last ayah) — kids mode
            // never rolls on into the next surah.
            player.mode = .pageOnly
            player.play(surah: surahId, ayahCount: verses.count, from: 1,
                        title: surah.nameTransliterated, arabicTitle: surah.nameArabic,
                        pageEndAyah: verses.count)
        }
    }

    /// A surah played to completion earns one star (three max).
    ///
    /// Two completion signals, one per playback mode: memorize wraps back
    /// to ayah 1 (and sets `current` there before any audio for it loads,
    /// so stopping is silent), while pageOnly simply stops at the last
    /// ayah and clears `current`.
    private func checkCompletion() {
        guard verses.count > 1 else { return }
        if let reference = player.current, reference.surah == surahId,
           reference.ayah == verses.count {
            sawLastAyah = true
            return
        }
        guard sawLastAyah else { return }
        let wrapped = player.current.map { $0.surah == surahId && $0.ayah == 1 } ?? false
        guard wrapped || player.current == nil else { return }
        sawLastAyah = false
        if wrapped { player.stop() }
        KidsMode.awardStar(surahId: surahId)
        onStarEarned()
        withAnimation(.spring(duration: 0.4)) { celebrate = true }
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            withAnimation(.easeOut(duration: 0.4)) { celebrate = false }
        }
    }
}

/// A parent note request from the kids reader.
struct KidsNoteTarget: Identifiable, Hashable {
    let childId: String
    let ayah: Int
    let needsPin: Bool
    var id: Int { ayah }
}

#Preview("Kids reader — EN LTR") {
    if let db = try? QuranDatabase() {
        NavigationStack {
            KidsReaderView(database: db, surahId: 112, autoplay: false, age: 5,
                           player: QuranAudioPlayer(), onStarEarned: {})
        }
        .environment(\.locale, Locale(identifier: "en"))
        .environment(\.layoutDirection, .leftToRight)
    }
}

#Preview("Kids reader — AR RTL") {
    if let db = try? QuranDatabase() {
        NavigationStack {
            KidsReaderView(database: db, surahId: 112, autoplay: false, age: 11,
                           player: QuranAudioPlayer(), onStarEarned: {})
        }
        .environment(\.locale, Locale(identifier: "ar"))
        .environment(\.layoutDirection, .rightToLeft)
    }
}
