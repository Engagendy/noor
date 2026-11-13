package com.engagendy.noor

import org.json.JSONArray
import org.json.JSONObject

// Parent-side records kept inside each child's profile: notes on ayat, the
// "Recited to me" listening log, and when each surah was last practised.
// Pure model (org.json only, no Context), so the merge and round-trip
// rules are covered by JVM unit tests. The JSON shape is shared VERBATIM
// with iOS — every field is optional on read, so version-1 export files
// written before these records existed import unchanged.

/// A parent's note on one ayah. [category] and verdicts are kept as the
/// raw strings from the file, so a value added by a later version survives
/// a round trip through this one (the UI shows anything unknown as Other).
data class KidsNote(
    val id: String,
    val surah: Int,
    val ayah: Int,
    val category: String,
    val text: String,
    /// Unix seconds.
    val createdAt: Long,
    /// Unix seconds; null while the note is open.
    val resolvedAt: Long? = null,
) {
    val isOpen: Boolean get() = resolvedAt == null

    /// The newest moment this note changed — what "newer fields win" in
    /// the import merge compares.
    val stamp: Long get() = maxOf(createdAt, resolvedAt ?: 0L)

    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("surah", surah)
        put("ayah", ayah)
        put("category", category)
        put("text", text)
        put("createdAt", createdAt)
        resolvedAt?.let { put("resolvedAt", it) }
    }

    companion object {
        const val MEMORIZATION = "memorization"
        const val TAJWEED = "tajweed"
        const val PRONUNCIATION = "pronunciation"
        const val FLUENCY = "fluency"
        const val OTHER = "other"
        val categories = listOf(MEMORIZATION, TAJWEED, PRONUNCIATION, FLUENCY, OTHER)

        /// Null for an entry without an id or a valid surah:ayah.
        fun fromJson(json: JSONObject): KidsNote? {
            val id = json.optString("id", "").trim()
            val surah = json.optInt("surah", 0)
            val ayah = json.optInt("ayah", 0)
            if (id.isEmpty() || surah !in 1..114 || ayah < 1) return null
            return KidsNote(
                id = id,
                surah = surah,
                ayah = ayah,
                category = json.optString("category", OTHER).ifBlank { OTHER },
                text = json.optString("text", "").take(2000),
                createdAt = json.optLong("createdAt", 0L),
                resolvedAt = if (json.has("resolvedAt") && !json.isNull("resolvedAt"))
                    json.optLong("resolvedAt") else null)
        }
    }
}

/// One "Recited to me" entry: the child recited [surah] to a parent.
data class KidsSession(
    val id: String,
    val surah: Int,
    /// Unix seconds.
    val date: Long,
    /// "clean" | "needsWork" (raw; anything else reads as needs work).
    val verdict: String,
) {
    val isClean: Boolean get() = verdict == CLEAN

    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("surah", surah)
        put("date", date)
        put("verdict", verdict)
    }

    companion object {
        const val CLEAN = "clean"
        const val NEEDS_WORK = "needsWork"

        fun fromJson(json: JSONObject): KidsSession? {
            val id = json.optString("id", "").trim()
            val surah = json.optInt("surah", 0)
            if (id.isEmpty() || surah !in 1..114) return null
            return KidsSession(
                id = id,
                surah = surah,
                date = json.optLong("date", 0L),
                verdict = json.optString("verdict", NEEDS_WORK).ifBlank { NEEDS_WORK })
        }
    }
}

/// Where a surah stands for one child (the progress report's sections).
enum class KidsSurahStatus { MEMORIZED, IN_PROGRESS, NOT_STARTED }

object KidsRecords {
    fun parseNotes(array: JSONArray?): List<KidsNote> =
        if (array == null) emptyList()
        else (0 until array.length()).mapNotNull { array.optJSONObject(it)?.let(KidsNote::fromJson) }
            .distinctBy { it.id }

    fun parseSessions(array: JSONArray?): List<KidsSession> =
        if (array == null) emptyList()
        else (0 until array.length()).mapNotNull { array.optJSONObject(it)?.let(KidsSession::fromJson) }
            .distinctBy { it.id }

    fun parseLastPracticed(json: JSONObject?): Map<Int, Long> = buildMap {
        json?.keys()?.forEach { key ->
            val surah = key.toIntOrNull() ?: return@forEach
            if (surah !in 1..114) return@forEach
            val at = (json.opt(key) as? Number)?.toLong() ?: return@forEach
            put(surah, at)
        }
    }

    // ── Mutations (each returns a new profile) ────────────────────────────

    fun addNote(profile: KidsProfile, note: KidsNote): KidsProfile =
        profile.copy(notes = profile.notes.filterNot { it.id == note.id } + note)

    /// [at] = resolve time (unix s), or null to reopen.
    fun setResolved(profile: KidsProfile, noteId: String, at: Long?): KidsProfile =
        profile.copy(notes = profile.notes.map { if (it.id == noteId) it.copy(resolvedAt = at) else it })

    fun deleteNote(profile: KidsProfile, noteId: String): KidsProfile =
        profile.copy(notes = profile.notes.filterNot { it.id == noteId })

    /// Appends the session and moves the surah's last-practised time on.
    fun logSession(profile: KidsProfile, session: KidsSession): KidsProfile =
        practiced(
            profile.copy(sessions = profile.sessions.filterNot { it.id == session.id } + session),
            session.surah, session.date)

