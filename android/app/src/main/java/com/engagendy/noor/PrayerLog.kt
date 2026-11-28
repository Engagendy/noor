package com.engagendy.noor

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.Date
import java.util.GregorianCalendar
import java.util.Locale
import java.util.concurrent.Executors

/// Prayer log + qada (make-up) counts. Mirrors iOS `PrayerLog.swift`; the
/// stored form is shared VERBATIM:
///
///   "prayer.log"  JSON string  {"days":{"2026-11-28":"01200"},"qada":[0,2,0,0,1]}
///
/// Each day is five digits (0 unmarked, 1 prayed, 2 missed) in fajr…isha
/// order; all-unmarked days are not stored. Unmarked is NEVER converted to
/// missed automatically — only what the user marked is counted.
///
/// Lives in the app's existing "noor" SharedPreferences (like the athkar
/// favourites). Written only from click handlers, off-main.

val FARD_KEYS = listOf("fajr", "dhuhr", "asr", "maghrib", "isha")

enum class PrayerMark(val code: Int) {
    UNMARKED(0), PRAYED(1), MISSED(2);
    companion object { fun of(code: Int) = entries.firstOrNull { it.code == code } ?: UNMARKED }
}

/// Immutable value; every mutation returns a new one.
class PrayerLogData(
    val days: Map<String, String> = emptyMap(),
    val qada: List<Int> = List(5) { 0 },
) {
    fun mark(prayer: Int, dayKey: String): PrayerMark {
        val raw = days[dayKey] ?: return PrayerMark.UNMARKED
        if (raw.length != 5) return PrayerMark.UNMARKED
        return PrayerMark.of(raw[prayer] - '0')
    }

    fun marks(dayKey: String): List<PrayerMark> = List(5) { mark(it, dayKey) }

    fun isComplete(dayKey: String): Boolean = marks(dayKey).all { it == PrayerMark.PRAYED }

    fun completeDays(dayKeys: List<String>): Int = dayKeys.count { isComplete(it) }

    fun owed(prayer: Int): Int = qada[prayer]

    /// Sets a mark and applies the qada delta of the transition: entering
    /// missed adds 1, leaving it removes 1 (never below 0).
    fun set(mark: PrayerMark, prayer: Int, dayKey: String): PrayerLogData {
        val old = mark(prayer, dayKey)
        if (old == mark) return this
        val chars = (days[dayKey]?.takeIf { it.length == 5 } ?: "00000").toCharArray()
        chars[prayer] = '0' + mark.code
        val next = String(chars)
        val newDays = days.toMutableMap()
        if (next == "00000") newDays.remove(dayKey) else newDays[dayKey] = next
        val newQada = qada.toMutableList()
        if (mark == PrayerMark.MISSED) newQada[prayer] = minOf(MAX_QADA, newQada[prayer] + 1)
        else if (old == PrayerMark.MISSED) newQada[prayer] = maxOf(0, newQada[prayer] - 1)
        return PrayerLogData(newDays, newQada)
    }

    /// "Made up one": decrement, never below 0.
    fun madeUpOne(prayer: Int): PrayerLogData = setOwed(prayer, qada[prayer] - 1)

    /// Manual count (older debts from before using the app), clamped.
    fun setOwed(prayer: Int, count: Int): PrayerLogData {
        val newQada = qada.toMutableList()
        newQada[prayer] = count.coerceIn(0, MAX_QADA)
        return PrayerLogData(days, newQada)
    }

    fun toJson(): String {
        val daysObj = JSONObject()
        days.toSortedMap().forEach { (k, v) -> daysObj.put(k, v) }
        return JSONObject().put("days", daysObj).put("qada", JSONArray(qada)).toString()
    }

    companion object {
        const val MAX_QADA = 99_999

        fun fromJson(text: String?): PrayerLogData {
            if (text.isNullOrBlank()) return PrayerLogData()
            return try {
                val root = JSONObject(text)
                val d = mutableMapOf<String, String>()
                root.optJSONObject("days")?.let { o ->
                    o.keys().forEach { k ->
                        val v = o.optString(k)
                        if (v.length == 5 && v != "00000") d[k] = v
                    }
                }
                val q = root.optJSONArray("qada")
                PrayerLogData(d, List(5) { i -> (q?.optInt(i, 0) ?: 0).coerceIn(0, MAX_QADA) })
            } catch (e: Exception) {
                PrayerLogData()
            }
        }

        /// `yyyy-MM-dd` in the local GREGORIAN calendar (never the device's
        /// Hijri/Buddhist one), built from numbers with Locale.ROOT — never
        /// localized digits.
        fun dayKey(date: Date): String {
            val c = GregorianCalendar().apply { time = date }
            return String.format(Locale.ROOT, "%04d-%02d-%02d",
                c.get(Calendar.YEAR), c.get(Calendar.MONTH) + 1, c.get(Calendar.DAY_OF_MONTH))
        }
    }
}

/// Compose-observable holder. Loaded once from MainActivity.
object PrayerLogStore {
    private const val KEY = "prayer.log"

    var data by mutableStateOf(PrayerLogData())
        private set

    private val io = Executors.newSingleThreadExecutor()

    fun load(context: Context) {
        data = PrayerLogData.fromJson(KhatmahPlan.prefs(context).getString(KEY, null))
    }

    fun set(context: Context, mark: PrayerMark, prayer: Int, dayKey: String) =
        commit(context, data.set(mark, prayer, dayKey))

    fun madeUpOne(context: Context, prayer: Int) = commit(context, data.madeUpOne(prayer))

    fun setOwed(context: Context, prayer: Int, count: Int) =
        commit(context, data.setOwed(prayer, count))

    /// Backup import: the whole log becomes [next].
    fun replace(context: Context, next: PrayerLogData) = commit(context, next)

    private fun commit(context: Context, next: PrayerLogData) {
        data = next
        val app = context.applicationContext
        val json = next.toJson()
        io.execute { KhatmahPlan.prefs(app).edit().putString(KEY, json).apply() }
    }
}
