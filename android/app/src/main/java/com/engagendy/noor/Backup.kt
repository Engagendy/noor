package com.engagendy.noor

import org.json.JSONArray
import org.json.JSONObject
import java.io.InputStream
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale
import kotlin.math.abs
import kotlin.math.floor

/// The backup file: ONE plain UTF-8 JSON document holding the user's own
/// data, readable by the iOS and the Android app alike (no server, no
/// account). Android twin of iOS App/BackupFile.swift — same envelope, same
/// section shapes, same validation and merge rules. Pure (org.json only) so
/// it is unit-tested on the JVM; applying it to the live stores is
/// `BackupApplier` below.
///
///     {"format":"noor-backup","version":1,"createdAt":1767225600,
///      "platform":"android","appVersion":"2.4.0","data":{ … }}
///
/// Every `data` section is optional and unknown sections/keys are ignored.
/// Never in the file: location or city, notification settings, the kids-mode
/// PIN, downloaded content, device identifiers.
///
/// Sections (see the iOS file for the full shapes): prayerLog, bookmarks,
/// resume {reader, audio, hadith, matn}, khatmah, athkarFavorites,
/// hadithBookmarks (an array of "bukhari:123" keys, see HadithBookmarks).

class BackupException(val kind: Kind, val part: String = "") : Exception(kind.name + part) {
    enum class Kind { TOO_LARGE, NOT_JSON, WRONG_FORMAT, UNSUPPORTED_VERSION, MALFORMED }
}

data class ReaderPosition(val page: Int?, val surah: Int?, val mode: String?, val at: Double)
data class AudioPosition(val surah: Int, val ayah: Int, val at: Double)

data class BackupResume(
    val reader: ReaderPosition? = null,
    val audio: AudioPosition? = null,
    val hadith: HadithResume? = null,
    val matn: MatnResume? = null,
) {
    val isEmpty: Boolean get() = reader == null && audio == null && hadith == null && matn == null
}

/// Every khatmah value as one plain value. `goalStart` is epoch SECONDS (the
/// file's unit; the iOS side stores seconds too). Android keeps the start as
/// an epoch DAY in prefs, so it is converted at the prefs boundary.
data class KhatmahState(
    val goalDays: Int = 0,
    val goalStart: Double = 0.0,
    val goalStartPage: Int = 0,
    val page: Int = 0,
    val maxPage: Int = 0,
    val completions: Int = 0,
    val completionDates: List<Double> = emptyList(),
)

data class BackupData(
    val prayerLog: PrayerLogData? = null,
    val bookmarks: BookmarkData? = null,
    val resume: BackupResume? = null,
    val khatmah: KhatmahState? = null,
    val athkarFavorites: List<String>? = null,
    val hadithBookmarks: List<String>? = null,
    /// The hifz tracker (`hifz.v1`), carried as-is.
    val hifz: HifzState? = null,
)

