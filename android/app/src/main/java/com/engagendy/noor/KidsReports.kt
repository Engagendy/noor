package com.engagendy.noor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import java.text.DateFormat
import java.util.Date
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

// Parent-side screens for one child: the progress report, the per-surah
// review (notes on ayat + the "Recited to me" log) and the notes list.
// They are reached only from KidsParentSheet, which itself sits behind the
// grown-up gate, so nothing here is gated again. One full-screen dialog
// hosts a small back stack (manual navigation, no NavHost), so it works
// identically from Settings and from inside the kids shell.

private sealed interface ReportRoute {
    data object Progress : ReportRoute
    data object Notes : ReportRoute
    data class Review(val surah: Int, val ayah: Int = 0) : ReportRoute
}

/// Opens the progress report for [childId]; back pops Review / Notes
/// before closing.
@Composable
fun KidsReportsHost(childId: String, onDismiss: () -> Unit) {
    var stack by remember { mutableStateOf(listOf<ReportRoute>(ReportRoute.Progress)) }
    fun pop() { if (stack.size > 1) stack = stack.dropLast(1) else onDismiss() }
    val context = LocalContext.current
    // The activity window underneath: its system-bar insets and its size
    // are the ground truth for what is actually visible on screen.
    val activityDecor = remember(context) {
        var host: android.content.Context? = context
        while (host is android.content.ContextWrapper && host !is android.app.Activity) host = host.baseContext
        (host as? android.app.Activity)?.window?.decorView
    }
    Dialog(
        onDismissRequest = ::pop,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        // A full-screen dialog window reports no insets of its own, and on
        // some devices (Honor, 3-button nav) it is placed below the status
        // bar yet sized to the whole display, so its bottom runs under the
        // navigation bar and off screen. Measure where it really sits and
        // pad whatever part of it is covered by a system bar.
        val dialogView = androidx.compose.ui.platform.LocalView.current
        val density = androidx.compose.ui.platform.LocalDensity.current
        var pads by remember { mutableStateOf(0 to 0) }
        Surface(color = NoorColor.bgPrimary,
                modifier = Modifier.fillMaxSize()) {
          Box(
              Modifier
                  .fillMaxSize()
                  .onGloballyPositioned {
                      val decor = activityDecor ?: return@onGloballyPositioned
                      val bars = androidx.core.view.ViewCompat.getRootWindowInsets(decor)
                          ?.getInsets(androidx.core.view.WindowInsetsCompat.Type.systemBars())
                          ?: return@onGloballyPositioned
                      val screen = IntArray(2).also(decor::getLocationOnScreen)
                      val visibleTop = screen[1] + bars.top
                      val visibleBottom = screen[1] + decor.height - bars.bottom
                      val mine = IntArray(2).also(dialogView::getLocationOnScreen)
                      val next = (visibleTop - mine[1]).coerceAtLeast(0) to
                          (mine[1] + dialogView.height - visibleBottom).coerceAtLeast(0)
                      if (next != pads) pads = next
                  }
                  .padding(
                      top = with(density) { pads.first.toDp() },
                      bottom = with(density) { pads.second.toDp() })
          ) {
            val child = KidsStore.profile(childId)
            if (child == null) {
                LaunchedEffect(Unit) { onDismiss() }
                return@Box
            }
            when (val route = stack.last()) {
                ReportRoute.Progress -> KidsProgressScreen(
                    child = child,
                    onSurah = { stack = stack + ReportRoute.Review(it) },
                    onNotes = { stack = stack + ReportRoute.Notes },
                    onBack = ::pop)
                ReportRoute.Notes -> KidsNotesScreen(
                    child = child,
                    onOpen = { surah, ayah -> stack = stack + ReportRoute.Review(surah, ayah) },
                    onBack = ::pop)
                is ReportRoute.Review -> KidsSurahReviewScreen(
                    child = child,
                    surahId = route.surah,
                    scrollToAyah = route.ayah,
                    onBack = ::pop)
            }
          }
        }
    }
}

