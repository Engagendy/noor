package com.engagendy.noor

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/// "Continue where I stopped" — saved positions and the pure rules behind
/// Today's Continue strip. Mirrors iOS App/ResumeStrip.swift and
/// Learn/MatnResume.swift: same pref keys, same JSON shapes (keys in sorted
/// order, `at` = epoch seconds):
///
///     resume.hadith  {"at":1767225600,"book":3,"collection":"bukhari","number":"1234"}
///     resume.matn    {"at":1767225600,"id":"bayquniyyah","line":17}
///     reader.lastReadAt / audio.lastAt   epoch seconds (strip ordering only)
///
/// Everything here but the composables is pure (org.json only) so it is
/// unit-tested on the JVM.
data class HadithResume(val collection: String, val book: Int, val number: String, val at: Double) {
    fun encoded(): String =
        "{\"at\":${atText(at)},\"book\":$book,\"collection\":${org.json.JSONObject.quote(collection)}," +
            "\"number\":${org.json.JSONObject.quote(number)}}"

    companion object {
        const val KEY = "resume.hadith"

        fun decode(raw: String?): HadithResume? {
            if (raw.isNullOrEmpty()) return null
            return try {
                val o = org.json.JSONObject(raw)
                val collection = o.getString("collection")
                val number = o.getString("number")
                val book = o.getInt("book")
                val at = o.getDouble("at")
                if (HadithCollection.entries.none { it.key == collection } ||
                    book < 0 || number.isEmpty() || at <= 0) null
                else HadithResume(collection, book, number, at)
            } catch (_: Exception) { null }
        }

        fun load(prefs: SharedPreferences): HadithResume? = decode(prefs.getString(KEY, null))

        /// Called when a hadith is shown in the detail pager (page settles).
        fun save(prefs: SharedPreferences, collection: HadithCollection, book: Int,
                 number: String, nowMs: Long = System.currentTimeMillis()) {
            prefs.edit().putString(KEY, HadithResume(collection.key, book, number, nowMs / 1000.0).encoded())
                .apply()
        }
    }
}

data class MatnResume(val id: String, val line: Int, val at: Double) {
    fun encoded(): String =
        "{\"at\":${atText(at)},\"id\":${org.json.JSONObject.quote(id)},\"line\":$line}"

    companion object {
        const val KEY = "resume.matn"

        fun decode(raw: String?): MatnResume? {
            if (raw.isNullOrEmpty()) return null
            return try {
                val o = org.json.JSONObject(raw)
                val id = o.getString("id")
                val line = o.getInt("line")
                val at = o.getDouble("at")
                if (id.isEmpty() || line < 1 || at <= 0) null else MatnResume(id, line, at)
            } catch (_: Exception) { null }
        }

        fun load(prefs: SharedPreferences): MatnResume? = decode(prefs.getString(KEY, null))

        fun save(prefs: SharedPreferences, id: String, line: Int,
                 nowMs: Long = System.currentTimeMillis()) {
            if (line < 1) return
            prefs.edit().putString(KEY, MatnResume(id, line, nowMs / 1000.0).encoded()).apply()
        }

        /// Drops the saved place if it belongs to [id] (the reader went back
        /// to the start, so there is nothing to continue).
        fun clear(prefs: SharedPreferences, id: String) {
            if (load(prefs)?.id == id) prefs.edit().remove(KEY).apply()
        }
    }
}

/// Whole seconds print without a ".0" (so the iOS and Android strings match).
private fun atText(at: Double): String =
    if (at == Math.floor(at) && at < 1e15) at.toLong().toString() else at.toString()

/// One card of the strip, with the moment it was last used.
sealed class ResumeItem(val id: String, val priority: Int, val at: Double) {
    class Reading(at: Double) : ResumeItem("reading", 0, at)
    class Listening(val surah: Int, val ayah: Int, at: Double) : ResumeItem("listening", 1, at)
    class Hadith(val saved: HadithResume) : ResumeItem("hadith", 2, saved.at)
    class Matn(val saved: MatnResume) : ResumeItem("matn", 3, saved.at)
}

object ResumeStrip {
    const val CAP = 4

    /// Most recent first, ties by priority, at most [cap].
    fun ordered(items: List<ResumeItem>, cap: Int = CAP): List<ResumeItem> =
        items.sortedWith(compareByDescending<ResumeItem> { it.at }.thenBy { it.priority }).take(cap)

