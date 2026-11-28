package com.engagendy.noor

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.util.concurrent.Executors

/// Saved hadiths. Key shared VERBATIM with iOS (App/HadithBookmarks.swift):
///
///   "hadith.bookmarks"  string set of "collection:number", e.g. "bukhari:123"
///                       or, for the bundled Forty, "nawawi:7"
///
/// Collection ids are the same on both platforms (`HadithCollection.key`
/// == iOS `HadithCollectionID.rawValue`; Forty ids come from hadith.json).
/// iOS stores a sorted string array; Android a string set — the same keys.
///
/// Lives in the app's existing "noor" SharedPreferences. Compose state is
/// the source of truth for the UI; prefs are written only from click
/// handlers, off-main.
object HadithBookmarks {
    private const val KEY = "hadith.bookmarks"

    var keys by mutableStateOf<Set<String>>(emptySet())
        private set

    private val io = Executors.newSingleThreadExecutor()

    /// Cheap read (one string set), called once from MainActivity.
    fun load(context: Context) {
        keys = KhatmahPlan.prefs(context).getStringSet(KEY, null)?.toSet() ?: emptySet()
    }

    fun key(collection: String, number: String): String = "$collection:$number"

    fun isBookmarked(key: String): Boolean = key in keys

    /// Backup import: the bookmarks become exactly [next].
    fun setAll(context: Context, next: Set<String>) {
        if (next == keys) return
        keys = next
        persist(context, next)
    }

    /// User action: flips the flag and persists it.
    fun toggle(context: Context, key: String) {
        val next = if (key in keys) keys - key else keys + key
        keys = next
        persist(context, next)
    }

    private fun persist(context: Context, next: Set<String>) {
        val app = context.applicationContext
        // A fresh set: SharedPreferences must never be handed the instance
        // it returned from getStringSet.
        io.execute { KhatmahPlan.prefs(app).edit().putStringSet(KEY, HashSet(next)).apply() }
    }
}
