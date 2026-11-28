import ContentDB
import DesignSystem
import SwiftUI

/// Long-press target for mushaf/page modes. One ayah → big action rows
/// directly; several ayat → pick one first, then the actions.
struct AyahActionsSheet: View {
    let verses: [Verse]
    let bookmarkedRefs: Set<String>
    let onPlay: ((Verse) -> Void)?
    let onTafsir: (Verse) -> Void
    let onShare: (Verse) -> Void
    let onToggleBookmark: ((Int, Int) -> Void)?
    /// surah * 1000 + ayah of the reading marker, if any.
    var markerKey: Int?
    /// Moves the reading marker onto this ayah's line. Nil hides the row.
    var onPlaceMarker: ((Verse) -> Void)?
    var onRemoveMarker: (() -> Void)?
    /// Notes / highlights / folders on bookmarks, by "surah:ayah". Nil
    /// `markActions` hides the three rows.
    var marks: [String: AyahMark] = [:]
    var markActions: BookmarkActions?
    /// Memorization tracker rows. Nil hides them.
    var hifz: HifzActions?
    /// Opens the similar-ayat sheet. The row shows only for ayat that have
    /// entries; the host presents the sheet after this one has dismissed.
    var onSimilar: ((Verse) -> Void)?

    @State private var picked: Verse?
    @State private var showNote = false
    @State private var showFolder = false
    @State private var confirmRemove = false
    @Environment(\.dismiss) private var dismiss