    /// Builds the strip from raw saved values, dropping whatever cannot be
    /// opened: a hadith whose pack is gone, a matn that no longer ships, a
    /// listening position without an ayah.
    fun build(
        readingAt: Double?,
        listeningSurah: Int, listeningAyah: Int, listeningAt: Double,
        hadith: HadithResume?, hadithPackReady: (HadithCollection) -> Boolean,
        matn: MatnResume?, matnExists: (String) -> Boolean,
        cap: Int = CAP,
    ): List<ResumeItem> {
        val items = ArrayList<ResumeItem>()
        if (readingAt != null) items += ResumeItem.Reading(readingAt)
        if (listeningSurah > 0 && listeningAyah > 0) {
            items += ResumeItem.Listening(listeningSurah, listeningAyah, listeningAt)
        }
        if (hadith != null) {
            val collection = HadithCollection.entries.firstOrNull { it.key == hadith.collection }
            if (collection != null && hadithPackReady(collection)) items += ResumeItem.Hadith(hadith)
        }
        if (matn != null && matnExists(matn.id)) items += ResumeItem.Matn(matn)
        return ordered(items, cap)
    }
}

/// A slim, non-blocking "Continue from where you stopped" bar for the top of
/// a screen. The body jumps; the trailing X dismisses. Both targets are 48dp.
@Composable
fun ResumeBanner(detail: String, onContinue: () -> Unit, onDismiss: () -> Unit,
                 modifier: Modifier = Modifier) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = modifier
            .padding(horizontal = 16.dp, vertical = 6.dp)
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(NoorColor.accentPrimary.copy(alpha = 0.1f), RoundedCornerShape(12.dp))
    ) {
        Column(
            Modifier
                .weight(1f)
                .clip(RoundedCornerShape(12.dp))
                .clickable(role = Role.Button, onClick = onContinue)
                .defaultMinSize(minHeight = 48.dp)
                .padding(horizontal = 14.dp, vertical = 6.dp),
            verticalArrangement = Arrangement.Center,
        ) {
            Text(stringResource(R.string.resume_from_stopped), fontSize = 14.sp,
                 fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
            Text(detail, fontSize = 12.sp, color = NoorColor.inkSecondary)
        }
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .size(48.dp)
                .clip(CircleShape)
                .clickable(onClick = onDismiss)
        ) {
            Icon(painterResource(R.drawable.ic_close),
                 contentDescription = stringResource(R.string.g1_close),
                 tint = NoorColor.inkSecondary, modifier = Modifier.size(16.dp))
        }
    }
}

/// One small card of the Today strip: icon, title, one-line position, the
/// direction-aware forward chevron, and an optional trailing action.
@Composable
fun ResumeCardShell(
    icon: Int, tint: androidx.compose.ui.graphics.Color, title: String, detail: String,
    onClick: () -> Unit, modifier: Modifier = Modifier,
    trailing: (@Composable () -> Unit)? = null,
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = modifier
            .clip(RoundedCornerShape(18.dp))
            .background(NoorColor.bgElevated, RoundedCornerShape(18.dp))
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .weight(1f)
                .clip(RoundedCornerShape(18.dp))
                .clickable(role = Role.Button, onClick = onClick)
                .defaultMinSize(minHeight = 56.dp)
                .padding(horizontal = 12.dp, vertical = 10.dp)
        ) {
            Icon(painterResource(icon), contentDescription = null, tint = tint,
                 modifier = Modifier
                     .size(36.dp)
                     .background(tint.copy(alpha = 0.12f), RoundedCornerShape(10.dp))
                     .padding(9.dp))
            Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
                Text(title, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                     color = NoorColor.inkPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(detail, fontSize = 12.sp, color = NoorColor.inkSecondary,
                     maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            // Forward points LEFT in Arabic, RIGHT in English.
            Icon(painterResource(NoorIcons.chevronForward()), contentDescription = null,
                 tint = NoorColor.inkSecondary, modifier = Modifier.size(14.dp))
        }
        if (trailing != null) Box(Modifier.padding(end = 6.dp)) { trailing() }
    }
}

/// The strip layout: a horizontal scroller on compact widths (so a fourth
/// card never squeezes the others), an even row of equal cards when wide.
@Composable
fun ResumeStripRow(wide: Boolean, cards: List<@Composable (Modifier) -> Unit>) {
    if (wide) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.fillMaxWidth()) {
            cards.forEach { card -> card(Modifier.weight(1f)) }
        }
    } else {
        Row(
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())
        ) {
            cards.forEach { card -> card(Modifier.width(260.dp)) }
        }
    }
}
