import XCTest
@testable import Library

final class LibraryStoreTests: XCTestCase {
    @MainActor
    func testToggleAndRemove() throws {
        let store = try LibraryStore(inMemory: true)
        XCTAssertTrue(store.bookmarks.isEmpty)

        store.toggle(surahId: 2, ayah: 255)
        XCTAssertTrue(store.isBookmarked(surahId: 2, ayah: 255))
        XCTAssertEqual(store.bookmarks.count, 1)

        store.toggle(surahId: 1, ayah: 1)
        XCTAssertEqual(store.bookmarks.count, 2)

        // Toggling again removes.
        store.toggle(surahId: 2, ayah: 255)
        XCTAssertFalse(store.isBookmarked(surahId: 2, ayah: 255))

        store.remove(store.bookmarks[0])
        XCTAssertTrue(store.bookmarks.isEmpty)
    }
}

// MARK: - Notes, highlights, folders

final class BookmarkOrganisingTests: XCTestCase {
    @MainActor
    private func makeStore() throws -> LibraryStore { try LibraryStore(inMemory: true) }

    @MainActor
    func testNoteOnUnbookmarkedAyahCreatesBookmark() throws {
        let store = try makeStore()
        store.setNote("  remember this  ", surahId: 2, ayah: 10)
        XCTAssertTrue(store.isBookmarked(surahId: 2, ayah: 10))
        XCTAssertEqual(store.item(surahId: 2, ayah: 10)?.note, "remember this")
        // A blank note never creates a bookmark.
        store.setNote("   ", surahId: 3, ayah: 1)
        XCTAssertFalse(store.isBookmarked(surahId: 3, ayah: 1))
        // A blank note clears but keeps the bookmark.
        store.setNote("", surahId: 2, ayah: 10)
        XCTAssertTrue(store.isBookmarked(surahId: 2, ayah: 10))
        XCTAssertEqual(store.item(surahId: 2, ayah: 10)?.note, "")
    }

    @MainActor
    func testNoteIsCapped() throws {
        let store = try makeStore()
        store.setNote(String(repeating: "x", count: BookmarkRules.noteLimit + 500),
                      surahId: 1, ayah: 1)
        XCTAssertEqual(store.item(surahId: 1, ayah: 1)?.note.count, BookmarkRules.noteLimit)
    }

    @MainActor
    func testHighlightCreatesAndClearingKeepsBookmark() throws {
        let store = try makeStore()
        store.setHighlight(3, surahId: 5, ayah: 2)
        XCTAssertEqual(store.item(surahId: 5, ayah: 2)?.highlight, 3)
        store.setHighlight(0, surahId: 5, ayah: 2)
        XCTAssertTrue(store.isBookmarked(surahId: 5, ayah: 2))
        XCTAssertEqual(store.item(surahId: 5, ayah: 2)?.highlight, 0)
        // Clearing on a non-bookmark does not create one; junk values clear.
        store.setHighlight(0, surahId: 6, ayah: 1)
        XCTAssertFalse(store.isBookmarked(surahId: 6, ayah: 1))
        store.setHighlight(9, surahId: 6, ayah: 1)
        XCTAssertFalse(store.isBookmarked(surahId: 6, ayah: 1))
    }

    @MainActor
    func testFolderCreateRenameDelete() throws {
        let store = try makeStore()
        XCTAssertTrue(store.createFolder("Memorise"))
        XCTAssertFalse(store.createFolder("memorise"), "names are unique ignoring case")
        XCTAssertFalse(store.createFolder("   "))
        store.setFolder("Memorise", surahId: 1, ayah: 1)
        store.setFolder("Memorise", surahId: 1, ayah: 2)
        store.setFolder("Later", surahId: 1, ayah: 3)
        XCTAssertEqual(store.folders, ["Memorise", "Later"])

        XCTAssertFalse(store.renameFolder("Memorise", to: "later"))
        XCTAssertTrue(store.renameFolder("Memorise", to: "Hifz"))
        XCTAssertEqual(store.folders, ["Hifz", "Later"])
        XCTAssertEqual(store.item(surahId: 1, ayah: 1)?.folder, "Hifz")
        XCTAssertEqual(store.item(surahId: 1, ayah: 2)?.folder, "Hifz")
        XCTAssertEqual(store.item(surahId: 1, ayah: 3)?.folder, "Later")

        store.deleteFolder("Hifz")
        XCTAssertEqual(store.folders, ["Later"])
        XCTAssertTrue(store.isBookmarked(surahId: 1, ayah: 1))
        XCTAssertNil(store.item(surahId: 1, ayah: 1)?.folder)
        XCTAssertNil(store.item(surahId: 1, ayah: 2)?.folder)

        store.setFolder(nil, surahId: 1, ayah: 3)
        XCTAssertNil(store.item(surahId: 1, ayah: 3)?.folder)
    }

