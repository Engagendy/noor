import DesignSystem
import SwiftUI

/// What the user attached to a bookmarked ayah. A plain value so QuranReader
/// never imports the Library module (the app layer maps between the two).
public struct AyahMark: Hashable, Sendable {
    public var note: String
    /// 0 = none, else 1...4 (`NoorColor.highlight`).
    public var highlight: Int
    public var folder: String?

    public init(note: String = "", highlight: Int = 0, folder: String? = nil) {
        self.note = note
        self.highlight = highlight
        self.folder = folder
    }
}

/// The hifz (memorization) tracker as the reader sees it: closures only, so
/// QuranReader needs no knowledge of the store behind them (the app layer
/// builds this). nil = the feature is off (previews, kids reader).
public struct HifzActions {
    public var isMemorized: (_ surahId: Int, _ ayah: Int) -> Bool
    /// Marks the ayah, or unmarks it when it is already memorized.
    public var toggle: (_ surahId: Int, _ ayah: Int) -> Void
    /// Marks ayah 1 ... `ayah` of the surah.
    public var markUpTo: (_ surahId: Int, _ ayah: Int) -> Void

    public init(isMemorized: @escaping (Int, Int) -> Bool,
                toggle: @escaping (Int, Int) -> Void,
                markUpTo: @escaping (Int, Int) -> Void) {
        self.isMemorized = isMemorized
        self.toggle = toggle
        self.markUpTo = markUpTo
    }
}

/// Every way the reader and the bookmarks list can change a bookmark. Built
/// by the app layer around the Library store; nil = the feature is off
/// (previews, kids reader).
public struct BookmarkActions {
    public var folders: [String]
    public var setNote: (_ surahId: Int, _ ayah: Int, _ text: String) -> Void
    public var setHighlight: (_ surahId: Int, _ ayah: Int, _ index: Int) -> Void
    public var setFolder: (_ surahId: Int, _ ayah: Int, _ folder: String?) -> Void
    public var createFolder: (_ name: String) -> Bool
    public var renameFolder: (_ old: String, _ new: String) -> Bool
    public var deleteFolder: (_ name: String) -> Void

    public init(folders: [String],
                setNote: @escaping (Int, Int, String) -> Void,
                setHighlight: @escaping (Int, Int, Int) -> Void,
                setFolder: @escaping (Int, Int, String?) -> Void,
                createFolder: @escaping (String) -> Bool,
                renameFolder: @escaping (String, String) -> Bool,
                deleteFolder: @escaping (String) -> Void) {
        self.folders = folders
        self.setNote = setNote
        self.setHighlight = setHighlight
        self.setFolder = setFolder
        self.createFolder = createFolder
        self.renameFolder = renameFolder
        self.deleteFolder = deleteFolder
    }
}

enum AyahHighlight {
    static let noteLimit = 2_000
    static let folderNameLimit = 40

    static func name(_ index: Int) -> LocalizedStringKey {
        switch index {
        case 1: "Amber"
        case 2: "Rose"
        case 3: "Sky"
        case 4: "Violet"
        default: "No highlight"
        }
    }
}

/// Small colour chip used by the bookmarks list.
struct HighlightChip: View {
    let index: Int
    var size: CGFloat = 14

    var body: some View {
        if let fill = NoorColor.highlightInk(index) {
            Circle()
                .fill(fill)
                .frame(width: size, height: size)
                .accessibilityElement()
                .accessibilityLabel(Text("Highlight"))
                .accessibilityValue(Text(AyahHighlight.name(index)))
        }
    }
}

