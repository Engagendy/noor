package com.engagendy.noor

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONObject
import java.time.LocalDate
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.floor

/// The hifz (memorization) tracker. Android twin of iOS App/Hifz.swift —
/// same model, same JSON bytes, same rules.
///
/// Source of truth: per surah, the set of memorized ayat as sorted,
/// non-overlapping, merged inclusive ranges. Review units are the Madani
/// pages (1..604) holding at least one memorized ayah. Stored under ONE
/// prefs key, `hifz.v1`, as compact JSON in a fixed key order:
///
///     {"surahs":{"2":[[1,5],[255,255]],"112":[[1,4]]},
///      "reviews":{"12":{"last":20500,"level":2}},"startedAt":1767225600}
///
/// Nothing here knows any Quran TEXT: ayah numbers only.

data class HifzRange(val from: Int, val to: Int)
data class HifzReview(val last: Int, val level: Int)
data class HifzDue(val page: Int, val dueDay: Int?, val lastDay: Int?)
enum class HifzRating { SOLID, SHAKY, FORGOT }

/// Ayah counts, page starts and juz starts as "global ayah indexes" (0-based,
/// mushaf order), so pages, juz and surahs are plain integer intervals.
class HifzGeometry private constructor(
    val ayahCounts: List<Int>,
    val prefix: IntArray,
    val pageStarts: IntArray,
    val juzStarts: IntArray,
) {
    val total: Int get() = prefix[ayahCounts.size]

    fun count(surah: Int): Int = if (surah in 1..114) ayahCounts[surah - 1] else 0
    fun globalIndex(surah: Int, ayah: Int): Int = prefix[surah - 1] + ayah - 1

    fun pageOfGlobal(global: Int): Int {
        var low = 0
        var high = pageStarts.size - 1
        while (low < high) {
            val mid = (low + high + 1) / 2
            if (pageStarts[mid] <= global) low = mid else high = mid - 1
        }
        return low + 1
    }

    fun page(surah: Int, ayah: Int): Int = pageOfGlobal(globalIndex(surah, ayah))

    fun pageRange(page: Int): IntRange {
        val end = if (page < PAGE_COUNT) pageStarts[page] - 1 else total - 1
        return pageStarts[page - 1]..end
    }

    fun juzRange(juz: Int): IntRange {
        val end = if (juz < JUZ_COUNT) juzStarts[juz] - 1 else total - 1
        return juzStarts[juz - 1]..end
    }

    companion object {
        val INTERVALS = listOf(1, 2, 4, 7, 15, 30)
        const val PAGE_COUNT = 604
        const val JUZ_COUNT = 30

        /// null unless the inputs describe the real mushaf shape.
        fun of(
            ayahCounts: List<Int>,
            pageStarts: List<Pair<Int, Int>>,
            juzStarts: List<Pair<Int, Int>>,
        ): HifzGeometry? {
            if (ayahCounts.size != 114 || ayahCounts.any { it <= 0 } ||
                pageStarts.size != PAGE_COUNT || juzStarts.size != JUZ_COUNT) return null
            val prefix = IntArray(115)
            for (i in 0 until 114) prefix[i + 1] = prefix[i] + ayahCounts[i]
            fun global(ref: Pair<Int, Int>): Int? {
                val (s, a) = ref
                if (s !in 1..114 || a < 1 || a > ayahCounts[s - 1]) return null
                return prefix[s - 1] + a - 1
            }
            val pages = pageStarts.map { global(it) ?: return null }
            val juz = juzStarts.map { global(it) ?: return null }
            if (pages != pages.sorted() || juz != juz.sorted() || pages.first() != 0 || juz.first() != 0) return null
            return HifzGeometry(ayahCounts, prefix, pages.toIntArray(), juz.toIntArray())
        }

        fun of(db: QuranDb): HifzGeometry? = of(
            db.surahs().sortedBy { it.id }.map { it.ayahCount },
            db.pageStarts().sortedBy { it.idx }.map { it.surahId to it.ayah },
            db.juzStarts().sortedBy { it.idx }.map { it.surahId to it.ayah })
    }
}

