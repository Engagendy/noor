package com.engagendy.noor

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.util.concurrent.ConcurrentHashMap

/// One gharib entry of an ayah: the phrase as the edition prints it (never
/// shown — the card titles itself with the bundled DB words), its meaning,
/// and the 1-based run of the ayah's words it explains (null when the phrase
/// could not be placed; such an entry is never offered by a word tap).
data class WordMeaning(val phrase: String, val meaning: String, val words: IntRange?)

/// What the reader's word card shows. [title] is an exact, untouched sub-run
/// of the ayah's DB text (first word of the range through its last).
data class WordCard(
    val surahId: Int,
    val ayah: Int,
    val words: IntRange,
    val title: String,
    val meaning: String,
    /// The tapped word's bundled English gloss (page_word.translation) —
    /// only filled when the interface is not Arabic.
    val gloss: String? = null,
    /// The ayah's reader text the card was cut from; lets the card step to
    /// the neighbouring glossed words of the same ayah. Never shown whole.
    val body: String = "",
) {
    /// The card of the previous (-1) / next (+1) glossed word or phrase of
    /// the SAME ayah, or null at either end.
    fun neighbor(delta: Int): WordCard? {
        val entries = WordMeanings.gloss(surahId, ayah, body).ordered
        val index = entries.indexOfFirst { it.words == words }
        if (index < 0) return null
        val target = entries.getOrNull(index + delta)?.words ?: return null
        return wordCardFor(surahId, ayah, body, target.first, exact = target)
    }
}

/// غريب القرآن inside the readers: the existing `Tafsir.GHARIB_SLUG` edition,
/// parsed into `﴿phrase﴾: meaning` entries and anchored to the words of the
/// ayah, so tapping ONE word shows ONE meaning.
///
/// No new content source and no new cache: a surah is read from the tafsir
/// cache `Tafsir` already owns, and fetched once through the very same
/// per-surah bundle when it is missing. A failed fetch simply means no hints.
object WordMeanings {
    private const val PREF = "reader.wordMeanings"

    /// The reader-options switch (default on). Read once from prefs, written
    /// only from the switch's click handler.
    var enabled by mutableStateOf(true)
        private set
    private var prefsRead = false

    /// Bumped (main thread) whenever a surah's meanings land, so the readers
    /// re-derive their hints.
    var version by mutableIntStateOf(0)
        private set

    fun init(context: Context) {
        if (prefsRead) return
        prefsRead = true
        enabled = KhatmahPlan.prefs(context).getBoolean(PREF, true)
    }

    /// User action only.
    fun setEnabled(context: Context, on: Boolean) {
        enabled = on
        prefsRead = true
        KhatmahPlan.prefs(context).edit().putBoolean(PREF, on).apply()
    }

    /// surah → ayah → parsed (phrase, meaning) entries.
    private val raw = ConcurrentHashMap<Int, Map<Int, List<Pair<String, String>>>>()
    /// Surahs whose WHOLE bundle was read (a partial cache is retried).
    private val complete = ConcurrentHashMap.newKeySet<Int>()
    private val inFlight = ConcurrentHashMap.newKeySet<Int>()
    private val failedAt = ConcurrentHashMap<Int, Long>()
    private val glossCache = ConcurrentHashMap<Int, AyahGloss>()

    /// Cache-first; one silent fetch when the surah is missing, retried no
    /// sooner than a minute after a failure. Call from an effect.
    suspend fun ensure(context: Context, surah: Int) {
        if (surah !in 1..Tafsir.SURAH_COUNT || surah in complete) return
        val failed = failedAt[surah]
        if (failed != null && System.currentTimeMillis() - failed < 60_000) return
        if (!inFlight.add(surah)) return
        try {
            val app = context.applicationContext
            val entries = Tafsir.loadSurah(app, Tafsir.GHARIB_SLUG, surah).getOrNull()
            if (entries == null) {
                failedAt[surah] = System.currentTimeMillis()
                return
            }
            raw[surah] = entries.associate { it.ayah to parse(it.text) }
            // Anything anchored against an earlier partial read is stale.
            glossCache.keys.removeAll { it / 1000 == surah }
            if (Tafsir.isSurahCached(app, Tafsir.GHARIB_SLUG, surah)) complete.add(surah)
            else failedAt[surah] = System.currentTimeMillis()
            version++
        } finally {
            inFlight.remove(surah)
        }
    }

    /// The anchored meanings of one ayah. [body] is the ayah's DB text as the
    /// reader shows it (leading basmala sliced off ayah 1 by `QuranDb`).
    fun gloss(surah: Int, ayah: Int, body: String): AyahGloss {
        val entries = raw[surah]?.get(ayah) ?: return AyahGloss.EMPTY
        return glossCache.getOrPut(surah * 1000 + ayah) { AyahGloss.build(body, entries) }
    }

