package com.engagendy.noor

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

/// Bookmarks that carry a note, a folder and a highlight colour — the
/// Android twin of iOS Library/LibraryStore.swift. One value type, pure
/// operations (JVM-testable), persisted as ONE JSON document with the same
/// shape as the iOS `BookmarkSnapshot`, so a later backup file can carry it
/// unchanged.

object BookmarkRules {
    const val NOTE_LIMIT = 2_000
    const val FOLDER_NAME_LIMIT = 40
    const val HIGHLIGHT_COUNT = 4

    fun normalizedNote(text: String): String = text.trim().take(NOTE_LIMIT)
    fun normalizedFolderName(name: String): String = name.trim().take(FOLDER_NAME_LIMIT)
}

data class BookmarkEntry(
    val surahId: Int,
    val ayah: Int,
    /// Seconds since 1970-01-01 UTC.
    val createdAt: Long,
    val note: String = "",
    /// 0 = none, else 1..4 (NoorColor.highlight).
    val highlight: Int = 0,
    val folder: String? = null,
) {
    val key: String get() = "$surahId:$ayah"

    /// Search over the note text and the given surah names (case-insensitive).
    fun matches(query: String, surahNames: List<String>): Boolean {
        val q = query.trim()
        if (q.isEmpty()) return true
        return note.contains(q, ignoreCase = true) ||
            surahNames.any { it.contains(q, ignoreCase = true) }
    }
}