data class HifzState(
    val surahs: Map<Int, List<HifzRange>> = emptyMap(),
    val reviews: Map<Int, HifzReview> = emptyMap(),
    val startedAt: Int = 0,
) {
    val isEmpty: Boolean get() = surahs.isEmpty()

    // MARK: Reading

    fun isMemorized(surah: Int, ayah: Int): Boolean =
        surahs[surah]?.any { it.from <= ayah && ayah <= it.to } ?: false

    fun memorizedCount(surah: Int): Int = (surahs[surah] ?: emptyList()).sumOf { it.to - it.from + 1 }

    val memorizedCount: Int get() = surahs.keys.sumOf { memorizedCount(it) }

    /// Memorized (surah, ayah) pairs inside one global interval, mushaf order.
    fun memorizedAyat(interval: IntRange, geo: HifzGeometry): List<Pair<Int, Int>> {
        val out = ArrayList<Pair<Int, Int>>()
        for (surah in surahs.keys.sorted()) {
            val base = geo.prefix[surah - 1] - 1
            for (r in surahs[surah] ?: emptyList()) {
                val lo = maxOf(r.from, interval.first - base)
                val hi = minOf(r.to, interval.last - base)
                for (ayah in lo..hi) out.add(surah to ayah)
            }
        }
        return out
    }

    fun memorizedCountIn(interval: IntRange, geo: HifzGeometry): Int {
        var total = 0
        for ((surah, ranges) in surahs) {
            val base = geo.prefix[surah - 1] - 1
            for (r in ranges) {
                val lo = maxOf(r.from, interval.first - base)
                val hi = minOf(r.to, interval.last - base)
                if (lo <= hi) total += hi - lo + 1
            }
        }
        return total
    }

    fun juzFractions(geo: HifzGeometry): List<Double> = (1..HifzGeometry.JUZ_COUNT).map { juz ->
        val range = geo.juzRange(juz)
        memorizedCountIn(range, geo).toDouble() / (range.last - range.first + 1)
    }

    fun fraction(surah: Int, geo: HifzGeometry): Double {
        val count = geo.count(surah)
        return if (count == 0) 0.0 else memorizedCount(surah).toDouble() / count
    }

    /// Whole percent of the Quran memorized (rounded down so 100 means all).
    fun percent(geo: HifzGeometry): Int = if (geo.total == 0) 0 else memorizedCount * 100 / geo.total

    /// Pages that contain at least one memorized ayah, ascending.
    fun reviewPages(geo: HifzGeometry): List<Int> {
        val pages = sortedSetOf<Int>()
        for ((surah, ranges) in surahs) for (r in ranges) {
            pages.addAll(geo.page(surah, r.from)..geo.page(surah, r.to))
        }
        return pages.toList()
    }

    fun memorizedAyatOnPage(page: Int, geo: HifzGeometry): List<Pair<Int, Int>> =
        memorizedAyat(geo.pageRange(page), geo)

    // MARK: Editing (immutable: each returns the next state)

    /// Marks `from..to` of [surah], clamped to the surah's real ayah count.
    fun mark(surah: Int, from: Int, to: Int, geo: HifzGeometry, now: Int = 0): HifzState {
        val range = clamped(surah, from, to, geo) ?: return this
        val next = copy(
            surahs = surahs + (surah to normalized((surahs[surah] ?: emptyList()) + range)),
            startedAt = if (startedAt == 0) maxOf(0, now) else startedAt)
        return next.pruned(geo)
    }

    /// Removes `from..to`, splitting a range when the hole is in its middle.
    fun unmark(surah: Int, from: Int, to: Int, geo: HifzGeometry): HifzState {
        val cut = clamped(surah, from, to, geo) ?: return this
        val ranges = surahs[surah] ?: return this
        val kept = ArrayList<HifzRange>()
        for (r in ranges) {
            if (r.to < cut.from || r.from > cut.to) { kept.add(r); continue }
            if (r.from < cut.from) kept.add(HifzRange(r.from, cut.from - 1))
            if (r.to > cut.to) kept.add(HifzRange(cut.to + 1, r.to))
        }
        val map = if (kept.isEmpty()) surahs - surah else surahs + (surah to kept.toList())
        return copy(surahs = map, startedAt = if (map.isEmpty()) 0 else startedAt).pruned(geo)
    }

    /// Drops review records of pages that no longer hold a memorized ayah.
    fun pruned(geo: HifzGeometry): HifzState {
        if (reviews.isEmpty()) return this
        val live = reviewPages(geo).toSet()
        return copy(reviews = reviews.filterKeys { it in live })
    }

    // MARK: Review scheduling

    fun dueDay(page: Int): Int? = reviews[page]?.let { it.last + interval(it.level) }

    /// Pages due on [today] (an epoch day): reviewed ones, most overdue
    /// first, then pages never reviewed (due immediately), in page order.
    fun due(today: Int, geo: HifzGeometry): List<HifzDue> {
        val reviewed = ArrayList<HifzDue>()
        val fresh = ArrayList<HifzDue>()
        for (page in reviewPages(geo)) {
            val record = reviews[page]
            if (record != null) {
                val day = record.last + interval(record.level)
                if (day <= today) reviewed.add(HifzDue(page, day, record.last))
            } else {
                fresh.add(HifzDue(page, null, null))
            }
        }
        reviewed.sortWith(compareBy({ it.dueDay }, { it.page }))
        return reviewed + fresh
    }

    /// Records a review of [page] finished on [today].
    fun record(page: Int, rating: HifzRating, today: Int): HifzState {
        if (page !in 1..HifzGeometry.PAGE_COUNT) return this
        val level = reviews[page]?.level ?: 0
        val next = when (rating) {
            HifzRating.SOLID -> minOf(5, level + 1)
            HifzRating.SHAKY -> level
            HifzRating.FORGOT -> 0
        }
        return copy(reviews = reviews + (page to HifzReview(today, next)))
    }

    // MARK: JSON

    /// Compact JSON, fixed key order, numeric key order inside the maps.
    fun encoded(): String {
        val sb = StringBuilder("{\"surahs\":{")
        sb.append(surahs.keys.sorted().joinToString(",") { s ->
            "\"$s\":[" + (surahs[s] ?: emptyList()).joinToString(",") { "[${it.from},${it.to}]" } + "]"
        })
        sb.append("},\"reviews\":{")
        sb.append(reviews.keys.sorted().joinToString(",") { p ->
            val r = reviews[p]!!
            "\"$p\":{\"last\":${r.last},\"level\":${r.level}}"
        })
        sb.append("},\"startedAt\":$startedAt}")
        return sb.toString()
    }

    /// The same content as a JSON object for the backup file.
    fun toJsonObject(): JSONObject {
        val s = JSONObject()
        surahs.keys.sorted().forEach { k ->
            s.put(k.toString(), org.json.JSONArray(
                (surahs[k] ?: emptyList()).map { org.json.JSONArray(listOf(it.from, it.to)) }))
        }
        val r = JSONObject()
        reviews.keys.sorted().forEach { p ->
            r.put(p.toString(), JSONObject().put("last", reviews[p]!!.last).put("level", reviews[p]!!.level))
        }
        return JSONObject().put("surahs", s).put("reviews", r).put("startedAt", startedAt)
    }

    companion object {
        fun interval(level: Int): Int = HifzGeometry.INTERVALS[level.coerceIn(0, 5)]

        private fun clamped(surah: Int, from: Int, to: Int, geo: HifzGeometry): HifzRange? {
            if (surah !in 1..114) return null
            val low = maxOf(1, minOf(from, to))
            val high = minOf(geo.count(surah), maxOf(from, to))
            return if (low <= high) HifzRange(low, high) else null
        }

        /// Sorted, with overlapping and ADJACENT ranges merged.
        fun normalized(ranges: List<HifzRange>): List<HifzRange> {
            val out = ArrayList<HifzRange>()
            for (r in ranges.sortedWith(compareBy({ it.from }, { it.to }))) {
                val last = out.lastOrNull()
                if (last != null && r.from <= last.to + 1) {
                    out[out.size - 1] = HifzRange(last.from, maxOf(last.to, r.to))
                } else out.add(r)
            }
            return out
        }

        /// Union of memorized ranges; per page the later `last` wins (a tie
        /// keeps the local record); the earlier non-zero `startedAt` is kept.
        fun merged(local: HifzState, imported: HifzState, geo: HifzGeometry): HifzState {
            val surahs = local.surahs.toMutableMap()
            for ((s, ranges) in imported.surahs) surahs[s] = normalized((surahs[s] ?: emptyList()) + ranges)
            val reviews = local.reviews.toMutableMap()
            for ((page, theirs) in imported.reviews) {
                if (theirs.last > (reviews[page]?.last ?: -1)) reviews[page] = theirs
            }
            val starts = listOf(local.startedAt, imported.startedAt).filter { it > 0 }
            return HifzState(surahs, reviews, starts.minOrNull() ?: 0).pruned(geo)
        }

        /// Validates a decoded JSON object. Invalid entries are dropped and
        /// counted; valid ranges are merged. Returns null when [value] is not
        /// an object. Orphan review records are pruned when the state is
        /// applied (that needs page data), not here.
        fun parse(value: Any?, ayahCounts: List<Int>): Pair<HifzState, Int>? {
            val root = value as? JSONObject ?: return null
            var dropped = 0
            fun limit(s: Int) = if (ayahCounts.size == 114) ayahCounts[s - 1] else 286
            val surahs = HashMap<Int, List<HifzRange>>()
            val reviews = HashMap<Int, HifzReview>()
            var startedAt = 0

            present(root.opt("surahs"))?.let { raw ->
                if (raw is JSONObject) {
                    for (key in raw.keys()) {
                        val surah = digits(key)?.takeIf { it in 1..114 }
                        val pairs = raw.opt(key) as? org.json.JSONArray
                        if (surah == null || pairs == null) { dropped++; continue }
                        val ranges = ArrayList<HifzRange>()
                        for (i in 0 until pairs.length()) {
                            val two = pairs.opt(i) as? org.json.JSONArray
                            val from = if (two != null && two.length() == 2) jsonInt(two.opt(0)) else null
                            val to = if (two != null && two.length() == 2) jsonInt(two.opt(1)) else null
                            if (from == null || to == null || from < 1 || from > to || to > limit(surah)) {
                                dropped++; continue
                            }
                            ranges.add(HifzRange(from, to))
                        }
                        if (ranges.isNotEmpty()) surahs[surah] = normalized(ranges)
                    }
                } else dropped++
            }
            present(root.opt("reviews"))?.let { raw ->
                if (raw is JSONObject) {
                    for (key in raw.keys()) {
                        val page = digits(key)?.takeIf { it in 1..HifzGeometry.PAGE_COUNT }
                        val entry = raw.opt(key) as? JSONObject
                        val last = entry?.let { jsonInt(it.opt("last")) }
                        val level = entry?.let { jsonInt(it.opt("level")) }
                        if (page == null || last == null || last < 0 || level == null || level !in 0..5) {
                            dropped++; continue
                        }
                        reviews[page] = HifzReview(last, level)
                    }
                } else dropped++
            }
            present(root.opt("startedAt"))?.let { raw ->
                val seconds = jsonInt(raw)
                if (seconds != null && seconds >= 0) startedAt = seconds else dropped++
            }
            return HifzState(surahs, reviews, startedAt) to dropped
        }

        /// Parses the stored string; null when absent or unreadable.
        fun decode(string: String?, ayahCounts: List<Int>): HifzState? {
            if (string == null) return null
            val obj = try { JSONObject(string) } catch (_: Exception) { return null }
            return parse(obj, ayahCounts)?.first
        }

        private fun present(v: Any?): Any? = if (v == null || v == JSONObject.NULL) null else v

        /// Integral JSON numbers only, never booleans or strings.
        private fun jsonInt(v: Any?): Int? {
            val long: Long? = when (v) {
                is Int -> v.toLong()
                is Long -> v
                is Double -> if (v.isFinite() && v == floor(v) && abs(v) < 1e15) v.toLong() else null
                is Float -> if (v.isFinite() && v == floor(v) && abs(v) < 1e15) v.toLong() else null
                is java.math.BigDecimal -> jsonInt(v.toDouble())?.toLong()
                else -> null
            }
            return long?.takeIf { it in Int.MIN_VALUE..Int.MAX_VALUE }?.toInt()
        }

        /// ASCII digits only (no sign, no Arabic-Indic digits, no spaces).
        private fun digits(s: String): Int? =
            if (s.isNotEmpty() && s.length <= 4 && s.all { it in '0'..'9' }) s.toInt() else null
    }
}

