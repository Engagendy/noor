package com.engagendy.noor

import java.io.File
import java.security.MessageDigest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/// The bundled similar-ayat references. Ayah NUMBERS only — no Quran text.
/// Mirrors Tests/NoorTests/SimilarAyatTests.swift.
class SimilarAyatTest {
    // The same constant is pinned on iOS: the two copies cannot drift.
    private val pinnedSha256 = "40306cef32d047168f587b371a8866b7f9296eb7d911ce79e19e30cf727d2d5e"

    // Gradle runs unit tests with the module directory (android/app) as cwd.
    private val file = File("src/main/assets/mutashabihat.json")
    private val table by lazy { SimilarAyat.parse(file.readText(Charsets.UTF_8)) }

    private fun name(b: SimilarAyat.Block) = "${b.surahId}:${b.from}-${b.to}"

    @Test fun bundledFileMatchesThePinnedHash() {
        val digest = MessageDigest.getInstance("SHA-256").digest(file.readBytes())
        assertEquals(pinnedSha256, digest.joinToString("") { "%02x".format(it) })
    }

    @Test fun everyReferenceIsValidSymmetricAndUnique() {
        val counts = AudioSources.ayahCounts
        assertEquals(114, counts.size)
        assertTrue(table.blockCount > 1000)
        val edges = HashSet<String>()
        for (entry in table.entries) {
            for (b in listOf(entry.block) + entry.similar) {
                assertTrue("unknown surah ${b.surahId}", b.surahId in 1..114)
                assertTrue("out of range ${name(b)}",
                           b.from >= 1 && b.from <= b.to && b.to <= counts[b.surahId - 1])
            }
            val own = HashSet<String>()
            for (b in entry.similar) {
                assertTrue("self reference ${name(b)}", name(b) != name(entry.block))
                assertTrue("duplicate ${name(entry.block)} -> ${name(b)}", own.add(name(b)))
                edges.add("${name(entry.block)}>${name(b)}")
            }
        }
        assertEquals(table.edgeCount, edges.size)
        for (edge in edges) {
            val (a, b) = edge.split(">")
            assertTrue("no reverse edge for $edge", "$b>$a" in edges)
        }
    }

    @Test fun anchorTwoFiftyEightAndSevenHundredSixtyOneAreLinkedBothWays() {
        val forward = table.lookup(2, 58)
        assertNotNull(forward)
        assertTrue(forward!!.similar.any { it.contains(7, 161) })
        val back = table.lookup(7, 161)
        assertNotNull(back)
        assertTrue(back!!.similar.any { it.contains(2, 58) })
        assertEquals(forward.similar.size, table.count(2, 58))
    }

    @Test fun lookupByAnAyahInTheMiddleOfABlock() {
        val block = table.entries.first { it.block.to - it.block.from >= 2 }.block
        val middle = block.from + 1
        assertTrue(middle < block.to)
        val lookup = table.lookup(block.surahId, middle)
        assertNotNull(lookup)
        assertTrue(lookup!!.span.from <= block.from && lookup.span.to >= block.to)
        assertTrue(lookup.similar.isNotEmpty())
    }

    @Test fun entriesOfASourceThatAppearedTwiceAreUnioned() {
        val json = """
            {"version":1,"source":"test","ayat":{
              "3:5-5":[{"s":4,"from":1,"to":1},{"s":4,"from":2,"to":2,"ctx":true}],
              "3:5-6":[{"s":4,"from":2,"to":2}]}}
        """.trimIndent()
        val t = SimilarAyat.parse(json)
        val lookup = t.lookup(3, 5)!!
        assertEquals(SimilarAyat.Block(3, 5, 6), lookup.span)
        assertEquals(listOf(1, 2), lookup.similar.map { it.from })
        assertTrue("ctx survives when edges merge", lookup.similar[1].ctx)
        assertNull(t.lookup(3, 7))
        assertNull(t.lookup(9, 1))
    }

    @Test fun noDuplicateSourceBlocks() {
        val names = table.entries.map { name(it.block) }
        assertEquals(names.size, names.toSet().size)
    }

    @Test fun contextAyahAtTheLastAyahOfASurahIsNothing() {
        val counts = AudioSources.ayahCounts
        assertNull(SimilarAyat.Block(2, 286, 286, ctx = true).nextAyah(counts[1]))
        assertEquals(59, SimilarAyat.Block(2, 58, 58, ctx = true).nextAyah(counts[1]))
        assertEquals(61, SimilarAyat.Block(2, 58, 60, ctx = true).nextAyah(286))
        for (entry in table.entries) for (b in entry.similar.filter { it.ctx }) {
            val next = b.nextAyah(counts[b.surahId - 1])
            if (next != null) assertTrue(next <= counts[b.surahId - 1])
            else assertFalse(b.to < counts[b.surahId - 1])
        }
    }
}
