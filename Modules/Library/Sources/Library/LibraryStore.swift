import Foundation
import Observation
import SwiftData

/// A saved bookmark (user data → SwiftData per CLAUDE.md conventions).
@Model
public final class Bookmark {
    // CloudKit-backed SwiftData requires default values on every attribute.
    public var surahId: Int = 1
    public var ayah: Int = 1
    public var createdAt: Date = Date.now
    // Added after v1 — every one has a default, so SwiftData opens an older
    // store by lightweight migration and existing bookmarks keep their
    // values (note empty, no highlight, no folder).
    /// Free-text note, "" = none. Capped at `BookmarkRules.noteLimit`.
    public var note: String = ""
    /// Highlight colour, 1...`NoorColor.highlightCount`; 0 = none.
    public var highlight: Int = 0
    /// Name of the folder it sits in, "" = none.
    public var folder: String = ""

    public init(surahId: Int, ayah: Int, createdAt: Date = .now,
                note: String = "", highlight: Int = 0, folder: String = "") {
        self.surahId = surahId
        self.ayah = ayah
        self.createdAt = createdAt
        self.note = note
        self.highlight = highlight
        self.folder = folder
    }
}

/// A user-created bookmark folder. Bookmarks refer to it by NAME (so the
/// reference survives CloudKit merging and trivially serialises); this model
/// only persists the folder list, including folders that are still empty.
@Model
public final class BookmarkFolder {
    public var name: String = ""
    public var createdAt: Date = Date.now

    public init(name: String, createdAt: Date = .now) {
        self.name = name
        self.createdAt = createdAt
    }
}

public enum BookmarkRules {
    public static let noteLimit = 2_000
    public static let folderNameLimit = 40
    public static let highlightRange = 1...4

    /// Trimmed and cut to the cap — what is stored for a typed note.
    public static func normalizedNote(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(noteLimit))
    }

    public static func normalizedFolderName(_ name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(folderNameLimit))
    }
}

/// Plain value handed to feature modules (features never import each other;
/// the app layer maps between them).
public struct BookmarkItem: Identifiable, Hashable, Sendable {
    public let surahId: Int
    public let ayah: Int
    public let createdAt: Date
    public var note: String
    /// 0 = none, else 1...4 (see `NoorColor.highlight`).
    public var highlight: Int
    /// nil = not in a folder.
    public var folder: String?

    public var id: String { "\(surahId):\(ayah)" }

    public init(surahId: Int, ayah: Int, createdAt: Date,
                note: String = "", highlight: Int = 0, folder: String? = nil) {
        self.surahId = surahId
        self.ayah = ayah
        self.createdAt = createdAt
        self.note = note
        self.highlight = highlight
        self.folder = folder
    }

    /// Search over the note text and the surah name (case/diacritic-insensitive).
    public func matches(_ query: String, surahNames: [String]) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return true }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        if note.range(of: q, options: options) != nil { return true }
        return surahNames.contains { $0.range(of: q, options: options) != nil }
    }
}

/// Plain, versioned, serialisable form (epoch-second timestamps) — what a
/// backup/export file carries: bookmarks with their notes, folders and
/// highlights.
public struct BookmarkSnapshot: Codable, Equatable, Sendable {
    public struct Record: Codable, Equatable, Sendable {
        public var surahId: Int
        public var ayah: Int
        /// Seconds since 1970-01-01 UTC.
        public var createdAt: Int
        public var note: String
        public var highlight: Int
        public var folder: String?

        public init(surahId: Int, ayah: Int, createdAt: Int, note: String = "",
                    highlight: Int = 0, folder: String? = nil) {
            self.surahId = surahId
            self.ayah = ayah
            self.createdAt = createdAt
            self.note = note
            self.highlight = highlight
            self.folder = folder
        }
    }
    public var version = 1
    /// Folder names in display order (includes empty folders).
    public var folders: [String]
    public var bookmarks: [Record]

    public init(folders: [String] = [], bookmarks: [Record] = []) {
        self.folders = folders
        self.bookmarks = bookmarks
    }

    /// Merge rules of a backup import. Bookmarks are the union by
    /// (surah, ayah); on a conflict the LOCAL record wins, except that each
    /// of its empty fields (note, highlight, folder) is filled from the
    /// imported one. Folders are the union by case-insensitive name (local
    /// spelling and order first); an imported bookmark whose folder matches
    /// a local one case-insensitively joins the local spelling.
    public static func merged(local: BookmarkSnapshot, imported: BookmarkSnapshot) -> BookmarkSnapshot {
        var folders = local.folders
        func canonical(_ name: String?) -> String? {
            guard let name, !name.isEmpty else { return nil }
            if let hit = folders.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                return hit
            }
            folders.append(name)
            return name
        }
        for name in imported.folders { _ = canonical(name) }

