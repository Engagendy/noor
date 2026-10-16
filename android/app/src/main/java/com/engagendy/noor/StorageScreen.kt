package com.engagendy.noor

import android.content.Context
import android.text.format.Formatter
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/// What Noor keeps on disk, per category, with one-tap cleanup — the
/// Android port of iOS App/StorageView.swift, measuring the real cache
/// directories used by PageFontStore, Tafsir and HadithLibrary.
@Composable
fun StorageScreen(onBack: () -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var items by remember { mutableStateOf<List<StorageItem>?>(null) }
    // Reciters with audio on disk, largest first.
    var reciterSizes by remember { mutableStateOf<List<Pair<ReciterA, Long>>>(emptyList()) }
    // Target of the whole-Quran row; starts on the player's reciter.
    var downloadReciter by remember { mutableStateOf(NoorPlayer.reciter) }
    var reciterMenuOpen by remember { mutableStateOf(false) }
    // Re-measure as a whole-Quran download lands surahs or files are deleted.
    LaunchedEffect(QuranDownloads.revision) {
        items = withContext(Dispatchers.IO) { scanStorage(context) }
        reciterSizes = withContext(Dispatchers.IO) { scanReciters(context) }
    }

    Column(
        modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp)
    ) {
        Row(
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth().padding(vertical = 16.dp)
        ) {
            Text(stringResource(R.string.g1_storage), fontSize = 22.sp, fontWeight = FontWeight.Bold,
                 color = NoorColor.inkPrimary)
            Text(stringResource(R.string.g1_back), fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                 color = NoorColor.accentPrimary,
                 modifier = Modifier
                     .clickable(onClick = onBack)
                     .padding(horizontal = 10.dp, vertical = 6.dp))
        }

        StorageSectionLabel(stringResource(R.string.feat_qdl_section))
        Column(
            Modifier
                .fillMaxWidth()
                .background(NoorColor.bgElevated, RoundedCornerShape(14.dp))
                .padding(horizontal = 16.dp, vertical = 4.dp)
        ) {
            // Reciter chooser: any reciter can be made fully offline here.
            Box {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 48.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .clickable(role = Role.Button) { reciterMenuOpen = true }
                ) {
                    Text(stringResource(R.string.feat_qdl_reciter), fontSize = 15.sp,
                         color = NoorColor.inkPrimary, modifier = Modifier.weight(1f))
                    Text(downloadReciter.localizedName, fontSize = 14.sp,
                         color = NoorColor.accentPrimary, maxLines = 1)
                    Icon(painterResource(NoorIcons.chevronForward()), contentDescription = null,
                         tint = NoorColor.inkSecondary, modifier = Modifier.size(14.dp))
                }
                DropdownMenu(
                    expanded = reciterMenuOpen,
                    onDismissRequest = { reciterMenuOpen = false },
                    containerColor = NoorColor.bgElevated,
                ) {
                    Reciters.all.forEach { reciter ->
                        DropdownMenuItem(
                            text = { Text(reciter.localizedName, color = NoorColor.inkPrimary) },
                            onClick = { downloadReciter = reciter; reciterMenuOpen = false })
                    }
                }
            }
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            WholeQuranDownloadRow(downloadReciter)
        }

        if (reciterSizes.isNotEmpty()) {
            StorageSectionLabel(stringResource(R.string.feat_qdl_by_reciter))
            Column(
                Modifier
                    .fillMaxWidth()
                    .background(NoorColor.bgElevated, RoundedCornerShape(14.dp))
            ) {
                reciterSizes.forEachIndexed { index, (reciter, bytes) ->
                    if (index > 0) HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
                    val deleteLabel = stringResource(R.string.g1_delete) + " · " + reciter.localizedName
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(start = 16.dp, end = 10.dp, top = 2.dp, bottom = 2.dp)
                    ) {
                        Text(reciter.localizedName, fontSize = 15.sp, color = NoorColor.inkPrimary,
                             modifier = Modifier.weight(1f))
                        Text(Formatter.formatFileSize(context, bytes),
                             fontSize = 13.sp, color = NoorColor.inkSecondary)
                        Text(stringResource(R.string.g1_delete), fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                             color = Color(0xFFB3402E),
                             modifier = Modifier
                                 .heightIn(min = 48.dp)
                                 .clip(RoundedCornerShape(8.dp))
                                 .clickable(role = Role.Button) {
                                     scope.launch { QuranDownloads.delete(context, reciter) }
                                 }
                                 .semantics { contentDescription = deleteLabel }
                                 .padding(horizontal = 6.dp, vertical = 14.dp))
                    }
                }
            }
        }

        StorageSectionLabel(null)
        Column(
            Modifier
                .fillMaxWidth()
                .background(NoorColor.bgElevated, RoundedCornerShape(14.dp))
        ) {
            val list = items
            if (list == null) {
                Text(stringResource(R.string.g1_calculating), fontSize = 14.sp, color = NoorColor.inkSecondary,
                     modifier = Modifier.padding(16.dp))
            } else {
                list.forEachIndexed { index, item ->
                    if (index > 0) {
                        HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
                    }
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 12.dp)
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text(stringResource(item.title), fontSize = 15.sp, color = NoorColor.inkPrimary)
                            Text(stringResource(item.subtitle), fontSize = 12.sp, color = NoorColor.inkSecondary)
                        }
                        Text(
                            Formatter.formatFileSize(context, item.bytes),
                            fontSize = 13.sp, color = NoorColor.inkSecondary)
                        if (item.bytes > 0) {
                            Text(stringResource(R.string.g1_delete), fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                                 color = Color(0xFFB3402E),
                                 modifier = Modifier
                                     .clickable {
                                         // Heavy IO off-main: delete then rescan.
                                         scope.launch {
                                             // Dropping the recitation cache must not
                                             // leave the player holding a deleted file.
                                             if (item.stopsPlayback) {
                                                 NoorPlayer.stop()
                                                 // Never delete under a running download.
                                                 QuranDownloads.stop()
                                             }
                                             if (item.stopsAthkarPlayback) AthkarPlayer.stop()
                                             withContext(Dispatchers.IO) { item.delete() }
                                             items = withContext(Dispatchers.IO) { scanStorage(context) }
                                             reciterSizes = withContext(Dispatchers.IO) { scanReciters(context) }
                                         }
                                     }
                                     .padding(horizontal = 6.dp, vertical = 8.dp))
                        }
                    }
                }
            }
        }
        Text(
            stringResource(R.string.g1_storage_footer),
            fontSize = 12.sp, lineHeight = 18.sp, color = NoorColor.inkSecondary,
            modifier = Modifier.padding(top = 10.dp, start = 4.dp, end = 4.dp))
        Spacer(Modifier.padding(bottom = 24.dp))
    }
}

