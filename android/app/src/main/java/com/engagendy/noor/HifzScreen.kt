package com.engagendy.noor

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/// The hifz screen (iOS App/HifzView.swift): header with totals and a
/// 30-segment juz bar, the pages due for review, then every surah with its
/// own progress bar. Calm by design: no streaks, no badges. Review state
/// lives here (not inside the sheet), the surah sheet is a bottom sheet.

private const val DUE_LIMIT = 10

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HifzScreen(onBack: () -> Unit, modifier: Modifier = Modifier,
               onGoToAyah: ((surahId: Int, ayah: Int) -> Unit)? = null) {
    val context = LocalContext.current
    var ready by remember { mutableStateOf(HifzStore.geometry != null) }
    LaunchedEffect(Unit) {
        if (!ready) {
            withContext(Dispatchers.IO) { HifzStore.load(context) }
            ready = HifzStore.geometry != null
        }
    }
    val surahs = remember { QuranDb.get(context).surahs() }
    var reviewPage by rememberSaveable { mutableIntStateOf(0) }
    var sheetSurah by rememberSaveable { mutableIntStateOf(0) }
    var showAll by rememberSaveable { mutableStateOf(false) }
    var confirmClear by rememberSaveable { mutableStateOf(false) }

    // System back pops one level: review -> screen -> Quran index.
    androidx.activity.compose.BackHandler(enabled = true) {
        if (reviewPage > 0) reviewPage = 0 else onBack()
    }
    val geo = HifzStore.geometry
    if (!ready || geo == null) {
        Box(modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            CircularProgressIndicator(color = NoorColor.accentPrimary)
        }
        return
    }
    if (reviewPage > 0) {
        HifzReviewScreen(page = reviewPage, surahs = surahs,
                         onBack = { reviewPage = 0 }, onGoToAyah = onGoToAyah, modifier = modifier)
        return
    }

    val state = HifzStore.state
    val today = HifzDay.today()
    val due = remember(state, today) { state.due(today, geo) }

    LazyColumn(modifier.fillMaxSize().padding(horizontal = 20.dp)) {
        item {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.fillMaxWidth().padding(vertical = 16.dp)
            ) {
                Text(stringResource(R.string.hifz_title), fontSize = 22.sp, fontWeight = FontWeight.Bold,
                     color = NoorColor.inkPrimary,
                     modifier = Modifier.weight(1f).semantics { heading() })
                Text(stringResource(R.string.g1_back), fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                     color = NoorColor.accentPrimary,
                     modifier = Modifier
                         .clip(RoundedCornerShape(10.dp))
                         .clickable(role = Role.Button, onClick = onBack)
                         .heightIn(min = 44.dp)
                         .padding(horizontal = 10.dp, vertical = 10.dp))
            }
        }
        item { HifzHeader(state, geo) }
        if (!state.isEmpty) {
            item {
                SectionTitle(stringResource(R.string.hifz_due_header, due.size.localizedDigits()))
            }
            if (due.isEmpty()) {
                item {
                    Text(stringResource(R.string.hifz_none_due), fontSize = 13.sp,
                         color = NoorColor.inkSecondary, modifier = Modifier.padding(vertical = 8.dp))
                }
            } else {
                items(if (showAll) due else due.take(DUE_LIMIT), key = { "due${it.page}" }) { item ->
                    DueRow(item, state, geo, surahs, today) { reviewPage = item.page }
                    HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
                }
                if (due.size > DUE_LIMIT) {
                    item {
                        Text(
                            stringResource(if (showAll) R.string.hifz_show_fewer else R.string.hifz_show_all),
                            fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                            color = NoorColor.accentPrimary, textAlign = TextAlign.Center,
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .clickable(role = Role.Button) { showAll = !showAll }
                                .heightIn(min = 44.dp)
                                .padding(vertical = 12.dp))
                    }
                }
            }
        }
        item { SectionTitle(stringResource(R.string.g2_tab_surahs)) }
        items(surahs, key = { "s${it.id}" }) { surah ->
            SurahRow(surah, state, geo) { sheetSurah = surah.id }
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
        }
        item { Spacer(Modifier.height(24.dp)) }
    }

    val sheet = surahs.firstOrNull { it.id == sheetSurah }
    if (sheet != null) {
        ModalBottomSheet(onDismissRequest = { sheetSurah = 0 }, containerColor = NoorColor.bgPrimary) {
            // The sheet is its own window: re-provide the in-process language.
            NoorLocaleProvider {
                HifzSurahSheet(sheet, state, geo,
                               onClear = { confirmClear = true })
            }
        }
    }
    if (confirmClear && sheet != null) {
        // Screen-level dialog: it outlives the sheet.
        AlertDialog(
            onDismissRequest = { confirmClear = false },
            title = { Text(stringResource(R.string.hifz_clear_confirm)) },
            confirmButton = {
                TextButton(onClick = {
                    HifzStore.unmark(context, sheet.id, 1, sheet.ayahCount)
                    confirmClear = false
                }) { Text(stringResource(R.string.plog_clear)) }
            },
            dismissButton = {
                TextButton(onClick = { confirmClear = false }) { Text(stringResource(R.string.g2_cancel)) }
            })
    }
}

