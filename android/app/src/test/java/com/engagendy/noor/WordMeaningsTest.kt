package com.engagendy.noor

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/// Parsing and anchoring of the word-meaning entries. Every Arabic string
/// here is ordinary, clearly NON-Quranic placeholder prose (CLAUDE.md hard
/// rule 1) — the matcher only compares letters, so any words exercise it.
class WordMeaningsTest {
    private val body = "ذهب الولد إلى المدرسة ۛ مع صديقه الجديد"

    @Test fun parsesEntriesAndContinuationLines() {
        val parsed = WordMeanings.parse(
            "﴿المدرسة﴾: مكان التعلم.\n\n﴿مع صديقه﴾: برفقة زميله\nتتمة الشرح")
        assertEquals(2, parsed.size)
        assertEquals("المدرسة" to "مكان التعلم.", parsed[0])
        assertEquals("مع صديقه", parsed[1].first)
        assertEquals("برفقة زميله\nتتمة الشرح", parsed[1].second)
    }

    @Test fun wordSpansSkipTokensWithoutLetters() {
        val spans = WordMeanings.wordSpans(body)
        // The lone pause mark is not a word: seven words, numbered 1…7.
        assertEquals(7, spans.size)
        assertEquals("مع", body.substring(spans[4].first, spans[4].last + 1))
    }

    @Test fun anchorsSingleWordPhraseAndDiacritics() {
        val words = WordMeanings.wordSpans(body).map { body.substring(it.first, it.last + 1) }
        val ranges = WordMeanings.anchor(
            listOf(
                "ٱلْمَدْرَسَةِ" to "x",        // marks + alef wasla + ta marbuta
                "مع صديقه" to "x",              // two words
                "وَلَد" to "x",                 // inside a word (concatenated match)
                "قمر" to "x"),                  // absent
            words)
        assertEquals(4..4, ranges[0])
        assertEquals(5..6, ranges[1])
        assertEquals(2..2, ranges[2])
        assertNull(ranges[3])
    }

    @Test fun phraseJoinedDifferentlyStillLands() {
        val words = WordMeanings.wordSpans(body).map { body.substring(it.first, it.last + 1) }
        // The edition glued two words together; the bundled text spaces them.
        assertEquals(5..6, WordMeanings.anchor(listOf("معصديقه" to "x"), words)[0])
    }

    @Test fun smallestRangeWinsForATappedWord() {
        val gloss = AyahGloss.build(body, listOf(
            "مع صديقه الجديد" to "العبارة",
            "صديقه" to "الكلمة"))
        assertEquals("الكلمة", gloss.at(6)?.meaning)
        assertEquals("العبارة", gloss.at(5)?.meaning)
        assertNull(gloss.at(1))
    }

    @Test fun cardTitleIsAnExactSliceOfTheBody() {
        val gloss = AyahGloss.build(body, listOf("المدرسة مع" to "x"))
        val range = gloss.at(4)!!.words!!
        val first = gloss.spans[range.first - 1]
        val last = gloss.spans[range.last - 1]
        // The pause mark between the two words stays exactly where it was.
        assertEquals("المدرسة ۛ مع", body.substring(first.first, last.last + 1))
    }
}