class BackupFile(
    val createdAt: Long,
    val platform: String,
    val appVersion: String,
    val data: BackupData,
    /// Entries dropped while decoding (invalid, duplicated, out of range).
    val skipped: Int = 0,
) {
    companion object {
        const val FORMAT = "noor-backup"
        const val CURRENT_VERSION = 1
        const val MAX_BYTES = 10 * 1024 * 1024
        const val EXTENSION = "noorbackup"

        /// `noor-backup-2026-11-28` + extension; ASCII digits whatever the
        /// per-app locale.
        fun fileName(day: LocalDate = LocalDate.now()): String =
            String.format(Locale.ROOT, "noor-backup-%04d-%02d-%02d.%s",
                day.year, day.monthValue, day.dayOfMonth, EXTENSION)

        /// Reads at most the cap (+1 byte, to detect an oversized file).
        fun readBytes(stream: InputStream): ByteArray {
            val out = java.io.ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            var total = 0
            while (true) {
                val n = stream.read(buffer)
                if (n < 0) break
                total += n
                if (total > MAX_BYTES) throw BackupException(BackupException.Kind.TOO_LARGE)
                out.write(buffer, 0, n)
            }
            return out.toByteArray()
        }

        // MARK: Encode

        fun encode(file: BackupFile): String {
            val sections = JSONObject()
            file.data.prayerLog?.let { log ->
                val days = JSONObject()
                log.days.toSortedMap().forEach { (k, v) -> days.put(k, v) }
                sections.put("prayerLog", JSONObject().put("days", days).put("qada", JSONArray(log.qada)))
            }
            file.data.bookmarks?.let { b ->
                sections.put("bookmarks", JSONObject(b.toJson()))
            }
            file.data.resume?.takeIf { !it.isEmpty }?.let { r ->
                val out = JSONObject()
                r.reader?.let {
                    val o = JSONObject().put("at", number(it.at))
                    it.page?.let { p -> o.put("page", p) }
                    it.surah?.let { s -> o.put("surah", s) }
                    it.mode?.let { m -> o.put("mode", m) }
                    out.put("reader", o)
                }
                r.audio?.let {
                    out.put("audio", JSONObject().put("surah", it.surah).put("ayah", it.ayah)
                        .put("at", number(it.at)))
                }
                r.hadith?.let {
                    out.put("hadith", JSONObject().put("collection", it.collection).put("book", it.book)
                        .put("number", it.number).put("at", number(it.at)))
                }
                r.matn?.let {
                    out.put("matn", JSONObject().put("id", it.id).put("line", it.line)
                        .put("at", number(it.at)))
                }
                sections.put("resume", out)
            }
            file.data.khatmah?.let {
                sections.put("khatmah", JSONObject()
                    .put("goalDays", it.goalDays).put("goalStart", number(it.goalStart))
                    .put("goalStartPage", it.goalStartPage).put("page", it.page)
                    .put("maxPage", it.maxPage).put("completions", it.completions)
                    .put("completionDates", JSONArray(it.completionDates.map { d -> number(d) })))
            }
            file.data.athkarFavorites?.let { sections.put("athkarFavorites", JSONArray(it.sorted())) }
            file.data.hadithBookmarks?.let { sections.put("hadithBookmarks", JSONArray(it.sorted())) }
            file.data.hifz?.let { sections.put("hifz", it.toJsonObject()) }
            return JSONObject()
                .put("format", FORMAT).put("version", CURRENT_VERSION)
                .put("createdAt", file.createdAt).put("platform", file.platform)
                .put("appVersion", file.appVersion).put("data", sections)
                .toString()
        }

        /// Whole seconds print without ".0", like the iOS file.
        private fun number(value: Double): Any =
            if (value == floor(value) && abs(value) < 1e15) value.toLong() else value

        // MARK: Decode (strict and total)

        /// Parses and validates [raw]. Throws before returning anything if the
        /// file as a whole is wrong; a bad ENTRY inside an otherwise valid
        /// section is dropped and counted in `skipped`. `ayahCounts[i]` is the
        /// ayah count of surah i+1 (from the bundled database).
        fun decode(raw: ByteArray, ayahCounts: List<Int>): BackupFile {
            if (raw.size > MAX_BYTES) throw BackupException(BackupException.Kind.TOO_LARGE)
            val text = try {
                Charsets.UTF_8.newDecoder()
                    .onMalformedInput(java.nio.charset.CodingErrorAction.REPORT)
                    .onUnmappableCharacter(java.nio.charset.CodingErrorAction.REPORT)
                    .decode(java.nio.ByteBuffer.wrap(raw)).toString()
            } catch (_: Exception) { throw BackupException(BackupException.Kind.NOT_JSON) }
            val root = try {
                val tokener = org.json.JSONTokener(text.removePrefix("\uFEFF"))
                val value = tokener.nextValue()
                // Anything after the document (other than whitespace) is not JSON.
                if (tokener.nextClean() != '\u0000') throw BackupException(BackupException.Kind.NOT_JSON)
                when (value) {
                    is JSONObject -> value
                    is JSONArray -> null          // valid JSON, not a backup
                    else -> throw BackupException(BackupException.Kind.NOT_JSON)
                }
            } catch (e: BackupException) { throw e }
            catch (_: Exception) { throw BackupException(BackupException.Kind.NOT_JSON) }
            if (root == null) throw BackupException(BackupException.Kind.WRONG_FORMAT)
            if ((root.opt("format") as? String) != FORMAT) throw BackupException(BackupException.Kind.WRONG_FORMAT)
            val version = Rules.int(root.opt("version"))
                ?: throw BackupException(BackupException.Kind.MALFORMED, "version")
            if (version < 1) throw BackupException(BackupException.Kind.MALFORMED, "version")
            if (version > CURRENT_VERSION) throw BackupException(BackupException.Kind.UNSUPPORTED_VERSION)

            var createdAt = 0L
            Rules.present(root.opt("createdAt"))?.let {
                val seconds = Rules.long(it)
                if (seconds == null || seconds < 0) throw BackupException(BackupException.Kind.MALFORMED, "createdAt")
                createdAt = seconds
            }
            val platform = (root.opt("platform") as? String)?.take(16) ?: ""
            val appVersion = (root.opt("appVersion") as? String)?.take(32) ?: ""
            val sections = Rules.present(root.opt("data"))?.let {
                it as? JSONObject ?: throw BackupException(BackupException.Kind.MALFORMED, "data")
            } ?: JSONObject()

            val rules = Rules(ayahCounts)
            fun obj(name: String): JSONObject? = Rules.present(sections.opt(name))?.let {
                it as? JSONObject ?: throw BackupException(BackupException.Kind.MALFORMED, name)
            }
            fun list(name: String): JSONArray? = Rules.present(sections.opt(name))?.let {
                it as? JSONArray ?: throw BackupException(BackupException.Kind.MALFORMED, name)
            }
            val skipped = BackupCounter()
            val data = BackupData(
                prayerLog = obj("prayerLog")?.let { rules.prayerLog(it, skipped) },
                bookmarks = obj("bookmarks")?.let { rules.bookmarks(it, skipped) },
                resume = obj("resume")?.let { rules.resume(it, skipped) },
                khatmah = obj("khatmah")?.let { rules.khatmah(it, skipped) },
                athkarFavorites = list("athkarFavorites")?.let { rules.keys(it, skipped) { k -> k.isNotEmpty() } },
                hadithBookmarks = list("hadithBookmarks")?.let {
                    rules.keys(it, skipped) { k ->
                        val colon = k.indexOf(':')
                        // The Sahih packs plus the bundled Forty ("nawawi:7", "qudsi:3").
                        colon > 0 && (HadithCollection.entries.any { c -> c.key == k.substring(0, colon) } ||
                            k.substring(0, colon) in setOf("nawawi", "qudsi")) &&
                            colon < k.length - 1
                    }
                },
            )
            val hifz = obj("hifz")?.let { section ->
                val parsed = HifzState.parse(section, ayahCounts)
                    ?: throw BackupException(BackupException.Kind.MALFORMED, "hifz")
                skipped.n += parsed.second
                parsed.first
            }
            return BackupFile(createdAt, platform, appVersion, data.copy(hifz = hifz), skipped.n)
        }
    }
}

