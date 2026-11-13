package com.engagendy.noor

import android.content.Context
import android.database.sqlite.SQLiteDatabase

/// One word (or ayah-end marker) on a Madani mushaf page, with its QCF
/// glyph codes. Port of the iOS ContentDB PageLayoutDatabase.
data class PageWord(
    val page: Int,
    val line: Int,
    val surahId: Int,
    val ayah: Int,
    val position: Int,
    val glyph: String,
    val glyphV2: String,
    /// False for the ayah-end marker (char_type 'end').
    val isWord: Boolean = true,
)

data class AyahRef(val surahId: Int, val ayah: Int)

/// Which word of which ayah one printed glyph cluster is — parallel to
/// `PageLine.wordsV2`. [isWord] is false for the ayah-end marker.
data class LineWordRef(val surahId: Int, val ayah: Int, val position: Int, val isWord: Boolean)

/// One word of an ayah with its English gloss, from the same layout DB —
/// the word-by-word reader's unit (iOS PageWord text/translation).
data class WordGloss(val position: Int, val text: String, val translation: String)

/// Header/basmala lines are synthetic — the layout data only carries
/// verse words; the reserved lines before a surah start are injected.
sealed interface LineKind {
    data object Words : LineKind
    data class SurahHeader(val surahId: Int) : LineKind
    /// Single reserved line: header frame and basmala share it (e.g.
    /// An-Nisa on page 77 in the Madani print).
    data class SurahHeaderWithBasmala(val surahId: Int) : LineKind
    data object Basmala : LineKind
}

/// A rendered line of a mushaf page: glyphs concatenated in reading order,
/// plus which ayat appear on the line (for tap targeting).
data class PageLine(
    val line: Int,
    val kind: LineKind,
    val glyphs: String,
    /// QCF v2 glyphs (the exact printed Madani mushaf typeface).
    val glyphsV2: String,
    /// Per-word v2 glyphs in reading order — rendered as separate elements
    /// so negative glyph bearings can never overlap adjacent words.
    val wordsV2: List<String>,
    val ayahRefs: List<AyahRef>,
    /// Parallel to [ayahRefs]: the word position (1-based, within its ayah)
    /// at which each ayah starts ON THIS LINE — 1 where it begins here,
    /// more where it continues from the line above (iOS refStarts).
    val refStarts: List<Int> = emptyList(),
    /// Parallel to [wordsV2]: the ayah and word position behind each printed
    /// word, so a tap on the page resolves to one word (word meanings).
    val wordRefs: List<LineWordRef> = emptyList(),
)

/// Read-only access to the bundled page-layout DB — the same file the iOS
/// app ships (built by Tools/build_page_layout.py from quran.com data).
class PageLayoutDb private constructor(private val db: SQLiteDatabase) {

    companion object {
        const val PAGE_COUNT = 604

        /// First printed page of each juz in the standard 604-page Madani
        /// mushaf (layout metadata, mirrors the iOS ContentDB juz table).
        private val JUZ_START_PAGES = intArrayOf(
            1, 22, 42, 62, 82, 102, 122, 142, 162, 182,
            202, 222, 242, 262, 282, 302, 322, 342, 362, 382,
            402, 422, 442, 462, 482, 502, 522, 542, 562, 582)

        fun juzForPage(page: Int): Int =
            JUZ_START_PAGES.indexOfLast { it <= page } + 1

        /// First printed page of a juz (go-to-page juz grid; iOS pageForJuz).
        fun juzStartPage(juz: Int): Int =
            JUZ_START_PAGES[(juz - 1).coerceIn(0, JUZ_START_PAGES.lastIndex)]

        @Volatile private var instance: PageLayoutDb? = null

        fun get(context: Context): PageLayoutDb = instance ?: synchronized(this) {
            instance ?: open(context).also { instance = it }
        }

        private fun open(context: Context): PageLayoutDb {
            val target = BundledDb.install(context, "page_layout.sqlite")
            val db = SQLiteDatabase.openDatabase(
                target.path, null, SQLiteDatabase.OPEN_READONLY)
            return PageLayoutDb(db)
        }
    }

