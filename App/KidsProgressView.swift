import ContentDB
import DesignSystem
import QuranReader
import SwiftUI

/// The parent's side of listening to a child recite: a progress report
/// per child, notes on individual ayat, and a "Recited to me" log.
///
/// Every screen here is reached only from `KidsParentSettingsView` (behind
/// the gate) — except `KidsParentNoteFlow`, which the kids reader opens on a
/// long press and which asks for the parent PIN first.
///
/// The Quran text shown on these screens comes only from the bundled,
/// checksum-verified database, rendered with the same per-word Amiri Quran
/// flow (`QuranFlowText`) as the kids reader. Notes hold references
/// (surah, ayah) and the parent's own words — never Quranic text.

/// The parent screens are reached from Settings, which has no database
/// handle of its own; one shared read-only connection serves them all.
/// RootView verifies the bundled file's checksum before any of this opens.
enum KidsContent {
    static let database: QuranDatabase? = try? QuranDatabase()
}

// MARK: - Labels

extension KidsNote.Category {
    var label: Text {
        switch self {
        case .memorization: Text("Memorization")
        case .tajweed: Text("Tajweed")
        case .pronunciation: Text("Pronunciation")
        case .fluency: Text("Fluency")
        case .other: Text("Other")
        }
    }
}

extension KidsSession.Verdict {
    var label: Text {
        switch self {
        case .clean: Text("Clean")
        case .needsWork: Text("Needs work")
        }
    }

    var systemImage: String {
        switch self {
        case .clean: "checkmark.circle.fill"
        case .needsWork: "arrow.uturn.backward.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .clean: NoorColor.accentPrimary
        case .needsWork: NoorColor.accentGold
        }
    }
}

private func kidsNumber(_ value: Int, arabic: Bool) -> String {
    arabic ? value.arabicIndic : String(value)
}

private func kidsDate(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(seconds)) }

private let kidsDateStyle = Date.FormatStyle.dateTime.day().month(.abbreviated).year()

// MARK: - Progress report

struct KidsProgressView: View {
    let childId: String

    enum Pane: Hashable { case progress, notes }

    @State private var pane: Pane = .progress
    @State private var surahs: [Int: Surah] = [:]
    @AppStorage(KidsMode.profilesKey) private var profilesRaw = ""
    @Environment(\.locale) private var locale

    private var child: KidsProfile? {
        _ = profilesRaw
        return KidsMode.roster().profile(id: childId)
    }
    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }

    var body: some View {
        List {
            if let child {
                Section {
                    Picker(selection: $pane) {
                        Text("Progress").tag(Pane.progress)
                        Text("Notes").tag(Pane.notes)
                    } label: {
                        Text("Show")
                    }
                    .pickerStyle(.segmented)
                    .frame(minHeight: NoorMetrics.minTapTarget)
                    .listRowBackground(Color.clear)
                }
                switch pane {
                case .progress: progressContent(child)
                case .notes: KidsNotesPane(child: child, surahs: surahs, isArabicUI: isArabicUI)
                }
            } else {
                Text("This child is no longer on this device.")
                    .foregroundStyle(NoorColor.inkSecondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(NoorColor.bgPrimary)
        .navigationTitle(Text(verbatim: child?.name ?? ""))
        .task {
            guard surahs.isEmpty else { return }
            let all = (try? KidsContent.database?.allSurahs()) ?? []
            surahs = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        }
    }

    @ViewBuilder
    private func progressContent(_ child: KidsProfile) -> some View {
        let summary = child.progressSummary
        Section {
            KidsProgressHeader(summary: summary, isArabicUI: isArabicUI)
        }
        surahSection(Text("Memorized"), ids: summary.memorized, child: child)
        surahSection(Text("In progress"), ids: summary.inProgress, child: child)
        surahSection(Text("Not started"), ids: summary.notStarted, child: child)
    }

    @ViewBuilder
    private func surahSection(_ title: Text, ids: [Int], child: KidsProfile) -> some View {
        if !ids.isEmpty {
            Section {
                ForEach(ids, id: \.self) { surahId in
                    NavigationLink {
                        KidsSurahReviewView(childId: childId, surahId: surahId)
                    } label: {
                        KidsProgressSurahRow(surahId: surahId, surah: surahs[surahId],
                                             child: child, isArabicUI: isArabicUI)
                    }
                }
            } header: {
                title
            }
        }
    }
}

/// Three counts, the open notes and the last time the child recited to you.
struct KidsProgressHeader: View {
    let summary: KidsProgressSummary
    let isArabicUI: Bool

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                tile(Text("Memorized"), summary.memorized.count, tint: NoorColor.accentPrimary)
                tile(Text("In progress"), summary.inProgress.count, tint: NoorColor.accentGold)
                tile(Text("Not started"), summary.notStarted.count, tint: NoorColor.inkSecondary)
            }
            HStack(spacing: 16) {
                HStack(spacing: 6) {
                    Image(systemName: "note.text")
                        .foregroundStyle(NoorColor.accentPrimary)
                    Text("Open notes: \(kidsNumber(summary.openNotes, arabic: isArabicUI))")
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Open notes"))
                .accessibilityValue(Text(verbatim: String(summary.openNotes)))
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Image(systemName: "ear")
                        .foregroundStyle(NoorColor.accentPrimary)
                    if let last = summary.lastRecited {
                        Text("Last recited \(Text(kidsDate(last), format: kidsDateStyle))")
                    } else {
                        Text("Not recited to you yet")
                    }
                }
                .accessibilityElement(children: .combine)
            }
            .font(NoorFont.caption)
            .foregroundStyle(NoorColor.inkSecondary)
        }
        .padding(.vertical, 6)
    }

    private func tile(_ title: Text, _ count: Int, tint: Color) -> some View {
        VStack(spacing: 4) {
            Text(verbatim: kidsNumber(count, arabic: isArabicUI))
                .font(.noorScaled(26, weight: .semibold).monospacedDigit())
                .foregroundStyle(tint)
            title
                .font(NoorFont.caption)
                .foregroundStyle(NoorColor.inkSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 64)
        .background(RoundedRectangle(cornerRadius: 14).fill(NoorColor.bgPrimary))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Text(verbatim: String(count)))
    }
}