    private var current: Verse? {
        picked ?? (verses.count == 1 ? verses.first : nil)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let verse = current {
                    actionList(for: verse)
                } else {
                    versePicker
                }
            }
            .background(NoorColor.bgPrimary)
            .navigationTitle(Text("Ayah actions"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            // ONE group, with back declared FIRST so it takes the leading
            // edge. As two separate items ("Done" in `.cancellationAction`,
            // back in `.navigation`) the system packed them into a single
            // capsule with Done outermost, which left the back chevron inboard
            // pointing INTO the Done button rather than out of the view —
            // plainly wrong in Arabic, where leading is the right-hand side.
            .toolbar {
                ToolbarItemGroup(placement: .cancellationAction) {
                    if picked != nil && verses.count > 1 {
                        Button {
                            picked = nil
                        } label: {
                            Image(systemName: "chevron.backward")
                        }
                        .accessibilityLabel("Back")
                    }
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// Several ayat on the pressed line: choose one.
    private var versePicker: some View {
        List(verses) { verse in
            Button {
                picked = verse
            } label: {
                HStack(spacing: 12) {
                    AyahEndMarker(verse.ayah, size: 30)
                    Text(verbatim: verse.text)
                        .font(NoorFont.quran(size: 18))
                        .foregroundStyle(NoorColor.inkPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NoorColor.inkSecondary)
                }
                .arabicBlock()
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    /// Big, easily tappable action rows (≥56pt).
    private func actionList(for verse: Verse) -> some View {
        ScrollView {
            VStack(spacing: 10) {
                Text(verbatim: verse.text)
                    .font(NoorFont.quran(size: 19))
                    .foregroundStyle(NoorColor.inkPrimary)
                    .lineSpacing(12)
                    .lineLimit(3)
                    .arabicBlock()
                    .padding(14)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(NoorColor.accentGold.opacity(0.5), lineWidth: 1))
                    .padding(.bottom, 6)

                if let onPlay {
                    actionRow("Play from here", icon: "play.fill", prominent: true) {
                        dismiss()
                        onPlay(verse)
                    }
                }
                actionRow("Tafsir", icon: "book") {
                    dismiss()
                    onTafsir(verse)
                }
                actionRow("Share", icon: "square.and.arrow.up") {
                    dismiss()
                    onShare(verse)
                }
                if let onToggleBookmark {
                    let isBookmarked = bookmarkedRefs.contains(verse.id)
                    actionRow(isBookmarked ? "Bookmarked" : "Bookmark",
                              icon: isBookmarked ? "bookmark.fill" : "bookmark",
                              gold: isBookmarked) {
                        if isBookmarked, !(marks[verse.id]?.note ?? "").isEmpty {
                            confirmRemove = true
                        } else {
                            onToggleBookmark(verse.surahId, verse.ayah)
                        }
                    }
                    .confirmationDialog("Remove this bookmark?", isPresented: $confirmRemove,
                                        titleVisibility: .visible) {
                        Button("Remove bookmark and note", role: .destructive) {
                            onToggleBookmark(verse.surahId, verse.ayah)
                        }
                    } message: {
                        Text("The note on this ayah will be deleted too.")
                    }
                }
                if let markActions {
                    let mark = marks[verse.id]
                    actionRow((mark?.note ?? "").isEmpty ? "Add note" : "Edit note",
                              icon: "note.text",
                              gold: !(mark?.note ?? "").isEmpty) { showNote = true }
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Highlight", systemImage: "highlighter")
                            .font(.noorScaled(17, weight: .semibold))
                            .foregroundStyle(NoorColor.accentPrimary)
                        HighlightPicker(selected: mark?.highlight ?? 0) { index in
                            markActions.setHighlight(verse.surahId, verse.ayah, index)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 14).fill(NoorColor.bgElevated))
                    .overlay(RoundedRectangle(cornerRadius: 14)
                        .stroke(NoorColor.inkPrimary.opacity(0.07), lineWidth: 1))
                    actionRow("Add to folder", icon: "folder",
                              gold: mark?.folder != nil) { showFolder = true }
                    if let folder = mark?.folder {
                        Text(verbatim: folder)
                            .font(NoorFont.caption)
                            .foregroundStyle(NoorColor.inkSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 18)
                    }
                    // Pushed inside this sheet's own stack: state lives here.
                    Color.clear.frame(height: 0)
                        .navigationDestination(isPresented: $showNote) {
                            AyahNoteEditor(title: "\(verse.surahId):\(verse.ayah)",
                                           initial: mark?.note ?? "") {
                                markActions.setNote(verse.surahId, verse.ayah, $0)
                            }
                        }
                        .navigationDestination(isPresented: $showFolder) {
                            FolderPicker(folders: markActions.folders, current: mark?.folder,
                                         onPick: { markActions.setFolder(verse.surahId, verse.ayah, $0) },
                                         onCreate: markActions.createFolder)
                        }
                }
                if let onSimilar,
                   let count = SimilarAyat.shared?.count(surah: verse.surahId, ayah: verse.ayah),
                   count > 0 {
                    actionRow("Similar ayat (\(count))", icon: "square.on.square") {
                        dismiss()
                        onSimilar(verse)
                    }
                    .accessibilityHint(Text("Shows ayat commonly confused with this one"))
                }
                if let hifz {
                    let memorized = hifz.isMemorized(verse.surahId, verse.ayah)
                    actionRow(memorized ? "Unmark as memorized" : "Mark as memorized",
                              icon: memorized ? "checkmark.circle.fill" : "checkmark.circle",
                              gold: memorized) {
                        hifz.toggle(verse.surahId, verse.ayah)
                    }
                    if verse.ayah > 1 {
                        actionRow("Memorized up to here", icon: "text.line.first.and.arrowtriangle.forward") {
                            hifz.markUpTo(verse.surahId, verse.ayah)
                            dismiss()
                        }
                    }
                }
                if let onPlaceMarker {
                    if markerKey == verse.surahId * 1000 + verse.ayah {
                        actionRow("Remove reading marker", icon: "flag.slash", gold: true) {
                            dismiss()
                            onRemoveMarker?()
                        }
                    } else {
                        actionRow("Place reading marker here", icon: "flag") {
                            dismiss()
                            onPlaceMarker(verse)
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private func actionRow(_ title: LocalizedStringKey, icon: String,
                           prominent: Bool = false, gold: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 19))
                    .frame(width: 30)
                Text(title)
                    .font(.noorScaled(17, weight: .semibold))
                Spacer()
            }
            .foregroundStyle(prominent ? NoorColor.bgPrimary
                             : gold ? NoorColor.accentGold
                             : NoorColor.accentPrimary)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(prominent ? AnyShapeStyle(NoorColor.accentPrimary)
                                    : AnyShapeStyle(NoorColor.bgElevated))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(NoorColor.inkPrimary.opacity(prominent ? 0 : 0.07), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Stable id for UI tests: the title is localized (and carries counts).
        .accessibilityIdentifier("ayah.action.\(icon)")
    }
}

#Preview("Ayah actions EN-LTR") {
    if let db = try? QuranDatabase(), let verses = try? db.verses(surahId: 1) {
        AyahActionsSheet(verses: Array(verses.prefix(3)), bookmarkedRefs: [],
                         onPlay: nil, onTafsir: { _ in }, onShare: { _ in },
                         onToggleBookmark: nil)
            .environment(\.locale, Locale(identifier: "en"))
            .environment(\.layoutDirection, .leftToRight)
    }
}
