package com.engagendy.noor

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/// Every Arabic string here is ordinary placeholder prose shaped like the
/// patterns — never a real hadith and never Quran text.
class MatnEmphasisTest {
    private fun bold(text: String): List<String> =
        MatnEmphasis.ranges(text).map { text.substring(it.first, it.last + 1) }

    @Test fun shortFormBoldsWhatFollowsTheChainAndStopsAtTheAttribution() {
        val text = "عَنْ فُلَانٍ رَضِيَ اللهُ عَنْهُ قَالَ: قَالَ رَسُولُ اللهِ صلى الله عليه وسلم: نَصٌّ تَجْرِيبِيٌّ قَصِيرٌ. [رَوَاهُ فُلَانٌ]"
        assertEquals(listOf("نَصٌّ تَجْرِيبِيٌّ قَصِيرٌ."), bold(text))
    }

    @Test fun verbAfterTheSalawatIsPartOfTheChain() {
        val text = "عن فلان رضي الله عنه قال: سمعت رسول الله صلى الله عليه و سلم يقول: نص تجريبي للمعاينة فقط رواه فلان"
        assertEquals(listOf("نص تجريبي للمعاينة فقط"), bold(text))
    }

    @Test fun divineSpeechIntroductionIsSkipped() {
        val text = "عن فلان رضي الله عنه، قال: قال رسول الله صَلَّى اللَّهُ عَلَيْهِ وَسَلَّمَ: قال الله تعالى: نص تجريبي للمعاينة فقط رواه فلان"
        assertEquals(listOf("نص تجريبي للمعاينة فقط"), bold(text))
    }

    @Test fun trailingDiacriticsStayInsideTheRange() {
        val text = "عن فلان رضي الله عنه قال: قال رسول الله صلى الله عليه وسلم: نص تجريبي أخيرٌ رواه فلان"
        assertEquals(listOf("نص تجريبي أخيرٌ"), bold(text))
    }

    @Test fun narrationWithoutAQuotedSayingBoldsTheCompanionsAccount() {
        val text = "عن فلان رضي الله عنه قال: خرجنا يوما إلى السوق فرأينا شيئا عجيبا. رواه فلان"
        assertEquals(listOf("خرجنا يوما إلى السوق فرأينا شيئا عجيبا."), bold(text))
    }

    @Test fun pluralVerbIsNotMistakenForTheSpeechVerb() {
        // "قالوا" must not be read as "قال" + leftovers.
        val text = "عن فلان رضي الله عنه أن ناسا عند رسول الله صلى الله عليه وسلم قالوا كلاما تجريبيا طويلا. رواه فلان"
        assertEquals(listOf("أن ناسا عند رسول الله صلى الله عليه وسلم قالوا كلاما تجريبيا طويلا."), bold(text))
    }

    @Test fun fullChainPrefersTheQuotedWords() {
        val text = "حدثنا فلان، حدثنا فلان، عن فلان، عن النبي صلى الله عليه وسلم قال ‏\"‏ نص تجريبي أول ‏\"‏ ثم قال \"نص ثان\" وسكت."
        assertEquals(listOf("نص تجريبي أول", "نص ثان"), bold(text).map { it.trim('‏', ' ') })
    }

    @Test fun athkarBoldTheDoubleParenthesisedDhikr() {
        val text = "كان فلان يقول إذا أصبح ((نَصٌّ تَجْرِيبِيٌّ لِلذِّكْرِ)) ثلاث مرات."
        assertEquals(listOf("نَصٌّ تَجْرِيبِيٌّ لِلذِّكْرِ"), bold(text))
    }

    @Test fun unrecognisedTextGetsNoEmphasis() {
        assertTrue(MatnEmphasis.ranges("نص تجريبي بلا سند ولا علامات").isEmpty())
        assertTrue(MatnEmphasis.ranges("").isEmpty())
    }

    @Test fun lineBreakTagsAreShownAsLineBreaksAndRangesFollowTheShownText() {
        val raw = "عن فلان رضي الله عنه قال: قال رسول الله صلى الله عليه وسلم: نص تجريبي للمعاينة فقط .<br>رواه فلان"
        val shown = MatnEmphasis.display(raw)
        assertEquals(false, shown.contains("<br>"))
        assertTrue(shown.contains("\nرواه فلان"))
        val range = MatnEmphasis.ranges(shown).single()
        assertEquals("نص تجريبي للمعاينة فقط .", shown.substring(range.first, range.last + 1))
    }
}