    /// The words of one ayah with their English glosses, in reading order —
    /// feeds the word-by-word reader (iOS PageLayoutDatabase.words). Only
    /// real words: the ayah-end marker (char_type 'end') is dropped, since
    /// its "gloss" is just the ayah number.
    fun words(surahId: Int, ayah: Int): List<WordGloss> =
        db.rawQuery(
            "SELECT position, text, translation FROM page_word " +
                "WHERE surah_id = ? AND ayah = ? AND char_type = 'word' ORDER BY position",
            arrayOf(surahId.toString(), ayah.toString())
        ).use { c ->
            buildList {
                while (c.moveToNext()) add(WordGloss(c.getInt(0), c.getString(1), c.getString(2)))
            }
        }

    // MARK: - printed position ↔ word number
    //
    // A printed glyph group is normally one word of the ayah text, so its
    // `position` IS the word number. In a handful of ayat the print joins
    // two words into one group (its `text` holds two letter-carrying
    // tokens), and every later position is then one short of the word
    // number. Detected from the data, never hardcoded.

    /// `surah * 1000 + ayah` → printed position → how many words it holds
    /// (only positions holding more than one are listed).
    private val mergedWords: Lazy<Map<Int, Map<Int, Int>>> = lazy {
        val out = HashMap<Int, HashMap<Int, Int>>()
        db.rawQuery(
            "SELECT surah_id, ayah, position, text FROM page_word " +
                "WHERE char_type = 'word' AND text LIKE '% %'", null
        ).use { c ->
            while (c.moveToNext()) {
                val count = WordMeanings.wordSpans(c.getString(3)).size
                if (count > 1) {
                    out.getOrPut(c.getInt(0) * 1000 + c.getInt(1)) { HashMap() }[c.getInt(2)] = count
                }
            }
        }
        out
    }

    /// Reads the merged-word table (a full scan — call off the main thread).
    fun warmMergedWords() { mergedWords.value }

    /// The word numbers of the ayah text that printed [position] covers.
    /// Identity until [warmMergedWords] has run, so composition never blocks
    /// on the scan.
    fun dbWords(surahId: Int, ayah: Int, position: Int): IntRange {
        if (!mergedWords.isInitialized()) return position..position
        val merged = mergedWords.value[surahId * 1000 + ayah] ?: return position..position
        var start = position
        for ((at, count) in merged) if (at < position) start += count - 1
        return start until start + (merged[position] ?: 1)
    }

    /// The bundled English gloss of the printed group holding word number
    /// [dbWord] of the ayah text. Off the main thread.
    fun translationForDbWord(surahId: Int, ayah: Int, dbWord: Int): String? {
        warmMergedWords()
        return words(surahId, ayah)
            .firstOrNull { dbWord in dbWords(surahId, ayah, it.position) }
            ?.translation?.takeIf { it.isNotBlank() }
    }

    /// First printed page of a surah (Madani mode entry from the surah list).
    fun firstPage(surahId: Int): Int =
        db.rawQuery(
            "SELECT MIN(page) FROM page_word WHERE surah_id = ?",
            arrayOf(surahId.toString())
        ).use { c -> if (c.moveToFirst()) c.getInt(0).coerceAtLeast(1) else 1 }

    /// Printed page of an exact ayah (open-at-ayah from search/juz/bookmarks).
    fun pageFor(surahId: Int, ayah: Int): Int =
        db.rawQuery(
            "SELECT page FROM page_word WHERE surah_id = ? AND ayah = ? LIMIT 1",
            arrayOf(surahId.toString(), ayah.toString())
        ).use { c -> if (c.moveToFirst()) c.getInt(0).coerceAtLeast(1) else firstPage(surahId) }

    /// Topmost surah printed on a page (drives the reader top-bar title,
    /// like the iOS viewModel.surah(forPage:)).
    fun firstSurahOnPage(page: Int): Int =
        db.rawQuery(
            "SELECT surah_id FROM page_word WHERE page = ? ORDER BY line, position LIMIT 1",
            arrayOf(page.toString())
        ).use { c -> if (c.moveToFirst()) c.getInt(0) else 0 }

    /// First ayah printed on a page — the play-from-here entry point.
    fun firstAyahOnPage(page: Int): AyahRef? =
        db.rawQuery(
            "SELECT surah_id, ayah FROM page_word WHERE page = ? ORDER BY line, position LIMIT 1",
            arrayOf(page.toString())
        ).use { c -> if (c.moveToFirst()) AyahRef(c.getInt(0), c.getInt(1)) else null }

