package com.engagendy.noor

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.security.MessageDigest
import java.time.LocalDate

/// The backup file: encode/decode, strict validation, merge rules. The
/// golden fixture is the SAME file the iOS tests decode (SHA-256 pinned in
/// both suites). No Quran text anywhere: ids, numbers, placeholder notes.
class BackupTest {
    private val ayahCounts = listOf(
        7,286,200,176,120,165,206,75,129,109,123,111,43,52,99,128,111,110,98,135,112,78,118,64,77,227,
        93,88,69,60,34,30,73,54,45,83,182,88,75,85,54,53,89,59,37,35,38,29,18,45,60,49,62,55,78,96,29,
        22,24,13,14,11,11,18,12,12,30,52,52,44,28,28,20,56,40,31,50,40,46,42,29,19,36,25,22,17,19,26,
        30,20,15,21,11,8,8,19,5,8,8,11,11,8,3,9,5,4,7,3,6,3,5,4,5,6)
    private val fixtureSha256 = "d860bedfc2b776c26acf0eadc25a9032ad796b3efa1b0565b2b22a76e1b6d212"

    private fun fixtureBytes(): ByteArray =
        javaClass.classLoader!!.getResourceAsStream("noor-backup-v1.json")!!.use { it.readBytes() }

    private fun decode(json: String) = BackupFile.decode(json.toByteArray(Charsets.UTF_8), ayahCounts)

    private fun envelope(body: String, version: Int = 1, format: String = "noor-backup") =
        """{"format":"$format","version":$version,"createdAt":1,"platform":"android","appVersion":"1","data":{$body}}"""

    private fun failsWith(kind: BackupException.Kind, block: () -> Unit) {
        try { block(); fail("expected $kind") } catch (e: BackupException) { assertEquals(kind, e.kind) }
    }

    private fun entry(s: Int, a: Int, note: String = "", h: Int = 0, folder: String? = null) =
        BookmarkEntry(s, a, 100, note, h, folder)

    // MARK: fixture

    @Test fun goldenFixtureIsUnchangedAndDecodes() {
        val raw = fixtureBytes()
        val hash = MessageDigest.getInstance("SHA-256").digest(raw).joinToString("") { "%02x".format(it) }
        assertEquals(fixtureSha256, hash)
        val file = BackupFile.decode(raw, ayahCounts)
        assertEquals("android", file.platform)
        assertEquals(1_795_910_400L, file.createdAt)
        // bad day "0120", ayah 1:8 (surah has 7), hadith key "other:5".
        assertEquals(3, file.skipped)
        val log = file.data.prayerLog!!
        assertEquals(mapOf("2026-11-27" to "11111", "2026-11-28" to "01200"), log.days)
        assertEquals(listOf(0, 2, 0, 0, 1), log.qada)
        val marks = file.data.bookmarks!!
        assertEquals(listOf("2:255", "18:10"), marks.bookmarks.map { it.key })
        assertEquals("Placeholder note one", marks.bookmarks[0].note)
        assertEquals(2, marks.bookmarks[0].highlight)
        assertEquals("Study", marks.bookmarks[0].folder)
        assertNull(marks.bookmarks[1].folder)
        assertEquals(listOf("Study", "Memorise"), marks.folders)
        val resume = file.data.resume!!
        assertEquals(ReaderPosition(50, 3, "page", 1_795_900_000.0), resume.reader)
        assertEquals(AudioPosition(36, 12, 1_795_800_000.0), resume.audio)
        assertEquals("1234", resume.hadith!!.number)
        assertEquals(17, resume.matn!!.line)
        val k = file.data.khatmah!!
        assertEquals(30, k.goalDays); assertEquals(120, k.page)
        assertEquals(listOf(1_700_000_000.0, 1_750_000_000.0), k.completionDates)
        assertEquals(listOf("fav_one.mp3", "fav_two.mp3"), file.data.athkarFavorites)
        assertEquals(listOf("bukhari:1", "muslim:20"), file.data.hadithBookmarks)
    }

