import ContentDB
import DesignSystem
import SwiftUI

/// The Bookmarks tab: folder filter chips, search over notes and surah
/// names, note preview + highlight chip per row, and the edit / move /
/// delete actions (swipe, context menu).
struct BookmarksListView: View {
    let bookmarks: [BookmarkRef]
    let surahs: [Surah]
    let searchText: String
    let actions: BookmarkActions?
    let open: (Int, Int) -> Void
    let onRemove: ((BookmarkRef) -> Void)?

    /// nil = "All".
    @State private var folderFilter: String?
    @State private var noteTarget: BookmarkRef?
    @State private var moveTarget: BookmarkRef?
    @State private var removeTarget: BookmarkRef?
    @State private var showFolders = false
    @Environment(\.locale) private var locale

    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }

    private func surah(_ id: Int) -> Surah? { surahs.first { $0.id == id } }

    private func title(_ bookmark: BookmarkRef) -> String {
        let name = surah(bookmark.surahId)?.displayName(arabicUI: isArabicUI) ?? ""
        return "\(name) · \(bookmark.surahId):\(bookmark.ayah)"
    }

    private var shown: [BookmarkRef] {
        // A folder that was deleted while selected falls back to All.
        let filter = (actions?.folders ?? []).contains(folderFilter ?? "") ? folderFilter : nil
        return bookmarks.filter { bookmark in
            if let filter, bookmark.folder != filter { return false }
            let names = surah(bookmark.surahId).map {
                [$0.nameArabic, $0.nameTransliterated, $0.nameEnglish]
            } ?? []
            return bookmark.matches(searchText, surahNames: names)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let actions, !actions.folders.isEmpty || bookmarks.contains(where: { $0.folder != nil }) {
                chips(actions)
            }
            if shown.isEmpty {
                ContentUnavailableView {
                    Label("No matching bookmarks", systemImage: "magnifyingglass")
                        .foregroundStyle(NoorColor.inkSecondary)
                }
            } else {
                list
            }
        }
        .sheet(item: $noteTarget) { target in
            if let actions {
                AyahNoteEditor(title: title(target), initial: target.note, standalone: true) {
                    actions.setNote(target.surahId, target.ayah, $0)
                }
                .presentationDetents([.medium, .large])
                .environment(\.locale, locale)
            }
        }
        .sheet(item: $moveTarget) { target in
            if let actions {
                NavigationStack {
                    FolderPicker(folders: actions.folders, current: target.folder,
                                 onPick: { actions.setFolder(target.surahId, target.ayah, $0) },
                                 onCreate: actions.createFolder)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { moveTarget = nil }
                            }
                        }
                }
                .presentationDetents([.medium, .large])
                .environment(\.locale, locale)
            }
        }
        .sheet(isPresented: $showFolders) {
            if let actions {
                FolderManager(actions: actions)
                    .presentationDetents([.medium, .large])
                    .environment(\.locale, locale)
            }
        }
        .confirmationDialog("Remove this bookmark?", isPresented: removeShown,
                            titleVisibility: .visible, presenting: removeTarget) { target in
            Button("Remove bookmark and note", role: .destructive) { onRemove?(target) }
        } message: { _ in
            Text("The note on this ayah will be deleted too.")
        }
    }

    private var removeShown: Binding<Bool> {
        Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } })
    }

    private func requestRemove(_ bookmark: BookmarkRef) {
        if bookmark.note.isEmpty { onRemove?(bookmark) } else { removeTarget = bookmark }
    }

    // MARK: Chips

    private func chips(_ actions: BookmarkActions) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(Text("All"), selected: folderFilter == nil) { folderFilter = nil }
                ForEach(actions.folders, id: \.self) { name in
                    chip(Text(verbatim: name), selected: folderFilter == name) {
                        folderFilter = name
                    }
                }
                Button { showFolders = true } label: {
                    Image(systemName: "folder.badge.gearshape")
                        .font(.system(size: 16))
                        .foregroundStyle(NoorColor.accentPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bookmarks.manageFolders")
                .accessibilityLabel(Text("Manage folders"))
            }
            .padding(.horizontal, 16)
        }
    }

    private func chip(_ label: Text, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label
                .font(.noorScaled(15, weight: .semibold))
                .foregroundStyle(selected ? NoorColor.bgPrimary : NoorColor.inkPrimary)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Capsule().fill(selected ? NoorColor.accentPrimary : NoorColor.bgElevated))
                .overlay(Capsule().stroke(NoorColor.inkPrimary.opacity(selected ? 0 : 0.1), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("bookmarks.chip")
    }

    // MARK: Rows

    private var list: some View {
        List {
            ForEach(shown) { bookmark in
                Button { open(bookmark.surahId, bookmark.ayah) } label: { row(bookmark) }
                    .buttonStyle(.borderless)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("bookmark.row.\(bookmark.surahId):\(bookmark.ayah)")
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { requestRemove(bookmark) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        if actions != nil {
                            Button { moveTarget = bookmark } label: {
                                Label("Move to folder", systemImage: "folder")
                            }
                            .tint(NoorColor.accentGold)
                            Button { noteTarget = bookmark } label: {
                                Label("Edit note", systemImage: "note.text")
                            }
                            .tint(NoorColor.accentPrimary)
                        }
                    }
                    .contextMenu {
                        if actions != nil {
                            Button { noteTarget = bookmark } label: {
                                Label(bookmark.note.isEmpty ? "Add note" : "Edit note",
                                      systemImage: "note.text")
                            }
                            Button { moveTarget = bookmark } label: {
                                Label("Move to folder", systemImage: "folder")
                            }
                        }
                        Button(role: .destructive) { requestRemove(bookmark) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
            }
        }
        .listStyle(.plain)
    }

    private func row(_ bookmark: BookmarkRef) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "bookmark.fill")
                .font(.system(size: 14))
                .foregroundStyle(NoorColor.accentGold)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(verbatim: title(bookmark))
                        .font(.noorScaled(15, weight: .semibold))
                        .foregroundStyle(NoorColor.inkPrimary)
                    HighlightChip(index: bookmark.highlight)
                }
                if !bookmark.note.isEmpty {
                    Text(verbatim: bookmark.note)
                        .font(.noorScaled(14))
                        .foregroundStyle(NoorColor.inkPrimary.opacity(0.85))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                HStack(spacing: 6) {
                    if let folder = bookmark.folder {
                        Image(systemName: "folder").font(.system(size: 11))
                        Text(verbatim: folder)
                        Text(verbatim: "·")
                    }
                    Text(verbatim: bookmark.createdAt.formatted(date: .abbreviated, time: .omitted))
                }
                .font(NoorFont.caption)
                .foregroundStyle(NoorColor.inkSecondary)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// Create / rename / delete folders. Deleting keeps the bookmarks.
struct FolderManager: View {
    let actions: BookmarkActions

    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var creating = false
    @State private var renaming: String?
    @State private var renameText = ""
    @State private var deleting: String?
    @State private var taken = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(actions.folders, id: \.self) { name in
                    HStack {
                        Label { Text(verbatim: name) } icon: { Image(systemName: "folder") }
                            .foregroundStyle(NoorColor.inkPrimary)
                        Spacer()
                        Button {
                            renameText = name; taken = false; renaming = name
                        } label: {
                            Image(systemName: "pencil")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(NoorColor.accentPrimary)
                        .accessibilityLabel(Text("Rename folder"))
                        Button { deleting = name } label: {
                            Image(systemName: "trash")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                        .accessibilityLabel(Text("Delete folder"))
                    }
                    .listRowBackground(Color.clear)
                }
                Button {
                    newName = ""; creating = true
                } label: {
                    Label("New folder", systemImage: "folder.badge.plus")
                        .foregroundStyle(NoorColor.accentPrimary)
                        .frame(minHeight: 44, alignment: .leading)
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NoorColor.bgPrimary)
            .navigationTitle(Text("Folders"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .alert("New folder", isPresented: $creating) {
                TextField("Folder name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Create") { _ = actions.createFolder(newName) }
            }
            .alert("Rename folder", isPresented: renameShown) {
                TextField("Folder name", text: $renameText)
                Button("Cancel", role: .cancel) {}
                Button("Rename") {
                    if let old = renaming { _ = actions.renameFolder(old, renameText) }
                }
            }
            .confirmationDialog("Delete this folder?", isPresented: deleteShown,
                                titleVisibility: .visible, presenting: deleting) { name in
                Button("Delete folder", role: .destructive) { actions.deleteFolder(name) }
            } message: { _ in
                Text("Its bookmarks are kept, just no longer in a folder.")
            }
        }
    }

    private var renameShown: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }
    private var deleteShown: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }
}
