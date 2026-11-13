package com.engagendy.noor

import android.content.Context
import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.UUID
import java.util.concurrent.Executors
import org.json.JSONArray
import org.json.JSONObject

/// One child. Everything a child earns or chooses lives here, so two
/// siblings sharing a device never share stars.
data class KidsProfile(
    val id: String,
    val name: String,
    val age: Int,
    val stars: Map<Int, Int>,
    val listenMode: Boolean,
    /// Unix seconds.
    val createdAt: Long,
    /// Parent notes on ayat (see KidsRecords.kt).
    val notes: List<KidsNote> = emptyList(),
    /// The "Recited to me" log.
    val sessions: List<KidsSession> = emptyList(),
    /// Surah → unix seconds of the last star, completed play or session.
    val lastPracticed: Map<Int, Long> = emptyMap(),
    /// Whether the child sees a discreet dot on ayat with an open note.
    val showNotesToChild: Boolean = false,
    /// The 10–12 band's reader layout, "flow" | "ayah"; null = never chosen
    /// (the band's default, see `KidsMode.readerLayout`). Written only once
    /// the child picks; absent or unknown values read as null (iOS same).
    val readerLayout: String? = null,
    /// How many times each ayah repeats in "memorise" for THIS child, 1…10;
    /// null = the age band's default (`KidsMode.repeatCount`). Written only
    /// once someone changes it; absent or out-of-range reads as null.
    val repeats: Int? = null,
) {
    val totalStars: Int get() = stars.values.sum()

    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("name", name)
        put("age", age)
        put("stars", JSONObject().apply { stars.forEach { (k, v) -> put(k.toString(), v) } })
        put("listenMode", listenMode)
        put("createdAt", createdAt)
        put("notes", JSONArray().apply { notes.forEach { put(it.toJson()) } })
        put("sessions", JSONArray().apply { sessions.forEach { put(it.toJson()) } })
        put("lastPracticed", JSONObject().apply {
            lastPracticed.forEach { (k, v) -> put(k.toString(), v) }
        })
        put("showNotesToChild", showNotesToChild)
        readerLayout?.let { put("readerLayout", it) }
        repeats?.let { put("repeats", it) }
    }

    companion object {
        /// Null when the object is not a valid profile (missing id / name /
        /// age) — import uses this to reject a malformed file outright.
        fun fromJson(json: JSONObject): KidsProfile? {
            val id = json.optString("id", "").trim()
            if (id.isEmpty() || !json.has("name") || !json.has("age")) return null
            val age = (json.opt("age") as? Number)?.toInt() ?: return null
            val starsJson = json.optJSONObject("stars") ?: JSONObject()
            val stars = buildMap {
                starsJson.keys().forEach { key ->
                    val surah = key.toIntOrNull() ?: return@forEach
                    if (surah !in 1..114) return@forEach
                    put(surah, starsJson.optInt(key, 0).coerceIn(0, KidsMode.MAX_STARS))
                }
            }
            return KidsProfile(
                id = id,
                name = json.optString("name", "").trim().take(40),
                age = age.coerceIn(KidsMode.MIN_AGE, KidsMode.MAX_AGE),
                stars = stars,
                listenMode = json.optBoolean("listenMode", false),
                createdAt = json.optLong("createdAt", System.currentTimeMillis() / 1000),
                // All optional: files and prefs written before these
                // records existed simply have none.
                notes = KidsRecords.parseNotes(json.optJSONArray("notes")),
                sessions = KidsRecords.parseSessions(json.optJSONArray("sessions")),
                lastPracticed = KidsRecords.parseLastPracticed(json.optJSONObject("lastPracticed")),
                showNotesToChild = json.optBoolean("showNotesToChild", false),
                readerLayout = (json.opt("readerLayout") as? String)
                    ?.takeIf { it == KidsMode.LAYOUT_FLOW || it == KidsMode.LAYOUT_AYAH },
                repeats = (json.opt("repeats") as? Number)?.toInt()
                    ?.takeIf { it in KidsMode.REPEATS_RANGE })
        }
    }
}