data class BookmarkData(
    val folders: List<String> = emptyList(),
    val bookmarks: List<BookmarkEntry> = emptyList(),
) {
    val refs: Set<String> get() = bookmarks.mapTo(HashSet()) { it.key }

    fun entry(surahId: Int, ayah: Int): BookmarkEntry? =
        bookmarks.firstOrNull { it.surahId == surahId && it.ayah == ayah }

    /// Add or replace one entry (kept in surah/ayah order).
    private fun upsert(e: BookmarkEntry): BookmarkData {
        val rest = bookmarks.filterNot { it.surahId == e.surahId && it.ayah == e.ayah }
        return copy(bookmarks = (rest + e).sortedWith(compareBy({ it.surahId }, { it.ayah })))
    }

    private fun edit(
        surahId: Int, ayah: Int, now: Long, createIfMissing: Boolean,
        change: (BookmarkEntry) -> BookmarkEntry,
    ): BookmarkData {
        val existing = entry(surahId, ayah)
            ?: if (createIfMissing) BookmarkEntry(surahId, ayah, now) else return this
        return upsert(change(existing))
    }

    fun toggle(surahId: Int, ayah: Int, now: Long): BookmarkData =
        if (entry(surahId, ayah) != null)
            copy(bookmarks = bookmarks.filterNot { it.surahId == surahId && it.ayah == ayah })
        else upsert(BookmarkEntry(surahId, ayah, now))

    /// A non-blank note creates the bookmark; a blank one clears but keeps it.
    fun withNote(surahId: Int, ayah: Int, text: String, now: Long): BookmarkData {
        val note = BookmarkRules.normalizedNote(text)
        return edit(surahId, ayah, now, note.isNotEmpty()) { it.copy(note = note) }
    }

    /// 0 clears (keeps the bookmark); 1..4 sets and creates when missing.
    fun withHighlight(surahId: Int, ayah: Int, index: Int, now: Long): BookmarkData {
        val value = if (index in 1..BookmarkRules.HIGHLIGHT_COUNT) index else 0
        return edit(surahId, ayah, now, value != 0) { it.copy(highlight = value) }
    }

    fun withFolder(surahId: Int, ayah: Int, folder: String?, now: Long): BookmarkData {
        val name = BookmarkRules.normalizedFolderName(folder ?: "")
        val base = if (name.isNotEmpty()) withFolderCreated(name) ?: this else this
        return base.edit(surahId, ayah, now, name.isNotEmpty()) {
            it.copy(folder = name.ifEmpty { null })
        }
    }

    /// null when the name is blank or taken (ignoring case) by another folder.
    fun withFolderCreated(name: String): BookmarkData? {
        val clean = BookmarkRules.normalizedFolderName(name)
        if (clean.isEmpty()) return null
        if (folders.any { it == clean }) return this
        if (folders.any { it.equals(clean, ignoreCase = true) }) return null
        return copy(folders = folders + clean)
    }

    /// Renames a folder and moves its bookmarks. null when blank / taken.
    fun withFolderRenamed(old: String, new: String): BookmarkData? {
        val clean = BookmarkRules.normalizedFolderName(new)
        if (clean.isEmpty() || old !in folders) return null
        if (clean == old) return this
        if (folders.any { it != old && it.equals(clean, ignoreCase = true) }) return null
        return copy(
            folders = folders.map { if (it == old) clean else it },
            bookmarks = bookmarks.map { if (it.folder == old) it.copy(folder = clean) else it })
    }

    /// Deleting a folder keeps its bookmarks, just un-foldered.
    fun withFolderDeleted(name: String): BookmarkData = copy(
        folders = folders - name,
        bookmarks = bookmarks.map { if (it.folder == name) it.copy(folder = null) else it })

    fun toJson(): String = JSONObject()
        .put("version", 1)
        .put("folders", JSONArray(folders))
        .put("bookmarks", JSONArray().also { arr ->
            bookmarks.forEach {
                arr.put(JSONObject()
                    .put("surahId", it.surahId).put("ayah", it.ayah)
                    .put("createdAt", it.createdAt).put("note", it.note)
                    .put("highlight", it.highlight)
                    .put("folder", it.folder ?: JSONObject.NULL))
            }
        }).toString()

    companion object {
        fun fromJson(json: String): BookmarkData {
            val root = JSONObject(json)
            val folders = root.optJSONArray("folders")?.let { a ->
                (0 until a.length()).map { a.getString(it) }
            } ?: emptyList()
            val list = root.optJSONArray("bookmarks")?.let { a ->
                (0 until a.length()).map { i ->
                    val o = a.getJSONObject(i)
                    BookmarkEntry(
                        surahId = o.getInt("surahId"), ayah = o.getInt("ayah"),
                        createdAt = o.optLong("createdAt", 0L),
                        note = o.optString("note", ""),
                        highlight = o.optInt("highlight", 0),
                        folder = if (o.isNull("folder")) null
                                 else o.optString("folder").ifEmpty { null })
                }
            } ?: emptyList()
            // A folder named only on a bookmark still shows up.
            val extra = list.mapNotNull { it.folder }.distinct().filter { it !in folders }
            return BookmarkData(folders + extra,
                list.sortedWith(compareBy({ it.surahId }, { it.ayah })))
        }

        /// The pre-notes format: a StringSet of "surah:ayah".
        fun fromLegacy(refs: Set<String>, now: Long): BookmarkData = BookmarkData(
            bookmarks = refs.mapNotNull { ref ->
                val p = ref.split(":")
                val s = p.getOrNull(0)?.toIntOrNull() ?: return@mapNotNull null
                val a = p.getOrNull(1)?.toIntOrNull() ?: return@mapNotNull null
                BookmarkEntry(s, a, now)
            }.sortedWith(compareBy({ it.surahId }, { it.ayah })))
    }
}

/// App-wide bookmark state (Compose-observable). Every screen — the index,
/// both readers, the actions sheet — reads and writes this one object, so
/// they can never drift apart. Writes happen only from click handlers.
object BookmarkStore {
    private const val LEGACY_KEY = "quran.bookmarks"
    private const val KEY = "quran.bookmarks.v2"

    private var prefs: SharedPreferences? = null
    private val state = mutableStateOf(BookmarkData())
    val data: BookmarkData get() = state.value

    /// Idempotent; called from MainActivity and defensively by every write.
    /// Old installs: the legacy StringSet is read when no v2 document
    /// exists yet (and left untouched), so old bookmarks always load.
    fun init(context: Context) {
        if (prefs != null) return
        val p = KhatmahPlan.prefs(context)
        prefs = p
        val json = p.getString(KEY, null)
        state.value = when {
            json != null -> runCatching { BookmarkData.fromJson(json) }.getOrDefault(BookmarkData())
            else -> BookmarkData.fromLegacy(
                p.getStringSet(LEGACY_KEY, emptySet())!!.toSet(), now())
        }
    }