/// Four colour swatches plus "clear", each a 44pt target with a spoken name.
struct HighlightPicker: View {
    let selected: Int
    let onPick: (Int) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(1...NoorColor.highlightCount, id: \.self) { index in
                Button { onPick(index) } label: {
                    ZStack {
                        Circle().fill(NoorColor.bgElevated)
                        Circle().fill(NoorColor.highlight(index) ?? .clear)
                        Circle().stroke(NoorColor.highlightInk(index) ?? .clear,
                                        lineWidth: selected == index ? 3 : 1)
                        if selected == index {
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(NoorColor.highlightInk(index) ?? .clear)
                        }
                    }
                    .frame(width: 34, height: 34)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("highlight.\(index)")
                .accessibilityLabel(Text(AyahHighlight.name(index)))
                .accessibilityAddTraits(selected == index ? .isSelected : [])
            }
            Button { onPick(0) } label: {
                Image(systemName: "nosign")
                    .font(.system(size: 20))
                    .foregroundStyle(NoorColor.inkSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Clear highlight"))
            .accessibilityAddTraits(selected == 0 ? .isSelected : [])
        }
    }
}

/// Free-text note editor with a character cap. Saving a blank note clears it.
struct AyahNoteEditor: View {
    let title: String
    let initial: String
    let onSave: (String) -> Void
    /// Pushed inside another stack (the actions sheet) vs shown on its own.
    var standalone = false

    @State private var text: String
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    init(title: String, initial: String, standalone: Bool = false,
         onSave: @escaping (String) -> Void) {
        self.title = title
        self.initial = initial
        self.standalone = standalone
        self.onSave = onSave
        _text = State(initialValue: initial)
    }

    var body: some View {
        if standalone {
            NavigationStack { editor }
        } else {
            editor
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $text)
                .font(.noorScaled(17))
                .foregroundStyle(NoorColor.inkPrimary)
                .scrollContentBackground(.hidden)
                .padding(10)
                .frame(minHeight: 160)
                .background(RoundedRectangle(cornerRadius: 12).fill(NoorColor.bgElevated))
                .overlay(RoundedRectangle(cornerRadius: 12)
                    .stroke(NoorColor.inkPrimary.opacity(0.08), lineWidth: 1))
                .focused($focused)
                .accessibilityIdentifier("note.editor")
                .accessibilityLabel(Text("Note"))
                .onChange(of: text) { _, new in
                    if new.count > AyahHighlight.noteLimit {
                        text = String(new.prefix(AyahHighlight.noteLimit))
                    }
                }
            Text(verbatim: "\(text.count) / \(AyahHighlight.noteLimit)")
                .font(NoorFont.caption)
                .foregroundStyle(NoorColor.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(NoorColor.bgPrimary)
        .navigationTitle(Text(verbatim: title))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    onSave(text)
                    dismiss()
                }
            }
            if standalone {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .onAppear { focused = true }
    }
}

/// Folder chooser: pick one, none, or create a new one.
struct FolderPicker: View {
    let folders: [String]
    let current: String?
    let onPick: (String?) -> Void
    let onCreate: (String) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var creating = false
    @State private var newName = ""
    @State private var nameTaken = false

    var body: some View {
        List {
            row(title: Text("No folder"), selected: current == nil) {
                onPick(nil); dismiss()
            }
            ForEach(folders, id: \.self) { name in
                row(title: Text(verbatim: name), selected: current == name) {
                    onPick(name); dismiss()
                }
            }
            Button {
                newName = ""; nameTaken = false; creating = true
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
        .navigationTitle(Text("Add to folder"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .alert("New folder", isPresented: $creating) {
            TextField("Folder name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                let name = String(newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix(AyahHighlight.folderNameLimit))
                guard !name.isEmpty else { return }
                _ = onCreate(name)
                onPick(folders.first { $0.caseInsensitiveCompare(name) == .orderedSame } ?? name)
                dismiss()
            }
        }
    }

    private func row(title: Text, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                title.foregroundStyle(NoorColor.inkPrimary)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(NoorColor.accentPrimary)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Unobtrusive "this ayah has a note" mark. A 44pt target around a small glyph.
struct NoteIndicator: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "note.text")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(NoorColor.accentGold)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Open note"))
    }
}

#Preview("Highlight picker AR-RTL") {
    HighlightPicker(selected: 2, onPick: { _ in })
        .padding()
        .background(NoorColor.bgPrimary)
        .environment(\.layoutDirection, .rightToLeft)
        .environment(\.locale, Locale(identifier: "ar"))
}

#Preview("Note editor EN-LTR") {
    NavigationStack {
        AyahNoteEditor(title: "Sample, ayah 1", initial: "A short note.") { _ in }
    }
}
