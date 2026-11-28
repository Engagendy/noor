package com.engagendy.noor

import android.content.Context
import android.content.Intent
import android.net.Uri
import java.util.Locale

/// The app's `noor://` URL grammar, identical to iOS (App/DeepLink.swift):
///
///     noor://today
///     noor://quran/{surah}[/{ayah}]   noor://quran/page/{page}   noor://quran/continue
///     noor://prayer                   noor://qibla
///     noor://athkar                   noor://athkar/tasbih
///     noor://hadith                   noor://hadith/daily   noor://hadith/continue
///     noor://learn/continue
///     noor://hifz
///
/// [parse] is pure string handling (no Android types) and returns null for
/// anything unknown or out of range, which callers simply ignore.
sealed interface DeepLink {
    data object Today : DeepLink
    data class QuranSurah(val surah: Int, val ayah: Int?) : DeepLink
    data class QuranPage(val page: Int) : DeepLink
    data object QuranContinue : DeepLink
    data object Prayer : DeepLink
    data object Qibla : DeepLink
    data object Athkar : DeepLink
    data object Tasbih : DeepLink
    data object Hadith : DeepLink
    data object HadithDaily : DeepLink
    data object HadithContinue : DeepLink
    data object LearnContinue : DeepLink
    data object Hifz : DeepLink

    companion object {
        const val SCHEME = "noor"
        private val SURAHS = 1..114
        private val PAGES = 1..604

        /// [ayahCount] returns a surah's ayah count so the ayah can be range
        /// checked; when null (or it returns null) only ayah >= 1 is enforced.
        fun parse(url: String?, ayahCount: ((Int) -> Int?)? = null): DeepLink? {
            if (url == null) return null
            val prefix = "$SCHEME://"
            if (!url.startsWith(prefix, ignoreCase = true)) return null
            val rest = url.substring(prefix.length).substringBefore('#').substringBefore('?')
            val parts = rest.split('/').filter { it.isNotEmpty() }
            val host = parts.firstOrNull()?.lowercase(Locale.ROOT) ?: return null
            val tail = parts.drop(1)
            return when (host) {
                "today" -> Today.takeIf { tail.isEmpty() }
                "prayer" -> Prayer.takeIf { tail.isEmpty() }
                "qibla" -> Qibla.takeIf { tail.isEmpty() }
                "athkar" -> when (tail) {
                    emptyList<String>() -> Athkar
                    listOf("tasbih") -> Tasbih
                    else -> null
                }
                "hadith" -> when (tail) {
                    emptyList<String>() -> Hadith
                    listOf("daily") -> HadithDaily
                    listOf("continue") -> HadithContinue
                    else -> null
                }
                "hifz" -> Hifz.takeIf { tail.isEmpty() }
                "learn" -> LearnContinue.takeIf { tail == listOf("continue") }
                "quran" -> parseQuran(tail, ayahCount)
                else -> null
            }
        }

        private fun parseQuran(p: List<String>, ayahCount: ((Int) -> Int?)?): DeepLink? {
            if (p.size == 1 && p[0] == "continue") return QuranContinue
            if (p.size == 2 && p[0] == "page") {
                val page = number(p[1]) ?: return null
                return if (page in PAGES) QuranPage(page) else null
            }
            if (p.isEmpty() || p.size > 2) return null
            val surah = number(p[0])?.takeIf { it in SURAHS } ?: return null
            if (p.size == 1) return QuranSurah(surah, null)
            val ayah = number(p[1])?.takeIf { it >= 1 } ?: return null
            val max = ayahCount?.invoke(surah)
            if (max != null && ayah > max) return null
            return QuranSurah(surah, ayah)
        }

        /// ASCII digits only; no signs, no Arabic-Indic digits.
        private fun number(s: String): Int? =
            if (s.isNotEmpty() && s.length <= 4 && s.all { it in '0'..'9' }) s.toInt() else null

        /// A VIEW intent for MainActivity carrying [url], for widgets and
        /// notifications. Distinct URLs make distinct PendingIntents.
        fun intent(context: Context, url: String): Intent =
            Intent(Intent.ACTION_VIEW, Uri.parse(url), context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)

        fun quranUrl(surah: Int, ayah: Int): String =
            String.format(Locale.ROOT, "noor://quran/%d/%d", surah, ayah)
    }
}
