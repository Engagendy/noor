package com.engagendy.noor

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/// Pure logic of the bookmark model (no Quran text anywhere).
class BookmarkDataTest {
    private val now = 1_700_000_000L

    @Test fun noteOnUnbookmarkedAyahCreatesBookmarkBlankDoesNot() {
        val d = BookmarkData().withNote(2, 10, "  remember  ", now)
        assertEquals("remember", d.entry(2, 10)?.note)
        assertTrue(BookmarkData().withNote(3, 1, "   ", now).bookmarks.isEmpty())
        // Clearing keeps the bookmark.
        assertNotNull(d.withNote(2, 10, "", now).entry(2, 10))
    }

    @Test fun noteIsCapped() {
        val d = BookmarkData().withNote(1, 1, "x".repeat(BookmarkRules.NOTE_LIMIT + 50), now)
        assertEquals(BookmarkRules.NOTE_LIMIT, d.entry(1, 1)?.note?.length)
    }

    @Test fun highlightCreatesAndClearingKeepsBookmark() {
        val d = BookmarkData().withHighlight(5, 2, 3, now)
        assertEquals(3, d.entry(5, 2)?.highlight)
        val cleared = d.withHighlight(5, 2, 0, now)
        assertNotNull(cleared.entry(5, 2))
        assertEquals(0, cleared.entry(5, 2)?.highlight)
        assertTrue(BookmarkData().withHighlight(6, 1, 0, now).bookmarks.isEmpty())
        assertTrue(BookmarkData().withHighlight(6, 1, 9, now).bookmarks.isEmpty())
    }

    @Test fun folderRenameMovesBookmarksAndDeleteUnfolders() {
        var d = BookmarkData().withFolder(1, 1, "Memorise", now).withFolder(1, 2, "Memorise", now)
            .withFolder(1, 3, "Later", now)
        assertEquals(listOf("Memorise", "Later"), d.folders)
        assertNull(d.withFolderRenamed("Memorise", "later"))
        d = d.withFolderRenamed("Memorise", "Hifz")!!
        assertEquals(listOf("Hifz", "Later"), d.folders)
        assertEquals("Hifz", d.entry(1, 1)?.folder)
        assertEquals("Later", d.entry(1, 3)?.folder)
        d = d.withFolderDeleted("Hifz")
        assertEquals(listOf("Later"), d.folders)
        assertNotNull(d.entry(1, 1))
        assertNull(d.entry(1, 1)?.folder)
        assertNull(d.entry(1, 2)?.folder)
    }

    @Test fun searchOverNoteAndSurahName() {
        val e = BookmarkEntry(2, 1, now, note = "Review the Tajweed rules")
        assertTrue(e.matches("tajweed", listOf("Al-Baqarah")))
        assertTrue(e.matches("baqarah", listOf("Al-Baqarah")))
        assertTrue(e.matches("", emptyList()))
        assertFalse(e.matches("nothing", listOf("Al-Baqarah")))
    }

    @Test fun legacySetMigratesWithoutLoss() {
        val d = BookmarkData.fromLegacy(setOf("2:255", "18:10", "bad"), now)
        assertEquals(listOf("18:10", "2:255").sorted(), d.bookmarks.map { it.key }.sorted())
        assertEquals(2, d.bookmarks.size)
        assertEquals("", d.entry(2, 255)?.note)
        assertEquals(0, d.entry(2, 255)?.highlight)
        assertNull(d.entry(2, 255)?.folder)
    }

    @Test fun toggleAddsAndRemoves() {
        val d = BookmarkData().toggle(2, 255, now)
        assertTrue(d.refs.contains("2:255"))
        assertFalse(d.toggle(2, 255, now).refs.contains("2:255"))
    }
}