    // MARK: - parsing

    private val entryPattern = Regex("^﴿(.+?)﴾\\s*:?\\s*(.*)$", RegexOption.DOT_MATCHES_ALL)

    /// `﴿phrase﴾: meaning` per line; a line that is not an entry continues
    /// the previous entry's meaning.
    internal fun parse(text: String): List<Pair<String, String>> {
        val out = ArrayList<Pair<String, String>>()
        for (line in text.split('\n')) {
            val trimmed = line.trim()
            if (trimmed.isEmpty()) continue
            val match = entryPattern.find(trimmed)
            if (match != null) {
                out.add(match.groupValues[1].trim() to match.groupValues[2].trim())
            } else if (out.isNotEmpty()) {
                val last = out.removeAt(out.lastIndex)
                out.add(last.first to (last.second + "\n" + trimmed).trim())
            }
        }
        return out
    }

    // MARK: - words

    /// Character ranges of the WORDS in text[start, end): space-separated
    /// tokens that carry a letter, in order — index 0 is word 1. The same
    /// numbering as `ReadingMarkers.wordIndex` and page_word.position (pause
    /// marks, ۞, ۩ and the ayah-number chip carry no letter).
    fun wordSpans(text: CharSequence, start: Int = 0, end: Int = text.length): List<IntRange> {
        val spans = ArrayList<IntRange>()
        var i = start
        while (i < end) {
            while (i < end && (text[i] == ' ' || text[i] == '\n')) i++
            val tokenStart = i
            var letter = false
            while (i < end && text[i] != ' ' && text[i] != '\n') {
                if (text[i].isLetter()) letter = true
                i++
            }
            if (letter) spans.add(tokenStart until i)
        }
        return spans
    }

    // MARK: - matching (comparison keys only — nothing here is ever displayed)

    /// Comparison key of a word. Strict: letters only, hamza carriers and
    /// alef forms unified, tatweel / bare hamza / small waw-yeh dropped.
    /// Loose additionally drops ا و ي (the edition and the bundled text
    /// differ in how they spell long vowels).
    internal fun fold(word: String, loose: Boolean): String {
        val out = StringBuilder(word.length)
        var i = 0
        while (i < word.length) {
            val cp = word.codePointAt(i)
            i += Character.charCount(cp)
            if (cp == 0x0621 || cp == 0x0640) continue
            if (!Character.isLetter(cp)) continue
            if (cp == 0x06E5 || cp == 0x06E6) continue
            val mapped = when (cp) {
                0x0671, 0x0623, 0x0625, 0x0622 -> 0x0627
                0x0649, 0x0626 -> 0x064A
                0x0624 -> 0x0648
                0x0629 -> 0x0647
                else -> cp
            }
            if (loose && (mapped == 0x0627 || mapped == 0x0648 || mapped == 0x064A)) continue
            out.appendCodePoint(mapped)
        }
        return out.toString()
    }

    private fun sequence(hay: List<String>, needle: List<String>, cursor: Int): IntRange? {
        if (needle.isEmpty() || needle.size > hay.size) return null
        fun at(start: Int) = needle.indices.all { hay[start + it] == needle[it] }
        val last = hay.size - needle.size
        for (start in cursor.coerceIn(0, last + 1)..last) if (at(start)) return start until start + needle.size
        for (start in 0..last) if (at(start)) return start until start + needle.size
        return null
    }

    private fun concatenated(hay: List<String>, needle: String, cursor: Int): IntRange? {
        if (needle.isEmpty()) return null
        val joined = StringBuilder()
        val starts = IntArray(hay.size)
        hay.forEachIndexed { index, word -> starts[index] = joined.length; joined.append(word) }
        val from = if (cursor in hay.indices) starts[cursor] else 0
        var pos = joined.indexOf(needle, from)
        if (pos < 0) pos = joined.indexOf(needle)
        if (pos < 0) return null
        val endChar = pos + needle.length - 1
        var first = -1
        var lastWord = -1
        for (index in hay.indices) {
            if (hay[index].isEmpty()) continue
            val wordStart = starts[index]
            val wordEnd = wordStart + hay[index].length - 1
            if (wordEnd < pos || wordStart > endChar) continue
            if (first < 0) first = index
            lastWord = index
        }
        return if (first < 0) null else first..lastWord
    }