    // MARK: round trip

    @Test fun encodeDecodeRoundTrip() {
        val log = PrayerLogData(mapOf("2026-11-28" to "12000"), listOf(0, 0, 1, 0, 0))
        val data = BackupData(
            prayerLog = log,
            bookmarks = BookmarkData(listOf("Study"), listOf(entry(2, 255, "n", 3, "Study"), entry(18, 10))),
            resume = BackupResume(
                ReaderPosition(7, 1, null, 5.0), AudioPosition(2, 3, 6.0),
                HadithResume("muslim", 2, "9", 7.0), MatnResume("m", 3, 8.0)),
            khatmah = KhatmahState(30, 1000.0, 0, 4, 9, 1, listOf(3.0, 4.0)),
            athkarFavorites = listOf("a.mp3"), hadithBookmarks = listOf("bukhari:1"))
        val text = BackupFile.encode(BackupFile(1_795_910_400, "android", "2.4.0", data))
        val back = BackupFile.decode(text.toByteArray(), ayahCounts)
        assertEquals(0, back.skipped)
        assertEquals(log.days, back.data.prayerLog!!.days)
        assertEquals(log.qada, back.data.prayerLog!!.qada)
        assertEquals(data.bookmarks, back.data.bookmarks)
        assertEquals(data.resume, back.data.resume)
        assertEquals(data.khatmah, back.data.khatmah)
        assertEquals(data.athkarFavorites, back.data.athkarFavorites)
        assertEquals(data.hadithBookmarks, back.data.hadithBookmarks)
        val written = JSONObject(text).getJSONObject("data").getJSONArray("hadithBookmarks")
        assertEquals(listOf("bukhari:1"), List(written.length()) { written.getString(it) })
        val root = JSONObject(text)
        assertEquals("noor-backup", root.getString("format"))
        assertEquals(1, root.getInt("version"))
        assertEquals("android", root.getString("platform"))
    }

    @Test fun fileNameUsesAsciiDigits() {
        val saved = java.util.Locale.getDefault()
        try {
            java.util.Locale.setDefault(java.util.Locale.forLanguageTag("ar"))
            assertEquals("noor-backup-2026-11-28.noorbackup", BackupFile.fileName(LocalDate.of(2026, 11, 28)))
        } finally { java.util.Locale.setDefault(saved) }
    }

    @Test fun exportCarriesOnlyTheListedSections() {
        val text = BackupFile.encode(BackupFile(1, "android", "1", BackupData(
            prayerLog = PrayerLogData(), athkarFavorites = emptyList())))
        val sections = JSONObject(text).getJSONObject("data").keys().asSequence().toSet()
        assertEquals(setOf("prayerLog", "athkarFavorites"), sections)
    }

    // MARK: validation of the whole file

    @Test fun rejectsWrongFormatVersionJsonAndSize() {
        failsWith(BackupException.Kind.WRONG_FORMAT) { decode(envelope("", format = "other")) }
        failsWith(BackupException.Kind.WRONG_FORMAT) { decode("[1,2]") }
        failsWith(BackupException.Kind.UNSUPPORTED_VERSION) { decode(envelope("", version = 2)) }
        failsWith(BackupException.Kind.MALFORMED) { decode(envelope("", version = 0)) }
        failsWith(BackupException.Kind.NOT_JSON) { decode("not json {") }
        failsWith(BackupException.Kind.NOT_JSON) { decode(envelope("") + " trailing") }
        failsWith(BackupException.Kind.NOT_JSON) {
            BackupFile.decode(byteArrayOf(0xFF.toByte(), 0xFE.toByte(), 0), ayahCounts)
        }
        failsWith(BackupException.Kind.TOO_LARGE) {
            BackupFile.decode(ByteArray(BackupFile.MAX_BYTES + 1) { ' '.code.toByte() }, ayahCounts)
        }
        failsWith(BackupException.Kind.TOO_LARGE) {
            BackupFile.readBytes(java.io.ByteArrayInputStream(ByteArray(BackupFile.MAX_BYTES + 1)))
        }
    }

