package com.engagendy.noor

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.security.MessageDigest

/// The hifz tracker: range algebra, stats, review scheduling, JSON and the
/// backup section. Same cases as iOS Tests/NoorTests/HifzTests.swift. Ayah
/// NUMBERS only; no Quran text anywhere.
class HifzTest {
    private val ayahCounts = listOf(
        7,286,200,176,120,165,206,75,129,109,123,111,43,52,99,128,111,110,98,135,112,78,118,64,77,227,
        93,88,69,60,34,30,73,54,45,83,182,88,75,85,54,53,89,59,37,35,38,29,18,45,60,49,62,55,78,96,29,
        22,24,13,14,11,11,18,12,12,30,52,52,44,28,28,20,56,40,31,50,40,46,42,29,19,36,25,22,17,19,26,
        30,20,15,21,11,8,8,19,5,8,8,11,11,8,3,9,5,4,7,3,6,3,5,4,5,6)
    private val fixtureSha256 = "bbf29ff3f5dc9449d131a90d4741b54da321aaba641fda0182a4f7accf6764e1"

    /// The real ayah counts, 604 pages of 10 ayat each (the last takes the
    /// remainder) and 30 juz of 208 ayat: same synthetic table as iOS.
    private val geo: HifzGeometry = run {
        val prefix = IntArray(115)
        for (i in 0 until 114) prefix[i + 1] = prefix[i] + ayahCounts[i]
        fun position(global: Int): Pair<Int, Int> {
            val surah = (0 until 114).last { prefix[it] <= global } + 1
            return surah to (global - prefix[surah - 1] + 1)
        }
        HifzGeometry.of(ayahCounts, (0 until 604).map { position(it * 10) },
                        (0 until 30).map { position(it * 208) })!!
    }

    private fun ranges(state: HifzState, surah: Int): List<List<Int>> =
        (state.surahs[surah] ?: emptyList()).map { listOf(it.from, it.to) }

    private fun decode(json: String) = BackupFile.decode(json.toByteArray(Charsets.UTF_8), ayahCounts)

    // MARK: ranges

    @Test fun adjacentRangesMerge() {
        var s = HifzState()
        s = s.mark(2, 1, 5, geo).mark(2, 6, 10, geo)
        assertEquals(listOf(listOf(1, 10)), ranges(s, 2))
        s = s.mark(2, 255, 255, geo)
        assertEquals(listOf(listOf(1, 10), listOf(255, 255)), ranges(s, 2))
        s = s.mark(2, 12, 20, geo)
        assertEquals(listOf(listOf(1, 10), listOf(12, 20), listOf(255, 255)), ranges(s, 2))
        s = s.mark(2, 11, 11, geo)
        assertEquals(listOf(listOf(1, 20), listOf(255, 255)), ranges(s, 2))
    }

    @Test fun overlappingRangesMerge() {
        var s = HifzState().mark(3, 10, 20, geo).mark(3, 15, 30, geo).mark(3, 2, 12, geo)
        assertEquals(listOf(listOf(2, 30)), ranges(s, 3))
        s = s.mark(3, 5, 6, geo)
        assertEquals(listOf(listOf(2, 30)), ranges(s, 3))
    }

    @Test fun unmarkFromTheMiddleSplits() {
        var s = HifzState().mark(2, 1, 10, geo).unmark(2, 4, 6, geo)
        assertEquals(listOf(listOf(1, 3), listOf(7, 10)), ranges(s, 2))
        s = s.unmark(2, 1, 1, geo)
        assertEquals(listOf(listOf(2, 3), listOf(7, 10)), ranges(s, 2))
        s = s.unmark(2, 9, 50, geo)
        assertEquals(listOf(listOf(2, 3), listOf(7, 8)), ranges(s, 2))
        assertTrue(s.isMemorized(2, 8))
        assertFalse(s.isMemorized(2, 9))
    }

    @Test fun unmarkingEverythingRemovesTheSurahKey() {
        var s = HifzState().mark(112, 1, 4, geo, now = 1_000).unmark(112, 1, 4, geo)
        assertNull(s.surahs[112])
        assertTrue(s.isEmpty)
        assertEquals(0, s.startedAt)
        s = s.mark(112, 2, 3, geo).unmark(112, 1, 4, geo).unmark(5, 1, 4, geo)
        assertTrue(s.isEmpty)
    }

