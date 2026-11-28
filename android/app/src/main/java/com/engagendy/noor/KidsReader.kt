package com.engagendy.noor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/// Base Quran text size the kids reader scales from (the grown-up reader's
/// default), so a band's ×1.35 / ×1.2 / ×1.0 is comparable across platforms.
private const val KIDS_BASE_FONT = 26f

/// The kids reader: the same verified text and the same rendering as the
/// grown-up reader, with everything sharp removed. No share, no video, no
/// bookmark, no tafsir, no copy — the ayah actions sheet is simply never
/// constructed. No page numbers, no juz labels, no go-to-page. The one
/// long-press is the PARENT's: it opens the add-note sheet, behind the PIN
/// (once per ten minutes) when one is set.
///
/// Playback runs through NoorPlayer: younger bands repeat every ayah
/// (`KidsMode.repeatCount`) via the memorize loop, and the surah STOPS at
/// its end instead of rolling into the next one, which is where the star
/// is awarded (one per completed play, three maximum).
@Composable
fun KidsReader(
    surah: Surah,
    age: Int,
    autoPlay: Boolean,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val db = remember { QuranDb.get(context) }
    val scale = KidsMode.textScale(age)
    val fontSize = KIDS_BASE_FONT * scale
    // Listen mode (the child's own choice, from the shell's sound sheet)
    // drops the repeats entirely; memorise keeps the age band's count.
    val repeat = KidsMode.repeatCount(age, KidsStore.listenMode, KidsStore.repeats)
    val child = KidsStore.activeProfile
    // Ayah-by-ayah is forced below 10; the oldest band reads flowing by
    // default and may switch, remembered per child ("readerLayout").
    val flowLayout = KidsMode.readerLayout(age, child?.readerLayout) == KidsMode.LAYOUT_FLOW
    var celebrate by remember(surah.id) { mutableStateOf(false) }
    // Parent note from a long-press: the ayah waiting on the PIN, and the
    // ayah whose note sheet is open (0 = none). Screen-level, so the
    // dialogs outlive the gesture that opened them.
    var pinForAyah by remember(surah.id) { mutableStateOf(0) }
    var noteAyah by remember(surah.id) { mutableStateOf(0) }
    val haptic = androidx.compose.ui.platform.LocalHapticFeedback.current
    // Only when the parent chose to show notes; otherwise nothing at all.
    val dotAyat = KidsRecords.dotAyat(child, surah.id)
    val parentNoteLabel = stringResource(R.string.kids_parent_note)
    val addNoteLabel = stringResource(R.string.kids_note_add)
    fun requestNote(ayah: Int) {
        haptic.performHapticFeedback(androidx.compose.ui.hapticfeedback.HapticFeedbackType.LongPress)
        if (KidsStore.parentUnlocked()) noteAyah = ayah else pinForAyah = ayah
    }
    if (pinForAyah > 0) {
        PinVerifyDialog(
            title = stringResource(R.string.kids_pin_enter),
            footer = null,
            onPass = {
                KidsStore.markParentUnlocked()
                noteAyah = pinForAyah
            },
            onDismiss = { pinForAyah = 0 })
    }
    if (noteAyah > 0 && child != null) {
        val ayah = noteAyah
        KidsNoteDialog(
            ayah = ayah,
            onSave = { category, text ->
                KidsStore.addNote(context, child.id, surah.id, ayah, category, text)
            },
            onDismiss = { noteAyah = 0 })
    }

    val verses by produceState(emptyList<Verse>(), surah.id) {
        value = withContext(Dispatchers.IO) { db.verses(surah.id) }
    }
    // Sajdah marks + the basmala line, straight from the verified DB.
    val sajdaKeys by produceState(emptySet<Int>()) {
        value = withContext(Dispatchers.IO) { db.sajdaKeys() }
    }
    val basmala by produceState<String?>(null) {
        value = withContext(Dispatchers.IO) { db.basmala() }
    }

    fun startPlayback() {
        NoorPlayer.playForKids(surah.id, surah.ayahCount, surah.nameArabic, repeat)
    }

    // A completed play earns a star. The callback is owned by this screen;
    // only OUR callback is cleared on dispose, so a configuration change
    // (the language switch, a rotation) hands over cleanly instead of
    // clobbering the screen that composed next. Stopping the recitation is
    // deliberately NOT done here — the shell stops it when the child
    // actually leaves the reader, so a recreate does not cut the ayah off.
    DisposableEffect(surah.id) {
        val callback: (Int) -> Unit = { finished ->
            if (finished == surah.id) {
                KidsStore.recordCompletion(context, surah.id)
                celebrate = true
            }
        }
        NoorPlayer.onSurahFinished = callback
        onDispose {
            if (NoorPlayer.onSurahFinished === callback) NoorPlayer.onSurahFinished = null
        }
    }
    // Autoplay only when nothing of this surah is already playing, so a
    // recreate mid-recitation resumes the view without restarting the audio.
    LaunchedEffect(surah.id) {
        if (autoPlay && NoorPlayer.currentSurah != surah.id) startPlayback()
    }

    val playingHere = NoorPlayer.currentSurah == surah.id
    val recitingAyah = if (playingHere) NoorPlayer.currentAyah else 0

    Column(modifier.fillMaxSize().background(NoorColor.bgPrimary)) {
        // Header: back, surah name, stars earned so far. Nothing else.
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .fillMaxWidth()
                .statusBarsPadding()
                .padding(horizontal = 12.dp, vertical = 8.dp)
        ) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(48.dp)
                    .clip(CircleShape)
                    .clickable(onClick = onBack)
            ) {
                Icon(
                    painterResource(NoorIcons.back()),
                    contentDescription = stringResource(R.string.g2_back),
                    tint = NoorColor.accentPrimary,
                    modifier = Modifier.size(22.dp))
            }
            Text(
                surah.nameArabic,
                fontFamily = HafsFont,
                fontSize = 24.sp,
                color = NoorColor.inkPrimary,
                textAlign = TextAlign.Center,
                style = arabicText(TextAlign.Center),
                modifier = Modifier.weight(1f))
            StarRow(KidsStore.stars(surah.id), size = 18.dp)
        }
        if (KidsMode.allowsFlowLayout(age)) {
            // Only the 10–12 band gets a layout choice; the younger bands
            // stay ayah-by-ayah whatever they tap.
            Row(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp)
            ) {
                LayoutChip(
                    label = stringResource(R.string.kids_layout_flow),
                    selected = flowLayout,
                    modifier = Modifier.weight(1f)) {
                    KidsStore.setReaderLayout(context, KidsMode.LAYOUT_FLOW)
                }
                LayoutChip(
                    label = stringResource(R.string.kids_layout_ayah),
                    selected = !flowLayout,
                    modifier = Modifier.weight(1f)) {
                    KidsStore.setReaderLayout(context, KidsMode.LAYOUT_AYAH)
                }
            }
        }

        val listState = rememberLazyListState()
        val hasBasmala = surah.id != 1 && surah.id != 9
        // Flow layout: the surah in paragraphs of at most FLOW_CHUNK ayat.
        // Each paragraph is one accessibility element whose custom actions
        // are its ayat's note actions, so the 32-action limit (see the
        // grown-up flow reader in QuranScreen) is never reached and EVERY
        // ayah stays reachable from TalkBack.
        val chunks = remember(verses) { verses.chunked(FLOW_CHUNK) }
        val flowLayouts = remember(surah.id, flowLayout) {
            androidx.compose.runtime.mutableStateMapOf<Int, androidx.compose.ui.text.TextLayoutResult>()
        }
        // Follow the recitation: ayah mode scrolls to the ayah's block,
        // flow mode to the line the ayah starts on.
        LaunchedEffect(surah.id, flowLayout, verses) {
            androidx.compose.runtime.snapshotFlow {
                if (NoorPlayer.currentSurah == surah.id) NoorPlayer.currentAyah else 0
            }.collect { ayah ->
                if (ayah <= 0 || verses.isEmpty()) return@collect
                val index = verses.indexOfFirst { it.ayah == ayah }
                if (index < 0) return@collect
                val base = if (hasBasmala) 1 else 0
                if (!flowLayout) {
                    listState.animateScrollToItem(base + index)
                    return@collect
                }
                val chunk = index / FLOW_CHUNK
                val layout = flowLayouts[chunk] ?: return@collect
                val start = layout.layoutInput.text
                    .getStringAnnotations("ayah", 0, layout.layoutInput.text.length)
                    .firstOrNull { it.item == ayah.toString() }?.start ?: return@collect
                val top = layout.getLineTop(layout.getLineForOffset(start)).toInt()
                listState.animateScrollToItem(base + chunk, (top - 40).coerceAtLeast(0))
            }
        }

        // The Quran text area is an RTL block whatever the UI language.
        ArabicDirection {
            LazyColumn(
                state = listState,
                modifier = Modifier.weight(1f).fillMaxWidth().padding(horizontal = 18.dp)
            ) {
                if (hasBasmala) {
                    item("basmala") {
                        Text(
                            basmala ?: "",
                            fontFamily = QuranFont,
                            fontSize = (fontSize * 0.85f).sp,
                            textAlign = TextAlign.Center,
                            style = arabicText(TextAlign.Center),
                            color = NoorColor.inkPrimary,
                            modifier = Modifier.fillMaxWidth().padding(vertical = 14.dp))
                    }
                }
                if (flowLayout) {
                    chunks.forEachIndexed { chunkIndex, chunk ->
                        item("flow-$chunkIndex") {
                            KidsFlowParagraph(
                                flow = buildSurahFlow(
                                    context, db, surah.id, chunk,
                                    // Same flow builder as the grown-up reader,
                                    // with the juz headers and hizb marks left
                                    // out (no divisions in kids mode) — the
                                    // text itself is untouched.
                                    juzAt = emptyMap(), quarterKeys = emptySet(),
                                    sajdaKeys = sajdaKeys, fontSize = fontSize,
                                    highlightAyah = recitingAyah,
                                    notedAyat = dotAyat),
                                chunk = chunk,
                                notedAyat = dotAyat,
                                fontSize = fontSize,
                                last = chunkIndex == chunks.lastIndex,
                                onLayout = { flowLayouts[chunkIndex] = it },
                                onNote = ::requestNote)
                        }
                    }
                } else {
                    items(verses, key = { it.ayah }) { verse ->
                        val noted = verse.ayah in dotAyat
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .padding(vertical = 4.dp)
                                .clip(RoundedCornerShape(14.dp))
                                .background(
                                    if (verse.ayah == recitingAyah) NoorColor.stateReciting
                                    else NoorColor.bgPrimary.copy(alpha = 0f),
                                    RoundedCornerShape(14.dp))
                                // No tap target: only the parent's long-press
                                // (with a matching TalkBack action).
                                .pointerInput(verse.ayah) {
                                    detectTapGestures(onLongPress = { requestNote(verse.ayah) })
                                }
                                .semantics {
                                    onLongClick(addNoteLabel) { requestNote(verse.ayah); true }
                                }
                        ) {
                            Text(
                                kidsAyahText(db, verse, sajdaKeys, fontSize),
                                fontFamily = QuranFont,
                                fontSize = fontSize.sp,
                                lineHeight = (fontSize * 2.2f).sp,
                                color = NoorColor.inkPrimary,
                                style = arabicText(),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 12.dp, vertical = 10.dp))
                            if (noted) {
                                // Discreet: a small accent dot at the ayah's start.
                                Box(
                                    Modifier
                                        .align(Alignment.TopStart)
                                        .padding(4.dp)
                                        .size(8.dp)
                                        .background(NoorColor.accentPrimary, CircleShape)
                                        .semantics { contentDescription = parentNoteLabel })
                            }
                        }
                    }
                }
                item("tail") { Box(Modifier.padding(bottom = 20.dp)) }
            }
        }

        // Transport: one big play/pause, and the repeat indicator.
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp),
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(vertical = 12.dp)
        ) {
            if (celebrate) {
                Text(
                    stringResource(R.string.kids_well_done),
                    fontSize = 16.sp,
                    fontWeight = FontWeight.Bold,
                    color = NoorColor.accentGold)
            } else if (repeat > 1 && playingHere) {
                Text(
                    stringResource(
                        R.string.kids_repeat,
                        (NoorPlayer.memorizeDone + 1).coerceAtMost(repeat).localizedDigits(),
                        repeat.localizedDigits()),
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = NoorColor.accentPrimary)
            }
            val playing = playingHere && NoorPlayer.isPlaying
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(72.dp)
                    .clip(CircleShape)
                    .background(NoorColor.accentPrimary, CircleShape)
                    .clickable {
                        celebrate = false
                        if (playingHere) NoorPlayer.toggle() else startPlayback()
                    }
            ) {
                Icon(
                    painterResource(
                        if (playing) R.drawable.ic_pause_fill else R.drawable.ic_play_fill),
                    contentDescription = stringResource(
                        if (playing) R.string.kids_pause else R.string.kids_listen),
                    tint = NoorColor.bgPrimary,
                    modifier = Modifier.size(30.dp))
            }
        }
    }
}