@Composable
private fun rememberSurahs(): Map<Int, Surah> {
    val context = LocalContext.current
    val surahs by produceState(emptyMap<Int, Surah>()) {
        value = withContext(Dispatchers.IO) { QuranDb.get(context).surahs().associateBy { it.id } }
    }
    return surahs
}

/// A date in the interface language (and its digits).
private fun formatDay(unixSeconds: Long): String =
    DateFormat.getDateInstance(DateFormat.MEDIUM, NoorLocale.uiLocale()).format(Date(unixSeconds * 1000))

// ── Progress report ──────────────────────────────────────────────────────

@Composable
fun KidsProgressScreen(
    child: KidsProfile,
    onSurah: (Int) -> Unit,
    onNotes: () -> Unit,
    onBack: () -> Unit,
) {
    val surahs = rememberSurahs()
    val band = KidsMode.surahIds(child.age)
    val grouped = band.groupBy { KidsRecords.status(child, it) }
    val memorized = grouped[KidsSurahStatus.MEMORIZED].orEmpty()
    val inProgress = grouped[KidsSurahStatus.IN_PROGRESS].orEmpty()
    val notStarted = grouped[KidsSurahStatus.NOT_STARTED].orEmpty()
    val openNotes = KidsRecords.openNotes(child).size
    val lastRecited = child.sessions.maxOfOrNull { it.date }

    Column(Modifier.fillMaxSize()) {
        ReportTopBar(title = child.name, subtitle = stringResource(R.string.kids_progress), onBack = onBack)
        LazyColumn(
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.weight(1f).fillMaxWidth()
        ) {
            item("summary") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        StatTile(memorized.size, stringResource(R.string.kids_memorized), Modifier.weight(1f))
                        StatTile(inProgress.size, stringResource(R.string.kids_in_progress), Modifier.weight(1f))
                        StatTile(notStarted.size, stringResource(R.string.kids_not_started), Modifier.weight(1f))
                    }
                    ReportCard {
                        ReportLinkRow(
                            title = stringResource(R.string.kids_notes_open),
                            value = openNotes.localizedDigits(),
                            onClick = onNotes)
                        ReportDivider()
                        ReportLinkRow(
                            title = stringResource(R.string.kids_last_recited),
                            value = lastRecited?.let(::formatDay) ?: stringResource(R.string.kids_never),
                            onClick = null)
                    }
                }
            }
            listOf(
                R.string.kids_memorized to memorized,
                R.string.kids_in_progress to inProgress,
                R.string.kids_not_started to notStarted,
            ).forEach { (title, ids) ->
                if (ids.isEmpty()) return@forEach
                item("h$title") {
                    ReportSectionTitle("${stringResource(title)} · ${ids.size.localizedDigits()}")
                }
                items(ids, key = { "s$it" }) { id ->
                    SurahProgressRow(child, id, surahs[id]) { onSurah(id) }
                }
            }
        }
    }
}

@Composable
private fun StatTile(count: Int, label: String, modifier: Modifier = Modifier) {
    val shape = RoundedCornerShape(14.dp)
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = modifier
            .background(NoorColor.bgElevated, shape)
            .semantics(mergeDescendants = true) {}
            .padding(vertical = 12.dp, horizontal = 6.dp)
    ) {
        Text(count.localizedDigits(), fontSize = 24.sp, fontWeight = FontWeight.Bold,
             color = NoorColor.accentPrimary)
        Text(label, fontSize = 12.5.sp, color = NoorColor.inkSecondary, textAlign = TextAlign.Center)
    }
}

