import ContentDB
import DesignSystem
import QuranReader
import SwiftUI

/// Pushed onto the Quran tab's stack from the index's "Hifz" pill, Today's
/// review card and `noor://hifz`.
enum HifzRoute: Hashable { case home }

private struct HifzPageTarget: Identifiable, Hashable {
    let page: Int
    var id: Int { page }
}

// MARK: - Hifz screen

/// Header (totals + a 30-segment juz bar), pages due for review, then every
/// surah with its own progress bar. Calm by design: no streaks, no badges.
struct HifzView: View {
    let store: HifzStore
    let database: QuranDatabase
    let surahs: [Surah]
    /// The app's reader open routing, for "Go to ayah" in the similar-ayat sheet.
    var onOpenAyah: ((Int, Int) -> Void)?

    @State private var reviewTarget: HifzPageTarget?
    @State private var surahTarget: Surah?
    @State private var showAllDue = false
    @Environment(\.locale) private var locale

    private static let dueLimit = 10
    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }
    private var state: HifzState { store.state }
    private var geometry: HifzGeometry { store.geometry }

    var body: some View {
        // Computed once per render, from the observed state.
        let due = store.due()
        List {
            Section { header }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            if !state.isEmpty {
                dueSection(due)
            }
            Section {
                ForEach(surahs) { surah in
                    Button { surahTarget = surah } label: { surahRow(surah) }
                        .buttonStyle(.borderless)
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("hifz.surah.\(surah.id)")
                }
            } header: {
                Text("Surahs").foregroundStyle(NoorColor.inkSecondary)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NoorColor.bgPrimary)
        .navigationTitle(Text("Hifz"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .navigationDestination(item: $reviewTarget) { target in
            HifzReviewView(store: store, database: database, surahs: surahs, page: target.page,
                           onOpenAyah: onOpenAyah)
        }
        .sheet(item: $surahTarget) { surah in
            HifzSurahSheet(store: store, surah: surah, isArabicUI: isArabicUI)
                .presentationDetents([.medium, .large])
                .environment(\.locale, locale)
                .noorInterfaceDirection()
        }
        .task {
            // Screenshot/UI-test hook: NOOR_HIFZ=review opens the first due
            // page's review, NOOR_HIFZ=surah:<id> opens that surah's sheet.
            guard let mode = ProcessInfo.processInfo.environment["NOOR_HIFZ"] else { return }
            try? await Task.sleep(for: .milliseconds(700))
            if mode == "review", let first = store.due().first {
                reviewTarget = HifzPageTarget(page: first.page)
            } else if mode.hasPrefix("surah:"), let id = Int(mode.dropFirst(6)) {
                surahTarget = surahs.first { $0.id == id }
            }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            if state.isEmpty {
                Text("Nothing memorized yet")
                    .font(NoorFont.screenTitle)
                    .foregroundStyle(NoorColor.inkPrimary)
                Text("Mark ayat as you learn them: from the long-press menu in the reader, or from a surah below.")
                    .font(NoorFont.caption)
                    .foregroundStyle(NoorColor.inkSecondary)
            } else {
                let count = state.memorizedCount
                Text("\(count)/\(geometry.total)")
                    .font(.noorScaled(34, weight: .bold))
                    .foregroundStyle(NoorColor.inkPrimary)
                    .accessibilityIdentifier("hifz.total")
                    .accessibilityLabel(Text("\(count) of \(geometry.total) ayat memorized"))
                Text("\(state.percent(geometry))% of the Quran")
                    .font(NoorFont.caption)
                    .foregroundStyle(NoorColor.inkSecondary)
            }
            juzBar
        }
        .padding(.vertical, 6)
    }

    /// Thirty thin segments, one per juz, each filled by how much of that
    /// juz is memorized.
    private var juzBar: some View {
        let fractions = state.juzFractions(geometry)
        let started = fractions.filter { $0 > 0 }.count
        return HStack(spacing: 2) {
            ForEach(0..<fractions.count, id: \.self) { index in
                Capsule()
                    .fill(NoorColor.inkPrimary.opacity(0.1))
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in
                            Capsule()
                                .fill(NoorColor.accentPrimary)
                                .frame(width: proxy.size.width * fractions[index])
                        }
                    }
                    .clipShape(Capsule())
            }
        }
        .frame(height: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress by juz")
        .accessibilityValue(Text("\(started) of 30 juz have memorized ayat"))
    }

    // MARK: Due

    @ViewBuilder
    private func dueSection(_ due: [HifzDue]) -> some View {
        Section {
            if due.isEmpty {
                Text("Nothing is due for review today.")
                    .font(NoorFont.caption)
                    .foregroundStyle(NoorColor.inkSecondary)
                    .listRowBackground(Color.clear)
            } else {
                ForEach(showAllDue ? due : Array(due.prefix(Self.dueLimit)), id: \.page) { item in
                    Button { reviewTarget = HifzPageTarget(page: item.page) } label: { dueRow(item) }
                        .buttonStyle(.borderless)
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("hifz.due.\(item.page)")
                }
                if due.count > Self.dueLimit {
                    Button { showAllDue.toggle() } label: {
                        Text(showAllDue ? "Show fewer" : "Show all")
                            .font(.noorScaled(15, weight: .semibold))
                            .foregroundStyle(NoorColor.accentPrimary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .listRowBackground(Color.clear)
                }
            }
        } header: {
            Text("Due for review (\(due.count))").foregroundStyle(NoorColor.inkSecondary)
        }
    }

    private func dueRow(_ item: HifzDue) -> some View {
        let ayat = state.memorizedAyat(onPage: item.page, geometry)
        let name = ayat.first.map { surahName($0.surah) } ?? ""
        let today = store.today
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Page \(item.page)")
                    .font(.noorScaled(16, weight: .semibold))
                    .foregroundStyle(NoorColor.inkPrimary)
                Text(verbatim: name)
                    .font(NoorFont.caption)
                    .foregroundStyle(NoorColor.inkSecondary)
                if let last = item.lastDay {
                    let days = max(0, today - last)
                    if days == 1 {
                        Text("Last reviewed yesterday")
                            .font(NoorFont.caption).foregroundStyle(NoorColor.inkSecondary)
                    } else {
                        Text("Last reviewed \(days) days ago")
                            .font(NoorFont.caption).foregroundStyle(NoorColor.inkSecondary)
                    }
                } else {
                    Text("Not reviewed yet")
                        .font(NoorFont.caption).foregroundStyle(NoorColor.inkSecondary)
                }
            }
            Spacer()
            Image(systemName: "chevron.forward")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(NoorColor.inkSecondary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Surahs

    private func surahName(_ id: Int) -> String {
        surahs.first { $0.id == id }?.displayName(arabicUI: isArabicUI) ?? "\(id)"
    }

    private func surahRow(_ surah: Surah) -> some View {
        let done = state.memorizedCount(surah: surah.id)
        return HStack(spacing: 12) {
            SurahNumberBadge(surah.id)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(verbatim: surah.displayName(arabicUI: isArabicUI))
                        .font(.noorScaled(16, weight: .semibold))
                        .foregroundStyle(NoorColor.inkPrimary)
                    Spacer(minLength: 8)
                    Text("\(done)/\(surah.ayahCount)")
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                }
                HifzBar(fraction: state.fraction(surah: surah.id, geometry))
            }
        }
        .padding(.vertical, 4)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(surah.displayName(arabicUI: isArabicUI)), \(done) of \(surah.ayahCount) ayat memorized"))
        .accessibilityAddTraits(.isButton)
    }
}

/// A thin progress bar.
struct HifzBar: View {
    let fraction: Double

    var body: some View {
        Capsule()
            .fill(NoorColor.inkPrimary.opacity(0.1))
            .frame(height: 6)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(NoorColor.accentPrimary)
                        .frame(width: proxy.size.width * min(max(fraction, 0), 1))
                }
            }
            .clipShape(Capsule())
            .accessibilityHidden(true)
    }
}