/// Name, stars, last practice, last verdict and an open-notes badge.
struct KidsProgressSurahRow: View {
    let surahId: Int
    let surah: Surah?
    let child: KidsProfile
    let isArabicUI: Bool

    var body: some View {
        let stars = child.stars(surahId: surahId)
        let open = child.openNoteCount(surahId: surahId)
        let last = child.lastSession(surahId: surahId)
        let practiced = child.lastPracticed(surahId: surahId)
        HStack(spacing: 12) {
            SurahNumberBadge(surahId)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(verbatim: surah?.nameArabic ?? "")
                        .font(NoorFont.quran(size: 22))
                        .foregroundStyle(NoorColor.inkPrimary)
                        .lineLimit(1)
                    if !isArabicUI, let surah {
                        Text(verbatim: surah.nameTransliterated)
                            .font(.noorScaled(15, weight: .semibold))
                            .foregroundStyle(NoorColor.inkSecondary)
                            .lineLimit(1)
                    }
                }
                HStack(spacing: 8) {
                    StarRow(earned: stars, size: 13)
                    if let practiced {
                        Text(kidsDate(practiced), format: kidsDateStyle)
                    }
                    if let last {
                        Image(systemName: last.verdict.systemImage)
                            .foregroundStyle(last.verdict.tint)
                        last.verdict.label
                    }
                }
                .font(NoorFont.caption)
                .foregroundStyle(NoorColor.inkSecondary)
            }
            Spacer(minLength: 0)
            if open > 0 {
                Text(verbatim: kidsNumber(open, arabic: isArabicUI))
                    .font(.noorScaled(13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(NoorColor.bgPrimary)
                    .padding(.horizontal, 8)
                    .frame(minWidth: 24, minHeight: 24)
                    .background(Capsule().fill(NoorColor.accentGold))
            }
        }
        .frame(minHeight: NoorMetrics.minTapTarget)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: isArabicUI
                                 ? (surah?.nameArabic ?? "")
                                 : (surah?.nameTransliterated ?? "")))
        .accessibilityValue(accessibilitySummary(stars: stars, open: open, last: last,
                                                 practiced: practiced))
    }

    private func accessibilitySummary(stars: Int, open: Int, last: KidsSession?,
                                      practiced: Int?) -> Text {
        var parts: [Text] = [Text("\(stars) of \(KidsMode.maxStars) stars")]
        if let practiced {
            parts.append(Text("Last practiced \(Text(kidsDate(practiced), format: kidsDateStyle))"))
        }
        if let last { parts.append(last.verdict.label) }
        if open > 0 { parts.append(Text("Open notes: \(open)")) }
        return parts.dropFirst().reduce(parts[0]) { $0 + Text(verbatim: ", ") + $1 }
    }
}