@Composable
private fun SectionTitle(text: String) {
    Text(text, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = NoorColor.inkSecondary,
         modifier = Modifier.padding(top = 18.dp, bottom = 6.dp).semantics { heading() })
}

@Composable
private fun HifzHeader(state: HifzState, geo: HifzGeometry) {
    Column(Modifier.padding(bottom = 6.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (state.isEmpty) {
            Text(stringResource(R.string.hifz_empty_title), fontSize = 22.sp, fontWeight = FontWeight.Bold,
                 color = NoorColor.inkPrimary)
            Text(stringResource(R.string.hifz_empty_body), fontSize = 13.sp, color = NoorColor.inkSecondary)
        } else {
            val count = state.memorizedCount
            val spokenTotal = stringResource(R.string.hifz_total_label, count.localizedDigits(),
                                             geo.total.localizedDigits())
            Text(
                stringResource(R.string.hifz_fraction, count.localizedDigits(), geo.total.localizedDigits()),
                fontSize = 34.sp, fontWeight = FontWeight.Bold, color = NoorColor.inkPrimary,
                modifier = Modifier.clearAndSetSemantics { contentDescription = spokenTotal })
            Text(stringResource(R.string.hifz_percent, state.percent(geo).localizedDigits()),
                 fontSize = 13.sp, color = NoorColor.inkSecondary)
        }
        JuzBar(state, geo)
    }
}

/// Thirty thin segments, one per juz, each filled by how much of that juz
/// is memorized. Decorative for sighted users; spoken as one summary.
@Composable
private fun JuzBar(state: HifzState, geo: HifzGeometry) {
    val fractions = remember(state) { state.juzFractions(geo) }
    val started = fractions.count { it > 0 }
    val label = stringResource(R.string.hifz_juz_bar)
    val value = stringResource(R.string.hifz_juz_bar_value, started.localizedDigits())
    Row(
        horizontalArrangement = Arrangement.spacedBy(2.dp),
        modifier = Modifier
            .fillMaxWidth()
            .height(6.dp)
            .clearAndSetSemantics { contentDescription = "$label, $value" }
    ) {
        fractions.forEach { f ->
            Box(Modifier.weight(1f).fillMaxHeight().clip(CircleShape)
                .background(NoorColor.inkPrimary.copy(alpha = 0.1f))) {
                Box(Modifier.fillMaxWidth(f.toFloat().coerceIn(0f, 1f)).fillMaxHeight()
                    .background(NoorColor.accentPrimary))
            }
        }
    }
}

@Composable
private fun Bar(fraction: Double) {
    Box(Modifier.fillMaxWidth().height(6.dp).clip(CircleShape)
        .background(NoorColor.inkPrimary.copy(alpha = 0.1f))) {
        Box(Modifier.fillMaxWidth(fraction.toFloat().coerceIn(0f, 1f)).fillMaxHeight()
            .background(NoorColor.accentPrimary))
    }
}

@Composable
private fun DueRow(
    item: HifzDue, state: HifzState, geo: HifzGeometry, surahs: List<Surah>, today: Int,
    onClick: () -> Unit,
) {
    val first = remember(state, item.page) { state.memorizedAyatOnPage(item.page, geo).firstOrNull() }
    val name = first?.let { f -> surahs.firstOrNull { it.id == f.first }?.displayName() } ?: ""
    val status = when {
        item.lastDay == null -> stringResource(R.string.hifz_not_reviewed)
        today - item.lastDay <= 1 -> stringResource(R.string.hifz_last_yesterday)
        else -> stringResource(R.string.hifz_last_days, (today - item.lastDay).localizedDigits())
    }
    val page = stringResource(R.string.g1_page_n, item.page.localizedDigits())
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .clickable(role = Role.Button, onClick = onClick)
            .heightIn(min = 56.dp)
            .padding(vertical = 8.dp)
            .semantics(mergeDescendants = true) {}
    ) {
        Column(Modifier.weight(1f)) {
            Text(page, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
            Text(name, fontSize = 12.sp, color = NoorColor.inkSecondary)
            Text(status, fontSize = 12.sp, color = NoorColor.inkSecondary)
        }
        Icon(painterResource(NoorIcons.chevronForward()), contentDescription = null,
             tint = NoorColor.inkSecondary, modifier = Modifier.size(18.dp))
    }
}

@Composable
private fun SurahRow(surah: Surah, state: HifzState, geo: HifzGeometry, onClick: () -> Unit) {
    val done = state.memorizedCount(surah.id)
    val name = surah.displayName()
    val spoken = stringResource(R.string.hifz_surah_a11y, name, done.localizedDigits(),
                                surah.ayahCount.localizedDigits())
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .clickable(role = Role.Button, onClick = onClick)
            .heightIn(min = 56.dp)
            .padding(vertical = 8.dp)
            .clearAndSetSemantics { contentDescription = spoken }
    ) {
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier.size(36.dp).border(1.dp, NoorColor.accentGold, CircleShape)
        ) { Text(surah.id.localizedDigits(), fontSize = 13.sp, color = NoorColor.accentGold) }
        Column(Modifier.weight(1f).padding(start = 12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(name, fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                     color = NoorColor.inkPrimary, modifier = Modifier.weight(1f))
                Text(stringResource(R.string.hifz_fraction, done.localizedDigits(),
                                    surah.ayahCount.localizedDigits()),
                     fontSize = 12.sp, color = NoorColor.inkSecondary)
            }
            Bar(state.fraction(surah.id, geo))
        }
    }
}