/// Persistence + live state for kids mode. Keys are shared VERBATIM with
/// iOS so backups and the export file mean the same thing on both:
///
///   "kids.enabled"        Boolean, default false
///   "kids.profiles"       JSON array string of profiles:
///                         [{"id":"<uuid>","name":"…","age":7,
///                           "stars":{"112":3},"listenMode":false,
///                           "createdAt":<unix seconds>,
///                           "notes":[…], "sessions":[…],
///                           "lastPracticed":{"112":<unix s>},
///                           "showNotesToChild":false,
///                           "readerLayout":"flow"}]
///                         (the last five optional — see KidsRecords.kt;
///                         readerLayout "flow" | "ayah", 10–12 band only)
///   "kids.activeProfile"  the active profile's id
///   "kids.pinHash"        "<32-hex salt>:<64-hex digest>" where the digest
///                         is SHA-256 over the 16 RAW salt bytes followed by
///                         the PIN's UTF-8 (ASCII digit) bytes; "" = no PIN
///                         (removing the PIN stores "", it never deletes)
///   "kids.reciterApplied" Boolean — the Muallim recitation is selected the
///                         FIRST time kids mode is ever enabled, never again.
///
/// Legacy single-child keys ("kids.age", "kids.stars", "kids.listenMode")
/// are migrated ONCE into a first profile and then left untouched; nothing
/// reads or writes them afterwards.
///
/// Everything lives in the app's "noor" SharedPreferences (`KhatmahPlan.
/// prefs`), which Auto Backup includes, so a reinstall restores children,
/// stars and the PIN. Compose state is the UI's source of truth; prefs are
/// written only from user actions / player callbacks, on a background thread.
object KidsStore {
    private const val KEY_ENABLED = "kids.enabled"
    private const val KEY_PROFILES = "kids.profiles"
    private const val KEY_ACTIVE = "kids.activeProfile"
    private const val KEY_PIN = "kids.pinHash"
    private const val KEY_RECITER_APPLIED = "kids.reciterApplied"
    private const val LEGACY_AGE = "kids.age"
    private const val LEGACY_STARS = "kids.stars"
    private const val LEGACY_LISTEN = "kids.listenMode"

    const val PIN_MIN = 4
    const val PIN_MAX = 6
    const val EXPORT_VERSION = KidsBackup.VERSION
    private const val MAX_ATTEMPTS = 5
    private const val COOLDOWN_MS = 30_000L

    /// True while the kids shell owns the screen.
    var enabled by mutableStateOf(false)
        private set

    /// Every child, oldest first.
    val profiles = mutableStateListOf<KidsProfile>()

    private var activeId by mutableStateOf<String?>(null)

    /// True while the full-screen "Who is reading?" picker must be shown
    /// before the shell: set on every ENTRY into kids mode (the Settings
    /// toggle, a fresh app launch with kids mode on) when more than one
    /// child exists (`KidsMode.needsChildPicker`). A configuration change
    /// is not an entry, so a language switch never re-asks.
    var needsChildPick by mutableStateOf(false)
        private set

    private var pinHash by mutableStateOf("")

    /// The child whose stars / band / listen mode are in use. Compose state:
    /// reading it in composition recomposes on a switch or a new star.
    val activeProfile: KidsProfile?
        get() = profiles.firstOrNull { it.id == activeId } ?: profiles.firstOrNull()

    val age: Int get() = activeProfile?.age ?: KidsMode.DEFAULT_AGE
    val listenMode: Boolean get() = activeProfile?.listenMode ?: false
    fun stars(surahId: Int): Int = activeProfile?.stars?.get(surahId) ?: 0
    val totalStars: Int get() = activeProfile?.totalStars ?: 0

    val hasPin: Boolean get() = pinHash.isNotEmpty()

    // Wrong-PIN throttling: in memory, so closing and reopening the pad
    // does not reset it. Five misses → 30 s during which nothing is checked.
    private var failedAttempts by mutableIntStateOf(0)
    var lockedUntil by mutableLongStateOf(0L)
        private set

    private val io = Executors.newSingleThreadExecutor()