// MARK: - One surah

/// Mark the whole surah, clear it, or mark/unmark a range of its ayat.
struct HifzSurahSheet: View {
    let store: HifzStore
    let surah: Surah
    let isArabicUI: Bool

    @State private var from = 1
    @State private var to = 1
    @State private var confirmClear = false
    @Environment(\.dismiss) private var dismiss

    private var done: Int { store.state.memorizedCount(surah: surah.id) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(done) of \(surah.ayahCount) ayat memorized")
                            .font(.noorScaled(15, weight: .semibold))
                            .foregroundStyle(NoorColor.inkPrimary)
                        HifzBar(fraction: store.state.fraction(surah: surah.id, store.geometry))
                    }
                    actionRow("Mark whole surah", icon: "checkmark.circle", id: "hifz.markWhole") {
                        store.mark(surah: surah.id, from: 1, to: surah.ayahCount)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Choose a range")
                            .font(.noorScaled(15, weight: .semibold))
                            .foregroundStyle(NoorColor.inkPrimary)
                        HStack(spacing: 12) {
                            picker("From ayah", selection: $from)
                            picker("To ayah", selection: $to)
                        }
                        HStack(spacing: 10) {
                            smallButton("Mark range", prominent: true) {
                                store.mark(surah: surah.id, from: min(from, to), to: max(from, to))
                            }
                            smallButton("Unmark range", prominent: false) {
                                store.unmark(surah: surah.id, from: min(from, to), to: max(from, to))
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 14).fill(NoorColor.bgElevated))
                    .overlay(RoundedRectangle(cornerRadius: 14)
                        .stroke(NoorColor.inkPrimary.opacity(0.07), lineWidth: 1))
                    if done > 0 {
                        actionRow("Clear this surah", icon: "xmark.circle", gold: true, id: "hifz.clear") {
                            confirmClear = true
                        }
                    }
                }
                .padding(16)
            }
            .background(NoorColor.bgPrimary)
            .navigationTitle(Text(verbatim: surah.displayName(arabicUI: isArabicUI)))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Clear this surah's progress?", isPresented: $confirmClear,
                                titleVisibility: .visible) {
                Button("Clear", role: .destructive) {
                    store.unmark(surah: surah.id, from: 1, to: surah.ayahCount)
                }
            }
        }
        .onAppear {
            from = 1
            to = surah.ayahCount
        }
    }

    private func picker(_ title: LocalizedStringKey, selection: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(NoorFont.caption)
                .foregroundStyle(NoorColor.inkSecondary)
            Picker(title, selection: selection) {
                ForEach(1...surah.ayahCount, id: \.self) { ayah in
                    Text("\(ayah)").tag(ayah)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(minHeight: 44)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(NoorColor.bgPrimary))
            .accessibilityLabel(Text(title))
        }
    }

    private func smallButton(_ title: LocalizedStringKey, prominent: Bool,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.noorScaled(15, weight: .semibold))
                .foregroundStyle(prominent ? NoorColor.bgPrimary : NoorColor.accentPrimary)
                // maxHeight: siblings in a fixed-height row share one height,
                // even when one label wraps to two lines.
                .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 12)
                    .fill(prominent ? NoorColor.accentPrimary : NoorColor.accentPrimary.opacity(0.12)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func actionRow(_ title: LocalizedStringKey, icon: String, gold: Bool = false,
                           id: String = "",
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 19)).frame(width: 30)
                Text(title).font(.noorScaled(17, weight: .semibold))
                Spacer()
            }
            .foregroundStyle(gold ? NoorColor.accentGold : NoorColor.accentPrimary)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(RoundedRectangle(cornerRadius: 14).fill(NoorColor.bgElevated))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .stroke(NoorColor.inkPrimary.opacity(0.07), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

// MARK: - Review / self-test

/// One page's memorized ayat as covered cards. A tap reveals the whole ayah,
/// drawn by the very component the reader's ayah-by-ayah mode uses
/// (`QuranFlowText` over `QuranFlow.items`, same font size setting); while a
/// card is covered no Quran text is in the view tree at all, so nothing can
/// leak through a blur, a large type size or VoiceOver.
struct HifzReviewView: View {
    let store: HifzStore
    let database: QuranDatabase
    let surahs: [Surah]
    let page: Int
    var onOpenAyah: ((Int, Int) -> Void)?

    @State private var verses: [Verse] = []
    @State private var similarTarget: Verse?
    @State private var revealed: Set<String> = []
    @State private var finishing = false
    /// The verified basmala (1:1 from the DB, never typed), for stripping.
    @State private var basmala: String?
    @AppStorage("reader.fontSize") private var quranFontSize = 26.0
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }
    private var fontSize: CGFloat {
        min(max(CGFloat(quranFontSize), NoorMetrics.quranSizeRange.lowerBound), NoorMetrics.quranSizeRange.upperBound)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(verses) { verse in card(verse) }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
        }
        .background(NoorColor.bgPrimary)
        .navigationTitle(Text("Page \(page)"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .safeAreaInset(edge: .bottom, spacing: 0) { controls }
        .task { load() }
        .sheet(item: $similarTarget) { verse in
            SimilarAyatSheet(database: database, surahId: verse.surahId, ayah: verse.ayah,
                             onGoToAyah: onOpenAyah)
                .presentationDetents([.medium, .large])
                .environment(\.locale, locale)
                .noorInterfaceDirection()
        }
    }

    private func load() {
        guard verses.isEmpty,
              let structure = try? database.structure(),
              let all = try? database.verses(page: page, structure: structure) else { return }
        let state = store.state
        basmala = (try? database.verses(surahId: 1))?.first?.text
        verses = all.filter { state.isMemorized(surah: $0.surahId, ayah: $0.ayah) }
        // Screenshot hook: NOOR_HIFZ_REVEAL=<ayah> opens with that ayah revealed.
        if let ayah = ProcessInfo.processInfo.environment["NOOR_HIFZ_REVEAL"].flatMap(Int.init),
           let match = verses.first(where: { $0.ayah == ayah }) { revealed = [match.id] }
    }

    private func surahName(_ id: Int) -> String {
        surahs.first { $0.id == id }?.displayName(arabicUI: isArabicUI) ?? "\(id)"
    }

    @ViewBuilder
    private func card(_ verse: Verse) -> some View {
        let isRevealed = revealed.contains(verse.id)
        VStack(alignment: .trailing, spacing: 4) {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                if isRevealed { revealed.remove(verse.id) } else { revealed.insert(verse.id) }
            }
        } label: {
            if isRevealed {
                // The reader's ayah-by-ayah rendering, unchanged: one flow
                // per ayah, end-of-ayah marker included. Ayah 1 drops its
                // stored leading basmala exactly as the reader does.
                QuranFlowText(items: QuranFlow.items(verses: [verse],
                                                     basmalaToStrip: verse.surahId == 1 ? nil : basmala),
                              fontSize: fontSize)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 10).fill(NoorColor.bgElevated))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .stroke(NoorColor.inkPrimary.opacity(0.07), lineWidth: 1))
                    .contentShape(Rectangle())
            } else {
                cover(verse)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isRevealed ? Text("Ayah \(verse.ayah)")
                                       : Text("Ayah \(verse.ayah), hidden"))
        .accessibilityValue(isRevealed ? Text(verbatim: verse.text) : Text(verbatim: ""))
        .accessibilityHint(isRevealed ? Text("Double-tap to cover") : Text("Double-tap to reveal"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("hifz.card.\(verse.id)")
        // Only on a REVEALED card: a covered one shows nothing about its ayah.
        if isRevealed, let count = SimilarAyat.shared?.count(surah: verse.surahId, ayah: verse.ayah),
           count > 0 {
            Button { similarTarget = verse } label: {
                Label("Similar ayat (\(count))", systemImage: "square.on.square")
                    .font(.noorScaled(14, weight: .semibold))
                    .foregroundStyle(NoorColor.accentPrimary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Shows ayat commonly confused with this one"))
            .accessibilityIdentifier("hifz.similar.\(verse.id)")
        }
        }
    }

    /// Opaque cover: the surah name and ayah number, nothing of the ayah.
    private func cover(_ verse: Verse) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "eye.slash")
                .font(.system(size: 16))
                .foregroundStyle(NoorColor.accentGold)
            Text(verbatim: "\(surahName(verse.surahId)) · \(verse.ayah)")
                .font(.noorScaled(16, weight: .semibold))
                .foregroundStyle(NoorColor.inkPrimary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 84)
        .background(RoundedRectangle(cornerRadius: 10).fill(NoorColor.bgElevated))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .stroke(NoorColor.accentGold.opacity(0.45), lineWidth: 1))
        .contentShape(Rectangle())
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 10) {
            if finishing {
                Text("How did it go?")
                    .font(.noorScaled(15, weight: .semibold))
                    .foregroundStyle(NoorColor.inkPrimary)
                HStack(spacing: 10) {
                    rate("Solid", .solid, prominent: true)
                    rate("Shaky", .shaky, prominent: false)
                    rate("Forgot", .forgot, prominent: false)
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 10) {
                    control("Reveal all", prominent: false) {
                        withAnimation(.easeInOut(duration: 0.2)) { revealed = Set(verses.map(\.id)) }
                    }
                    control("Cover all", prominent: false) {
                        withAnimation(.easeInOut(duration: 0.2)) { revealed = [] }
                    }
                    control("Finish review", prominent: true) { finishing = true }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(NoorColor.bgPrimary.shadow(.drop(color: .black.opacity(0.08), radius: 6, y: -2)))
    }

    private func control(_ title: LocalizedStringKey, prominent: Bool,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.noorScaled(14, weight: .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(prominent ? NoorColor.bgPrimary : NoorColor.accentPrimary)
                // maxHeight: siblings in a fixed-height row share one height,
                // even when one label wraps to two lines.
                .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 12)
                    .fill(prominent ? NoorColor.accentPrimary : NoorColor.accentPrimary.opacity(0.12)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func rate(_ title: LocalizedStringKey, _ rating: HifzRating, prominent: Bool) -> some View {
        control(title, prominent: prominent) {
            store.record(page: page, rating: rating)
            dismiss()
        }
    }
}

// MARK: - Previews

@MainActor private func hifzPreviewStore() -> HifzStore? {
    guard let db = try? QuranDatabase(), let geometry = HifzGeometry(database: db),
          let defaults = UserDefaults(suiteName: "preview.hifz") else { return nil }
    defaults.removeObject(forKey: HifzStore.defaultsKey)
    let store = HifzStore(geometry: geometry, defaults: defaults)
    store.mark(surah: 1, from: 1, to: 7)
    store.mark(surah: 112, from: 1, to: 4)
    store.mark(surah: 2, from: 1, to: 30)
    return store
}

#Preview("Hifz — EN LTR") {
    if let db = try? QuranDatabase(), let surahs = try? db.allSurahs(), let store = hifzPreviewStore() {
        NavigationStack { HifzView(store: store, database: db, surahs: surahs) }
            .environment(\.locale, Locale(identifier: "en"))
            .environment(\.layoutDirection, .leftToRight)
    }
}

#Preview("Hifz — AR RTL") {
    if let db = try? QuranDatabase(), let surahs = try? db.allSurahs(), let store = hifzPreviewStore() {
        NavigationStack { HifzView(store: store, database: db, surahs: surahs) }
            .environment(\.locale, Locale(identifier: "ar"))
            .environment(\.layoutDirection, .rightToLeft)
    }
}

#Preview("Hifz review — AR RTL dark") {
    if let db = try? QuranDatabase(), let surahs = try? db.allSurahs(), let store = hifzPreviewStore() {
        NavigationStack { HifzReviewView(store: store, database: db, surahs: surahs, page: 1) }
            .environment(\.locale, Locale(identifier: "ar"))
            .environment(\.layoutDirection, .rightToLeft)
            .preferredColorScheme(.dark)
    }
}
