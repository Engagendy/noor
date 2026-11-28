package com.engagendy.noor

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ResumeStripTest {
    private fun hadith(at: Double, collection: String = "bukhari") =
        HadithResume(collection, 3, "1234", at)

    private fun build(
        readingAt: Double? = null, surah: Int = 0, ayah: Int = 0, listeningAt: Double = 0.0,
        hadith: HadithResume? = null, packReady: Boolean = true,
        matn: MatnResume? = null, cap: Int = 4,
    ) = ResumeStrip.build(readingAt, surah, ayah, listeningAt, hadith, { packReady },
                          matn, { it == "m1" }, cap).map { it.id }

    @Test fun mostRecentFirstWithCap() {
        val all = build(100.0, 2, 5, 300.0, hadith(200.0), matn = MatnResume("m1", 17, 400.0))
        assertEquals(listOf("matn", "listening", "hadith", "reading"), all)
        assertEquals(listOf("matn", "listening"),
            build(100.0, 2, 5, 300.0, hadith(200.0), matn = MatnResume("m1", 17, 400.0), cap = 2))
    }

    @Test fun unknownTimestampsKeepOldOrder() {
        assertEquals(listOf("hadith", "reading", "listening"),
            build(0.0, 1, 1, 0.0, hadith(50.0)))
    }

    @Test fun dropsWhatCannotBeOpened() {
        assertTrue(build(hadith = hadith(9.0), packReady = false,
                         matn = MatnResume("gone", 3, 8.0)).isEmpty())
        assertTrue(build(surah = 2, ayah = 0).isEmpty())
        assertTrue(build(hadith = hadith(9.0, "tirmidhi")).isEmpty())
    }

    @Test fun roundTripMatchesIos() {
        val h = hadith(1767225600.0)
        assertEquals("""{"at":1767225600,"book":3,"collection":"bukhari","number":"1234"}""", h.encoded())
        assertEquals(h, HadithResume.decode(h.encoded()))
        val m = MatnResume("m1", 17, 1767225600.0)
        assertEquals("""{"at":1767225600,"id":"m1","line":17}""", m.encoded())
        assertEquals(m, MatnResume.decode(m.encoded()))
    }

    @Test fun invalidDecodesToNull() {
        assertNull(HadithResume.decode(null))
        assertNull(HadithResume.decode("not json"))
        assertNull(HadithResume.decode("""{"at":5,"book":1,"collection":"nope","number":"1"}"""))
        assertNull(HadithResume.decode("""{"at":0,"book":1,"collection":"muslim","number":"1"}"""))
        assertNull(MatnResume.decode("""{"at":5,"id":"","line":3}"""))
        assertNull(MatnResume.decode("""{"at":5,"id":"m1","line":0}"""))
        assertNull(MatnResume.decode("""{"id":"m1","line":3}"""))
    }

    @Test fun deepLinks() {
        assertEquals(DeepLink.HadithContinue, DeepLink.parse("noor://hadith/continue"))
        assertEquals(DeepLink.LearnContinue, DeepLink.parse("noor://learn/continue"))
        assertEquals(DeepLink.Hifz, DeepLink.parse("noor://hifz"))
        assertEquals(DeepLink.Hifz, DeepLink.parse("NOOR://Hifz"))
        assertNull(DeepLink.parse("noor://hifz/review"))
        assertNull(DeepLink.parse("noor://learn"))
        assertNull(DeepLink.parse("noor://learn/continue/x"))
    }
}