/// Section caption above a storage card; null = just spacing.
@Composable
private fun StorageSectionLabel(text: String?) {
    if (text == null) {
        Spacer(Modifier.padding(top = 12.dp))
        return
    }
    Text(text, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = NoorColor.inkSecondary,
         modifier = Modifier.padding(start = 4.dp, end = 4.dp, top = 12.dp, bottom = 6.dp))
}

/// Per-reciter recitation sizes, largest first. Disk IO — Dispatchers.IO only.
private fun scanReciters(context: Context): List<Pair<ReciterA, Long>> =
    Reciters.all
        .map { it to QuranDownloads.diskBytes(context, it) }
        .filter { it.second > 0 }
        .sortedByDescending { it.second }

data class StorageItem(
    val title: Int,       // string resource
    val subtitle: Int,    // string resource
    val bytes: Long,
    val dirs: List<File>,
    /// Sub-directories owned by another row — never measured or deleted here.
    val excluded: List<File> = emptyList(),
    /// Recitations are deleted out from under the player, so stop it first.
    val stopsPlayback: Boolean = false,
    /// Athkar recordings likewise — AthkarPlayer holds an open file handle.
    val stopsAthkarPlayback: Boolean = false,
) {
    /// Disk IO — call on Dispatchers.IO only.
    fun delete() {
        dirs.forEach { dir ->
            if (excluded.isEmpty()) {
                dir.deleteRecursively()
            } else {
                dir.listFiles()?.forEach { child ->
                    if (excluded.none { it == child }) child.deleteRecursively()
                }
            }
        }
    }
}

/// Disk IO — call on Dispatchers.IO only.
private fun scanStorage(context: Context): List<StorageItem> {
    fun size(dir: File, excluded: List<File>): Long =
        dir.walkBottomUp()
            .filter { file -> file.isFile && excluded.none { file.startsWith(it) } }
            .sumOf { it.length() }
    // Recitations live inside cacheDir (streaming cache) AND filesDir/audio
    // (user downloads) and get one row covering both (mirrors iOS
    // StorageView), so the temporary-files row must skip the cache part.
    val recitations = File(context.cacheDir, "recitations")
    val downloadedAudio = File(context.filesDir, "audio")
    val candidates = listOf(
        StorageItem(R.string.g1_storage_page_fonts, R.string.g1_storage_page_fonts_sub, 0L,
                    listOf(PageFontStore.dir(context))),
        StorageItem(R.string.misc_storage_recitations, R.string.misc_storage_recitations_sub, 0L,
                    listOf(recitations, downloadedAudio), stopsPlayback = true),
        StorageItem(R.string.g1_storage_tafsir, R.string.g1_storage_tafsir_sub, 0L,
                    listOf(File(context.filesDir, "tafsir"))),
        StorageItem(R.string.g1_storage_hadith, R.string.g1_storage_hadith_sub, 0L,
                    listOf(File(context.filesDir, "hadith"))),
        StorageItem(R.string.feat_storage_athkar_audio, R.string.feat_storage_athkar_audio_sub, 0L,
                    listOf(AthkarAudio.dir(context)), stopsAthkarPlayback = true),
        StorageItem(R.string.g1_storage_temp, R.string.g1_storage_temp_sub, 0L,
                    listOf(context.cacheDir), excluded = listOf(recitations)),
    )
    return candidates.map { item ->
        item.copy(bytes = item.dirs.sumOf {
            if (it.exists()) size(it, item.excluded) else 0L
        })
    }
}