    private fun now() = System.currentTimeMillis() / 1000

    private fun commit(context: Context, next: BookmarkData?): Boolean {
        init(context)
        if (next == null) return false
        state.value = next
        prefs?.edit()?.putString(KEY, next.toJson())?.apply()
        return true
    }

    /// Backup import: the stored bookmarks become exactly [next] (the caller
    /// has already merged for a merge).
    fun restore(context: Context, next: BookmarkData) { init(context); commit(context, next) }

    fun toggle(context: Context, s: Int, a: Int) { init(context); commit(context, data.toggle(s, a, now())) }
    fun setNote(context: Context, s: Int, a: Int, text: String) { init(context); commit(context, data.withNote(s, a, text, now())) }
    fun setHighlight(context: Context, s: Int, a: Int, index: Int) { init(context); commit(context, data.withHighlight(s, a, index, now())) }
    fun setFolder(context: Context, s: Int, a: Int, folder: String?) { init(context); commit(context, data.withFolder(s, a, folder, now())) }
    fun createFolder(context: Context, name: String): Boolean { init(context); return commit(context, data.withFolderCreated(name)) }
    fun renameFolder(context: Context, old: String, new: String): Boolean { init(context); return commit(context, data.withFolderRenamed(old, new)) }
    fun deleteFolder(context: Context, name: String) { init(context); commit(context, data.withFolderDeleted(name)) }
}

/// ayah -> highlight wash for one surah (reader paths read this).
fun BookmarkData.tintsFor(surahId: Int): Map<Int, androidx.compose.ui.graphics.Color> =
    bookmarks.asSequence().filter { it.surahId == surahId && it.highlight != 0 }
        .mapNotNull { e -> NoorColor.highlight(e.highlight)?.let { e.ayah to it } }.toMap()

// MARK: - UI

/// Which ayah's note editor / folder picker is open. Lives ABOVE the actions
/// sheet (which dismisses itself before firing its action).
@Stable
class BookmarkDialogState {
    var noteFor by mutableStateOf<AyahRef?>(null)
    var folderFor by mutableStateOf<AyahRef?>(null)
    var manageFolders by mutableStateOf(false)
}

@Composable
fun rememberBookmarkDialogs() = remember { BookmarkDialogState() }

/// Four colour swatches plus clear; each a 44dp target with a spoken name.
@Composable
fun HighlightSwatchRow(selected: Int, onPick: (Int) -> Unit) {
    val names = listOf(
        stringResource(R.string.bm_color_amber), stringResource(R.string.bm_color_rose),
        stringResource(R.string.bm_color_sky), stringResource(R.string.bm_color_violet))
    val clearName = stringResource(R.string.bm_clear_highlight)
    Row(horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.CenterVertically) {
        for (index in 1..BookmarkRules.HIGHLIGHT_COUNT) {
            val on = selected == index
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(44.dp)
                    .clip(CircleShape)
                    .clickable { onPick(index) }
                    .semantics {
                        contentDescription = names[index - 1]
                        this.selected = on
                        role = Role.RadioButton
                    }
            ) {
                Box(
                    Modifier
                        .size(32.dp)
                        .background(NoorColor.bgElevated, CircleShape)
                        .background(NoorColor.highlight(index) ?: NoorColor.bgElevated, CircleShape)
                        .border(
                            if (on) 3.dp else 1.dp,
                            NoorColor.highlightInk(index) ?: NoorColor.inkSecondary, CircleShape))
            }
        }
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .size(44.dp)
                .clip(CircleShape)
                .clickable { onPick(0) }
                .semantics {
                    contentDescription = clearName
                    this.selected = selected == 0
                    role = Role.RadioButton
                }
        ) {
            Icon(painterResource(R.drawable.ic_close), contentDescription = null,
                 tint = NoorColor.inkSecondary, modifier = Modifier.size(20.dp))
        }
    }
}

@Composable
private fun DialogCard(content: @Composable () -> Unit) {
    Surface(shape = RoundedCornerShape(16.dp), color = NoorColor.bgPrimary) {
        Column(Modifier.padding(18.dp)) { content() }
    }
}