// MARK: - Notes pane

/// Every note for one child, grouped by surah, filtered by category.
struct KidsNotesPane: View {
    let child: KidsProfile
    let surahs: [Int: Surah]
    let isArabicUI: Bool

    @State private var filter: KidsNote.Category?
    @State private var showResolved = false

    private var groups: [(surah: Int, notes: [KidsNote])] {
        let shown = child.notes.filter { note in
            (showResolved || note.isOpen) && (filter == nil || note.category == filter)
        }
        let bySurah = Dictionary(grouping: shown, by: \.surah)
        return bySurah.keys.sorted().map { surah in
            (surah, bySurah[surah, default: []].sorted { ($0.ayah, $0.createdAt) < ($1.ayah, $1.createdAt) })
        }
    }

    var body: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(Text("All"), selected: filter == nil) { filter = nil }
                    ForEach(KidsNote.Category.allCases, id: \.self) { category in
                        chip(category.label, selected: filter == category) { filter = category }
                    }
                }
                .padding(.vertical, 4)
            }
            Toggle(isOn: $showResolved) { Text("Show resolved") }
                .frame(minHeight: NoorMetrics.minTapTarget)
        }
        let groups = groups
        if groups.isEmpty {
            Section {
                (showResolved ? Text("No notes yet") : Text("No open notes"))
                    .foregroundStyle(NoorColor.inkSecondary)
                Text("Open a surah from Progress and tap an ayah to leave a note.")
                    .font(NoorFont.caption)
                    .foregroundStyle(NoorColor.inkSecondary)
            }
        }
        ForEach(groups, id: \.surah) { group in
            Section {
                ForEach(group.notes) { note in
                    NavigationLink {
                        KidsSurahReviewView(childId: child.id, surahId: note.surah,
                                            focusAyah: note.ayah)
                    } label: {
                        KidsNoteSummary(note: note, isArabicUI: isArabicUI, showsAyah: true)
                    }
                }
            } header: {
                surahTitle(group.surah)
            }
        }
    }

    private func surahTitle(_ id: Int) -> Text {
        guard let surah = surahs[id] else { return Text(verbatim: kidsNumber(id, arabic: isArabicUI)) }
        return Text(verbatim: isArabicUI ? surah.nameArabic : surah.nameTransliterated)
    }

    private func chip(_ title: Text, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            title
                .font(.noorScaled(14, weight: .semibold))
                .foregroundStyle(selected ? NoorColor.bgPrimary : NoorColor.accentPrimary)
                .padding(.horizontal, 14)
                .frame(minHeight: NoorMetrics.minTapTarget)
                .background(Capsule().fill(selected ? NoorColor.accentPrimary
                                                    : NoorColor.accentPrimary.opacity(0.12)))
                .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Category chip, optional text and date — shared by the notes pane and
/// the surah review.
struct KidsNoteSummary: View {
    let note: KidsNote
    let isArabicUI: Bool
    var showsAyah = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                note.category.label
                    .font(.noorScaled(12, weight: .semibold))
                    .foregroundStyle(note.isOpen ? NoorColor.accentPrimary : NoorColor.inkSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill((note.isOpen ? NoorColor.accentPrimary
                                                            : NoorColor.inkSecondary).opacity(0.12)))
                if showsAyah {
                    Text("Ayah \(kidsNumber(note.ayah, arabic: isArabicUI))")
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                }
                if !note.isOpen {
                    Text("Resolved")
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                }
            }
            if !note.text.isEmpty {
                Text(verbatim: note.text)
                    .font(NoorFont.body)
                    .foregroundStyle(note.isOpen ? NoorColor.inkPrimary : NoorColor.inkSecondary)
                    .strikethrough(!note.isOpen, color: NoorColor.inkSecondary)
            }
            Text(kidsDate(note.resolvedAt ?? note.createdAt), format: kidsDateStyle)
                .font(NoorFont.caption)
                .foregroundStyle(NoorColor.inkSecondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Surah review

/// The ayat of one surah with the child's notes under each, a "Recited to
/// me" log and the last few sessions.
struct KidsSurahReviewView: View {
    let childId: String
    let surahId: Int
    var focusAyah: Int? = nil

    /// A sheet target: which ayah a new note is for.
    struct NoteTarget: Identifiable, Hashable {
        let ayah: Int
        var id: Int { ayah }
    }

    @State private var surah: Surah?
    @State private var verses: [Verse] = []
    /// Basmala straight from the DB (surah 1 ayah 1) — never a literal.
    @State private var basmala: String?
    @State private var noteTarget: NoteTarget?
    @State private var askVerdict = false
    @AppStorage("reader.fontSize") private var baseFontSize = 26.0
    @AppStorage(KidsMode.profilesKey) private var profilesRaw = ""
    @Environment(\.locale) private var locale

    private var child: KidsProfile? {
        _ = profilesRaw
        return KidsMode.roster().profile(id: childId)
    }
    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }
    private var fontSize: CGFloat { min(max(baseFontSize, 20), 34) }

    var body: some View {
        let child = child
        ScrollViewReader { proxy in
            List {
                if let basmala, surahId != 1 {
                    Text(verbatim: basmala)
                        .font(NoorFont.quran(size: fontSize * 0.9))
                        .foregroundStyle(NoorColor.accentPrimary)
                        .arabicBlock(alignment: .center)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
                ForEach(verses) { verse in
                    ayahRow(verse, openCount: child?.notes(surahId: surahId, ayah: verse.ayah)
                        .filter(\.isOpen).count ?? 0)
                        .id(verse.ayah)
                    ForEach(child?.notes(surahId: surahId, ayah: verse.ayah) ?? []) { note in
                        noteRow(note)
                    }
                }
                if let child {
                    sessionsSection(child)
                }
            }
            .scrollContentBackground(.hidden)
            .background(NoorColor.bgPrimary)
            .task {
                guard verses.isEmpty else { return }
                load()
                if let focusAyah {
                    try? await Task.sleep(for: .milliseconds(250))
                    withAnimation { proxy.scrollTo(focusAyah, anchor: .top) }
                }
            }
        }
        .navigationTitle(Text(verbatim: isArabicUI
                              ? (surah?.nameArabic ?? "")
                              : (surah?.nameTransliterated ?? "")))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { askVerdict = true } label: { Text("Recited to me") }
                    .accessibilityHint(Text("Logs a recitation of this surah"))
            }
        }
        .confirmationDialog(Text("How did it go?"), isPresented: $askVerdict,
                            titleVisibility: .visible) {
            ForEach(KidsSession.Verdict.allCases, id: \.self) { verdict in
                Button { log(verdict) } label: { verdict.label }
            }
            Button(role: .cancel) {} label: { Text("Cancel") }
        }
        .sheet(item: $noteTarget) { target in
            KidsNoteSheet(childId: childId, surahId: surahId, ayah: target.ayah,
                          onDone: { noteTarget = nil })
                .environment(\.locale, locale)
                .noorInterfaceDirection()
        }
    }

    private func ayahRow(_ verse: Verse, openCount: Int) -> some View {
        Button {
            noteTarget = NoteTarget(ayah: verse.ayah)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("Ayah \(kidsNumber(verse.ayah, arabic: isArabicUI))")
                        .font(.noorScaled(13, weight: .semibold))
                        .foregroundStyle(NoorColor.accentGold)
                    Spacer(minLength: 0)
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(NoorColor.accentPrimary)
                }
                // Same per-word RTL flow as the kids reader — never
                // `Text + Text` concatenation on Quranic text.
                QuranFlowText(items: QuranFlow.items(
                                verses: [verse],
                                basmalaToStrip: surahId == 1 ? nil : basmala),
                              fontSize: fontSize)
            }
            .padding(.vertical, 6)
            .frame(minHeight: NoorMetrics.minTapTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Ayah \(verse.ayah)"))
        .accessibilityValue(openCount > 0
                            ? Text(verbatim: displayText(verse)) + Text(verbatim: ", ")
                                + Text("Open notes: \(openCount)")
                            : Text(verbatim: displayText(verse)))
        .accessibilityHint(Text("Adds a note"))
        .accessibilityAddTraits(.isButton)
    }

    private func noteRow(_ note: KidsNote) -> some View {
        HStack(alignment: .top, spacing: 10) {
            KidsNoteSummary(note: note, isArabicUI: isArabicUI)
            Spacer(minLength: 0)
            Button {
                KidsMode.updateProfile(id: childId) { $0.setNoteResolved(id: note.id, note.isOpen) }
            } label: {
                Image(systemName: note.isOpen ? "circle" : "checkmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(note.isOpen ? NoorColor.inkSecondary : NoorColor.accentPrimary)
                    .frame(width: NoorMetrics.minTapTarget, height: NoorMetrics.minTapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(note.isOpen ? Text("Mark as resolved") : Text("Mark as open"))
        }
        .padding(.leading, 12)
        .listRowBackground(NoorColor.accentPrimary.opacity(0.05))
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { delete(note) } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .contextMenu {
            Button(role: .destructive) { delete(note) } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func delete(_ note: KidsNote) {
        KidsMode.updateProfile(id: childId) { $0.deleteNote(id: note.id) }
    }

    @ViewBuilder
    private func sessionsSection(_ child: KidsProfile) -> some View {
        let recent = Array(child.sessions(surahId: surahId).prefix(5))
        Section {
            if recent.isEmpty {
                Text("When your child recites this surah to you, tap Recited to me to keep a record.")
                    .font(NoorFont.caption)
                    .foregroundStyle(NoorColor.inkSecondary)
            }
            ForEach(recent) { session in
                HStack(spacing: 10) {
                    Image(systemName: session.verdict.systemImage)
                        .foregroundStyle(session.verdict.tint)
                    session.verdict.label
                        .foregroundStyle(NoorColor.inkPrimary)
                    Spacer(minLength: 0)
                    Text(kidsDate(session.date), format: kidsDateStyle)
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                }
                .frame(minHeight: NoorMetrics.minTapTarget)
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("Recent sessions")
        }
    }

    private func log(_ verdict: KidsSession.Verdict) {
        KidsMode.updateProfile(id: childId) { $0.logSession(surah: surahId, verdict: verdict) }
    }

    private func load() {
        guard let database = KidsContent.database else { return }
        surah = (try? database.allSurahs())?.first { $0.id == surahId }
        verses = (try? database.verses(surahId: surahId)) ?? []
        // At-Tawbah has no basmala; Al-Fatiha's ayah 1 IS the basmala.
        basmala = surahId == 9 ? nil : (try? database.verses(surahId: 1))?.first?.text
    }

    /// Display-only basmala strip, as in the kids reader (the DB is never
    /// modified).
    private func displayText(_ verse: Verse) -> String {
        guard verse.ayah == 1, surahId != 1, let basmala else { return verse.text }
        return BasmalaPrefix.strippingLeadingBasmala(from: verse.text, basmala: basmala)
    }
}

// MARK: - Add a note

/// Category chips, an optional line of text, Save — or the one-tap
/// "Needs work", which saves the chosen category with no text.
struct KidsNoteSheet: View {
    let childId: String
    let surahId: Int
    let ayah: Int
    let onDone: () -> Void

    @State private var category: KidsNote.Category = .memorization
    @State private var text = ""
    @Environment(\.locale) private var locale

    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }
    private let columns = [GridItem(.adaptive(minimum: 130), spacing: 10)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Note on ayah \(kidsNumber(ayah, arabic: isArabicUI))")
                        .font(NoorFont.screenTitle)
                        .foregroundStyle(NoorColor.inkPrimary)
                    Text("Only you see notes, unless you turn on Show notes to child.")
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                }
                .padding(.top, 24)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Category")
                        .font(NoorFont.sectionHeader)
                        .foregroundStyle(NoorColor.accentPrimary)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                        ForEach(KidsNote.Category.allCases, id: \.self) { value in
                            categoryChip(value)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Note")
                        .font(NoorFont.sectionHeader)
                        .foregroundStyle(NoorColor.accentPrimary)
                    TextField(text: $text, axis: .vertical) { Text("Optional") }
                        .textFieldStyle(.plain)
                        .font(.noorScaled(17))
                        .lineLimit(2...6)
                        .padding(14)
                        .frame(minHeight: 50)
                        .background(RoundedRectangle(cornerRadius: 12).fill(NoorColor.bgElevated))
                        .onChange(of: text) { _, value in
                            if value.count > KidsNote.maxTextLength {
                                text = String(value.prefix(KidsNote.maxTextLength))
                            }
                        }
                        .accessibilityLabel(Text("Note"))
                }

                VStack(spacing: 10) {
                    Button { save(text: text) } label: {
                        Text("Save")
                            .font(.noorScaled(18, weight: .semibold))
                            .foregroundStyle(NoorColor.bgPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 54)
                            .background(Capsule().fill(NoorColor.accentPrimary))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button { save(text: "") } label: {
                        Text("Needs work")
                            .font(.noorScaled(17, weight: .semibold))
                            .foregroundStyle(NoorColor.accentPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 50)
                            .background(Capsule().fill(NoorColor.accentPrimary.opacity(0.12)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text("Saves the chosen category without a written note"))

                    Button(action: onDone) {
                        Text("Cancel")
                            .font(.noorScaled(17))
                            .foregroundStyle(NoorColor.inkSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: NoorMetrics.minTapTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 20)
        }
        .background(NoorColor.bgPrimary)
    }

    private func categoryChip(_ value: KidsNote.Category) -> some View {
        let selected = value == category
        return Button { category = value } label: {
            value.label
                .font(.noorScaled(15, weight: .semibold))
                .foregroundStyle(selected ? NoorColor.bgPrimary : NoorColor.inkPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: NoorMetrics.minTapTarget)
                .background(RoundedRectangle(cornerRadius: 12)
                    .fill(selected ? NoorColor.accentPrimary : NoorColor.bgElevated))
                .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(value.label)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func save(text: String) {
        KidsMode.updateProfile(id: childId) {
            $0.addNote(surah: surahId, ayah: ayah, category: category, text: text)
        }
        onDone()
    }
}

// MARK: - From the kids reader

/// Opened by a long press on an ayah in the kids reader: the parent PIN
/// (when one is set and the ten-minute unlock has lapsed), then the note
/// sheet for the active child.
struct KidsParentNoteFlow: View {
    let childId: String
    let surahId: Int
    let ayah: Int
    let onDone: () -> Void

    @State private var unlocked: Bool

    init(childId: String, surahId: Int, ayah: Int, needsPin: Bool, onDone: @escaping () -> Void) {
        self.childId = childId
        self.surahId = surahId
        self.ayah = ayah
        self.onDone = onDone
        _unlocked = State(initialValue: !needsPin)
    }

    var body: some View {
        if unlocked {
            KidsNoteSheet(childId: childId, surahId: surahId, ayah: ayah, onDone: onDone)
        } else {
            KidsPinPad(
                title: Text("Enter the parent PIN"),
                message: Text("Notes are for grown-ups."),
                limitsAttempts: true,
                onSubmit: { pin in
                    guard KidsPin.check(pin) else { return false }
                    KidsParentUnlock.session.unlock()
                    unlocked = true
                    return true
                },
                onCancel: onDone)
        }
    }
}

// MARK: - Previews

#Preview("Progress — EN LTR") {
    NavigationStack { KidsProgressView(childId: KidsMode.activeProfile().id) }
        .environment(\.locale, Locale(identifier: "en"))
        .environment(\.layoutDirection, .leftToRight)
}

#Preview("Progress — AR RTL") {
    NavigationStack { KidsProgressView(childId: KidsMode.activeProfile().id) }
        .environment(\.locale, Locale(identifier: "ar"))
        .environment(\.layoutDirection, .rightToLeft)
}

#Preview("Surah review — EN LTR") {
    NavigationStack { KidsSurahReviewView(childId: KidsMode.activeProfile().id, surahId: 112) }
        .environment(\.locale, Locale(identifier: "en"))
        .environment(\.layoutDirection, .leftToRight)
}

#Preview("Surah review — AR RTL") {
    NavigationStack { KidsSurahReviewView(childId: KidsMode.activeProfile().id, surahId: 112) }
        .environment(\.locale, Locale(identifier: "ar"))
        .environment(\.layoutDirection, .rightToLeft)
}

#Preview("Add a note — AR RTL") {
    KidsNoteSheet(childId: KidsMode.activeProfile().id, surahId: 112, ayah: 2, onDone: {})
        .environment(\.locale, Locale(identifier: "ar"))
        .environment(\.layoutDirection, .rightToLeft)
}