/// One surah: mark all, choose a range, clear. The actions are click
/// handlers on the process-wide HifzStore, so nothing is lost when the
/// sheet closes; the clear confirmation lives above it.
@Composable
private fun HifzSurahSheet(surah: Surah, state: HifzState, geo: HifzGeometry, onClear: () -> Unit) {
    val context = LocalContext.current
    var from by remember(surah.id) { mutableIntStateOf(1) }
    var to by remember(surah.id) { mutableIntStateOf(surah.ayahCount) }
    val done = state.memorizedCount(surah.id)
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp).padding(bottom = 32.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text(surah.displayName(), fontSize = 20.sp, fontWeight = FontWeight.Bold, color = NoorColor.inkPrimary,
             modifier = Modifier.semantics { heading() })
        Text(stringResource(R.string.hifz_total_label, done.localizedDigits(), surah.ayahCount.localizedDigits()),
             fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
        Bar(state.fraction(surah.id, geo))
        ActionRow(stringResource(R.string.hifz_mark_surah), icon = R.drawable.ic_check) {
            HifzStore.mark(context, surah.id, 1, surah.ayahCount)
        }
        Column(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(NoorColor.bgElevated)
                .border(1.dp, NoorColor.inkPrimary.copy(alpha = 0.07f), RoundedCornerShape(14.dp))
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Text(stringResource(R.string.hifz_choose_range), fontSize = 15.sp,
                 fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                AyahPicker(stringResource(R.string.hifz_from), from, surah.ayahCount, Modifier.weight(1f)) { from = it }
                AyahPicker(stringResource(R.string.hifz_to), to, surah.ayahCount, Modifier.weight(1f)) { to = it }
            }
            Row(Modifier.height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                PillButton(stringResource(R.string.hifz_mark_range), true, Modifier.weight(1f)) {
                    HifzStore.mark(context, surah.id, minOf(from, to), maxOf(from, to))
                }
                PillButton(stringResource(R.string.hifz_unmark_range), false, Modifier.weight(1f)) {
                    HifzStore.unmark(context, surah.id, minOf(from, to), maxOf(from, to))
                }
            }
        }
        if (done > 0) {
            ActionRow(stringResource(R.string.hifz_clear_surah), icon = R.drawable.ic_close, gold = true) {
                onClear()
            }
        }
    }
}