    /// Last ayah of a surah printed on the same page as the given ayah —
    /// drives the "this page only" playback mode, like iOS pageEndAyah.
    fun pageEndAyah(surahId: Int, ayah: Int): Int {
        val page = db.rawQuery(
            "SELECT page FROM page_word WHERE surah_id = ? AND ayah = ? LIMIT 1",
            arrayOf(surahId.toString(), ayah.toString())
        ).use { c -> if (c.moveToFirst()) c.getInt(0) else return 0 }
        return db.rawQuery(
            "SELECT MAX(ayah) FROM page_word WHERE page = ? AND surah_id = ?",
            arrayOf(page.toString(), surahId.toString())
        ).use { c -> if (c.moveToFirst()) c.getInt(0) else 0 }
    }

    /// The reading marker for a line marked in the flow / ayah-by-ayah
    /// readers by its first word: stored with the printed line that word
    /// sits on — the last line where this ayah has started by [word] (a long
    /// ayah can run onto the next page). iOS SurahReaderView.placeMarker.
    fun markerFor(surahId: Int, ayah: Int, word: Int): ReadingMarker {
        val startPage = pageFor(surahId, ayah)
        var page = startPage
        var lineNumber = 1
        for (candidate in startPage..minOf(startPage + 1, PAGE_COUNT)) {
            for (line in lines(candidate)) {
                if (line.kind != LineKind.Words) continue
                val index = line.ayahRefs.indexOf(AyahRef(surahId, ayah))
                if (index < 0) continue
                if ((line.refStarts.getOrNull(index) ?: 1) <= word) {
                    page = candidate
                    lineNumber = line.line
                }
            }
        }
        return ReadingMarker(page, lineNumber, surahId, ayah, word)
    }

    /// The QCF glyph lines of one page, with the reserved surah-header and
    /// basmala lines injected (At-Tawbah opens without the basmala;
    /// Al-Fatiha's basmala is its first ayah).
    fun lines(page: Int): List<PageLine> {
        val words = db.rawQuery(
            "SELECT page, line, surah_id, ayah, position, glyph, glyph_v2, char_type FROM page_word " +
                "WHERE page = ? ORDER BY line, surah_id, ayah, position",
            arrayOf(page.toString())
        ).use { c ->
            buildList {
                while (c.moveToNext()) {
                    add(PageWord(c.getInt(0), c.getInt(1), c.getInt(2), c.getInt(3),
                                 c.getInt(4), c.getString(5), c.getString(6),
                                 isWord = c.getString(7) == "word"))
                }
            }
        }

        val lines = words.groupBy { it.line }
            .map { (line, lineWords) ->
                val refs = mutableListOf<AyahRef>()
                val starts = mutableListOf<Int>()
                for (word in lineWords) {
                    val ref = AyahRef(word.surahId, word.ayah)
                    if (refs.lastOrNull() != ref) {
                        refs.add(ref)
                        starts.add(word.position)
                    }
                }
                PageLine(
                    line = line,
                    kind = LineKind.Words,
                    glyphs = lineWords.joinToString("") { it.glyph },
                    glyphsV2 = lineWords.joinToString("") { it.glyphV2 },
                    wordsV2 = lineWords.map { it.glyphV2 },
                    ayahRefs = refs,
                    refStarts = starts,
                    wordRefs = lineWords.map {
                        LineWordRef(it.surahId, it.ayah, it.position, it.isWord)
                    })
            }
            .toMutableList()

        // Inject the reserved header/basmala lines before surah starts.
        val present = words.map { it.line }.toHashSet()
        val starts = words.filter { it.ayah == 1 && it.position == 1 }.groupBy { it.surahId }
        for ((surahId, startWords) in starts) {
            val firstLine = startWords.minOf { it.line }
            val headerAt = firstLine - 2
            val basmalaAt = firstLine - 1
            if (basmalaAt >= 1 && basmalaAt !in present) {
                val needsBasmala = surahId != 9 && surahId != 1
                if (headerAt >= 1 && headerAt !in present) {
                    lines.add(PageLine(headerAt, LineKind.SurahHeader(surahId), "", "", emptyList(), emptyList()))
                    if (needsBasmala) {
                        lines.add(PageLine(basmalaAt, LineKind.Basmala, "", "", emptyList(), emptyList()))
                    }
                } else {
                    // One reserved line — header and basmala share it.
                    val kind = if (needsBasmala) LineKind.SurahHeaderWithBasmala(surahId)
                               else LineKind.SurahHeader(surahId)
                    lines.add(PageLine(basmalaAt, kind, "", "", emptyList(), emptyList()))
                }
            }
        }
        return lines.sortedBy { it.line }
    }
}