    @Test fun rangesAreClampedToTheSurahsAyahCount() {
        var s = HifzState().mark(1, 1, 50, geo)
        assertEquals(listOf(listOf(1, 7)), ranges(s, 1))
        s = s.mark(1, 8, 20, geo).mark(0, 1, 2, geo).mark(115, 1, 2, geo).mark(112, 0, 2, geo)
        assertEquals(listOf(listOf(1, 2)), ranges(s, 112))
        s = s.mark(114, 5, 2, geo)
        assertEquals(listOf(listOf(2, 5)), ranges(s, 114))
        assertEquals(listOf(1, 112, 114), s.surahs.keys.sorted())
    }

    // MARK: stats

    @Test fun statsTotalsAndFractions() {
        assertEquals(6236, geo.total)
        var s = HifzState().mark(1, 1, 7, geo).mark(112, 1, 4, geo).mark(2, 1, 30, geo)
        assertEquals(41, s.memorizedCount)
        assertEquals(30, s.memorizedCount(2))
        assertEquals(1.0, s.fraction(1, geo), 0.0)
        assertEquals(30.0 / 286.0, s.fraction(2, geo), 1e-12)
        assertEquals(0.0, s.fraction(3, geo), 0.0)
        assertEquals(0, s.percent(geo))
        val juz = s.juzFractions(geo)
        assertEquals(30, juz.size)
        assertEquals(37.0 / 208.0, juz[0], 1e-12)
        assertEquals(0.0, juz[1], 0.0)
        assertTrue(juz[29] > 0)
        for (surah in 1..114) s = s.mark(surah, 1, geo.count(surah), geo)
        assertEquals(6236, s.memorizedCount)
        assertEquals(100, s.percent(geo))
        assertEquals(List(30) { 1.0 }, s.juzFractions(geo))
    }

    @Test fun reviewPagesAreThePagesHoldingMemorizedAyat() {
        var s = HifzState().mark(1, 1, 7, geo)
        assertEquals(listOf(1), s.reviewPages(geo))
        s = s.mark(2, 1, 4, geo)
        assertEquals(listOf(1, 2), s.reviewPages(geo))
        s = s.mark(2, 255, 255, geo)
        assertEquals(listOf(1, 2, 27), s.reviewPages(geo))
        assertEquals(listOf("2:4"), s.memorizedAyatOnPage(2, geo).map { "${it.first}:${it.second}" })
        assertEquals(geo.total - 1, geo.pageRange(604).last)
    }

    // MARK: review scheduling

    @Test fun intervalsPerLevel() {
        assertEquals(listOf(1, 2, 4, 7, 15, 30), (0..5).map { HifzState.interval(it) })
    }

    @Test fun dueDayForEveryLevel() {
        listOf(1, 2, 4, 7, 15, 30).forEachIndexed { level, interval ->
            val s = HifzState().mark(1, 1, 7, geo).copy(reviews = mapOf(1 to HifzReview(1_000, level)))
            assertEquals(1_000 + interval, s.dueDay(1))
            assertTrue("level $level early", s.due(1_000 + interval - 1, geo).isEmpty())
            assertEquals("level $level on the day", listOf(1), s.due(1_000 + interval, geo).map { it.page })
            assertEquals("level $level late", listOf(1), s.due(1_000 + interval + 40, geo).map { it.page })
        }
    }

    @Test fun aPageWithNoRecordIsDueImmediatelyAndOrderingIsMostOverdueFirst() {
        var s = HifzState().mark(1, 1, 7, geo).mark(2, 1, 4, geo).mark(2, 255, 255, geo).mark(3, 1, 1, geo)
        assertEquals(listOf(1, 2, 27, 30), s.due(5, geo).map { it.page })
        assertEquals(listOf<Int?>(null, null, null, null), s.due(5, geo).map { it.dueDay })
        s = s.copy(reviews = mapOf(27 to HifzReview(90, 0), 2 to HifzReview(80, 1), 30 to HifzReview(99, 0)))
        val due = s.due(100, geo)
        assertEquals(listOf(2, 27, 30, 1), due.map { it.page })
        assertEquals(listOf<Int?>(82, 91, 100, null), due.map { it.dueDay })
        assertEquals(listOf<Int?>(80, 90, 99, null), due.map { it.lastDay })
        assertEquals(listOf(2, 1), s.due(90, geo).map { it.page })
    }