class BackupCounter { var n = 0 }

/// JSON helpers and per-section validation. Numbers only from numbers
/// (never booleans or strings), integral where an integer is expected.
private class Rules(private val ayahCounts: List<Int>) {
    companion object {
        fun present(v: Any?): Any? = if (v == null || v == JSONObject.NULL) null else v

        fun long(v: Any?): Long? = when (v) {
            is Int -> v.toLong()
            is Long -> v
            is Double -> if (v.isFinite() && v == floor(v) && abs(v) < 1e15) v.toLong() else null
            is Float -> long(v.toDouble())
            is java.math.BigDecimal -> long(v.toDouble())
            else -> null
        }

        fun int(v: Any?): Int? = long(v)?.takeIf { it in Int.MIN_VALUE..Int.MAX_VALUE }?.toInt()

        fun double(v: Any?): Double? = when (v) {
            is Int -> v.toDouble()
            is Long -> v.toDouble()
            is Double -> v.takeIf { it.isFinite() }
            is Float -> v.toDouble().takeIf { it.isFinite() }
            is java.math.BigDecimal -> v.toDouble().takeIf { it.isFinite() }
            else -> null
        }

        /// `yyyy-MM-dd`, ASCII digits, a plausible calendar date.
        fun isDayKey(key: String): Boolean {
            if (key.length != 10 || key[4] != '-' || key[7] != '-') return false
            fun num(from: Int, to: Int): Int? {
                var total = 0
                for (i in from until to) {
                    val c = key[i]
                    if (c !in '0'..'9') return null
                    total = total * 10 + (c - '0')
                }
                return total
            }
            val y = num(0, 4) ?: return false
            val m = num(5, 7) ?: return false
            val d = num(8, 10) ?: return false
            return y in 1900..2200 && m in 1..12 && d in 1..31
        }

        fun isValidMarks(s: String) = s.length == 5 && s.all { it in '0'..'2' }
    }