    /// Places each entry on the ayah's words; 1-based ranges, null = unplaced.
    internal fun anchor(entries: List<Pair<String, String>>, words: List<String>): List<IntRange?> {
        val strict = words.map { fold(it, false) }
        val loose = words.map { fold(it, true) }
        var cursor = 0
        return entries.map { (phrase, _) ->
            val tokens = phrase.split(' ', '\n').filter { token -> token.any { it.isLetter() } }
            val p = tokens.map { fold(it, false) }
            val pl = tokens.map { fold(it, true) }
            val looseJoined = pl.joinToString("")
            val found = sequence(strict, p, cursor)
                ?: concatenated(strict, p.joinToString(""), cursor)
                ?: (if (looseJoined.length >= 2) sequence(loose, pl, cursor) else null)
                ?: (if (looseJoined.length >= 2) concatenated(loose, looseJoined, cursor) else null)
            if (found != null) cursor = found.first
            found?.let { (it.first + 1)..(it.last + 1) }
        }
    }
}

/// The meanings of one ayah, resolved per word.
class AyahGloss private constructor(
    /// Where each word sits in the body text handed to `WordMeanings.gloss`.
    val spans: List<IntRange>,
    /// 1-based word number → the entry explaining it (smallest range wins).
    val byWord: Map<Int, WordMeaning>,
) {
    fun at(word: Int): WordMeaning? = byWord[word]

    /// The distinct placed entries in reading order (for stepping).
    val ordered: List<WordMeaning> by lazy {
        byWord.values.distinct().sortedWith(
            compareBy({ it.words?.first ?: 0 }, { it.words?.last ?: 0 }))
    }

    companion object {
        val EMPTY = AyahGloss(emptyList(), emptyMap())

        fun build(body: String, entries: List<Pair<String, String>>): AyahGloss {
            val spans = WordMeanings.wordSpans(body)
            val words = spans.map { body.substring(it.first, it.last + 1) }
            val ranges = WordMeanings.anchor(entries, words)
            val byWord = HashMap<Int, WordMeaning>()
            entries.forEachIndexed { index, (phrase, meaning) ->
                val range = ranges[index] ?: return@forEachIndexed
                if (meaning.isBlank()) return@forEachIndexed
                val entry = WordMeaning(phrase, meaning, range)
                for (word in range) {
                    val held = byWord[word]?.words
                    if (held == null || range.count() < held.count()) byWord[word] = entry
                }
            }
            return AyahGloss(spans, byWord)
        }
    }
}

/// Builds the card for [word] of an ayah whose reader text is [body], or null
/// when that word carries no meaning. The title is cut straight out of
/// [body] — the bundled DB text, never the edition's rendering of the phrase.
fun wordCardFor(
    surahId: Int, ayah: Int, body: String, word: Int, exact: IntRange? = null,
): WordCard? {
    val gloss = WordMeanings.gloss(surahId, ayah, body)
    // `exact`: a specific entry (stepping), not "the most specific at word".
    val meaning = (if (exact != null) gloss.ordered.firstOrNull { it.words == exact } else gloss.at(word))
        ?: return null
    val range = meaning.words ?: return null
    val first = gloss.spans.getOrNull(range.first - 1) ?: return null
    val last = gloss.spans.getOrNull(range.last - 1) ?: return null
    return WordCard(surahId, ayah, range, body.substring(first.first, last.last + 1),
                    meaning.meaning, body = body)
}

// MARK: - drawing helpers (hints sit beside the text, never in it)

/// Horizontal extent of text[start, end] on its line, plus that line's
/// baseline — the union of the characters' boxes, so combining marks and
/// justified spacing are both handled.
internal fun TextLayoutResult.wordBox(start: Int, endInclusive: Int): Rect? {
    val length = layoutInput.text.length
    if (start < 0 || endInclusive >= length || start > endInclusive) return null
    var left = Float.MAX_VALUE
    var right = -Float.MAX_VALUE
    for (offset in start..endInclusive) {
        val box = getBoundingBox(offset)
        if (box.left < left) left = box.left
        if (box.right > right) right = box.right
    }
    if (right <= left) return null
    val baseline = getLineBaseline(getLineForOffset(start))
    return Rect(left, baseline, right, baseline)
}

/// Faint dotted gold underline under a glossed word; [box] comes from
/// [wordBox] (top == bottom == baseline). [fontPx] scales the drop.
internal fun DrawScope.drawWordHint(box: Rect, fontPx: Float) {
    val y = box.top + fontPx * 0.5f
    drawLine(
        color = NoorColor.accentGold.copy(alpha = 0.55f),
        start = Offset(box.left + 1.dp.toPx(), y),
        end = Offset(box.right - 1.dp.toPx(), y),
        strokeWidth = 1.3.dp.toPx(),
        cap = StrokeCap.Round,
        pathEffect = PathEffect.dashPathEffect(floatArrayOf(1.dp.toPx(), 3.5.dp.toPx())))
}