object HifzDay {
    /// Days since 1970-01-01 of the LOCAL Gregorian calendar day.
    fun today(): Int = LocalDate.now().toEpochDay().toInt()
    fun epochDay(year: Int, month: Int, day: Int): Int = LocalDate.of(year, month, day).toEpochDay().toInt()
}

/// What the screens observe. Every change goes through one of the methods
/// below (called from click handlers), which persist immediately on an IO
/// thread; nothing is written from composition.
object HifzStore {
    const val KEY = "hifz.v1"

    var state by mutableStateOf(HifzState())
        private set
    var geometry: HifzGeometry? = null
        private set

    private val io = Executors.newSingleThreadExecutor()
    private var loaded = false

    /// Loads the tracker (call off the main thread: opens the Quran DB the
    /// first time). Safe to call repeatedly.
    @Synchronized
    fun load(context: Context) {
        if (loaded) return
        val app = context.applicationContext
        val geo = HifzGeometry.of(QuranDb.get(app)) ?: return
        geometry = geo
        val stored = HifzState.decode(KhatmahPlan.prefs(app).getString(KEY, null), geo.ayahCounts)
        state = (stored ?: HifzState()).pruned(geo)
        loaded = true
    }

    val hasMemorized: Boolean get() = !state.isEmpty

    fun due(): List<HifzDue> = geometry?.let { state.due(HifzDay.today(), it) } ?: emptyList()