@Composable
private fun DialogButton(label: String, accent: Boolean = true, enabled: Boolean = true, onClick: () -> Unit) {
    Text(
        label,
        fontSize = 15.sp,
        fontWeight = FontWeight.SemiBold,
        color = if (!enabled) NoorColor.inkSecondary.copy(alpha = 0.5f)
                else if (accent) NoorColor.accentPrimary else NoorColor.inkSecondary,
        modifier = Modifier
            .heightIn(min = 44.dp)
            .clip(RoundedCornerShape(10.dp))
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 12.dp))
}

@Composable
private fun NameField(value: String, hint: String, onChange: (String) -> Unit, singleLine: Boolean = true,
                      minHeight: Int = 0) {
    BasicTextField(
        value = value,
        onValueChange = onChange,
        singleLine = singleLine,
        textStyle = TextStyle(fontSize = 16.sp, color = NoorColor.inkPrimary, fontFamily = NoorFont.family),
        cursorBrush = SolidColor(NoorColor.accentPrimary),
        decorationBox = { inner ->
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = minHeight.dp)
                    .background(NoorColor.bgElevated, RoundedCornerShape(12.dp))
                    .padding(14.dp)
            ) {
                if (value.isEmpty()) Text(hint, fontSize = 16.sp, color = NoorColor.inkSecondary)
                inner()
            }
        })
}

/// Hosts the note editor, folder picker and folder manager for one screen.
/// Put it ABOVE the actions sheet (the sheet dismisses itself first).
@Composable
fun BookmarkDialogsHost(state: BookmarkDialogState) {
    val context = androidx.compose.ui.platform.LocalContext.current
    state.noteFor?.let { ref ->
        NoorLocaleProvider { NoteEditorDialog(ref, onDismiss = { state.noteFor = null }) }
    }
    state.folderFor?.let { ref ->
        NoorLocaleProvider { FolderPickerDialog(ref, onDismiss = { state.folderFor = null }) }
    }
    if (state.manageFolders) {
        NoorLocaleProvider { FolderManagerDialog(onDismiss = { state.manageFolders = false }) }
    }
}

@Composable
private fun NoteEditorDialog(ref: AyahRef, onDismiss: () -> Unit) {
    val context = androidx.compose.ui.platform.LocalContext.current
    var text by remember(ref) { mutableStateOf(BookmarkStore.data.entry(ref.surahId, ref.ayah)?.note ?: "") }
    Dialog(onDismissRequest = onDismiss) {
        DialogCard {
            Text(
                stringResource(R.string.bm_note) + "  " +
                    ref.surahId.localizedDigits() + ":" + ref.ayah.localizedDigits(),
                fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
            Spacer(Modifier.height(12.dp))
            NameField(
                text, stringResource(R.string.bm_note),
                onChange = { text = it.take(BookmarkRules.NOTE_LIMIT) },
                singleLine = false, minHeight = 140)
            Text(
                text.length.localizedDigits() + " / " + BookmarkRules.NOTE_LIMIT.localizedDigits(),
                fontSize = 12.sp, color = NoorColor.inkSecondary,
                modifier = Modifier.fillMaxWidth().padding(top = 6.dp))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                DialogButton(stringResource(R.string.bm_cancel), accent = false, onClick = onDismiss)
                DialogButton(stringResource(R.string.bm_save)) {
                    BookmarkStore.setNote(context, ref.surahId, ref.ayah, text)
                    onDismiss()
                }
            }
        }
    }
}