        var records = local.bookmarks
        var index: [String: Int] = [:]
        for (i, record) in records.enumerated() { index["\(record.surahId):\(record.ayah)"] = i }
        for incoming in imported.bookmarks {
            let key = "\(incoming.surahId):\(incoming.ayah)"
            let folder = canonical(incoming.folder)
            if let i = index[key] {
                if records[i].note.isEmpty { records[i].note = incoming.note }
                if records[i].highlight == 0 { records[i].highlight = incoming.highlight }
                if records[i].folder?.isEmpty ?? true { records[i].folder = folder }
            } else {
                var copy = incoming
                copy.folder = folder
                index[key] = records.count
                records.append(copy)
            }
        }
        return BookmarkSnapshot(folders: folders, bookmarks: records)
    }
}

@Observable
@MainActor
public final class LibraryStore {
    /// One instance app-wide — repeated construction spawned repeated
    /// CloudKit container builds.
    public static let sharedInstance = try? LibraryStore()

    public private(set) var bookmarks: [BookmarkItem] = []
    /// Folder names in creation order.
    public private(set) var folders: [String] = []

    /// Mutations (notes, highlights, folders) that arrived before the
    /// container finished building; replayed in order once it is ready.
    private var pendingOps: [() -> Void] = []

    /// Built asynchronously: the CloudKit container can block for seconds
    /// on a signed-in device — doing that in init froze app launch.
    private var container: ModelContainer?

    /// Taps that arrived before the container finished building. They are
    /// applied optimistically to `bookmarks` and replayed once it is ready,
    /// so an early bookmark is never silently dropped.
    private var pendingChanges: [(surahId: Int, ayah: Int, bookmarked: Bool)] = []

    /// `false` while the container is still building — persistence is queued.
    public var isReady: Bool { container != nil }

    public init(inMemory: Bool = false) throws {
        if inMemory {
            let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
            container = try ModelContainer(for: Bookmark.self, BookmarkFolder.self, configurations: configuration)
            refresh()
            return
        }
        Self.buildAsync(into: self)
    }

    /// Opens (or creates) a plain on-disk store at `url`, synchronously. For
    /// tests that reopen an older store with the current schema.
    public init(storeURL: URL) throws {
        container = try ModelContainer(
            for: Bookmark.self, BookmarkFolder.self,
            configurations: ModelConfiguration(url: storeURL))
        refresh()
    }

    private static func buildAsync(into store: LibraryStore) {
        Task.detached(priority: .userInitiated) {
            let built: ModelContainer?
            if let cloud = try? ModelContainer(
                for: Bookmark.self, BookmarkFolder.self,
                configurations: ModelConfiguration(
                    cloudKitDatabase: .private("iCloud.com.engagendy.Noor"))) {
                // Bookmarks sync via the user's private iCloud.
                built = cloud
            } else {
                built = try? ModelContainer(
                    for: Bookmark.self, BookmarkFolder.self,
                    configurations: ModelConfiguration(isStoredInMemoryOnly: false))
            }
            await MainActor.run { [weak store] in
                store?.container = built
                store?.flushPendingChanges()
                store?.refresh()
            }
        }
    }

    /// CloudKit merges arrive in the background — re-read on demand.
    public func reload() { refresh() }

    public func isBookmarked(surahId: Int, ayah: Int) -> Bool {
        bookmarks.contains { $0.surahId == surahId && $0.ayah == ayah }
    }

    public func toggle(surahId: Int, ayah: Int) {
        guard let container else {
            enqueue(surahId: surahId, ayah: ayah,
                    bookmarked: !isBookmarked(surahId: surahId, ayah: ayah))
            return
        }
        let context = container.mainContext
        if let existing = try? context.fetch(Self.descriptor(surahId: surahId, ayah: ayah)).first {
            context.delete(existing)
        } else {
            context.insert(Bookmark(surahId: surahId, ayah: ayah))
        }
        try? context.save()
        refresh()
    }

    public func remove(_ item: BookmarkItem) {
        guard let container else {
            enqueue(surahId: item.surahId, ayah: item.ayah, bookmarked: false)
            return
        }
        let context = container.mainContext
        for model in (try? context.fetch(Self.descriptor(surahId: item.surahId, ayah: item.ayah))) ?? [] {
            context.delete(model)
        }
        try? context.save()
        refresh()
    }

