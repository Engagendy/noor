import ContentDB
import DesignSystem
import SwiftUI

/// "Similar ayat" for hifz students: the ayah you are on, then the ayat it is
/// commonly confused with, each drawn WHOLE by the same component the
/// ayah-by-ayah reader and the hifz review use (`QuranFlowText` over
/// `QuranFlow.items`, the reader's font-size setting, ayah 1's stored
/// basmala stripped exactly as the reader does). The data is references only
/// (`SimilarAyat`); every word on screen comes from the verified Quran DB.
/// No word is highlighted or compared: seeing two whole ayat side by side is
/// the point.
public struct SimilarAyatSheet: View {
    let database: QuranDatabase
    let surahId: Int
    let ayah: Int
    /// Opens the reader at an ayah (the app layer's existing open routing).
    /// Nil hides "Go to ayah" (previews).
    let onGoToAyah: ((Int, Int) -> Void)?

    public init(database: QuranDatabase, surahId: Int, ayah: Int,
                onGoToAyah: ((Int, Int) -> Void)? = nil) {
        self.database = database
        self.surahId = surahId
        self.ayah = ayah
        self.onGoToAyah = onGoToAyah
    }

    /// What one load produced (all from the DB / bundled references).
    private struct Loaded {
        var lookup: SimilarAyat.Lookup
        var surahs: [Int: Surah]
        var verses: [Int: [Verse]]
        var basmala: String?
    }

    @State private var loaded: Loaded?
    @AppStorage("reader.fontSize") private var quranFontSize = 26.0
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }
    private var fontSize: CGFloat {
        min(max(CGFloat(quranFontSize), NoorMetrics.quranSizeRange.lowerBound),
            NoorMetrics.quranSizeRange.upperBound)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let loaded {
                        section("This ayah")
                        card(loaded.lookup.span, loaded: loaded, current: true)
                        section("Often confused with")
                        ForEach(loaded.lookup.similar, id: \.self) { block in
                            card(block, loaded: loaded, current: false)
                        }
                    }
                    footer
                }
                .padding(16)
            }
            .background(NoorColor.bgPrimary)
            .navigationTitle(Text("Similar ayat"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
        .task { load() }
    }

    // MARK: Loading

    private func load() {
        guard loaded == nil,
              let lookup = SimilarAyat.shared?.lookup(surah: surahId, ayah: ayah),
              let all = try? database.allSurahs() else { return }
        var ids: Set<Int> = [lookup.span.surahId]
        lookup.similar.forEach { ids.insert($0.surahId) }
        var verses: [Int: [Verse]] = [:]
        for id in ids { verses[id] = (try? database.verses(surahId: id)) ?? [] }
        loaded = Loaded(lookup: lookup,
                        surahs: Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) }),
                        verses: verses,
                        basmala: (try? database.verses(surahId: 1))?.first?.text)
    }

    // MARK: Pieces

    private func section(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.noorScaled(15, weight: .semibold))
            .foregroundStyle(NoorColor.inkSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    private func surahName(_ id: Int, _ loaded: Loaded) -> String {
        loaded.surahs[id]?.displayName(arabicUI: isArabicUI) ?? "\(id)"
    }

    private func reference(_ block: SimilarAyat.Block, _ loaded: Loaded) -> String {
        let range = block.isSingle ? "\(block.from)" : "\(block.from)–\(block.to)"
        return "\(surahName(block.surahId, loaded)) · \(block.surahId):\(range)"
    }

    private func versesOf(_ surah: Int, from: Int, to: Int, _ loaded: Loaded) -> [Verse] {
        (loaded.verses[surah] ?? []).filter { $0.ayah >= from && $0.ayah <= to }
    }

    /// The reader's ayah-by-ayah rendering: one flow per run of ayat, the
    /// end-of-ayah marker included. Surah 1 keeps its basmala (it IS ayah 1).
    @ViewBuilder
    private func quran(_ verses: [Verse], _ loaded: Loaded) -> some View {
        if let first = verses.first {
            QuranFlowText(items: QuranFlow.items(verses: verses,
                                                 basmalaToStrip: first.surahId == 1 ? nil : loaded.basmala),
                          fontSize: fontSize)
        }
    }

    @ViewBuilder
    private func card(_ block: SimilarAyat.Block, loaded: Loaded, current: Bool) -> some View {
        let verses = versesOf(block.surahId, from: block.from, to: block.to, loaded)
        let surahCount = loaded.surahs[block.surahId]?.ayahCount ?? 0
        let next = block.ctx && !current ? block.nextAyah(surahAyahCount: surahCount) : nil
        let nextVerses = next.map { versesOf(block.surahId, from: $0, to: $0, loaded) } ?? []
        let ref = reference(block, loaded)
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: ref)
                .font(.noorScaled(16, weight: .semibold))
                .foregroundStyle(NoorColor.inkPrimary)
                .accessibilityHidden(true)
            // Text as ONE element: label = where it is, value = the ayat.
            quran(verses, loaded)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: ref))
                .accessibilityValue(Text(verbatim: verses.map(\.text).joined(separator: " ")))
            if !nextVerses.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Next ayah (context)")
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                    quran(nextVerses, loaded)
                        .frame(maxWidth: .infinity)
                        .opacity(0.55)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("Next ayah (context)"))
                        .accessibilityValue(Text(verbatim: nextVerses.map(\.text).joined(separator: " ")))
                }
            }
            if !current, let onGoToAyah {
                Button {
                    dismiss()
                    onGoToAyah(block.surahId, block.from)
                } label: {
                    Text("Go to ayah")
                        .font(.noorScaled(15, weight: .semibold))
                        .foregroundStyle(NoorColor.accentPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: 12)
                            .fill(NoorColor.accentPrimary.opacity(0.12)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Go to ayah"))
                .accessibilityValue(Text(verbatim: ref))
                .accessibilityIdentifier("similar.goto.\(block.surahId):\(block.from)")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(NoorColor.bgElevated))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .stroke(current ? NoorColor.accentGold.opacity(0.5) : NoorColor.inkPrimary.opacity(0.07),
                    lineWidth: 1))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Commonly confused ayat, collected by huffaz. This is not a complete list.")
            Text("Similar ayat: Waqar144/Quran_Mutashabihat_Data (CC0), based on the work of Qari Idrees Al Asim (late).")
        }
        .font(NoorFont.caption)
        .foregroundStyle(NoorColor.inkSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 6)
        .accessibilityIdentifier("similar.footer")
    }
}

// MARK: - Previews

#Preview("Similar ayat — EN LTR") {
    if let db = try? QuranDatabase() {
        SimilarAyatSheet(database: db, surahId: 2, ayah: 58, onGoToAyah: { _, _ in })
            .environment(\.locale, Locale(identifier: "en"))
            .environment(\.layoutDirection, .leftToRight)
    }
}

#Preview("Similar ayat — AR RTL dark") {
    if let db = try? QuranDatabase() {
        SimilarAyatSheet(database: db, surahId: 2, ayah: 58, onGoToAyah: { _, _ in })
            .environment(\.locale, Locale(identifier: "ar"))
            .environment(\.layoutDirection, .rightToLeft)
            .preferredColorScheme(.dark)
    }
}