@Composable
private fun SurahProgressRow(child: KidsProfile, surahId: Int, surah: Surah?, onClick: () -> Unit) {
    val arabicUi = isArabicUi()
    val stars = child.stars[surahId] ?: 0
    val practiced = child.lastPracticed[surahId]
    val verdict = KidsRecords.lastSession(child, surahId)
    val open = KidsRecords.openNotes(child, surahId).size
    val details = buildList {
        practiced?.let { add(stringResource(R.string.kids_last_practiced, formatDay(it))) }
        verdict?.let { add(stringResource(if (it.isClean) R.string.kids_verdict_clean else R.string.kids_verdict_needs_work)) }
    }
    val badgeLabel = stringResource(R.string.kids_notes_open_count, open.localizedDigits())
    val shape = RoundedCornerShape(14.dp)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 56.dp)
            .clip(shape)
            .background(NoorColor.bgElevated, shape)
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 10.dp)
    ) {
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier.size(36.dp).background(NoorColor.stateReciting, CircleShape)
        ) {
            Text(surahId.localizedDigits(), fontSize = 14.sp, fontWeight = FontWeight.Bold,
                 color = NoorColor.accentPrimary)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(surah?.nameArabic.orEmpty(), fontFamily = HafsFont, fontSize = 20.sp,
                     color = NoorColor.inkPrimary)
                if (!arabicUi && surah != null) {
                    Text(surah.nameTransliterated, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                         color = NoorColor.inkPrimary)
                }
            }
            StarRow(stars, size = 14.dp)
            if (details.isNotEmpty()) {
                Text(details.joinToString(" · "), fontSize = 12.5.sp, color = NoorColor.inkSecondary)
            }
        }
        if (open > 0) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .widthIn(min = 26.dp)
                    .height(26.dp)
                    .background(NoorColor.accentGold, CircleShape)
                    .semantics { contentDescription = badgeLabel }
                    .padding(horizontal = 6.dp)
            ) {
                Text(open.localizedDigits(), fontSize = 13.sp, fontWeight = FontWeight.Bold,
                     color = NoorColor.bgPrimary)
            }
        }
        Icon(painterResource(NoorIcons.chevronForward()), contentDescription = null,
             tint = NoorColor.accentPrimary, modifier = Modifier.size(16.dp))
    }
}

// ── Surah review ─────────────────────────────────────────────────────────