@Composable
private fun FolderPickerDialog(ref: AyahRef, onDismiss: () -> Unit) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val data = BookmarkStore.data
    val current = data.entry(ref.surahId, ref.ayah)?.folder
    var creating by remember { mutableStateOf(false) }
    var newName by remember { mutableStateOf("") }
    fun pick(name: String?) {
        BookmarkStore.setFolder(context, ref.surahId, ref.ayah, name)
        onDismiss()
    }
    Dialog(onDismissRequest = onDismiss) {
        DialogCard {
            Text(stringResource(R.string.bm_add_to_folder), fontSize = 16.sp,
                 fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
            Spacer(Modifier.height(10.dp))
            if (creating) {
                NameField(newName, stringResource(R.string.bm_folder_name),
                          onChange = { newName = it.take(BookmarkRules.FOLDER_NAME_LIMIT) })
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                    DialogButton(stringResource(R.string.bm_cancel), accent = false) { creating = false }
                    DialogButton(stringResource(R.string.bm_create),
                                 enabled = newName.isNotBlank()) { pick(newName) }
                }
            } else {
                LazyColumn(Modifier.heightIn(max = 320.dp)) {
                    item {
                        FolderRow(stringResource(R.string.bm_no_folder), current == null) { pick(null) }
                    }
                    items(data.folders) { name -> FolderRow(name, current == name) { pick(name) } }
                    item {
                        Text(
                            stringResource(R.string.bm_new_folder),
                            fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                            color = NoorColor.accentPrimary,
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = 48.dp)
                                .clip(RoundedCornerShape(10.dp))
                                .clickable { newName = ""; creating = true }
                                .padding(horizontal = 6.dp, vertical = 13.dp))
                    }
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                    DialogButton(stringResource(R.string.bm_cancel), accent = false, onClick = onDismiss)
                }
            }
        }
    }
}

@Composable
private fun FolderRow(name: String, selected: Boolean, onClick: () -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clip(RoundedCornerShape(10.dp))
            .clickable(onClick = onClick)
            .semantics { this.selected = selected }
            .padding(horizontal = 6.dp)
    ) {
        Text(name, fontSize = 16.sp, color = NoorColor.inkPrimary, maxLines = 1,
             overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        if (selected) {
            Icon(painterResource(R.drawable.ic_check), contentDescription = null,
                 tint = NoorColor.accentPrimary, modifier = Modifier.size(20.dp))
        }
    }
}

/// Create / rename / delete folders. Deleting keeps the bookmarks.
@Composable
private fun FolderManagerDialog(onDismiss: () -> Unit) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val folders = BookmarkStore.data.folders
    var editing by remember { mutableStateOf<String?>(null) }   // "" = new
    var text by remember { mutableStateOf("") }
    var deleting by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf(false) }
    Dialog(onDismissRequest = onDismiss) {
        DialogCard {
            Text(stringResource(R.string.bm_folders), fontSize = 16.sp,
                 fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
            Spacer(Modifier.height(10.dp))
            val target = editing
            val toDelete = deleting
            when {
                toDelete != null -> {
                    Text(stringResource(R.string.bm_delete_folder_q), fontSize = 15.sp,
                         fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
                    Text(stringResource(R.string.bm_delete_folder_msg), fontSize = 14.sp,
                         color = NoorColor.inkSecondary, modifier = Modifier.padding(top = 4.dp))
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                        DialogButton(stringResource(R.string.bm_cancel), accent = false) { deleting = null }
                        DialogButton(stringResource(R.string.bm_delete_folder)) {
                            BookmarkStore.deleteFolder(context, toDelete); deleting = null
                        }
                    }
                }
                target != null -> {
                    NameField(text, stringResource(R.string.bm_folder_name),
                              onChange = { text = it.take(BookmarkRules.FOLDER_NAME_LIMIT); error = false })
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                        DialogButton(stringResource(R.string.bm_cancel), accent = false) { editing = null }
                        DialogButton(
                            stringResource(if (target.isEmpty()) R.string.bm_create else R.string.bm_rename),
                            enabled = text.isNotBlank()) {
                            val ok = if (target.isEmpty()) BookmarkStore.createFolder(context, text)
                                     else BookmarkStore.renameFolder(context, target, text)
                            if (ok) editing = null else error = true
                        }
                    }
                }
                else -> {
                    LazyColumn(Modifier.heightIn(max = 320.dp)) {
                        items(folders) { name ->
                            Row(verticalAlignment = Alignment.CenterVertically,
                                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                                Text(name, fontSize = 16.sp, color = NoorColor.inkPrimary, maxLines = 1,
                                     overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                                IconAction(R.drawable.ic_pencil, stringResource(R.string.bm_rename_folder)) {
                                    text = name; error = false; editing = name
                                }
                                IconAction(R.drawable.ic_close, stringResource(R.string.bm_delete_folder)) {
                                    deleting = name
                                }
                            }
                        }
                        item {
                            Text(
                                stringResource(R.string.bm_new_folder),
                                fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                                color = NoorColor.accentPrimary,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .heightIn(min = 48.dp)
                                    .clip(RoundedCornerShape(10.dp))
                                    .clickable { text = ""; error = false; editing = "" }
                                    .padding(horizontal = 6.dp, vertical = 13.dp))
                        }
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                        DialogButton(stringResource(R.string.bm_done), onClick = onDismiss)
                    }
                }
            }
        }
    }
}