@Composable
private fun AyahPicker(label: String, value: Int, count: Int, modifier: Modifier, onPick: (Int) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(label, fontSize = 12.sp, color = NoorColor.inkSecondary)
        Box {
            Text(
                value.localizedDigits(), fontSize = 17.sp, fontWeight = FontWeight.SemiBold,
                color = NoorColor.inkPrimary,
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(NoorColor.bgPrimary)
                    .clickable(role = Role.DropdownList) { open = true }
                    .semantics { contentDescription = label; stateDescription = value.localizedDigits() }
                    .heightIn(min = 44.dp)
                    .padding(horizontal = 12.dp, vertical = 10.dp))
            DropdownMenu(expanded = open, onDismissRequest = { open = false },
                         modifier = Modifier.heightIn(max = 320.dp)) {
                for (ayah in 1..count) {
                    DropdownMenuItem(
                        text = { Text(ayah.localizedDigits(), color = NoorColor.inkPrimary) },
                        onClick = { onPick(ayah); open = false })
                }
            }
        }
    }
}

@Composable
private fun PillButton(text: String, prominent: Boolean, modifier: Modifier, onClick: () -> Unit) {
    // Sibling buttons share one height: the row is IntrinsicSize.Min and each
    // button fills it, so a label that wraps to two lines (Arabic "finish
    // review") no longer makes its button taller than its neighbours.
    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            .fillMaxHeight()
            .clip(RoundedCornerShape(12.dp))
            .background(if (prominent) NoorColor.accentPrimary else NoorColor.accentPrimary.copy(alpha = 0.12f))
            .clickable(role = Role.Button, onClick = onClick)
            .heightIn(min = 48.dp)
            .padding(horizontal = 8.dp, vertical = 12.dp)
    ) {
        Text(text, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center,
             color = if (prominent) NoorColor.bgPrimary else NoorColor.accentPrimary)
    }
}

// MARK: - Review / self-test