/// Soft gold wash behind a word of the open card's range.
internal fun DrawScope.drawWordWash(box: Rect, fontPx: Float) {
    val top = box.top - fontPx * 1.15f
    val bottom = box.top + fontPx * 0.7f
    drawRoundRect(
        color = NoorColor.accentGold.copy(alpha = 0.22f),
        topLeft = Offset(box.left - 2.dp.toPx(), top),
        size = Size(box.width + 4.dp.toPx(), bottom - top),
        cornerRadius = CornerRadius(5.dp.toPx()))
}

/// The one floating word card: the DB words, their meaning, the source, a
/// close button and a way into the full tafsir. Not a sheet — the page stays
/// live underneath, so tapping another word simply swaps it.
@Composable
fun WordMeaningCard(
    card: WordCard,
    onTafsir: () -> Unit,
    onClose: () -> Unit,
    modifier: Modifier = Modifier,
    /// Step to another glossed word of the same ayah (null hides the arrows).
    onStep: ((WordCard) -> Unit)? = null,
) {
    val previous = remember(card.surahId, card.ayah, card.words, card.body) { card.neighbor(-1) }
    val next = remember(card.surahId, card.ayah, card.words, card.body) { card.neighbor(1) }
    Surface(
        shape = RoundedCornerShape(16.dp),
        color = NoorColor.bgElevated,
        shadowElevation = 10.dp,
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 10.dp)
            .semantics { liveRegion = LiveRegionMode.Polite }
    ) {
        Column(Modifier.padding(start = 16.dp, end = 6.dp, top = 6.dp, bottom = 12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                // The Quran words read right-to-left under any interface language.
                CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                    Text(
                        card.title,
                        fontFamily = QuranFont,
                        fontSize = 22.sp,
                        lineHeight = 44.sp,
                        color = NoorColor.accentPrimary,
                        style = arabicText(),
                        modifier = Modifier.weight(1f))
                }
                Icon(
                    painterResource(R.drawable.ic_close),
                    contentDescription = stringResource(R.string.wm_close),
                    tint = NoorColor.inkSecondary,
                    modifier = Modifier
                        .minimumInteractiveComponentSize()
                        .clip(CircleShape)
                        .clickable(onClick = onClose)
                        .padding(12.dp)
                        .size(14.dp))
            }
            // The meaning is Arabic prose: its own RTL block in every UI.
            CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                Text(
                    card.meaning,
                    fontSize = 16.sp,
                    lineHeight = 26.sp,
                    color = NoorColor.inkPrimary,
                    style = arabicText(),
                    modifier = Modifier.fillMaxWidth().padding(end = 10.dp))
            }
            if (!card.gloss.isNullOrBlank()) {
                CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
                    Text(
                        card.gloss,
                        fontSize = 14.sp,
                        color = NoorColor.inkSecondary,
                        textAlign = TextAlign.Start,
                        modifier = Modifier.fillMaxWidth().padding(top = 6.dp, end = 10.dp))
                }
            }
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.fillMaxWidth().padding(top = 6.dp, end = 10.dp)
            ) {
                Text(
                    Tafsir.gharib.displayName,
                    fontSize = 11.sp,
                    color = NoorColor.inkSecondary,
                    maxLines = 1,
                    modifier = Modifier.weight(1f))
                if (onStep != null && (previous != null || next != null)) {
                    // Direction-aware: "next" points the way the interface
                    // moves forward (left in Arabic, right in English).
                    StepButton(NoorIcons.chevronBackward(), stringResource(R.string.wm_previous),
                               previous, onStep)
                    StepButton(NoorIcons.chevronForward(), stringResource(R.string.wm_next),
                               next, onStep)
                }
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .minimumInteractiveComponentSize()
                        .clip(RoundedCornerShape(50))
                        .background(NoorColor.accentPrimary.copy(alpha = 0.12f))
                        .clickable(onClick = onTafsir)
                        .padding(horizontal = 14.dp, vertical = 7.dp)
                ) {
                    Text(
                        stringResource(R.string.g2_tafsir),
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = NoorColor.accentPrimary)
                }
            }
        }
    }
}

/// One of the card's previous / next arrows; dimmed and inert at an end.
@Composable
private fun StepButton(icon: Int, description: String, target: WordCard?, onStep: (WordCard) -> Unit) {
    Icon(
        painterResource(icon),
        contentDescription = description,
        tint = NoorColor.accentPrimary.copy(alpha = if (target != null) 1f else 0.3f),
        modifier = Modifier
            .minimumInteractiveComponentSize()
            .clip(CircleShape)
            .clickable(enabled = target != null) { target?.let(onStep) }
            .padding(10.dp)
            .size(16.dp))
}