    private fun validAyah(surah: Int?, ayah: Int?): Boolean {
        if (surah == null || ayah == null || surah !in 1..114) return false
        val limit = if (ayahCounts.size == 114) ayahCounts[surah - 1] else 286
        return ayah in 1..limit
    }

    // prayerLog
    fun prayerLog(o: JSONObject, skipped: BackupCounter): PrayerLogData {
        val days = mutableMapOf<String, String>()
        when (val raw = present(o.opt("days"))) {
            null -> {}
            is JSONObject -> raw.keys().forEach { key ->
                val v = raw.opt(key)
                if (isDayKey(key) && v is String && isValidMarks(v)) {
                    if (v != "00000") days[key] = v
                } else skipped.n++
            }
            else -> skipped.n++
        }
        var qada = List(5) { 0 }
        when (val raw = present(o.opt("qada"))) {
            null -> {}
            is JSONArray -> {
                val values = (0 until raw.length()).map { int(raw.opt(it)) }
                if (values.size == 5 && values.all { it != null && it in 0..PrayerLogData.MAX_QADA })
                    qada = values.map { it!! }
                else skipped.n++
            }
            else -> skipped.n++
        }
        return PrayerLogData(days, qada)
    }

    // bookmarks
    fun bookmarks(o: JSONObject, skipped: BackupCounter): BookmarkData {
        val folders = mutableListOf<String>()
        fun addFolder(name: String) {
            if (folders.none { it.equals(name, ignoreCase = true) }) folders.add(name)
        }
        when (val raw = present(o.opt("folders"))) {
            null -> {}
            is JSONArray -> for (i in 0 until raw.length()) {
                val name = raw.opt(i)
                val clean = (name as? String)?.trim()
                if (clean != null && clean.isNotEmpty() && clean.codePointCount(0, clean.length) <= BookmarkRules.FOLDER_NAME_LIMIT)
                    addFolder(clean)
                else skipped.n++
            }
            else -> throw BackupException(BackupException.Kind.MALFORMED, "bookmarks")
        }
        val records = mutableListOf<BookmarkEntry>()
        val seen = HashSet<String>()
        when (val raw = present(o.opt("bookmarks"))) {
            null -> {}
            is JSONArray -> for (i in 0 until raw.length()) {
                val entry = (raw.opt(i) as? JSONObject)?.let { record(it) }
                if (entry == null || !seen.add(entry.key)) { skipped.n++; continue }
                val folder = entry.folder
                if (folder != null) {
                    val hit = folders.firstOrNull { it.equals(folder, ignoreCase = true) }
                    if (hit != null) { records.add(entry.copy(folder = hit)); continue }
                    addFolder(folder)
                }
                records.add(entry)
            }
            else -> throw BackupException(BackupException.Kind.MALFORMED, "bookmarks")
        }
        return BookmarkData(folders, records.sortedWith(compareBy({ it.surahId }, { it.ayah })))
    }

    private fun record(o: JSONObject): BookmarkEntry? {
        val surah = int(o.opt("surahId")); val ayah = int(o.opt("ayah"))
        if (!validAyah(surah, ayah)) return null
        var createdAt = 0L
        present(o.opt("createdAt"))?.let {
            createdAt = long(it)?.takeIf { s -> s >= 0 } ?: return null
        }
        var note = ""
        present(o.opt("note"))?.let {
            val text = it as? String ?: return null
            if (text.codePointCount(0, text.length) > BookmarkRules.NOTE_LIMIT) return null
            note = text
        }
        var highlight = 0
        present(o.opt("highlight"))?.let {
            highlight = int(it)?.takeIf { h -> h in 0..BookmarkRules.HIGHLIGHT_COUNT } ?: return null
        }
        var folder: String? = null
        present(o.opt("folder"))?.let {
            val trimmed = (it as? String ?: return null).trim()
            if (trimmed.codePointCount(0, trimmed.length) > BookmarkRules.FOLDER_NAME_LIMIT) return null
            folder = trimmed.ifEmpty { null }
        }
        return BookmarkEntry(surah!!, ayah!!, createdAt, note, highlight, folder)
    }