@Composable
private fun IconAction(icon: Int, label: String, onClick: () -> Unit) {
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(44.dp)
            .clip(CircleShape)
            .clickable(onClickLabel = label, onClick = onClick)
            .semantics { contentDescription = label }
    ) {
        Icon(painterResource(icon), contentDescription = null, tint = NoorColor.inkSecondary,
             modifier = Modifier.size(20.dp))
    }
}

/// Confirmation before removing a bookmark that carries a note.
@Composable
fun ConfirmRemoveBookmarkDialog(onConfirm: () -> Unit, onDismiss: () -> Unit) {
    NoorLocaleProvider {
        Dialog(onDismissRequest = onDismiss) {
            DialogCard {
                Text(stringResource(R.string.bm_remove_q), fontSize = 16.sp,
                     fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
                Text(stringResource(R.string.bm_remove_msg), fontSize = 14.sp,
                     color = NoorColor.inkSecondary, modifier = Modifier.padding(top = 6.dp))
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                    DialogButton(stringResource(R.string.bm_cancel), accent = false, onClick = onDismiss)
                    DialogButton(stringResource(R.string.bm_remove_confirm)) { onConfirm(); onDismiss() }
                }
            }
        }
    }
}

/// The Bookmarks tab of the Quran index: folder chips (All + each folder),
/// search over note text and surah names, note preview (2 lines) with the
/// highlight chip, and per-row note / folder / delete actions.
@Composable
fun BookmarksTab(
    surahName: (Int) -> String,
    /// Every name a surah answers to (Arabic, transliteration, English).
    surahNames: (Int) -> List<String>,
    query: String,
    normalizedQuery: String,
    emptyText: String,
    onOpen: (surahId: Int, ayah: Int) -> Unit,
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val data = BookmarkStore.data
    val dialogs = rememberBookmarkDialogs()
    BookmarkDialogsHost(dialogs)
    var filter by remember { mutableStateOf<String?>(null) }
    var removing by remember { mutableStateOf<BookmarkEntry?>(null) }
    removing?.let { entry ->
        ConfirmRemoveBookmarkDialog(
            onConfirm = { BookmarkStore.toggle(context, entry.surahId, entry.ayah) },
            onDismiss = { removing = null })
    }
    // A folder deleted while selected falls back to All.
    val activeFilter = filter?.takeIf { it in data.folders }
    val q = query.trim()
    val shown = data.bookmarks.filter { e ->
        (activeFilter == null || e.folder == activeFilter) &&
            (q.isEmpty() || e.note.contains(q, ignoreCase = true) ||
                surahNames(e.surahId).any { SearchText.contains(it, normalizedQuery) })
    }
    Column(Modifier.fillMaxWidth()) {
        if (data.folders.isNotEmpty()) {
            androidx.compose.foundation.lazy.LazyRow(
                verticalAlignment = Alignment.CenterVertically,
                contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                item { FolderChip(stringResource(R.string.bm_all), activeFilter == null) { filter = null } }
                items(data.folders) { name ->
                    FolderChip(name, activeFilter == name) { filter = name }
                }
                item { IconAction(R.drawable.ic_folder, stringResource(R.string.bm_manage_folders)) {
                    dialogs.manageFolders = true
                } }
            }
        } else if (data.bookmarks.isNotEmpty()) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), horizontalArrangement = Arrangement.End) {
                IconAction(R.drawable.ic_folder, stringResource(R.string.bm_manage_folders)) {
                    dialogs.manageFolders = true
                }
            }
        }
        if (shown.isEmpty()) {
            Box(Modifier.fillMaxWidth().padding(top = 48.dp), contentAlignment = Alignment.TopCenter) {
                Text(
                    if (data.bookmarks.isEmpty()) emptyText else stringResource(R.string.bm_no_match),
                    fontSize = 15.sp, color = NoorColor.inkSecondary)
            }
        } else {
            LazyColumn(Modifier.fillMaxWidth()) {
                items(shown, key = { it.key }) { e ->
                    BookmarkRow(
                        e, surahName(e.surahId),
                        onOpen = { onOpen(e.surahId, e.ayah) },
                        onNote = { dialogs.noteFor = AyahRef(e.surahId, e.ayah) },
                        onFolder = { dialogs.folderFor = AyahRef(e.surahId, e.ayah) },
                        onDelete = {
                            if (e.note.isEmpty()) BookmarkStore.toggle(context, e.surahId, e.ayah)
                            else removing = e
                        })
                    androidx.compose.material3.HorizontalDivider(
                        color = NoorColor.inkPrimary.copy(alpha = 0.06f))
                }
            }
        }
    }
}