    /// Optimistically update the published list and remember the change.
    private func enqueue(surahId: Int, ayah: Int, bookmarked: Bool) {
        pendingChanges.removeAll { $0.surahId == surahId && $0.ayah == ayah }
        pendingChanges.append((surahId: surahId, ayah: ayah, bookmarked: bookmarked))
        bookmarks.removeAll { $0.surahId == surahId && $0.ayah == ayah }
        if bookmarked {
            bookmarks.insert(
                BookmarkItem(surahId: surahId, ayah: ayah, createdAt: .now), at: 0)
        }
    }

    private func flushPendingChanges() {
        guard let container else { return }
        defer {
            let ops = pendingOps
            pendingOps.removeAll()
            for op in ops { op() }
        }
        guard !pendingChanges.isEmpty else { return }
        let context = container.mainContext
        for change in pendingChanges {
            let existing = (try? context.fetch(
                Self.descriptor(surahId: change.surahId, ayah: change.ayah))) ?? []
            if change.bookmarked {
                if existing.isEmpty {
                    context.insert(Bookmark(surahId: change.surahId, ayah: change.ayah))
                }
            } else {
                for model in existing { context.delete(model) }
            }
        }
        pendingChanges.removeAll()
        try? context.save()
    }

    private static func descriptor(surahId: Int, ayah: Int) -> FetchDescriptor<Bookmark> {
        FetchDescriptor(predicate: #Predicate { $0.surahId == surahId && $0.ayah == ayah })
    }

    private func refresh() {
        guard let container else { return }
        let context = container.mainContext
        let all = (try? context.fetch(
            FetchDescriptor<Bookmark>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []
        bookmarks = all.map {
            BookmarkItem(surahId: $0.surahId, ayah: $0.ayah, createdAt: $0.createdAt,
                         note: $0.note, highlight: $0.highlight,
                         folder: $0.folder.isEmpty ? nil : $0.folder)
        }
        let stored = (try? context.fetch(
            FetchDescriptor<BookmarkFolder>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        var names: [String] = []
        for name in stored.map(\.name) where !name.isEmpty && !names.contains(name) {
            names.append(name)
        }
        // A folder named only on a bookmark (its record has not synced yet).
        for name in all.map(\.folder).sorted() where !name.isEmpty && !names.contains(name) {
            names.append(name)
        }
        folders = names
    }

    // MARK: Notes, highlights, folders

    public func item(surahId: Int, ayah: Int) -> BookmarkItem? {
        bookmarks.first { $0.surahId == surahId && $0.ayah == ayah }
    }

    /// Saves (or clears, when blank) the note. A non-blank note on an
    /// un-bookmarked ayah creates the bookmark; a blank one never does.
    public func setNote(_ text: String, surahId: Int, ayah: Int) {
        let note = BookmarkRules.normalizedNote(text)
        edit(surahId: surahId, ayah: ayah, createIfMissing: !note.isEmpty) { $0.note = note }
    }

    /// 0 clears the highlight and keeps the bookmark; 1...4 sets it and
    /// creates the bookmark when missing.
    public func setHighlight(_ index: Int, surahId: Int, ayah: Int) {
        let value = BookmarkRules.highlightRange.contains(index) ? index : 0
        edit(surahId: surahId, ayah: ayah, createIfMissing: value != 0) { $0.highlight = value }
    }

    /// Moves a bookmark into `folder` (nil/blank = out of any folder); the
    /// folder is created if new, and the bookmark if missing.
    public func setFolder(_ folder: String?, surahId: Int, ayah: Int) {
        let name = BookmarkRules.normalizedFolderName(folder ?? "")
        if !name.isEmpty { createFolder(name) }
        edit(surahId: surahId, ayah: ayah, createIfMissing: !name.isEmpty) { $0.folder = name }
    }

    /// Creates a folder. False when the name is blank or already exists
    /// (case-insensitively).
    @discardableResult
    public func createFolder(_ name: String) -> Bool {
        let clean = BookmarkRules.normalizedFolderName(name)
        guard !clean.isEmpty else { return false }
        if let existing = folders.first(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) {
            return existing == clean ? true : false
        }
        guard let container else {
            pendingOps.append { [weak self] in self?.createFolder(clean) }
            return true
        }
        container.mainContext.insert(BookmarkFolder(name: clean))
        try? container.mainContext.save()
        refresh()
        return true
    }

    /// Renames a folder and moves its bookmarks with it. False when the new
    /// name is blank or taken by another folder.
    @discardableResult
    public func renameFolder(_ old: String, to new: String) -> Bool {
        let clean = BookmarkRules.normalizedFolderName(new)
        guard !clean.isEmpty, folders.contains(old) else { return false }
        if clean == old { return true }
        if folders.contains(where: { $0 != old && $0.caseInsensitiveCompare(clean) == .orderedSame }) {
            return false
        }
        guard let container else {
            pendingOps.append { [weak self] in self?.renameFolder(old, to: clean) }
            return true
        }
        let context = container.mainContext
        let records = (try? context.fetch(
            FetchDescriptor<BookmarkFolder>(predicate: #Predicate { $0.name == old }))) ?? []
        if records.isEmpty { context.insert(BookmarkFolder(name: clean)) }
        for record in records { record.name = clean }
        for model in (try? context.fetch(
            FetchDescriptor<Bookmark>(predicate: #Predicate { $0.folder == old }))) ?? [] {
            model.folder = clean
        }
        try? context.save()
        refresh()
        return true
    }

    /// Deletes a folder. Its bookmarks are kept, just un-foldered.
    public func deleteFolder(_ name: String) {
        guard let container else {
            pendingOps.append { [weak self] in self?.deleteFolder(name) }
            return
        }
        let context = container.mainContext
        for record in (try? context.fetch(
            FetchDescriptor<BookmarkFolder>(predicate: #Predicate { $0.name == name }))) ?? [] {
            context.delete(record)
        }
        for model in (try? context.fetch(
            FetchDescriptor<Bookmark>(predicate: #Predicate { $0.folder == name }))) ?? [] {
            model.folder = ""
        }
        try? context.save()
        refresh()
    }

    private func edit(surahId: Int, ayah: Int, createIfMissing: Bool,
                      _ change: @escaping (Bookmark) -> Void) {
        guard let container else {
            pendingOps.append { [weak self] in
                self?.edit(surahId: surahId, ayah: ayah, createIfMissing: createIfMissing, change)
            }
            return
        }
        let context = container.mainContext
        var model = (try? context.fetch(Self.descriptor(surahId: surahId, ayah: ayah)))?.first
        if model == nil, createIfMissing {
            let created = Bookmark(surahId: surahId, ayah: ayah)
            context.insert(created)
            model = created
        }
        guard let model else { return }
        change(model)
        try? context.save()
        refresh()
    }

    // MARK: Restore

    /// Makes the stored bookmarks and folders exactly `snapshot` (the caller
    /// has already merged when it is a merge), touching only what differs,
    /// so unchanged records are not rewritten (and re-synced through iCloud).
    public func restore(_ snapshot: BookmarkSnapshot) {
        guard let container else {
            pendingOps.append { [weak self] in self?.restore(snapshot) }
            return
        }
        let context = container.mainContext
        var wanted: [String: BookmarkSnapshot.Record] = [:]
        for record in snapshot.bookmarks { wanted["\(record.surahId):\(record.ayah)"] = record }
        var seen = Set<String>()
        for model in (try? context.fetch(FetchDescriptor<Bookmark>())) ?? [] {
            let key = "\(model.surahId):\(model.ayah)"
            guard let record = wanted[key], !seen.contains(key) else {
                context.delete(model)   // not in the snapshot, or a duplicate
                continue
            }
            seen.insert(key)
            if model.note != record.note { model.note = record.note }
            if model.highlight != record.highlight { model.highlight = record.highlight }
            let folder = record.folder ?? ""
            if model.folder != folder { model.folder = folder }
        }
        for (key, record) in wanted where !seen.contains(key) {
            context.insert(Bookmark(
                surahId: record.surahId, ayah: record.ayah,
                createdAt: Date(timeIntervalSince1970: TimeInterval(record.createdAt)),
                note: record.note, highlight: record.highlight, folder: record.folder ?? ""))
        }
        var haveFolders = Set<String>()
        for model in (try? context.fetch(FetchDescriptor<BookmarkFolder>())) ?? [] {
            if snapshot.folders.contains(model.name), !haveFolders.contains(model.name) {
                haveFolders.insert(model.name)
            } else {
                context.delete(model)
            }
        }
        for name in snapshot.folders where !haveFolders.contains(name) {
            context.insert(BookmarkFolder(name: name))
            haveFolders.insert(name)
        }
        try? context.save()
        refresh()
    }

    // MARK: Export shape

    /// Everything a backup file needs, in a plain Codable value.
    public func snapshot() -> BookmarkSnapshot {
        BookmarkSnapshot(
            folders: folders,
            bookmarks: bookmarks.map {
                .init(surahId: $0.surahId, ayah: $0.ayah,
                      createdAt: Int($0.createdAt.timeIntervalSince1970),
                      note: $0.note, highlight: $0.highlight, folder: $0.folder)
            })
    }
}