@Composable
fun KidsSurahReviewScreen(
    child: KidsProfile,
    surahId: Int,
    scrollToAyah: Int,
    onBack: () -> Unit,
) {
    val context = LocalContext.current
    val db = remember { QuranDb.get(context) }
    val surahs = rememberSurahs()
    val surah = surahs[surahId]
    val verses by produceState(emptyList<Verse>(), surahId) {
        value = withContext(Dispatchers.IO) { db.verses(surahId) }
    }
    val sajdaKeys by produceState(emptySet<Int>()) {
        value = withContext(Dispatchers.IO) { db.sajdaKeys() }
    }
    var noteAyah by remember { mutableIntStateOf(0) }
    var askVerdict by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf<KidsNote?>(null) }
    val listState = rememberLazyListState()
    // Header items before the first ayah: the "Recited to me" card.
    val leadItems = 1
    LaunchedEffect(verses, scrollToAyah) {
        val index = verses.indexOfFirst { it.ayah == scrollToAyah }
        if (index >= 0) listState.scrollToItem(leadItems + index)
    }

    if (noteAyah > 0) {
        val ayah = noteAyah
        KidsNoteDialog(
            ayah = ayah,
            onSave = { category, text -> KidsStore.addNote(context, child.id, surahId, ayah, category, text) },
            onDismiss = { noteAyah = 0 })
    }
    if (askVerdict) {
        KidsVerdictDialog(
            onVerdict = { clean -> KidsStore.logSession(context, child.id, surahId, clean) },
            onDismiss = { askVerdict = false })
    }
    deleting?.let { note ->
        KidsConfirmDialog(
            title = stringResource(R.string.kids_note_delete_title),
            body = note.text.ifBlank { stringResource(categoryLabel(note.category)) },
            confirm = stringResource(R.string.kids_child_delete),
            dismiss = stringResource(R.string.g2_cancel),
            onConfirm = {
                KidsStore.deleteNote(context, child.id, note.id)
                deleting = null
            },
            onDismiss = { deleting = null })
    }

    val notesByAyah = child.notes.filter { it.surah == surahId }.groupBy { it.ayah }
    val sessions = child.sessions.filter { it.surah == surahId }.sortedByDescending { it.date }.take(5)

    Column(Modifier.fillMaxSize()) {
        ReportTopBar(
            title = surah?.nameArabic.orEmpty(),
            titleArabic = true,
            subtitle = if (isArabicUi()) child.name else "${surah?.nameTransliterated.orEmpty()} · ${child.name}",
            onBack = onBack)
        LazyColumn(
            state = listState,
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.weight(1f).fillMaxWidth()
        ) {
            item("recite") {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    GateButton(stringResource(R.string.kids_recited), filled = true,
                               modifier = Modifier.fillMaxWidth()) { askVerdict = true }
                    Text(stringResource(R.string.kids_review_hint), fontSize = 12.5.sp,
                         color = NoorColor.inkSecondary, modifier = Modifier.padding(horizontal = 4.dp))
                }
            }
            items(verses, key = { "a${it.ayah}" }) { verse ->
                val notes = notesByAyah[verse.ayah].orEmpty().sortedBy { it.createdAt }
                val ayahLabel = stringResource(R.string.kids_ayah_number, verse.ayah.localizedDigits())
                val shape = RoundedCornerShape(14.dp)
                Column(
                    Modifier
                        .fillMaxWidth()
                        .clip(shape)
                        .background(NoorColor.bgElevated, shape)
                ) {
                    Column(
                        Modifier
                            .fillMaxWidth()
                            .clickable(onClickLabel = stringResource(R.string.kids_note_add)) { noteAyah = verse.ayah }
                            .padding(horizontal = 14.dp, vertical = 10.dp)
                    ) {
                        Text(ayahLabel, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
                             color = NoorColor.accentPrimary)
                        ArabicDirection {
                            Text(
                                kidsAyahText(db, verse, sajdaKeys, 24f),
                                fontFamily = QuranFont,
                                fontSize = 24.sp,
                                lineHeight = (24f * 2.2f).sp,
                                color = NoorColor.inkPrimary,
                                style = arabicText(),
                                modifier = Modifier.fillMaxWidth())
                        }
                    }
                    notes.forEach { note ->
                        ReportDivider()
                        NoteRow(
                            note = note,
                            onToggle = { KidsStore.setNoteResolved(context, child.id, note.id, note.isOpen) },
                            onDelete = { deleting = note })
                    }
                }
            }
            item("sessions") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    ReportSectionTitle(stringResource(R.string.kids_sessions_title))
                    if (sessions.isEmpty()) {
                        Text(stringResource(R.string.kids_sessions_empty), fontSize = 13.sp,
                             color = NoorColor.inkSecondary)
                    } else {
                        ReportCard {
                            sessions.forEachIndexed { i, session ->
                                if (i > 0) ReportDivider()
                                ReportLinkRow(
                                    title = formatDay(session.date),
                                    value = stringResource(
                                        if (session.isClean) R.string.kids_verdict_clean
                                        else R.string.kids_verdict_needs_work),
                                    onClick = null)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// One note under its ayah: category chip, text, date, resolve toggle,
/// delete.
@Composable
private fun NoteRow(
    note: KidsNote,
    onToggle: () -> Unit,
    onDelete: () -> Unit,
    leading: String? = null,
    onOpen: (() -> Unit)? = null,
) {
    val resolvedText = note.resolvedAt?.let { stringResource(R.string.kids_note_resolved_on, formatDay(it)) }
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .let { if (onOpen != null) it.clickable(onClick = onOpen) else it }
            .padding(start = 14.dp, end = 4.dp, top = 6.dp, bottom = 6.dp)
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (leading != null) {
                    Text(leading, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold,
                         color = NoorColor.inkPrimary)
                }
                CategoryChip(note.category, dim = !note.isOpen)
                Text(formatDay(note.createdAt), fontSize = 12.sp, color = NoorColor.inkSecondary)
            }
            if (note.text.isNotBlank()) {
                Text(note.text, fontSize = 14.sp, lineHeight = 20.sp,
                     color = if (note.isOpen) NoorColor.inkPrimary else NoorColor.inkSecondary)
            }
            if (resolvedText != null) {
                Text(resolvedText, fontSize = 12.sp, color = NoorColor.inkSecondary)
            }
        }
        IconAction(
            icon = if (note.isOpen) R.drawable.ic_check else R.drawable.ic_repeat,
            label = stringResource(if (note.isOpen) R.string.kids_note_resolve else R.string.kids_note_reopen),
            onClick = onToggle)
        IconAction(
            icon = R.drawable.ic_close,
            label = stringResource(R.string.kids_note_delete),
            onClick = onDelete)
    }
}

@Composable
private fun IconAction(icon: Int, label: String, onClick: () -> Unit) {
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(48.dp)
            .clip(CircleShape)
            .clickable(onClick = onClick)
            .semantics { contentDescription = label }
    ) {
        Icon(painterResource(icon), contentDescription = null,
             tint = NoorColor.accentPrimary, modifier = Modifier.size(20.dp))
    }
}