/// One page's memorized ayat as covered cards. A tap reveals the whole
/// ayah, drawn by the SAME text the ayah-by-ayah reader uses
/// (`ayahAnnotatedText` + `AyahFlowText`, the reader's own font-size
/// setting). While a card is covered no Quran text is composed at all, so
/// nothing can leak through a blur, a large type size or TalkBack.
@Composable
fun HifzReviewScreen(page: Int, surahs: List<Surah>, onBack: () -> Unit, modifier: Modifier = Modifier,
                     onGoToAyah: ((surahId: Int, ayah: Int) -> Unit)? = null) {
    val context = LocalContext.current
    val geo = HifzStore.geometry ?: return
    val verses by produceState<List<Verse>>(emptyList(), page) {
        value = withContext(Dispatchers.IO) {
            val db = QuranDb.get(context)
            val wanted = HifzStore.state.memorizedAyatOnPage(page, geo)
            val bySurah = wanted.groupBy { it.first }
            bySurah.flatMap { (surahId, refs) ->
                val ayat = refs.map { it.second }.toSet()
                db.verses(surahId).filter { it.ayah in ayat }
            }
        }
    }
    var revealed by remember { mutableStateOf(setOf<String>()) }
    // Screen level (never inside a card), so it outlives a re-cover.
    var similarFor by remember { mutableStateOf<Verse?>(null) }
    var finishing by remember { mutableStateOf(false) }
    val fontSize = remember {
        KhatmahPlan.prefs(context).getFloat("reader.fontSize", 26f).coerceIn(20f, 44f)
    }
    androidx.activity.compose.BackHandler(enabled = true, onBack = onBack)
    similarFor?.let { v ->
        SimilarAyatSheet(v.surahId, v.ayah, onGoToAyah = onGoToAyah, onDismiss = { similarFor = null })
    }

    Column(modifier.fillMaxSize()) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 16.dp)
        ) {
            Text(stringResource(R.string.g1_page_n, page.localizedDigits()), fontSize = 22.sp,
                 fontWeight = FontWeight.Bold, color = NoorColor.inkPrimary,
                 modifier = Modifier.weight(1f).semantics { heading() })
            Text(stringResource(R.string.g1_back), fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                 color = NoorColor.accentPrimary,
                 modifier = Modifier
                     .clip(RoundedCornerShape(10.dp))
                     .clickable(role = Role.Button, onClick = onBack)
                     .heightIn(min = 44.dp)
                     .padding(horizontal = 10.dp, vertical = 10.dp))
        }
        LazyColumn(
            Modifier.weight(1f).fillMaxWidth().padding(horizontal = 14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            items(verses, key = { "${it.surahId}:${it.ayah}" }) { verse ->
                val id = "${verse.surahId}:${verse.ayah}"
                val isRevealed = id in revealed
                val surahName = surahs.firstOrNull { it.id == verse.surahId }?.displayName() ?: "${verse.surahId}"
                ReviewCard(verse, surahName, isRevealed, fontSize,
                           onSimilar = { similarFor = verse }) {
                    revealed = if (isRevealed) revealed - id else revealed + id
                }
            }
        }
        Column(
            Modifier.fillMaxWidth().background(NoorColor.bgPrimary)
                .padding(horizontal = 14.dp, vertical = 10.dp).navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            if (finishing) {
                Text(stringResource(R.string.hifz_how_did_it_go), fontSize = 15.sp,
                     fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary,
                     modifier = Modifier.fillMaxWidth(), textAlign = TextAlign.Center)
                Row(Modifier.height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    for ((label, rating) in listOf(
                        R.string.hifz_solid to HifzRating.SOLID,
                        R.string.hifz_shaky to HifzRating.SHAKY,
                        R.string.hifz_forgot to HifzRating.FORGOT)) {
                        PillButton(stringResource(label), rating == HifzRating.SOLID, Modifier.weight(1f)) {
                            HifzStore.record(context, page, rating)
                            onBack()
                        }
                    }
                }
            } else {
                Row(Modifier.height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    PillButton(stringResource(R.string.hifz_reveal_all), false, Modifier.weight(1f)) {
                        revealed = verses.map { "${it.surahId}:${it.ayah}" }.toSet()
                    }
                    PillButton(stringResource(R.string.hifz_cover_all), false, Modifier.weight(1f)) {
                        revealed = emptySet()
                    }
                    PillButton(stringResource(R.string.hifz_finish), true, Modifier.weight(1f)) {
                        finishing = true
                    }
                }
            }
        }
    }
}

