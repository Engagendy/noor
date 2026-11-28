package com.engagendy.noor

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/// "Similar ayat" for hifz students (iOS Modules/QuranReader/
/// SimilarAyatSheet.swift): the ayah you are on, then the ayat it is
/// commonly confused with, each drawn WHOLE by the same text the
/// ayah-by-ayah reader and the hifz review use (`ayahAnnotatedText` +
/// `AyahFlowText`, the reader's font-size setting, ayah 1's stored basmala
/// stripped by `textWithoutLeadingBasmala`, no sajda sign appended). No word
/// is highlighted or compared. The data is references only (`SimilarAyat`).
///
/// State for this sheet lives with the CALLER (a nullable target at screen
/// level); "Go to ayah" dismisses the sheet and then calls `onGoToAyah`,
/// which must also live above it.
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SimilarAyatSheet(
    surahId: Int,
    ayah: Int,
    onGoToAyah: ((surahId: Int, ayah: Int) -> Unit)?,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    val fontSize = remember {
        KhatmahPlan.prefs(context).getFloat("reader.fontSize", 26f).coerceIn(20f, 44f)
    }
    val loaded by produceState<LoadedSimilar?>(null, surahId, ayah) {
        value = withContext(Dispatchers.IO) {
            val lookup = SimilarAyat.get(context)?.lookup(surahId, ayah) ?: return@withContext null
            val db = QuranDb.get(context)
            val ids = (lookup.similar.map { it.surahId } + lookup.span.surahId).toSet()
            LoadedSimilar(
                lookup = lookup,
                surahs = db.surahs().associateBy { it.id },
                verses = ids.associateWith { db.verses(it) })
        }
    }
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = NoorColor.bgPrimary,
    ) {
        // A ModalBottomSheet is its own window: re-apply the app's in-process
        // language (see AyahActionsSheet).
        NoorLocaleProvider {
            Column(
                verticalArrangement = Arrangement.spacedBy(14.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp)
                    .padding(bottom = 32.dp)
            ) {
                Text(
                    stringResource(R.string.sim_title),
                    fontSize = 20.sp, fontWeight = FontWeight.Bold,
                    color = NoorColor.inkPrimary,
                    modifier = Modifier.fillMaxWidth().semantics { heading() },
                    textAlign = TextAlign.Center)
                val data = loaded
                if (data != null) {
                    SectionLabel(stringResource(R.string.sim_this))
                    SimilarCard(data.lookup.span, data, fontSize, current = true,
                                onGoToAyah = null, onDismiss = onDismiss)
                    SectionLabel(stringResource(R.string.sim_often))
                    data.lookup.similar.forEach { block ->
                        SimilarCard(block, data, fontSize, current = false,
                                    onGoToAyah = onGoToAyah, onDismiss = onDismiss)
                    }
                }
                Column(Modifier.padding(top = 6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(stringResource(R.string.sim_footer), fontSize = 12.5.sp,
                         color = NoorColor.inkSecondary)
                    Text(stringResource(R.string.sim_credit), fontSize = 12.5.sp,
                         color = NoorColor.inkSecondary)
                }
            }
        }
    }
}

private class LoadedSimilar(
    val lookup: SimilarAyat.Lookup,
    val surahs: Map<Int, Surah>,
    val verses: Map<Int, List<Verse>>,
)

@Composable
private fun SectionLabel(text: String) {
    Text(text, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = NoorColor.inkSecondary,
         modifier = Modifier.fillMaxWidth().semantics { heading() })
}

@Composable
private fun SimilarCard(
    block: SimilarAyat.Block,
    data: LoadedSimilar,
    fontSize: Float,
    current: Boolean,
    onGoToAyah: ((Int, Int) -> Unit)?,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    val db = remember { QuranDb.get(context) }
    val shape = RoundedCornerShape(14.dp)
    val surah = data.surahs[block.surahId]
    val name = surah?.displayName() ?: block.surahId.localizedDigits()
    val range = if (block.isSingle) block.from.localizedDigits()
                else "${block.from.localizedDigits()}–${block.to.localizedDigits()}"
    val ref = "$name · ${block.surahId.localizedDigits()}:$range"
    val verses = (data.verses[block.surahId] ?: emptyList()).filter { it.ayah in block.from..block.to }
    val nextAyah = if (block.ctx && !current) surah?.let { block.nextAyah(it.ayahCount) } else null
    val nextVerse = nextAyah?.let { n -> data.verses[block.surahId]?.firstOrNull { it.ayah == n } }
    Column(
        verticalArrangement = Arrangement.spacedBy(10.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(NoorColor.bgElevated)
            .border(1.dp,
                    if (current) NoorColor.accentGold.copy(alpha = 0.5f)
                    else NoorColor.inkPrimary.copy(alpha = 0.07f), shape)
            .padding(14.dp)
    ) {
        Text(ref, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary,
             modifier = Modifier.clearAndSetSemantics {})
        // One TalkBack element: where it is, then the whole ayat.
        Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {
            contentDescription = ref + ". " + verses.joinToString(" ") { it.text }
        }) {
            verses.forEach { verse -> WholeAyah(verse, db, fontSize) }
        }
        if (nextVerse != null) {
            val label = stringResource(R.string.sim_next_ctx)
            Column(
                verticalArrangement = Arrangement.spacedBy(6.dp),
                modifier = Modifier.fillMaxWidth().alpha(0.55f)
                    .semantics(mergeDescendants = true) {
                        contentDescription = label + ". " + nextVerse.text
                    }
            ) {
                Text(label, fontSize = 13.sp, color = NoorColor.inkSecondary)
                WholeAyah(nextVerse, db, fontSize)
            }
        }
        if (onGoToAyah != null) {
            val go = stringResource(R.string.sim_go)
            val goShape = RoundedCornerShape(12.dp)
            Box(
                contentAlignment = Alignment.Center,
                // Clip BEFORE clickable so the ripple stays in the shape.
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 44.dp)
                    .clip(goShape)
                    .background(NoorColor.accentPrimary.copy(alpha = 0.12f))
                    .clickable(role = Role.Button) {
                        onDismiss()
                        onGoToAyah(block.surahId, block.from)
                    }
                    .semantics { contentDescription = "$go, $ref" }
            ) {
                Text(go, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                     color = NoorColor.accentPrimary,
                     modifier = Modifier.padding(vertical = 12.dp))
            }
        }
    }
}

/// The reader's ayah-by-ayah rendering of one whole ayah, unchanged.
@Composable
private fun WholeAyah(verse: Verse, db: QuranDb, fontSize: Float) {
    AyahFlowText(
        text = ayahAnnotatedText(
            body = remember(verse) { db.textWithoutLeadingBasmala(verse) },
            ayah = verse.ayah, quarter = false, sajda = false, fontSize = fontSize),
        fontSize = fontSize,
        modifier = Modifier.fillMaxWidth())
}