internal fun categoryLabel(category: String): Int = when (category) {
    KidsNote.MEMORIZATION -> R.string.kids_cat_memorization
    KidsNote.TAJWEED -> R.string.kids_cat_tajweed
    KidsNote.PRONUNCIATION -> R.string.kids_cat_pronunciation
    KidsNote.FLUENCY -> R.string.kids_cat_fluency
    else -> R.string.kids_cat_other
}

@Composable
private fun CategoryChip(category: String, dim: Boolean = false) {
    val shape = RoundedCornerShape(8.dp)
    Text(
        stringResource(categoryLabel(category)),
        fontSize = 12.sp,
        fontWeight = FontWeight.SemiBold,
        color = if (dim) NoorColor.inkSecondary else NoorColor.accentPrimary,
        modifier = Modifier
            .background(NoorColor.stateReciting, shape)
            .padding(horizontal = 8.dp, vertical = 3.dp))
}

// ── Notes list ───────────────────────────────────────────────────────────

@Composable
fun KidsNotesScreen(
    child: KidsProfile,
    onOpen: (surah: Int, ayah: Int) -> Unit,
    onBack: () -> Unit,
) {
    val context = LocalContext.current
    val surahs = rememberSurahs()
    var filter by remember { mutableStateOf<String?>(null) }
    var showResolved by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf<KidsNote?>(null) }
    deleting?.let { note ->
        KidsConfirmDialog(
            title = stringResource(R.string.kids_note_delete_title),
            body = note.text.ifBlank { stringResource(categoryLabel(note.category)) },
            confirm = stringResource(R.string.kids_child_delete),
            dismiss = stringResource(R.string.g2_cancel),
            onConfirm = {
                KidsStore.deleteNote(context, child.id, note.id)
                deleting = null
            },
            onDismiss = { deleting = null })
    }
    val shown = child.notes
        .filter { showResolved || it.isOpen }
        .filter { filter == null || categoryLabel(it.category) == categoryLabel(filter!!) }
        .sortedWith(compareBy({ it.surah }, { it.ayah }, { it.createdAt }))
        .groupBy { it.surah }

    Column(Modifier.fillMaxSize()) {
        ReportTopBar(title = child.name, subtitle = stringResource(R.string.kids_notes_title), onBack = onBack)
        Row(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 4.dp)
        ) {
            FilterChip(stringResource(R.string.kids_notes_all), filter == null) { filter = null }
            KidsNote.categories.forEach { category ->
                FilterChip(stringResource(categoryLabel(category)), filter == category) { filter = category }
            }
        }
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 48.dp)
                .toggleable(value = showResolved, role = Role.Switch) { showResolved = it }
                .padding(horizontal = 16.dp)
        ) {
            Text(stringResource(R.string.kids_notes_show_resolved), fontSize = 15.sp,
                 color = NoorColor.inkPrimary, modifier = Modifier.weight(1f))
            Switch(checked = showResolved, onCheckedChange = null,
                   colors = SwitchDefaults.colors(
                       checkedTrackColor = NoorColor.accentPrimary,
                       checkedThumbColor = NoorColor.bgElevated))
        }
        LazyColumn(
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.weight(1f).fillMaxWidth()
        ) {
            if (shown.isEmpty()) {
                item("empty") {
                    Text(stringResource(R.string.kids_notes_empty), fontSize = 14.sp,
                         color = NoorColor.inkSecondary, modifier = Modifier.padding(top = 16.dp))
                }
            }
            shown.forEach { (surahId, notes) ->
                item("h$surahId") {
                    val surah = surahs[surahId]
                    Row(verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier.padding(top = 10.dp).semantics(mergeDescendants = true) { heading() }) {
                        Text(surah?.nameArabic.orEmpty(), fontFamily = HafsFont, fontSize = 20.sp,
                             color = NoorColor.inkPrimary)
                        if (!isArabicUi() && surah != null) {
                            Text(surah.nameTransliterated, fontSize = 14.sp,
                                 fontWeight = FontWeight.SemiBold, color = NoorColor.inkSecondary)
                        }
                    }
                }
                item("n$surahId") {
                    ReportCard {
                        notes.forEachIndexed { i, note ->
                            if (i > 0) ReportDivider()
                            NoteRow(
                                note = note,
                                leading = stringResource(R.string.kids_ayah_number, note.ayah.localizedDigits()),
                                onOpen = { onOpen(note.surah, note.ayah) },
                                onToggle = { KidsStore.setNoteResolved(context, child.id, note.id, note.isOpen) },
                                onDelete = { deleting = note })
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun FilterChip(label: String, selected: Boolean, onClick: () -> Unit) {
    val shape = RoundedCornerShape(12.dp)
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .heightIn(min = 48.dp)
            .clip(shape)
            .background(if (selected) NoorColor.accentPrimary else NoorColor.bgElevated, shape)
            .clickable(onClick = onClick)
            .semantics { this.selected = selected }
            .padding(horizontal = 14.dp)
    ) {
        Text(label, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
             color = if (selected) NoorColor.bgPrimary else NoorColor.inkPrimary)
    }
}

// ── Dialogs shared with the kids reader ──────────────────────────────────

/// Add a note on one ayah: a category, optional text, Save — or the
/// one-tap "Needs work" (an empty memorization note).
@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
fun KidsNoteDialog(ayah: Int, onSave: (category: String, text: String) -> Unit, onDismiss: () -> Unit) {
    var category by remember { mutableStateOf(KidsNote.MEMORIZATION) }
    var text by remember { mutableStateOf("") }
    val hint = stringResource(R.string.kids_note_hint)
    Dialog(onDismissRequest = onDismiss) {
        Surface(shape = RoundedCornerShape(20.dp), color = NoorColor.bgPrimary) {
            Column(
                Modifier.padding(20.dp).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text(
                    stringResource(R.string.kids_note_title, ayah.localizedDigits()),
                    fontSize = 18.sp, fontWeight = FontWeight.Bold, color = NoorColor.inkPrimary,
                    modifier = Modifier.semantics { heading() })
                GateButton(stringResource(R.string.kids_verdict_needs_work), filled = false,
                           modifier = Modifier.fillMaxWidth()) {
                    onSave(KidsNote.MEMORIZATION, "")
                    onDismiss()
                }
                Text(stringResource(R.string.kids_note_or_detail), fontSize = 13.sp,
                     color = NoorColor.inkSecondary)
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    KidsNote.categories.forEach { value ->
                        FilterChip(stringResource(categoryLabel(value)), category == value) { category = value }
                    }
                }
                BasicTextField(
                    value = text,
                    onValueChange = { text = it.take(2000) },
                    textStyle = TextStyle(fontSize = 16.sp, color = NoorColor.inkPrimary,
                                          fontFamily = NoorFont.family),
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                    minLines = 3,
                    decorationBox = { inner ->
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .heightIn(min = 48.dp)
                                .background(NoorColor.bgElevated, RoundedCornerShape(14.dp))
                                .padding(horizontal = 14.dp, vertical = 12.dp)
                        ) {
                            if (text.isEmpty()) Text(hint, fontSize = 15.sp, color = NoorColor.inkSecondary)
                            inner()
                        }
                    },
                    modifier = Modifier.fillMaxWidth().semantics { contentDescription = hint })
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    GateButton(stringResource(R.string.g2_cancel), filled = false,
                               modifier = Modifier.weight(1f), onClick = onDismiss)
                    GateButton(stringResource(R.string.kids_child_save), filled = true,
                               modifier = Modifier.weight(1f)) {
                        onSave(category, text)
                        onDismiss()
                    }
                }
            }
        }
    }
}

/// "Recited to me" — how did it go?
@Composable
private fun KidsVerdictDialog(onVerdict: (clean: Boolean) -> Unit, onDismiss: () -> Unit) {
    Dialog(onDismissRequest = onDismiss) {
        Surface(shape = RoundedCornerShape(20.dp), color = NoorColor.bgPrimary) {
            Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(stringResource(R.string.kids_verdict_title), fontSize = 18.sp,
                     fontWeight = FontWeight.Bold, color = NoorColor.inkPrimary,
                     modifier = Modifier.semantics { heading() })
                GateButton(stringResource(R.string.kids_verdict_clean), filled = true,
                           modifier = Modifier.fillMaxWidth()) { onVerdict(true); onDismiss() }
                GateButton(stringResource(R.string.kids_verdict_needs_work), filled = true,
                           modifier = Modifier.fillMaxWidth()) { onVerdict(false); onDismiss() }
                GateButton(stringResource(R.string.g2_cancel), filled = false,
                           modifier = Modifier.fillMaxWidth(), onClick = onDismiss)
            }
        }
    }
}