    /// Last practised never moves backwards.
    fun practiced(profile: KidsProfile, surah: Int, at: Long): KidsProfile {
        val current = profile.lastPracticed[surah]
        if (current != null && current >= at) return profile
        return profile.copy(lastPracticed = profile.lastPracticed + (surah to at))
    }

    // ── Import merge ──────────────────────────────────────────────────────

    /// The same child coming back from a file. Name / age / stars / listen
    /// mode / showNotesToChild: the file wins (the existing rule). Notes and
    /// sessions: union by id — when both sides have one, [newer] decides
    /// for notes and the file's copy wins for sessions. Last practised: the later
    /// time per surah. Deleted notes are not tombstoned, so a note deleted
    /// here but present in the file comes back.
    fun merge(existing: KidsProfile, incoming: KidsProfile): KidsProfile {
        val notes = LinkedHashMap<String, KidsNote>()
        existing.notes.forEach { notes[it.id] = it }
        incoming.notes.forEach { note ->
            val mine = notes[note.id]
            if (mine == null || newer(mine, note) === note) notes[note.id] = note
        }
        val sessions = LinkedHashMap<String, KidsSession>()
        existing.sessions.forEach { sessions[it.id] = it }
        incoming.sessions.forEach { sessions[it.id] = it }
        val practiced = existing.lastPracticed.toMutableMap()
        incoming.lastPracticed.forEach { (surah, at) ->
            practiced[surah] = maxOf(at, practiced[surah] ?: Long.MIN_VALUE)
        }
        return incoming.copy(
            // An older file without the layout keeps the device's choice.
            readerLayout = incoming.readerLayout ?: existing.readerLayout,
            repeats = incoming.repeats ?: existing.repeats,
            notes = notes.values.toList(),
            sessions = sessions.values.sortedBy { it.date },
            lastPracticed = practiced)
    }

    /// Two copies of one note: the one touched last wins (resolvedAt when
    /// resolved, else createdAt); on a tie a resolved copy beats an open
    /// one, then [incoming] wins. Same rule as iOS `KidsNote.newer`.
    fun newer(existing: KidsNote, incoming: KidsNote): KidsNote = when {
        existing.stamp != incoming.stamp -> if (existing.stamp > incoming.stamp) existing else incoming
        existing.isOpen != incoming.isOpen -> if (existing.isOpen) incoming else existing
        else -> incoming
    }

        // ── Report queries ────────────────────────────────────────────────────

    /// Memorized = three stars. In progress = one or two stars, or any
    /// "Recited to me" session or note on the surah. Otherwise not started.
    fun status(profile: KidsProfile, surah: Int): KidsSurahStatus {
        val stars = profile.stars[surah] ?: 0
        return when {
            stars >= KidsMode.MAX_STARS -> KidsSurahStatus.MEMORIZED
            stars > 0 || profile.sessions.any { it.surah == surah } ||
                profile.notes.any { it.surah == surah } -> KidsSurahStatus.IN_PROGRESS
            else -> KidsSurahStatus.NOT_STARTED
        }
    }

    fun lastSession(profile: KidsProfile, surah: Int): KidsSession? =
        profile.sessions.filter { it.surah == surah }.maxByOrNull { it.date }

    fun openNotes(profile: KidsProfile, surah: Int? = null): List<KidsNote> =
        profile.notes.filter { it.isOpen && (surah == null || it.surah == surah) }

    /// Ayat a child sees the discreet dot on (open notes only, and only
    /// when the parent chose to show notes).
    fun dotAyat(profile: KidsProfile?, surah: Int): Set<Int> =
        if (profile == null || !profile.showNotesToChild) emptySet()
        else openNotes(profile, surah).mapTo(HashSet()) { it.ayah }
}

/// The export file, `{"version":1,"profiles":[…],"activeProfile":"…",
/// "pinHash":"…"}`. Pure, so the round trip is unit-tested.
object KidsBackup {
    const val VERSION = 1

    class Decoded(val profiles: List<KidsProfile>, val activeProfile: String?, val pinHash: String)

    fun encode(profiles: List<KidsProfile>, activeProfile: String?, pinHash: String): String =
        JSONObject().apply {
            put("version", VERSION)
            put("profiles", JSONArray().apply { profiles.forEach { put(it.toJson()) } })
            put("activeProfile", activeProfile.orEmpty())
            put("pinHash", pinHash)
        }.toString(2)

    /// Null for anything that is not a version-1 kids backup with at least
    /// one well-formed profile — a bad file never half-imports.
    fun decode(text: String): Decoded? = runCatching {
        val json = JSONObject(text)
        if (json.optInt("version", -1) != VERSION) return null
        val array = json.optJSONArray("profiles") ?: return null
        val list = (0 until array.length()).map { i ->
            array.optJSONObject(i)?.let(KidsProfile::fromJson) ?: return null
        }.distinctBy { it.id }
        if (list.isEmpty()) return null
        val pin = json.optString("pinHash", "")
        if (pin.isNotEmpty() && !isValidPinHash(pin)) return null
        Decoded(list, json.optString("activeProfile", "").ifEmpty { null }, pin)
    }.getOrNull()

    private fun isHex(text: String) = text.all { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }

    /// "<32-hex salt>:<64-hex digest>".
    fun isValidPinHash(value: String): Boolean {
        val parts = value.split(":")
        return parts.size == 2 && parts[0].length == 32 && isHex(parts[0]) &&
            parts[1].length == 64 && isHex(parts[1])
    }
}