@Composable
private fun FolderChip(label: String, selected: Boolean, onClick: () -> Unit) {
    Text(
        label,
        fontSize = 15.sp,
        fontWeight = FontWeight.SemiBold,
        color = if (selected) NoorColor.bgPrimary else NoorColor.inkPrimary,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = Modifier
            .heightIn(min = 44.dp)
            .clip(RoundedCornerShape(50))
            .background(if (selected) NoorColor.accentPrimary else NoorColor.bgElevated)
            .clickable(onClick = onClick)
            .semantics { this.selected = selected; role = Role.Tab }
            .padding(horizontal = 16.dp, vertical = 11.dp))
}

@Composable
private fun BookmarkRow(
    e: BookmarkEntry,
    surahName: String,
    onOpen: () -> Unit,
    onNote: () -> Unit,
    onFolder: () -> Unit,
    onDelete: () -> Unit,
) {
    var menu by remember { mutableStateOf(false) }
    val chipName = listOf(
        R.string.bm_color_amber, R.string.bm_color_rose, R.string.bm_color_sky, R.string.bm_color_violet)
        .getOrNull(e.highlight - 1)?.let { stringResource(it) }
    Row(
        verticalAlignment = Alignment.Top,
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onOpen)
            .padding(start = 20.dp, end = 4.dp, top = 6.dp, bottom = 6.dp)
    ) {
        Column(Modifier.weight(1f).padding(vertical = 8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    "$surahName · ${e.surahId.localizedDigits()}:${e.ayah.localizedDigits()}",
                    fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary,
                    modifier = Modifier.weight(1f, fill = false))
                NoorColor.highlightInk(e.highlight)?.let { ink ->
                    Box(
                        Modifier
                            .padding(start = 8.dp)
                            .size(14.dp)
                            .background(ink, CircleShape)
                            .semantics { contentDescription = chipName ?: "" })
                }
            }
            if (e.note.isNotEmpty()) {
                Text(
                    e.note, fontSize = 14.sp, color = NoorColor.inkPrimary.copy(alpha = 0.85f),
                    maxLines = 2, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 3.dp))
            }
            e.folder?.let {
                Text(it, fontSize = 12.sp, color = NoorColor.inkSecondary,
                     maxLines = 1, overflow = TextOverflow.Ellipsis,
                     modifier = Modifier.padding(top = 3.dp))
            }
        }
        Box {
            IconAction(R.drawable.ic_more, stringResource(R.string.bm_actions)) { menu = true }
            androidx.compose.material3.DropdownMenu(
                expanded = menu, onDismissRequest = { menu = false },
                containerColor = NoorColor.bgElevated
            ) {
                MenuItem(stringResource(if (e.note.isEmpty()) R.string.bm_add_note else R.string.bm_edit_note)) {
                    menu = false; onNote()
                }
                MenuItem(stringResource(R.string.bm_move_to_folder)) { menu = false; onFolder() }
                MenuItem(stringResource(R.string.bm_delete)) { menu = false; onDelete() }
            }
        }
    }
}

@Composable
private fun MenuItem(label: String, onClick: () -> Unit) {
    androidx.compose.material3.DropdownMenuItem(
        text = { Text(label, fontSize = 15.sp, color = NoorColor.inkPrimary) },
        onClick = onClick,
        modifier = Modifier.heightIn(min = 48.dp))
}