    @Test fun ratings() {
        var s = HifzState().mark(1, 1, 7, geo)
        val levels = ArrayList<Int>()
        repeat(7) {
            s = s.record(1, HifzRating.SOLID, 200)
            levels.add(s.reviews[1]!!.level)
        }
        assertEquals(listOf(1, 2, 3, 4, 5, 5, 5), levels)
        assertEquals(200, s.reviews[1]?.last)
        assertEquals(230, s.dueDay(1))
        s = s.record(1, HifzRating.SHAKY, 231)
        assertEquals(HifzReview(231, 5), s.reviews[1])
        s = s.copy(reviews = mapOf(1 to HifzReview(231, 3))).record(1, HifzRating.SHAKY, 240)
        assertEquals(HifzReview(240, 3), s.reviews[1])
        s = s.record(1, HifzRating.FORGOT, 250)
        assertEquals(HifzReview(250, 0), s.reviews[1])
        assertEquals(251, s.dueDay(1))
        s = s.copy(reviews = emptyMap()).record(1, HifzRating.SHAKY, 5)
        assertEquals(HifzReview(5, 0), s.reviews[1])
        s = s.copy(reviews = emptyMap()).record(1, HifzRating.SOLID, 5)
        assertEquals(HifzReview(5, 1), s.reviews[1])
        s = s.record(0, HifzRating.SOLID, 5).record(605, HifzRating.SOLID, 5)
        assertEquals(listOf(1), s.reviews.keys.sorted())
    }

    @Test fun reviewRecordIsDroppedWhenItsPageEmpties() {
        var s = HifzState().mark(1, 1, 7, geo).mark(2, 255, 255, geo)
            .record(1, HifzRating.SOLID, 10).record(27, HifzRating.SOLID, 10)
        s = s.unmark(1, 1, 3, geo)
        assertEquals(listOf(1, 27), s.reviews.keys.sorted())
        s = s.unmark(2, 255, 255, geo)
        assertEquals(listOf(1), s.reviews.keys.sorted())
        s = s.unmark(1, 4, 7, geo)
        assertTrue(s.reviews.isEmpty())
        assertTrue(s.isEmpty)
    }

    @Test fun epochDays() {
        assertEquals(0, HifzDay.epochDay(1970, 1, 1))
        assertEquals(-1, HifzDay.epochDay(1969, 12, 31))
        assertEquals(11_017, HifzDay.epochDay(2000, 3, 1))
        assertEquals(19_782, HifzDay.epochDay(2024, 2, 29))
        assertEquals(20_785, HifzDay.epochDay(2026, 11, 28))
        assertEquals(47_541, HifzDay.epochDay(2100, 3, 1))
    }

    // MARK: JSON

    @Test fun jsonRoundTripWithTheExactPinnedString() {
        val s = HifzState(
            surahs = mapOf(112 to listOf(HifzRange(1, 4)),
                           2 to listOf(HifzRange(1, 5), HifzRange(255, 255))),
            reviews = mapOf(12 to HifzReview(20_500, 2)),
            startedAt = 1_767_225_600)
        val pinned = """{"surahs":{"2":[[1,5],[255,255]],"112":[[1,4]]},"reviews":{"12":{"last":20500,"level":2}},"startedAt":1767225600}"""
        assertEquals(pinned, s.encoded())
        assertEquals(s, HifzState.decode(pinned, ayahCounts))
        assertEquals("""{"surahs":{},"reviews":{},"startedAt":0}""", HifzState().encoded())
        assertEquals(HifzState(), HifzState.decode(HifzState().encoded(), ayahCounts))
        assertNull(HifzState.decode("[1,2]", ayahCounts))
        assertNull(HifzState.decode(null, ayahCounts))
    }