    @MainActor
    func testSearchOverNotesAndSurahName() throws {
        let store = try makeStore()
        store.setNote("Review the Tajweed rules", surahId: 2, ayah: 1)
        store.setNote("ask the teacher", surahId: 3, ayah: 4)
        let names = [2: ["Al-Baqarah"], 3: ["Ali 'Imran"]]
        func hits(_ q: String) -> [String] {
            store.bookmarks.filter { $0.matches(q, surahNames: names[$0.surahId] ?? []) }
                .map(\.id).sorted()
        }
        XCTAssertEqual(hits("tajweed"), ["2:1"])
        XCTAssertEqual(hits("TEACHER"), ["3:4"])
        XCTAssertEqual(hits("baqarah"), ["2:1"])
        XCTAssertEqual(hits(""), ["2:1", "3:4"])
        XCTAssertEqual(hits("nothing"), [])
    }

    @MainActor
    func testSnapshotIsPlainAndRoundTrips() throws {
        let store = try makeStore()
        store.setNote("n", surahId: 2, ayah: 5)
        store.setHighlight(2, surahId: 2, ayah: 5)
        store.setFolder("F", surahId: 2, ayah: 5)
        store.createFolder("Empty")
        let snapshot = store.snapshot()
        let data = try JSONEncoder().encode(snapshot)
        let back = try JSONDecoder().decode(BookmarkSnapshot.self, from: data)
        XCTAssertEqual(back, snapshot)
        XCTAssertEqual(back.folders, ["F", "Empty"])
        XCTAssertEqual(back.bookmarks.first?.note, "n")
        XCTAssertEqual(back.bookmarks.first?.highlight, 2)
        XCTAssertEqual(back.bookmarks.first?.folder, "F")
    }

    /// A true old-shape store: the v1 `Bookmark` (3 fields, no folder
    /// entity) is written to disk, then reopened with the current models.
    @MainActor
    func testStoreWrittenWithOldShapeSurvivesMigration() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("noor-bm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("bookmarks.store")

        do {
            let old = try ModelContainer(
                for: OldShape.Bookmark.self,
                configurations: ModelConfiguration(url: url))
            old.mainContext.insert(OldShape.Bookmark(surahId: 2, ayah: 255,
                                                     createdAt: Date(timeIntervalSince1970: 1_700_000_000)))
            old.mainContext.insert(OldShape.Bookmark(surahId: 18, ayah: 10,
                                                     createdAt: Date(timeIntervalSince1970: 1_700_000_100)))
            try old.mainContext.save()
        }

        let store = try LibraryStore(storeURL: url)
        XCTAssertEqual(store.bookmarks.map(\.id), ["18:10", "2:255"])
        let kept = try XCTUnwrap(store.item(surahId: 2, ayah: 255))
        XCTAssertEqual(kept.createdAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(kept.note, "")
        XCTAssertEqual(kept.highlight, 0)
        XCTAssertNil(kept.folder)
        // And the migrated store is writable with the new fields.
        store.setNote("after", surahId: 2, ayah: 255)
        XCTAssertEqual(store.item(surahId: 2, ayah: 255)?.note, "after")
    }
}

import SwiftData

/// The v1 shape, kept only to write an old store for the migration test.
/// (Nested so it does not clash with the real `Bookmark`; the entity name
/// SwiftData stores is the unqualified "Bookmark".)
private enum OldShape {
    @Model
    final class Bookmark {
        var surahId: Int = 1
        var ayah: Int = 1
        var createdAt: Date = Date.now
        init(surahId: Int, ayah: Int, createdAt: Date) {
            self.surahId = surahId; self.ayah = ayah; self.createdAt = createdAt
        }
    }
}