    /// Reads the flag, profiles and PIN (small, needed before the first
    /// frame) and runs the one-time legacy migration. Call from MainActivity;
    /// [freshLaunch] is false when the activity is only being recreated
    /// (language switch, rotation), which must not re-open the picker.
    fun load(context: Context, freshLaunch: Boolean = true) {
        val prefs = KhatmahPlan.prefs(context)
        enabled = prefs.getBoolean(KEY_ENABLED, false)
        pinHash = prefs.getString(KEY_PIN, "").orEmpty()
        val raw = prefs.getString(KEY_PROFILES, null)
        val parsed = if (raw != null) parseProfiles(raw) else migrateLegacy(context)
        profiles.clear()
        profiles.addAll(parsed)
        activeId = prefs.getString(KEY_ACTIVE, null)?.takeIf { id -> parsed.any { it.id == id } }
            ?: parsed.firstOrNull()?.id
        if (freshLaunch) needsChildPick = enabled && KidsMode.needsChildPicker(parsed.size)
    }

    private fun parseProfiles(raw: String): List<KidsProfile> = runCatching {
        val array = JSONArray(raw)
        (0 until array.length()).mapNotNull { i ->
            array.optJSONObject(i)?.let(KidsProfile::fromJson)
        }.distinctBy { it.id }
    }.getOrDefault(emptyList())

    /// First run of the profile model: fold the single-child keys into one
    /// profile named "My child" (or, with no legacy data, create a default
    /// "My child" aged 7). Legacy keys stay in place (iOS does the
    /// same), and nothing reads them again once `kids.profiles` exists.
    private fun migrateLegacy(context: Context): List<KidsProfile> {
        val prefs = KhatmahPlan.prefs(context)
        if (!prefs.contains(LEGACY_AGE) && !prefs.contains(LEGACY_STARS) &&
            !prefs.contains(LEGACY_LISTEN)) {
            // Fresh install: one default child, age 7, so the shell, the
            // switcher and the parent list always have someone to show.
            val fresh = KidsProfile(
                id = UUID.randomUUID().toString(),
                name = defaultName(context),
                age = KidsMode.DEFAULT_AGE,
                stars = emptyMap(),
                listenMode = false,
                createdAt = System.currentTimeMillis() / 1000)
            persist(context, listOf(fresh), fresh.id)
            return listOf(fresh)
        }
        val legacyStars = prefs.getString(LEGACY_STARS, null)?.let { raw ->
            runCatching {
                val json = JSONObject(raw)
                buildMap {
                    json.keys().forEach { key ->
                        val id = key.toIntOrNull() ?: return@forEach
                        put(id, json.optInt(key, 0).coerceIn(0, KidsMode.MAX_STARS))
                    }
                }
            }.getOrNull()
        } ?: emptyMap()
        val profile = KidsProfile(
            id = UUID.randomUUID().toString(),
            name = defaultName(context),
            age = prefs.getInt(LEGACY_AGE, KidsMode.DEFAULT_AGE)
                .coerceIn(KidsMode.MIN_AGE, KidsMode.MAX_AGE),
            stars = legacyStars,
            listenMode = prefs.getBoolean(LEGACY_LISTEN, false),
            createdAt = System.currentTimeMillis() / 1000)
        persist(context, listOf(profile), profile.id)
        return listOf(profile)
    }

    /// "My child" in the app's chosen language (not necessarily the device's).
    private fun defaultName(context: Context): String =
        runCatching {
            context.createConfigurationContext(NoorLocale.configuration(context))
                .getString(R.string.kids_child_default)
        }.getOrDefault(context.getString(R.string.kids_child_default))

    private fun persist(context: Context, list: List<KidsProfile> = profiles.toList(),
                        active: String? = activeId) {
        val app = context.applicationContext
        val json = JSONArray().apply { list.forEach { put(it.toJson()) } }.toString()
        io.execute {
            KhatmahPlan.prefs(app).edit()
                .putString(KEY_PROFILES, json)
                .putString(KEY_ACTIVE, active.orEmpty())
                .apply()
        }
    }

    private fun update(context: Context, id: String?, transform: (KidsProfile) -> KidsProfile) {
        val index = profiles.indexOfFirst { it.id == id }
        if (index < 0) return
        profiles[index] = transform(profiles[index])
        persist(context)
    }