    @Test fun parseDropsAndCountsInvalidEntries() {
        val json = """
        {"surahs":{"1":[[1,7]],"2":[[1,5],[6,10],[255,255],[40,30],[280,290],[0,3],[1],[1,2,3],["a",2],[1.5,2]],
                   "0":[[1,1]],"115":[[1,1]],"x":[[1,1]],"٢":[[1,1]],"3":"nope"},
         "reviews":{"1":{"last":5,"level":0},"2":{"last":5,"level":6},"3":{"last":5,"level":-1},
                    "0":{"last":5,"level":0},"605":{"last":5,"level":0},"4":{"last":-1,"level":0},"5":3},
         "startedAt":-4}
        """
        val (state, dropped) = HifzState.parse(JSONObject(json), ayahCounts)!!
        assertEquals(listOf(listOf(1, 7)), ranges(state, 1))
        assertEquals(listOf(listOf(1, 10), listOf(255, 255)), ranges(state, 2))
        assertEquals(listOf(1, 2), state.surahs.keys.sorted())
        assertEquals(mapOf(1 to HifzReview(5, 0)), state.reviews)
        assertEquals(0, state.startedAt)
        assertEquals(7 + 5 + 6 + 1, dropped)
    }

    // MARK: backup

    @Test fun hifzFixtureIsUnchangedAndDecodes() {
        val raw = javaClass.classLoader!!.getResourceAsStream("noor-backup-v1-hifz.json")!!.use { it.readBytes() }
        val hash = MessageDigest.getInstance("SHA-256").digest(raw).joinToString("") { "%02x".format(it) }
        assertEquals(fixtureSha256, hash)
        val file = BackupFile.decode(raw, ayahCounts)
        val hifz = file.data.hifz
        assertNotNull(hifz)
        // Dropped: [40,30], [280,290], surah "115", surah "x", level 6, page 605.
        assertEquals(6, file.skipped)
        assertEquals(listOf(listOf(1, 7)), ranges(hifz!!, 1))
        assertEquals(listOf(listOf(1, 10), listOf(255, 255)), ranges(hifz, 2))
        assertEquals(listOf(listOf(1, 4)), ranges(hifz, 112))
        assertEquals(mapOf(1 to HifzReview(20_500, 2), 49 to HifzReview(20_490, 0)), hifz.reviews)
        assertEquals(1_767_225_600, hifz.startedAt)
        assertNull(file.data.prayerLog)
    }

    @Test fun backupEncodeDecodeRoundTripAndMalformedSection() {
        val s = HifzState().mark(2, 1, 5, geo, now = 77).record(1, HifzRating.SOLID, 300)
        val file = BackupFile(1, "android", "1", BackupData(hifz = s))
        val back = BackupFile.decode(BackupFile.encode(file).toByteArray(), ayahCounts)
        assertEquals(s, back.data.hifz)
        try {
            decode("""{"format":"noor-backup","version":1,"data":{"hifz":[1]}}""")
            org.junit.Assert.fail("expected MALFORMED")
        } catch (e: BackupException) {
            assertEquals(BackupException.Kind.MALFORMED, e.kind)
        }
        assertEquals(5, BackupSummary.of(back).hifzAyat)
    }

    @Test fun mergeIsUnionAndLaterReviewWins() {
        val local = HifzState().mark(2, 1, 5, geo, now = 500).mark(112, 1, 4, geo, now = 500)
            .copy(reviews = mapOf(1 to HifzReview(100, 3), 2 to HifzReview(100, 1)))
        var imported = HifzState().mark(2, 6, 9, geo, now = 400).mark(2, 255, 255, geo).mark(1, 1, 7, geo)
            .copy(reviews = mapOf(
                1 to HifzReview(90, 5),      // older: local stays
                2 to HifzReview(100, 5),     // tie: local stays
                27 to HifzReview(120, 2),    // new page
                400 to HifzReview(999, 0)))  // page holds nothing: pruned
        val merged = HifzState.merged(local, imported, geo)
        assertEquals(listOf(listOf(1, 9), listOf(255, 255)), ranges(merged, 2))
        assertEquals(listOf(listOf(1, 4)), ranges(merged, 112))
        assertEquals(listOf(listOf(1, 7)), ranges(merged, 1))
        assertEquals(mapOf(1 to HifzReview(100, 3), 2 to HifzReview(100, 1), 27 to HifzReview(120, 2)),
                     merged.reviews)
        assertEquals(400, merged.startedAt)
        imported = imported.copy(reviews = imported.reviews + (1 to HifzReview(101, 0)))
        assertEquals(HifzReview(101, 0), HifzState.merged(local, imported, geo).reviews[1])
    }
}
