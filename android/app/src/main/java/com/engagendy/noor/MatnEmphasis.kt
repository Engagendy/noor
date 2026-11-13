package com.engagendy.noor

import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import java.util.regex.Pattern

/// Finds the hadith's own words (the matn) inside a text that also carries
/// its chain of narration (the sanad) and its attribution, so the reader can
/// set the matn in bold. Mirrors iOS `MatnEmphasis`.
///
/// The text is NEVER changed: this only returns ranges to style. Matching is
/// done on a diacritic-free "skeleton" with an index map back to the
/// original, because the sources vocalise the same phrases differently. When
/// nothing can be recognised it returns no ranges and the text is drawn
/// exactly as before — a missing emphasis is better than a wrong one.
object MatnEmphasis {
    private fun isDropped(c: Char): Boolean = when (c.code) {
        in 0x64B..0x65F, 0x670, 0x640, 0x200E, 0x200F,
        in 0x202A..0x202E, 0x61C, in 0x6D6..0x6DC -> true
        else -> false
    }

    private fun fold(c: Char): Char = when (c) {
        'أ', 'إ', 'آ', 'ٱ' -> 'ا'
        'ى' -> 'ي'
        else -> c
    }

    // Explicit classes: `\s` / `\w` are Unicode-aware on Android (ICU) but
    // not on the JVM the unit tests run on, so neither is relied upon.
    private const val S = "[\\s\\u00A0]"
    private const val NW = "(?![\\p{L}\\p{N}_])"       // not followed by a word char
    private const val COLON = "[:：]"
    private const val COMMA = "[،,]"

    private val SALAWAT = Pattern.compile(
        "صلي$S+الله$S+عليه$S+و$S*سلم|ﷺ|عليه$S+الصلاه$S+والسلام")
    private const val VERB = "(?:انه$S+)?(?:ف|و)?(?:قال|يقول)$NW"
    private const val RABB =
        "(?:فيما$S+(?:يرويه|يروي|يحكيه|يحكي)$S+عن$S+ربه(?:$S+(?:عز$S+وجل|تبارك$S+وتعالي))?$S*$COMMA?$S*)?"
    private val AFTER = Pattern.compile("$S*$COMMA?$S*$RABB(?:$VERB$S*$COLON?|$COLON)$S*")
    private val ALLAH = Pattern.compile(
        "(?:$S|<br>|\\.)*(?:(?:ف|و)?(?:قال|يقول)$S+الله(?:$S+(?:تعالي|عز$S+وجل|تبارك$S+وتعالي))?$S*$COLON?$S*)")
    private val RADI = Pattern.compile(
        "رضي$S+الله$S+(?:تعالي$S+)?عن(?:ه|ها|هما|هم)$NW$S*$COMMA?$S*(?:ايضا$S*$COMMA?$S*)?" +
            "(?:(?:انه$S+)?(?:قال|يقول)$NW$S*$COLON?|$COLON)?$S*")
    private val LEAD = Pattern.compile("$S*عن$S[^:：]{2,60}?${S}قال$S*$COLON$S*")
    private val END = Pattern.compile(
        "\\[?$S*(?:رواه|متفق$S+عليه|اخرجه|حديث$S+حسن|حديث$S+صحيح)|<br>")
    private val SAID_BEFORE = Pattern.compile(
        "قال$S*$COLON?$S*(?:رسول$S+الله|النبي)$S*$COMMA?$S*\\z")
    private val PARENS = Pattern.compile("\\(\\(([\\s\\S]+?)\\)\\)")
    private const val QUOTES = "\"«»“”"

    /// The text as it is displayed: the bundled collection carries literal
    /// `<br>` tags, shown as line breaks. Ranges must be computed on THIS
    /// string so the offsets line up with what is drawn.
    fun display(text: String): String =
        if (!text.contains("<br", ignoreCase = true)) text
        else text.replace(Regex("[ \\t]*<br\\s*/?>[ \\t]*", RegexOption.IGNORE_CASE), "\n")