    // ── Kids mode on / off ────────────────────────────────────────────────

    /// Whether turning kids mode on from Settings must ask the age first.
    /// Age is per child (edited in the parent sheet), so only the FIRST-EVER
    /// enable asks, and only while the lone child is still the auto-created
    /// default ("My child", age 7, nothing earned) — confirming its age once.
    /// Read from the toggle's click handler, never from composition.
    fun needsAgeOnEnable(context: Context): Boolean {
        if (KhatmahPlan.prefs(context).getBoolean(KEY_RECITER_APPLIED, false)) return false
        val only = profiles.singleOrNull() ?: return profiles.isEmpty()
        val defaultNames = setOf(defaultName(context), context.getString(R.string.kids_child_default))
        return only.name in defaultNames && only.age == KidsMode.DEFAULT_AGE &&
            only.stars.isEmpty() && only.notes.isEmpty() && only.sessions.isEmpty()
    }

    /// User action (the Settings toggle): the shell opens — behind the
    /// "Who is reading?" picker when there is more than one child. With
    /// [chosenAge] (the first-enable age sheet) the active child gets that
    /// age; a first child is created if there is none.
    fun enable(context: Context, chosenAge: Int? = null) {
        val value = (chosenAge ?: KidsMode.DEFAULT_AGE).coerceIn(KidsMode.MIN_AGE, KidsMode.MAX_AGE)
        val active = activeProfile
        if (active == null) {
            addProfile(context, defaultName(context), value)
        } else {
            activeId = active.id
            if (chosenAge != null) update(context, active.id) { it.copy(age = value) }
        }
        enabled = true
        needsChildPick = KidsMode.needsChildPicker(profiles.size)
        val prefs = KhatmahPlan.prefs(context)
        val firstEnable = !prefs.getBoolean(KEY_RECITER_APPLIED, false)
        if (firstEnable) NoorPlayer.selectReciter(Reciters.byId(KidsMode.TEACHING_RECITER_ID))
        val app = context.applicationContext
        io.execute {
            KhatmahPlan.prefs(app).edit()
                .putBoolean(KEY_ENABLED, true)
                .putBoolean(KEY_RECITER_APPLIED, true)
                .apply()
        }
    }

    /// User action, behind the grown-up gate.
    fun disable(context: Context) {
        enabled = false
        needsChildPick = false
        val app = context.applicationContext
        io.execute {
            KhatmahPlan.prefs(app).edit().putBoolean(KEY_ENABLED, false).apply()
        }
    }

    // ── Active child ──────────────────────────────────────────────────────

    /// Child action on the entry picker: [id] reads now, the shell opens.
    fun pickChild(context: Context, id: String) {
        activate(context, id)
        needsChildPick = false
    }

    /// Child action from the 10–12 reader's layout switch ("flow" | "ayah").
    fun setReaderLayout(context: Context, value: String) =
        update(context, activeProfile?.id) { it.copy(readerLayout = value) }

    /// The active child's own repeat count, null = the age default.
    val repeats: Int? get() = activeProfile?.repeats

    /// Action from the sound sheet's − / + (1…10).
    fun setRepeats(context: Context, value: Int) =
        update(context, activeProfile?.id) {
            it.copy(repeats = value.coerceIn(KidsMode.REPEATS_RANGE.first, KidsMode.REPEATS_RANGE.last))
        }

    /// Child action from the sound sheet.
    fun setListenMode(context: Context, value: Boolean) =
        update(context, activeProfile?.id) { it.copy(listenMode = value) }

    /// One completed play of [surahId] earns the ACTIVE child one star
    /// (max three). Called from the player's completion callback.
    /// Every completion also moves the surah's last-practised time on,
    /// even when the three stars are already earned.
    fun recordCompletion(context: Context, surahId: Int) {
        val active = activeProfile ?: return
        val next = KidsMode.awardStar(active.stars[surahId] ?: 0)
        update(context, active.id) {
            KidsRecords.practiced(it.copy(stars = it.stars + (surahId to next)), surahId, now())
        }
    }

    private fun now(): Long = System.currentTimeMillis() / 1000

    fun profile(id: String?): KidsProfile? = profiles.firstOrNull { it.id == id }