    // resume
    fun resume(o: JSONObject, skipped: BackupCounter): BackupResume {
        fun at(v: Any?): Double? = if (present(v) == null) 0.0 else double(v)?.takeIf { it >= 0 }
        var reader: ReaderPosition? = null
        present(o.opt("reader"))?.let { raw ->
            val e = raw as? JSONObject
            val ts = e?.let { at(it.opt("at")) }
            val pageRaw = e?.let { present(it.opt("page")) }
            val surahRaw = e?.let { present(it.opt("surah")) }
            val page = pageRaw?.let { int(it) }
            val surah = surahRaw?.let { int(it) }
            val ok = e != null && ts != null &&
                (pageRaw == null || page in 1..604) && (surahRaw == null || surah in 1..114) &&
                (pageRaw != null || surahRaw != null)
            if (ok) {
                val mode = (e!!.opt("mode") as? String)?.takeIf { it == "page" || it == "surah" }
                reader = ReaderPosition(page, surah, mode, ts!!)
            } else skipped.n++
        }
        var audio: AudioPosition? = null
        present(o.opt("audio"))?.let { raw ->
            val e = raw as? JSONObject
            val surah = e?.let { int(it.opt("surah")) }; val ayah = e?.let { int(it.opt("ayah")) }
            val ts = e?.let { at(it.opt("at")) }
            if (e != null && validAyah(surah, ayah) && ts != null) audio = AudioPosition(surah!!, ayah!!, ts)
            else skipped.n++
        }
        var hadith: HadithResume? = null
        present(o.opt("hadith"))?.let { raw ->
            val e = raw as? JSONObject
            val collection = e?.opt("collection") as? String
            val book = e?.let { int(it.opt("book")) }
            val number = e?.opt("number") as? String
            val ts = e?.let { double(it.opt("at")) }
            if (e != null && collection != null && HadithCollection.entries.any { it.key == collection } &&
                book != null && book in 0 until 100_000 && number != null && number.isNotEmpty() &&
                number.codePointCount(0, number.length) <= 64 && ts != null && ts > 0)
                hadith = HadithResume(collection, book, number, ts)
            else skipped.n++
        }
        var matn: MatnResume? = null
        present(o.opt("matn"))?.let { raw ->
            val e = raw as? JSONObject
            val id = e?.opt("id") as? String
            val line = e?.let { int(it.opt("line")) }
            val ts = e?.let { double(it.opt("at")) }
            if (e != null && id != null && id.isNotEmpty() && id.codePointCount(0, id.length) <= 128 &&
                line != null && line in 1..100_000 && ts != null && ts > 0)
                matn = MatnResume(id, line, ts)
            else skipped.n++
        }
        return BackupResume(reader, audio, hadith, matn)
    }

    // khatmah
    fun khatmah(o: JSONObject, skipped: BackupCounter): KhatmahState? {
        fun field(key: String, range: IntRange): Int? {
            val v = present(o.opt(key)) ?: return 0
            return int(v)?.takeIf { it in range }
        }
        val goalDays = field("goalDays", 0..3650)
        val goalStartPage = field("goalStartPage", 0..604)
        val page = field("page", 0..604)
        val maxPage = field("maxPage", 0..604)
        val completions = field("completions", 0..PrayerLogData.MAX_QADA)
        if (goalDays == null || goalStartPage == null || page == null || maxPage == null || completions == null) {
            skipped.n++; return null
        }
        var goalStart = 0.0
        present(o.opt("goalStart"))?.let {
            goalStart = double(it)?.takeIf { s -> s >= 0 } ?: run { skipped.n++; return null }
        }
        if (goalDays > 0 && goalStart <= 0) { skipped.n++; return null }
        val dates = mutableListOf<Double>()
        when (val raw = present(o.opt("completionDates"))) {
            null -> {}
            is JSONArray -> {
                for (i in 0 until minOf(raw.length(), 2_000)) {
                    val d = double(raw.opt(i))
                    if (d != null && d > 0) dates.add(d) else skipped.n++
                }
                if (raw.length() > 2_000) skipped.n += raw.length() - 2_000
            }
            else -> { skipped.n++; return null }
        }
        return KhatmahState(goalDays, goalStart, goalStartPage, page, maxPage, completions, dates)
    }