/// Ayat per flowing paragraph — one under Compose's 32 custom actions.
private const val FLOW_CHUNK = 31

/// One flowing paragraph of the 10–12 kids reader: a single justified
/// text, with the PARENT's long-press resolved to the ayah under the
/// finger (`getOffsetForPosition` → the builder's "ayah" annotation, the
/// technique the grown-up flow reader uses), and every ayah's add-note
/// action exposed to TalkBack as a custom action (≤ 31 per paragraph).
@Composable
private fun KidsFlowParagraph(
    flow: androidx.compose.ui.text.AnnotatedString,
    chunk: List<Verse>,
    notedAyat: Set<Int>,
    fontSize: Float,
    last: Boolean,
    onLayout: (androidx.compose.ui.text.TextLayoutResult) -> Unit,
    onNote: (Int) -> Unit,
) {
    var layout by remember { mutableStateOf<androidx.compose.ui.text.TextLayoutResult?>(null) }
    val addLabel = stringResource(R.string.kids_note_add_ayah_n)
    val notedLabel = stringResource(R.string.kids_note_add_ayah_noted_n)
    Text(
        flow,
        fontFamily = QuranFont,
        fontSize = fontSize.sp,
        lineHeight = (fontSize * 2.2f).sp,
        color = NoorColor.inkPrimary,
        textAlign = TextAlign.Justify,
        style = arabicText(TextAlign.Justify),
        onTextLayout = { layout = it; onLayout(it) },
        modifier = Modifier
            .fillMaxWidth()
            .padding(bottom = if (last) 30.dp else 6.dp)
            .semantics {
                customActions = chunk.take(FLOW_CHUNK).map { verse ->
                    val label = if (verse.ayah in notedAyat) notedLabel else addLabel
                    CustomAccessibilityAction(label.format(verse.ayah.localizedDigits())) {
                        onNote(verse.ayah); true
                    }
                }
            }
            .pointerInput(flow) {
                // No tap target: only the parent's long-press.
                detectTapGestures(onLongPress = { position ->
                    val result = layout ?: return@detectTapGestures
                    val offset = result.getOffsetForPosition(position)
                    flow.getStringAnnotations("ayah", offset, offset)
                        .firstOrNull()?.item?.toIntOrNull()?.let(onNote)
                })
            })
}