    // ── Parent records: notes and the listening log ───────────────────────

    fun addNote(context: Context, profileId: String, surah: Int, ayah: Int,
                category: String, text: String) =
        update(context, profileId) {
            KidsRecords.addNote(it, KidsNote(
                id = UUID.randomUUID().toString(),
                surah = surah,
                ayah = ayah,
                category = category,
                text = text.trim().take(2000),
                createdAt = now()))
        }

    fun setNoteResolved(context: Context, profileId: String, noteId: String, resolved: Boolean) =
        update(context, profileId) { KidsRecords.setResolved(it, noteId, if (resolved) now() else null) }

    fun deleteNote(context: Context, profileId: String, noteId: String) =
        update(context, profileId) { KidsRecords.deleteNote(it, noteId) }

    /// "Recited to me": appends a session and updates last practised.
    fun logSession(context: Context, profileId: String, surah: Int, clean: Boolean) =
        update(context, profileId) {
            KidsRecords.logSession(it, KidsSession(
                id = UUID.randomUUID().toString(),
                surah = surah,
                date = now(),
                verdict = if (clean) KidsSession.CLEAN else KidsSession.NEEDS_WORK))
        }

    // A parent who passed the PIN from inside the kids reader is not asked
    // again for ten minutes. In memory only: a new process asks again.
    private const val PARENT_UNLOCK_MS = 10 * 60_000L
    private var parentUnlockedUntil = 0L

    /// True when the reader may open the add-note sheet without the PIN.
    fun parentUnlocked(): Boolean =
        !hasPin || SystemClock.elapsedRealtime() < parentUnlockedUntil

    fun markParentUnlocked() {
        parentUnlockedUntil = SystemClock.elapsedRealtime() + PARENT_UNLOCK_MS
    }

    // ── Profiles ──────────────────────────────────────────────────────────

    fun activate(context: Context, id: String) {
        if (profiles.none { it.id == id } || activeId == id) return
        activeId = id
        persist(context)
    }

    /// Adds a child and makes them active (they are about to read).
    fun addProfile(context: Context, name: String, age: Int): KidsProfile {
        val profile = KidsProfile(
            id = UUID.randomUUID().toString(),
            name = name.trim().take(40).ifEmpty { defaultName(context) },
            age = age.coerceIn(KidsMode.MIN_AGE, KidsMode.MAX_AGE),
            stars = emptyMap(),
            listenMode = false,
            createdAt = System.currentTimeMillis() / 1000)
        profiles.add(profile)
        activeId = profile.id
        persist(context)
        return profile
    }

    fun editProfile(context: Context, id: String, name: String, age: Int,
                    showNotesToChild: Boolean? = null) =
        update(context, id) {
            it.copy(
                name = name.trim().take(40).ifEmpty { it.name },
                age = age.coerceIn(KidsMode.MIN_AGE, KidsMode.MAX_AGE),
                showNotesToChild = showNotesToChild ?: it.showNotesToChild)
        }

    /// Never removes the last child; removing the active one activates
    /// the first remaining.
    fun deleteProfile(context: Context, id: String) {
        if (profiles.size <= 1) return
        val wasActive = activeProfile?.id == id
        profiles.removeAll { it.id == id }
        if (wasActive) activeId = profiles.firstOrNull()?.id
        persist(context)
    }

    // ── Parent PIN ────────────────────────────────────────────────────────

    /// Arabic-Indic / Persian digits → ASCII, so any keypad hashes the same.
    private fun normalize(pin: String): String =
        pin.mapNotNull { ch -> Character.getNumericValue(ch).takeIf { it in 0..9 }?.digitToChar() }
            .joinToString("")

    private fun hex(bytes: ByteArray): String =
        bytes.joinToString("") { "%02x".format(java.util.Locale.ROOT, it.toInt() and 0xff) }

    private fun unhex(text: String): ByteArray? =
        if (text.length % 2 != 0) null
        else runCatching { ByteArray(text.length / 2) { text.substring(it * 2, it * 2 + 2).toInt(16).toByte() } }
            .getOrNull()