    // key lists
    fun keys(list: JSONArray, skipped: BackupCounter, valid: (String) -> Boolean): List<String> {
        val seen = LinkedHashSet<String>()
        for (i in 0 until list.length()) {
            val k = list.opt(i) as? String
            if (k == null || k.length > 200 || !valid(k) || k.any { it.isISOControl() }) { skipped.n++; continue }
            seen.add(k)
        }
        return seen.toList()
    }
}

/// Merge rules of an import — identical to iOS BackupMerge.
object BackupMerge {
    fun hifz(local: HifzState, imported: HifzState, geo: HifzGeometry): HifzState =
        HifzState.merged(local, imported, geo)

    /// Union by (surah, ayah); on a conflict LOCAL wins except that each of
    /// its empty fields (note, highlight, folder) is filled from the
    /// imported one. Folders: union by case-insensitive name, local spelling
    /// and order first.
    fun bookmarks(local: BookmarkData, imported: BookmarkData): BookmarkData {
        val folders = local.folders.toMutableList()
        fun canonical(name: String?): String? {
            if (name.isNullOrEmpty()) return null
            folders.firstOrNull { it.equals(name, ignoreCase = true) }?.let { return it }
            folders.add(name)
            return name
        }
        imported.folders.forEach { canonical(it) }
        val records = LinkedHashMap<String, BookmarkEntry>()
        local.bookmarks.forEach { records[it.key] = it }
        for (incoming in imported.bookmarks) {
            val folder = canonical(incoming.folder)
            val mine = records[incoming.key]
            records[incoming.key] =
                if (mine == null) incoming.copy(folder = folder)
                else mine.copy(
                    note = if (mine.note.isEmpty()) incoming.note else mine.note,
                    highlight = if (mine.highlight == 0) incoming.highlight else mine.highlight,
                    folder = if (mine.folder.isNullOrEmpty()) folder else mine.folder)
        }
        return BookmarkData(folders, records.values.sortedWith(compareBy({ it.surahId }, { it.ayah })))
    }

    /// Per day and prayer a local unmarked slot takes the imported mark, a
    /// local mark wins; owed counts are the larger. The +1/-1 qada deltas
    /// are NOT re-applied.
    fun prayerLog(local: PrayerLogData, imported: PrayerLogData): PrayerLogData {
        val days = local.days.toMutableMap()
        for ((key, incoming) in imported.days) {
            val mine = days[key] ?: "00000"
            if (mine.length != 5 || incoming.length != 5) continue
            val next = String(CharArray(5) { if (mine[it] == '0') incoming[it] else mine[it] })
            if (next == "00000") days.remove(key) else days[key] = next
        }
        return PrayerLogData(days, List(5) { maxOf(local.qada[it], imported.qada[it]) })
    }

    /// The imported positions that overwrite the local ones: each only when
    /// strictly newer (no timestamps = local wins).
    fun resume(local: BackupResume, imported: BackupResume): BackupResume = BackupResume(
        reader = imported.reader?.takeIf { it.at > (local.reader?.at ?: -1.0) },
        audio = imported.audio?.takeIf { it.at > (local.audio?.at ?: -1.0) },
        hadith = imported.hadith?.takeIf { it.at > (local.hadith?.at ?: -1.0) },
        matn = imported.matn?.takeIf { it.at > (local.matn?.at ?: -1.0) })

    /// Plan = whichever started later (the same plan keeps the further page);
    /// completions and the furthest page ever reached = the larger; dates =
    /// union.
    fun khatmah(local: KhatmahState, imported: KhatmahState): KhatmahState {
        var merged = local.copy(
            completions = maxOf(local.completions, imported.completions),
            maxPage = maxOf(local.maxPage, imported.maxPage),
            completionDates = (local.completionDates + imported.completionDates).toSortedSet().toList())
        if (imported.goalDays > 0) {
            if (local.goalDays == 0 || imported.goalStart > local.goalStart) {
                merged = merged.copy(goalDays = imported.goalDays, goalStart = imported.goalStart,
                    goalStartPage = imported.goalStartPage, page = imported.page)
            } else if (imported.goalStart == local.goalStart && imported.goalDays == local.goalDays) {
                merged = merged.copy(page = maxOf(local.page, imported.page))
            }
        }
        return merged
    }
}