    fun mark(context: Context, surah: Int, from: Int, to: Int) {
        val geo = geometry ?: return
        commit(context, state.mark(surah, from, to, geo, (System.currentTimeMillis() / 1000).toInt()))
    }

    fun unmark(context: Context, surah: Int, from: Int, to: Int) {
        val geo = geometry ?: return
        commit(context, state.unmark(surah, from, to, geo))
    }

    fun toggle(context: Context, surah: Int, ayah: Int) {
        if (state.isMemorized(surah, ayah)) unmark(context, surah, ayah, ayah) else mark(context, surah, ayah, ayah)
    }

    fun record(context: Context, page: Int, rating: HifzRating) =
        commit(context, state.record(page, rating, HifzDay.today()))

    /// Backup import: the state becomes exactly [next] (pruned first).
    fun replace(context: Context, next: HifzState) {
        val geo = geometry ?: return
        commit(context, next.pruned(geo))
    }

    private fun commit(context: Context, next: HifzState) {
        if (next == state) return
        state = next
        val app = context.applicationContext
        val json = if (next.isEmpty && next.reviews.isEmpty()) null else next.encoded()
        io.execute {
            val edit = KhatmahPlan.prefs(app).edit()
            if (json == null) edit.remove(KEY) else edit.putString(KEY, json)
            edit.apply()
        }
    }
}