// ── Small building blocks ────────────────────────────────────────────────

@Composable
private fun ReportTopBar(title: String, subtitle: String?, onBack: () -> Unit, titleArabic: Boolean = false) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 8.dp)
    ) {
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier.size(48.dp).clip(CircleShape).clickable(onClick = onBack)
        ) {
            Icon(painterResource(NoorIcons.back()), contentDescription = stringResource(R.string.g2_back),
                 tint = NoorColor.accentPrimary, modifier = Modifier.size(22.dp))
        }
        Column(Modifier.weight(1f).padding(horizontal = 4.dp).semantics(mergeDescendants = true) { heading() }) {
            if (titleArabic) {
                Text(title, fontFamily = HafsFont, fontSize = 24.sp, color = NoorColor.inkPrimary)
            } else {
                Text(title, fontSize = 20.sp, fontWeight = FontWeight.Bold, color = NoorColor.inkPrimary)
            }
            if (subtitle != null) Text(subtitle, fontSize = 13.sp, color = NoorColor.inkSecondary)
        }
    }
}

@Composable
private fun ReportSectionTitle(title: String) {
    Text(title, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = NoorColor.inkSecondary,
         modifier = Modifier.padding(top = 12.dp, bottom = 2.dp).semantics { heading() })
}

@Composable
private fun ReportCard(content: @Composable () -> Unit) {
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(NoorColor.bgElevated, RoundedCornerShape(14.dp))
    ) { content() }
}

@Composable
private fun ReportDivider() =
    androidx.compose.material3.HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))

@Composable
private fun ReportLinkRow(title: String, value: String?, onClick: (() -> Unit)?) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier
            .fillMaxWidth()
            .let { if (onClick != null) it.clickable(onClick = onClick) else it }
            .heightIn(min = 48.dp)
            .padding(horizontal = 16.dp, vertical = 12.dp)
    ) {
        Text(title, fontSize = 15.sp, color = NoorColor.inkPrimary, modifier = Modifier.weight(1f))
        if (value != null) Text(value, fontSize = 14.sp, color = NoorColor.inkSecondary)
        if (onClick != null) {
            Icon(painterResource(NoorIcons.chevronForward()), contentDescription = null,
                 tint = NoorColor.accentPrimary, modifier = Modifier.size(16.dp))
        }
    }
}