/// What the import screen shows before the user chooses Merge or Replace.
data class BackupSummary(
    val createdAt: Long,
    val platform: String,
    val bookmarks: Int,
    val notes: Int,
    val highlights: Int,
    val folders: Int,
    val loggedDays: Int,
    val qadaOwed: Int,
    val hasResume: Boolean,
    val hasKhatmah: Boolean,
    val athkarFavorites: Int,
    val hadithBookmarks: Int,
    val skipped: Int,
    val hifzAyat: Int = 0,
) {
    /// Nothing the file carries can be restored on this platform.
    val isEmpty: Boolean get() = bookmarks == 0 && folders == 0 && loggedDays == 0 && qadaOwed == 0 &&
        !hasResume && !hasKhatmah && athkarFavorites == 0 && hadithBookmarks == 0 && hifzAyat == 0

    companion object {
        fun of(file: BackupFile): BackupSummary {
            val d = file.data
            return BackupSummary(
                createdAt = file.createdAt, platform = file.platform,
                bookmarks = d.bookmarks?.bookmarks?.size ?: 0,
                notes = d.bookmarks?.bookmarks?.count { it.note.isNotEmpty() } ?: 0,
                highlights = d.bookmarks?.bookmarks?.count { it.highlight != 0 } ?: 0,
                folders = d.bookmarks?.folders?.size ?: 0,
                loggedDays = d.prayerLog?.days?.size ?: 0,
                qadaOwed = d.prayerLog?.qada?.sum() ?: 0,
                hasResume = d.resume?.isEmpty == false,
                hasKhatmah = d.khatmah != null,
                athkarFavorites = d.athkarFavorites?.size ?: 0,
                hadithBookmarks = d.hadithBookmarks?.size ?: 0,
                skipped = file.skipped, hifzAyat = d.hifz?.memorizedCount ?: 0)
        }
    }
}

enum class BackupMode { MERGE, REPLACE }

/// Reads the live stores into a file and applies an imported one back,
/// through each store's own API. Nothing is written until `apply`.
object BackupApplier {
    private fun zone(): ZoneId = ZoneId.systemDefault()

    fun localResume(context: android.content.Context): BackupResume {
        val noor = KhatmahPlan.prefs(context)
        val audio = context.getSharedPreferences("audio", android.content.Context.MODE_PRIVATE)
        val page = noor.getInt("reader.lastPage", 0)
        val surah = noor.getInt("reader.lastSurah", 0)
        val readAt = noor.getLong("reader.lastReadAt", 0L).toDouble()
        val reader = if ((readAt > 0 || page > 0) && (page > 0 || surah in 1..114)) ReaderPosition(
            page = page.takeIf { it in 1..604 }, surah = surah.takeIf { it in 1..114 },
            mode = noor.getString("reader.lastMode", null)?.takeIf { it == "page" || it == "surah" },
            at = readAt) else null
        val audioSurah = audio.getInt("audio.lastSurah", 0)
        val audioAyah = audio.getInt("audio.lastAyah", 0)
        return BackupResume(
            reader = reader,
            audio = if (audioSurah in 1..114 && audioAyah >= 1)
                AudioPosition(audioSurah, audioAyah, audio.getLong("audio.lastAt", 0L).toDouble()) else null,
            hadith = HadithResume.load(noor),
            matn = MatnResume.load(noor))
    }