@Composable
private fun LayoutChip(
    label: String,
    selected: Boolean,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val shape = RoundedCornerShape(12.dp)
    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            .clip(shape)
            .background(if (selected) NoorColor.accentPrimary else NoorColor.bgElevated, shape)
            .clickable(onClick = onClick)
            .semantics { this.selected = selected }
            .heightIn(min = 48.dp)
            .padding(vertical = 12.dp)
    ) {
        Text(
            label,
            fontSize = 15.sp,
            fontWeight = FontWeight.SemiBold,
            color = if (selected) NoorColor.bgPrimary else NoorColor.inkPrimary)
    }
}

/// One ayah exactly as the kids reader shows it: the verified DB text
/// (leading basmala stripped), the sajdah mark, and the gold ayah number —
/// shared with the parent's surah review so both read the same.
internal fun kidsAyahText(db: QuranDb, verse: Verse, sajdaKeys: Set<Int>, fontSize: Float) =
    buildAnnotatedString {
        append(db.textWithoutLeadingBasmala(verse))
        // No synthetic sajdah sign: the Tanzil text of every sajdah ayah already
        // ends with ۩ (U+06E9), so appending one doubled it (iOS appends nothing).
        withStyle(SpanStyle(color = NoorColor.accentGold, fontSize = (fontSize * 0.62f).sp)) {
            append("  ⁧﴿${verse.ayah.arabicIndic()}﴾⁩")
        }
    }