    /// Ranges of [text] (UTF-16 offsets) to set in bold; empty = no emphasis.
    fun ranges(text: String): List<IntRange> {
        val sb = StringBuilder(text.length)
        val index = IntArray(text.length)
        for (i in text.indices) {
            val c = text[i]
            if (isDropped(c)) continue
            index[sb.length] = i
            sb.append(fold(c))
        }
        val s = sb.toString()
        if (s.isEmpty()) return emptyList()

        /// Skeleton span → original range, trimmed of edge punctuation and
        /// extended over the diacritics that trail its last letter.
        fun orig(from: Int, to: Int): IntRange? {
            var a = from
            var b = to
            while (true) {
                if (a < b && (s[a].isWhitespace() || s[a] in ".،,:")) a++
                else if (a + 4 <= b && s.startsWith("<br>", a)) a += 4
                else break
            }
            while (true) {
                if (b > a && (s[b - 1].isWhitespace() || s[b - 1] in "([،,")) b--
                else if (b - 4 >= a && s.regionMatches(b - 4, "<br>", 0, 4)) b -= 4
                else break
            }
            if (b <= a) return null
            var end = index[b - 1] + 1
            while (end < text.length && isDropped(text[end])) end++
            return index[a] until end
        }

        // 1. ((…)) — how the athkar set off the dhikr itself.
        val parens = PARENS.matcher(s)
        val inParens = buildList {
            while (parens.find()) orig(parens.start(1), parens.end(1))?.let { add(it) }
        }
        if (inParens.isNotEmpty()) return inParens

        fun quoted(): List<IntRange>? {
            val marks = s.indices.filter { s[it] in QUOTES }
            if (marks.size < 2 || marks.size % 2 != 0) return null
            val found = (marks.indices step 2).mapNotNull { orig(marks[it] + 1, marks[it + 1]) }
            return found.ifEmpty { null }
        }

        // A text that opens with the full chain ("حدثنا …") quotes the
        // Prophet's words; one that opens "عن …" is the short form.
        val isnad = !s.trimStart().startsWith("عن ")
        if (isnad) quoted()?.let { return it }

        var start = -1
        val salawat = SALAWAT.matcher(s)
        while (salawat.find()) {
            if (salawat.start() > 220 && !isnad) break
            val after = AFTER.matcher(s).region(salawat.end(), s.length)
            if (after.lookingAt() && after.group().isNotBlank()) {
                start = after.end()
                break
            }
            if (SAID_BEFORE.matcher(s.substring(0, salawat.start())).find()) {
                start = salawat.end()
                break
            }
        }
        if (start < 0) {
            val radi = RADI.matcher(s)
            if (radi.find() && (isnad || radi.start() < 200)) {
                start = radi.end()
            } else if (!isnad) {
                val lead = LEAD.matcher(s)
                if (lead.lookingAt()) start = lead.end()
            }
        }
        if (start < 0 && !isnad) quoted()?.let { return it }
        if (start < 0) return emptyList()

        val allah = ALLAH.matcher(s).region(start, s.length)
        if (allah.lookingAt()) start = allah.end()
        var end = s.length
        val marker = END.matcher(s)
        var from = start
        while (from <= s.length && marker.find(from)) {
            if (marker.start() > start + 10) {
                end = marker.start()
                break
            }
            from = marker.end().coerceAtLeast(marker.start() + 1)
        }
        return listOfNotNull(orig(start, end))
    }

    /// [text] as displayed, with the matn in the font's bold weight.
    fun annotated(text: String): AnnotatedString {
        val shown = display(text)
        val bold = ranges(shown)
        if (bold.isEmpty()) return AnnotatedString(shown)
        return buildAnnotatedString {
            append(shown)
            for (range in bold) {
                addStyle(SpanStyle(fontWeight = FontWeight.Bold), range.first, range.last + 1)
            }
        }
    }
}