    fun writeResume(context: android.content.Context, resume: BackupResume) {
        val noor = KhatmahPlan.prefs(context)
        val edit = noor.edit()
        resume.reader?.let { r ->
            r.page?.let { edit.putInt("reader.lastPage", it) }
            r.surah?.let { edit.putInt("reader.lastSurah", it) }
            edit.putLong("reader.lastReadAt", r.at.toLong())
            // Android resumes into the page or the flow reader by this flag.
            val mode = r.mode?.takeIf { (it == "page" && r.page != null) || (it == "surah" && r.surah != null) }
                ?: if (r.page != null) "page" else "surah"
            edit.putString("reader.lastMode", mode)
        }
        resume.hadith?.let { edit.putString(HadithResume.KEY, it.encoded()) }
        resume.matn?.let { edit.putString(MatnResume.KEY, it.encoded()) }
        edit.apply()
        resume.audio?.let {
            context.getSharedPreferences("audio", android.content.Context.MODE_PRIVATE).edit()
                .putInt("audio.lastSurah", it.surah).putInt("audio.lastAyah", it.ayah)
                .putLong("audio.lastAt", it.at.toLong()).apply()
        }
    }

    fun localKhatmah(context: android.content.Context): KhatmahState {
        val p = KhatmahPlan.prefs(context)
        val days = p.getInt("khatmah.goalDays", 0)
        val startDay = p.getLong("khatmah.goalStart", 0L)
        return KhatmahState(
            goalDays = days,
            goalStart = if (days > 0 && startDay > 0)
                LocalDate.ofEpochDay(startDay).atStartOfDay(zone()).toEpochSecond().toDouble() else 0.0,
            goalStartPage = p.getInt("khatmah.goalStartPage", 0),
            page = p.getInt("khatmah.page", 0),
            maxPage = p.getInt("khatmah.maxPage", 0),
            completions = p.getInt("khatmah.completions", 0),
            completionDates = KhatmahPlan.completionDates(context).map { it.toDouble() })
    }

    fun writeKhatmah(context: android.content.Context, k: KhatmahState) {
        val startDay = if (k.goalStart > 0)
            Instant.ofEpochSecond(k.goalStart.toLong()).atZone(zone()).toLocalDate().toEpochDay() else 0L
        KhatmahPlan.prefs(context).edit()
            .putInt("khatmah.goalDays", k.goalDays)
            .putLong("khatmah.goalStart", startDay)
            .putInt("khatmah.goalStartPage", k.goalStartPage)
            .putInt("khatmah.page", k.page)
            .putInt("khatmah.maxPage", k.maxPage)
            .putInt("khatmah.completions", k.completions)
            .putString("khatmah.completionDates", k.completionDates.joinToString(",") { it.toLong().toString() })
            .apply()
    }

    fun makeFile(context: android.content.Context, appVersion: String, nowSeconds: Long): BackupFile {
        BookmarkStore.init(context)
        val resume = localResume(context)
        return BackupFile(
            createdAt = nowSeconds, platform = "android", appVersion = appVersion,
            data = BackupData(
                prayerLog = PrayerLogStore.data,
                bookmarks = BookmarkStore.data,
                resume = resume.takeIf { !it.isEmpty },
                khatmah = localKhatmah(context),
                athkarFavorites = AthkarFavorites.keys.sorted(),
                hadithBookmarks = HadithBookmarks.keys.sorted(),
                hifz = HifzStore.state.takeIf { HifzStore.geometry != null && !it.isEmpty }))
    }

    fun apply(context: android.content.Context, file: BackupFile, mode: BackupMode) {
        val d = file.data
        val replace = mode == BackupMode.REPLACE
        d.prayerLog?.let {
            PrayerLogStore.replace(context, if (replace) it else BackupMerge.prayerLog(PrayerLogStore.data, it))
        }
        d.bookmarks?.let {
            BookmarkStore.init(context)
            BookmarkStore.restore(context, if (replace) it else BackupMerge.bookmarks(BookmarkStore.data, it))
        }
        d.resume?.let {
            writeResume(context, if (replace) it else BackupMerge.resume(localResume(context), it))
        }
        d.khatmah?.let {
            writeKhatmah(context, if (replace) it else BackupMerge.khatmah(localKhatmah(context), it))
        }
        d.athkarFavorites?.let {
            AthkarFavorites.setAll(context, if (replace) it.toSet() else AthkarFavorites.keys + it)
        }
        d.hadithBookmarks?.let {
            HadithBookmarks.setAll(context, if (replace) it.toSet() else HadithBookmarks.keys + it)
        }
        d.hifz?.let { imported ->
            HifzStore.geometry?.let { geo ->
                HifzStore.replace(context,
                    if (replace) imported else BackupMerge.hifz(HifzStore.state, imported, geo))
            }
        }
    }
}