    private fun digest(salt: ByteArray, pin: String): String =
        hex(MessageDigest.getInstance("SHA-256").run {
            update(salt)
            update(normalize(pin).toByteArray(Charsets.UTF_8))
            digest()
        })

    fun isValidPin(pin: String): Boolean = normalize(pin).length == pin.length &&
        pin.length in PIN_MIN..PIN_MAX

    fun isValidPinHash(value: String): Boolean = KidsBackup.isValidPinHash(value)

    fun setPin(context: Context, pin: String) {
        val salt = ByteArray(16).also { SecureRandom().nextBytes(it) }
        storePinHash(context, "${hex(salt)}:${digest(salt, pin)}")
    }

    fun removePin(context: Context) = storePinHash(context, "")

    private fun storePinHash(context: Context, value: String) {
        pinHash = value
        failedAttempts = 0
        lockedUntil = 0L
        val app = context.applicationContext
        io.execute { KhatmahPlan.prefs(app).edit().putString(KEY_PIN, value).apply() }
    }

    /// Milliseconds left in the wrong-PIN cooldown (0 = free to try).
    fun cooldownRemaining(): Long =
        (lockedUntil - SystemClock.elapsedRealtime()).coerceAtLeast(0L)

    enum class PinCheck { OK, WRONG, LOCKED }

    fun checkPin(pin: String): PinCheck {
        if (cooldownRemaining() > 0) return PinCheck.LOCKED
        val parts = pinHash.split(":")
        val salt = parts.getOrNull(0)?.let(::unhex)
        // Canonical: SHA-256(raw salt bytes ‖ PIN UTF-8). Tolerated too:
        // SHA-256(salt hex TEXT ‖ PIN), the other reading of the shared spec.
        val stored = parts.getOrNull(1)?.lowercase()?.toByteArray()
        val ok = parts.size == 2 && salt != null && stored != null && (
            MessageDigest.isEqual(digest(salt, pin).toByteArray(), stored) ||
            MessageDigest.isEqual(
                digest(parts[0].lowercase().toByteArray(Charsets.UTF_8), pin).toByteArray(), stored))
        if (ok) {
            failedAttempts = 0
            return PinCheck.OK
        }
        failedAttempts++
        if (failedAttempts >= MAX_ATTEMPTS) {
            failedAttempts = 0
            lockedUntil = SystemClock.elapsedRealtime() + COOLDOWN_MS
            return PinCheck.LOCKED
        }
        return PinCheck.WRONG
    }

    // ── Export / import ───────────────────────────────────────────────────

    /// `{"version":1,"profiles":[…],"activeProfile":"…","pinHash":"…"}` —
    /// whole profiles, notes / sessions / lastPracticed included.
    fun exportJson(): String = KidsBackup.encode(profiles.toList(), activeProfile?.id, pinHash)

    class ImportBundle(
        val profiles: List<KidsProfile>,
        val activeProfile: String?,
        val pinHash: String,
    ) {
        /// The file brings a PIN different from the one in use.
        val changesPin: Boolean get() = pinHash.isNotEmpty() && pinHash != KidsStore.pinHash
    }

    fun parseImport(text: String): ImportBundle? =
        KidsBackup.decode(text)?.let { ImportBundle(it.profiles, it.activeProfile, it.pinHash) }

    /// Merges by profile id (`KidsRecords.merge`: the file wins on the
    /// child's own fields, notes / sessions / lastPracticed are combined)
    /// and takes the file's active
    /// child when it names one. The PIN is replaced only when [replacePin].
    fun applyImport(context: Context, bundle: ImportBundle, replacePin: Boolean) {
        bundle.profiles.forEach { incoming ->
            val index = profiles.indexOfFirst { it.id == incoming.id }
            if (index >= 0) profiles[index] = KidsRecords.merge(profiles[index], incoming)
            else profiles.add(incoming)
        }
        bundle.activeProfile?.takeIf { id -> profiles.any { it.id == id } }?.let { activeId = it }
        if (activeProfile?.id != activeId) activeId = profiles.firstOrNull()?.id
        persist(context)
        if (replacePin && bundle.pinHash.isNotEmpty()) storePinHash(context, bundle.pinHash)
    }
}