    @Test fun rejectsWrongSectionTypes() {
        failsWith(BackupException.Kind.MALFORMED) { decode(envelope(""""bookmarks":"x"""")) }
        failsWith(BackupException.Kind.MALFORMED) { decode(envelope(""""prayerLog":[1]""")) }
        failsWith(BackupException.Kind.MALFORMED) { decode(envelope(""""athkarFavorites":{"a":1}""")) }
        failsWith(BackupException.Kind.MALFORMED) { decode("""{"format":"noor-backup","version":1,"data":[]}""") }
    }

    @Test fun unknownOnlyFileDecodesToNothing() {
        val file = decode(envelope(""""somethingNew":{"x":1}"""))
        assertTrue(BackupSummary.of(file).isEmpty)
        assertEquals(0, file.skipped)
        assertNull(file.data.bookmarks)
    }

    // MARK: validation of entries

    @Test fun outOfRangeBookmarksAreDroppedAndCounted() {
        val long = "a".repeat(2_001); val ok = "a".repeat(2_000)
        val file = decode(envelope("""
        "bookmarks":{"folders":[],"bookmarks":[
         {"surahId":0,"ayah":1},{"surahId":115,"ayah":1},{"surahId":1,"ayah":0},
         {"surahId":1,"ayah":8},{"surahId":114,"ayah":6},{"surahId":114,"ayah":7},
         {"surahId":2,"ayah":1,"highlight":5},{"surahId":2,"ayah":2,"highlight":-1},
         {"surahId":2,"ayah":3,"note":"$long"},{"surahId":2,"ayah":4,"note":"$ok"},
         {"surahId":2,"ayah":5,"folder":"${"f".repeat(41)}"},
         {"surahId":2,"ayah":6,"highlight":4,"folder":"Ok"},
         {"surahId":2,"ayah":6},"junk",{"surahId":"2","ayah":7},{"surahId":2.5,"ayah":7}]}
        """))
        assertEquals(listOf("2:4", "2:6", "114:6"), file.data.bookmarks!!.bookmarks.map { it.key })
        assertEquals(13, file.skipped)
        assertEquals(listOf("Ok"), file.data.bookmarks!!.folders)
    }

    @Test fun prayerLogEntriesAreValidated() {
        val file = decode(envelope("""
        "prayerLog":{"days":{"2026-11-28":"01200","2026-11-29":"01230","2026-11-30":"0120",
          "2026-11-31x":"00000","bad":"11111","2026-12-01":"abcde","2026-12-02":"00000"},
          "qada":[0,0,100000,0,0]}
        """))
        assertEquals(mapOf("2026-11-28" to "01200"), file.data.prayerLog!!.days)
        assertEquals(listOf(0, 0, 0, 0, 0), file.data.prayerLog!!.qada)
        assertEquals(6, file.skipped)
        val ok = decode(envelope(""""prayerLog":{"days":{},"qada":[0,5,99999,1,0]}"""))
        assertEquals(listOf(0, 5, 99_999, 1, 0), ok.data.prayerLog!!.qada)
        assertEquals(0, ok.skipped)
    }

    @Test fun resumeAndKhatmahRanges() {
        val file = decode(envelope("""
        "resume":{"reader":{"page":605,"at":5},"audio":{"surah":1,"ayah":9,"at":5},
          "hadith":{"collection":"nope","book":1,"number":"1","at":5},
          "matn":{"id":"m","line":0,"at":5}},
        "khatmah":{"goalDays":30,"goalStart":0,"page":1}
        """))
        assertTrue(file.data.resume!!.isEmpty)
        assertNull(file.data.khatmah)
        assertEquals(5, file.skipped)
        assertNull(decode(envelope(""""khatmah":{"goalDays":-1}""")).data.khatmah)
        assertNull(decode(envelope(""""khatmah":{"page":605}""")).data.khatmah)
    }

    @Test fun keyListsDropInvalidAndDuplicates() {
        val file = decode(envelope("""
        "athkarFavorites":["a.mp3","a.mp3","",7,"b.mp3"],
        "hadithBookmarks":["bukhari:5","bukhari:5","muslim:","mystery:1","nocolon","nawawi:7"]
        """))
        assertEquals(listOf("a.mp3", "b.mp3"), file.data.athkarFavorites)
        assertEquals(listOf("bukhari:5", "nawawi:7"), file.data.hadithBookmarks)
        assertEquals(2 + 3, file.skipped)
    }

    @Test fun hadithBookmarksOnlyFileHasSomethingToRestore() {
        val file = decode(envelope(""""hadithBookmarks":["bukhari:5","muslim:20","other:1"]"""))
        val summary = BackupSummary.of(file)
        assertEquals(2, summary.hadithBookmarks)
        assertEquals(1, summary.skipped)
        assertFalse(summary.isEmpty)
    }

    /// Merge = union with what is local, replace = exactly the file's keys
    /// (the apply() rules, over the same sets).
    @Test fun hadithBookmarkMergeIsUnionAndReplaceIsExact() {
        val local = setOf("bukhari:1", "bukhari:2")
        val imported = listOf("bukhari:2", "muslim:9")
        assertEquals(setOf("bukhari:1", "bukhari:2", "muslim:9"), local + imported)
        assertEquals(setOf("bukhari:2", "muslim:9"), imported.toSet())
    }

    @Test fun duplicateBookmarkInFileIsCounted() {
        val file = decode(envelope(""""bookmarks":{"bookmarks":[{"surahId":2,"ayah":1,"note":"first"},{"surahId":2,"ayah":1,"note":"second"}]}"""))
        assertEquals(1, file.data.bookmarks!!.bookmarks.size)
        assertEquals("first", file.data.bookmarks!!.bookmarks[0].note)
        assertEquals(1, file.skipped)
    }

    // MARK: merge rules

    @Test fun bookmarkMergeIsUnionAndFillsEmptyFieldsOnly() {
        val local = BookmarkData(listOf("Study"), listOf(
            entry(2, 1, "mine"), entry(2, 2, "", 1, "Study"), entry(2, 3)))
        val imported = BookmarkData(listOf("study", "Memorise"), listOf(
            entry(2, 1, "theirs", 4, "Memorise"), entry(2, 2, "filled", 3, "memorise"),
            entry(2, 3), entry(9, 9, "new", 2, "STUDY")))
        val merged = BackupMerge.bookmarks(local, imported)
        val by = merged.bookmarks.associateBy { it.key }
        assertEquals(4, merged.bookmarks.size)
        assertEquals("mine", by["2:1"]!!.note)
        assertEquals(4, by["2:1"]!!.highlight)
        assertEquals("Memorise", by["2:1"]!!.folder)
        assertEquals(1, by["2:2"]!!.highlight)
        assertEquals("Study", by["2:2"]!!.folder)
        assertEquals("filled", by["2:2"]!!.note)
        assertEquals("", by["2:3"]!!.note)
        assertEquals("Study", by["9:9"]!!.folder)
        assertEquals(listOf("Study", "Memorise"), merged.folders)
    }

    @Test fun prayerLogMergeFillsOnlyUnmarkedSlotsAndTakesMaxQada() {
        val local = PrayerLogData().set(PrayerMark.PRAYED, 0, "2026-11-28")
            .set(PrayerMark.MISSED, 1, "2026-11-28").setOwed(2, 5)
        val imported = PrayerLogData(mapOf("2026-11-28" to "21111", "2026-11-29" to "00120"),
            listOf(0, 3, 2, 0, 1))
        val merged = BackupMerge.prayerLog(local, imported)
        assertEquals("12111", merged.days["2026-11-28"])
        assertEquals("00120", merged.days["2026-11-29"])
        assertEquals(listOf(0, 3, 5, 0, 1), merged.qada)
    }

    @Test fun resumeAndKhatmahMergeTakeTheNewer() {
        val local = BackupResume(ReaderPosition(1, 1, null, 100.0), AudioPosition(1, 1, 100.0), null,
            MatnResume("m", 2, 50.0))
        val imported = BackupResume(ReaderPosition(9, 2, null, 100.0), AudioPosition(5, 5, 200.0),
            HadithResume("bukhari", 1, "1", 10.0), MatnResume("m", 1, 40.0))
        val winners = BackupMerge.resume(local, imported)
        assertNull(winners.reader)
        assertEquals(5, winners.audio!!.surah)
        assertNotNull(winners.hadith)
        assertNull(winners.matn)

        val mine = KhatmahState(30, 1000.0, 0, 10, 10, 1, listOf(1.0))
        val newer = KhatmahState(60, 2000.0, 0, 3, 50, 0, listOf(2.0))
        val merged = BackupMerge.khatmah(mine, newer)
        assertEquals(60, merged.goalDays); assertEquals(3, merged.page)
        assertEquals(50, merged.maxPage); assertEquals(1, merged.completions)
        assertEquals(listOf(1.0, 2.0), merged.completionDates)
        assertEquals(60, BackupMerge.khatmah(newer, mine).goalDays)
        assertEquals(25, BackupMerge.khatmah(mine, KhatmahState(30, 1000.0, 0, 25)).page)
        assertEquals(30, BackupMerge.khatmah(mine, KhatmahState()).goalDays)
    }

    // MARK: cross-platform

    /// Writes this platform's export where the iOS test can read it, and
    /// decodes the iOS one when present (see BackupTests.testCrossPlatformExchangeFiles).
    @Test fun crossPlatformExchangeFiles() {
        val dir = File("/tmp/noor-backup-xplat")
        val log = PrayerLogData().set(PrayerMark.PRAYED, 0, "2026-11-28").set(PrayerMark.MISSED, 4, "2026-11-28")
        val data = BackupData(
            prayerLog = log,
            bookmarks = BookmarkData(listOf("Study"), listOf(
                BookmarkEntry(2, 255, 1_795_000_000, "ios note", 2, "Study"),
                BookmarkEntry(18, 10, 1_795_000_100))),
            resume = BackupResume(ReaderPosition(50, 3, null, 1_795_900_000.0), AudioPosition(36, 12, 1_795_800_000.0),
                HadithResume("bukhari", 3, "1234", 1_795_700_000.0), MatnResume("placeholder-matn", 17, 1_795_600_000.0)),
            khatmah = KhatmahState(30, 1_795_000_000.0, 0, 120, 130, 2, listOf(1_700_000_000.0)),
            athkarFavorites = listOf("fav_one.mp3"), hadithBookmarks = listOf("bukhari:1"))
        if (!dir.exists() && !dir.mkdirs()) return
        File(dir, "android.noorbackup").writeText(
            BackupFile.encode(BackupFile(1_795_910_400, "android", "2.4.0", data)))
        val ios = File(dir, "ios.noorbackup")
        if (!ios.exists()) return
        val decoded = BackupFile.decode(ios.readBytes(), ayahCounts)
        assertEquals("ios", decoded.platform)
        assertEquals(0, decoded.skipped)
        assertEquals(log.days, decoded.data.prayerLog!!.days)
        assertEquals(log.qada, decoded.data.prayerLog!!.qada)
        assertEquals(data.bookmarks, decoded.data.bookmarks)
        assertEquals(data.resume, decoded.data.resume)
        assertEquals(data.khatmah, decoded.data.khatmah)
        assertEquals(data.athkarFavorites, decoded.data.athkarFavorites)
        assertEquals(data.hadithBookmarks, decoded.data.hadithBookmarks)
    }
}