@Composable
private fun ReviewCard(verse: Verse, surahName: String, revealed: Boolean, fontSize: Float,
                       onSimilar: () -> Unit, onToggle: () -> Unit) {
    val shape = RoundedCornerShape(10.dp)
    val context = LocalContext.current
    if (revealed) {
        val ayahLabel = stringResource(R.string.g2_ayah_ref, surahName, verse.ayah.localizedDigits())
        // The reader's ayah-by-ayah rendering, unchanged: the whole stored
        // text plus the end-of-ayah marker.
        val similarCount by produceState(SimilarAyat.loaded()?.count(verse.surahId, verse.ayah) ?: 0,
                                         verse.surahId, verse.ayah) {
            value = withContext(Dispatchers.IO) {
                SimilarAyat.get(context)?.count(verse.surahId, verse.ayah) ?: 0
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp), horizontalAlignment = Alignment.End) {
        Column(
            Modifier
                .fillMaxWidth()
                .clip(shape)
                .background(NoorColor.bgElevated)
                .border(1.dp, NoorColor.inkPrimary.copy(alpha = 0.07f), shape)
                .clickable(onClickLabel = stringResource(R.string.hifz_tap_cover), onClick = onToggle)
                .semantics { contentDescription = ayahLabel + ". " + verse.text }
                .padding(horizontal = 12.dp, vertical = 8.dp)
        ) {
            AyahFlowText(
                // Ayah 1 drops its stored leading basmala exactly as the reader does.
                text = ayahAnnotatedText(body = remember(verse) { QuranDb.get(context).textWithoutLeadingBasmala(verse) },
                                         ayah = verse.ayah, quarter = false,
                                         sajda = false, fontSize = fontSize),
                fontSize = fontSize,
                modifier = Modifier.fillMaxWidth())
        }
        // Only on a REVEALED card: a covered one shows nothing about its ayah.
        if (similarCount > 0) {
            Text(
                stringResource(R.string.sim_row, similarCount.localizedDigits()),
                fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                color = NoorColor.accentPrimary,
                modifier = Modifier
                    .clip(RoundedCornerShape(10.dp))
                    .clickable(role = Role.Button, onClick = onSimilar)
                    .heightIn(min = 44.dp)
                    .padding(horizontal = 12.dp, vertical = 12.dp))
        }
        }
    } else {
        val hidden = stringResource(R.string.hifz_card_hidden, verse.ayah.localizedDigits())
        val tap = stringResource(R.string.hifz_tap_reveal)
        // Opaque cover: surah name + ayah number only; TalkBack hears
        // "Ayah N, hidden" and the reveal hint, never any text.
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 84.dp)
                .clip(shape)
                .background(NoorColor.bgElevated)
                .border(1.dp, NoorColor.accentGold.copy(alpha = 0.45f), shape)
                .clickable(onClickLabel = tap, onClick = onToggle)
                .padding(horizontal = 16.dp)
                .clearAndSetSemantics { contentDescription = "$hidden, $tap" }
        ) {
            Text("$surahName · ${verse.ayah.localizedDigits()}", fontSize = 16.sp,
                 fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
        }
    }
}

// MARK: - Today card

/// "Hifz review: n due" — only when something is memorized and n > 0.
@Composable
fun HifzTodayCard(onOpen: () -> Unit) {
    val context = LocalContext.current
    var ready by remember { mutableStateOf(HifzStore.geometry != null) }
    LaunchedEffect(Unit) {
        if (!ready) {
            withContext(Dispatchers.IO) { HifzStore.load(context) }
            ready = HifzStore.geometry != null
        }
    }
    val geo = HifzStore.geometry ?: return
    val state = HifzStore.state
    if (state.isEmpty) return
    val today = HifzDay.today()
    val due = remember(state, today) { state.due(today, geo).size }
    if (due == 0) return
    val shape = RoundedCornerShape(14.dp)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .padding(top = 12.dp)
            .clip(shape)
            .background(NoorColor.bgElevated)
            .border(1.dp, NoorColor.inkPrimary.copy(alpha = 0.07f), shape)
            .clickable(role = Role.Button, onClick = onOpen)
            .heightIn(min = 56.dp)
            .padding(horizontal = 14.dp, vertical = 10.dp)
            .semantics(mergeDescendants = true) {}
    ) {
        Icon(painterResource(R.drawable.ic_check), contentDescription = null, tint = NoorColor.accentPrimary,
             modifier = Modifier.size(22.dp))
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Text(stringResource(R.string.hifz_today_card, due.localizedDigits()), fontSize = 14.sp,
                 fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
            Text(stringResource(R.string.hifz_today_sub), fontSize = 12.sp, color = NoorColor.inkSecondary)
        }
        Icon(painterResource(NoorIcons.chevronForward()), contentDescription = null,
             tint = NoorColor.inkSecondary, modifier = Modifier.size(18.dp))
    }
}
