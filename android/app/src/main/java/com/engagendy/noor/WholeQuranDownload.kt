package com.engagendy.noor

import android.content.Context
import android.net.ConnectivityManager
import android.text.format.Formatter
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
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
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.io.File
import kotlin.math.roundToLong
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/// "Download all surahs" for one reciter — 1:1 with the iOS
/// QuranAudio `QuranDownloadManager`. Makes a recitation fully offline in
/// one tap (above all the Warsh reader, whose files live on one host).
///
/// Built on the same primitives as `SurahDownloader` (the player's ayah
/// cache and `NoorPlayer.download`), walking surahs 1…114 in order. No
/// bookkeeping beyond what is on disk: a surah whose files are all downloaded is
/// skipped, so tapping again after a stop, a failure or process death simply
/// continues from the first gap.
///
/// The job lives in this object's own process-wide scope, so it keeps going
/// while the user moves around the app. One reciter at a time.
object QuranDownloads {

    enum class Phase { IDLE, RUNNING, FINISHED, FAILED }

    const val SURAH_COUNT = 114
    /// Typical length of a complete murattal, for the size estimate only.
    private const val TYPICAL_TOTAL_SECONDS = 6.5 * 3600

    var phase by mutableStateOf(Phase.IDLE)
        private set
    /// The reciter the current (or last) job belongs to.
    var reciterId by mutableStateOf<String?>(null)
        private set
    /// Surah being worked on (RUNNING) or the one that failed (FAILED).
    var surah by mutableIntStateOf(0)
        private set
    /// Bytes of this reciter's audio on disk, kept current while running.
    var downloadedBytes by mutableLongStateOf(0L)
        private set
    /// Stop was tapped; the files already in flight are finishing.
    var stopping by mutableStateOf(false)
        private set
    /// Bumped whenever files land or are deleted, so views re-read the disk.
    var revision by mutableIntStateOf(0)
        private set

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var job: Job? = null
    @Volatile private var stopRequested = false

    val running: Boolean get() = phase == Phase.RUNNING

    fun runningFor(reciter: ReciterA) = running && reciterId == reciter.id

    /// Bitrate in kbps from the EveryAyah folder name ("…_128kbps").
    fun bitrate(folder: String): Int? =
        Regex("(\\d+)kbps", RegexOption.IGNORE_CASE).find(folder)
            ?.groupValues?.get(1)?.toIntOrNull()

    /// Approximate size of the whole Quran: bitrate × ~6.5 hours, rounded to
    /// 10 MB. An estimate only — real totals vary with the reciter's pace.
    fun estimatedBytes(reciter: ReciterA): Long {
        val kbps = bitrate(reciter.folder) ?: 64
        val bytes = kbps * 1000.0 / 8 * TYPICAL_TOTAL_SECONDS
        return (bytes / 10_000_000).roundToLong() * 10_000_000
    }

    /// The reciter's permanent download directory (filesDir) and its
    /// streaming-cache directory (cacheDir) — same flattening as
    /// NoorPlayer.downloadedFile / cacheFile.
    private fun dirs(context: Context, reciter: ReciterA) = listOf(
        NoorPlayer.downloadedDir(context, reciter.folder),
        File(context.cacheDir, "recitations/${reciter.folder.replace('/', '_')}"),
    )

    /// Everything of this reciter on the device, downloaded + cached.
    /// Disk IO — call on Dispatchers.IO only.
    fun diskBytes(context: Context, reciter: ReciterA): Long =
        dirs(context, reciter).filter { it.exists() }.sumOf { dir ->
            dir.walkBottomUp().filter { it.isFile }.sumOf { it.length() }
        }

    /// Ayahs of the surah not yet in permanent storage (a cached-only copy
    /// may be purged, so it does not count). Disk IO — Dispatchers.IO only.
    private fun missingAyahs(reciter: ReciterA, surah: Int): List<Int> =
        (1..AudioSources.ayahCounts[surah - 1]).filter {
            NoorPlayer.downloadedFile(reciter.folder, surah, it).length() <= 1024
        }

    /// Surahs fully downloaded (one stat per ayah). Disk IO — Dispatchers.IO only.
    fun downloadedSurahCount(context: Context, reciter: ReciterA): Int {
        if (!dirs(context, reciter).first().exists()) return 0
        return (1..SURAH_COUNT).count { missingAyahs(reciter, it).isEmpty() }
    }

    /// The active network is metered (mobile data or a hotspot).
    fun onMobileData(context: Context): Boolean =
        context.getSystemService(ConnectivityManager::class.java)?.isActiveNetworkMetered == true

    /// Starts (or resumes) the whole-Quran download. No-op while any job runs.
    fun start(context: Context, reciter: ReciterA) {
        if (job != null) return
        val app = context.applicationContext
        reciterId = reciter.id
        stopRequested = false
        stopping = false
        surah = 1
        phase = Phase.RUNNING
        job = scope.launch { run(app, reciter) }
    }

    /// Stops after the files currently in flight finish.
    fun stop() {
        if (job == null) return
        stopRequested = true
        stopping = true
    }

    /// Removes the reciter's files, stopping its download first.
    suspend fun delete(context: Context, reciter: ReciterA) {
        if (reciterId == reciter.id) {
            job?.let { stop(); it.join() }
            phase = Phase.IDLE
            downloadedBytes = 0L
        }
        // The player may be holding one of these files.
        if (NoorPlayer.reciter.id == reciter.id) NoorPlayer.stop()
        withContext(Dispatchers.IO) { dirs(context, reciter).forEach { it.deleteRecursively() } }
        revision++
    }

    private suspend fun run(context: Context, reciter: ReciterA) {
        downloadedBytes = withContext(Dispatchers.IO) { diskBytes(context, reciter) }
        var failedSurah = 0
        surahs@ for (number in 1..SURAH_COUNT) {
            if (stopRequested) break
            val missing = withContext(Dispatchers.IO) { missingAyahs(reciter, number) }
            if (missing.isEmpty()) continue
            surah = number
            // Three files at a time, like SurahDownloader; Stop is honoured
            // between batches, i.e. once the files in flight have landed.
            for (batch in missing.chunked(3)) {
                if (stopRequested) break@surahs
                val sizes = withContext(Dispatchers.IO) {
                    coroutineScope {
                        batch.map { ayah -> async { fetch(reciter, number, ayah) } }.awaitAll()
                    }
                }
                downloadedBytes += sizes.filterNotNull().sum()
                if (sizes.any { it == null }) {
                    failedSurah = number
                    break@surahs
                }
            }
            revision++
        }
        phase = when {
            failedSurah != 0 -> { surah = failedSurah; Phase.FAILED }
            stopRequested -> Phase.IDLE
            else -> Phase.FINISHED
        }
        job = null
        stopRequested = false
        stopping = false
        revision++
    }

    /// One ayah into permanent storage, retried twice with a pause (a brief
    /// drop fails a request without the host being down). Returns the bytes
    /// added across both dirs (0 when it was already there or a cached copy
    /// was merely moved), null when no host delivered it.
    private suspend fun fetch(reciter: ReciterA, surah: Int, ayah: Int): Long? {
        val downloaded = NoorPlayer.downloadedFile(reciter.folder, surah, ayah)
        val cached = NoorPlayer.cacheFile(reciter.folder, surah, ayah)
        val before = downloaded.length() + cached.length()
        repeat(3) { attempt ->
            if (attempt > 0) delay(3_000L * attempt)
            if (NoorPlayer.download(reciter.folder, surah, ayah, persistent = true)) {
                return (downloaded.length() + cached.length() - before).coerceAtLeast(0L)
            }
        }
        return null
    }
}

/// The "Download all surahs" row for one reciter: estimate, confirmation
/// dialog, live progress with Stop, and resume. Used by the reciter picker
/// and the Storage screen (iOS `WholeQuranDownloadRow`).
@Composable
fun WholeQuranDownloadRow(reciter: ReciterA, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    var confirming by remember { mutableStateOf(false) }
    val total = QuranDownloads.SURAH_COUNT
    val revision = QuranDownloads.revision
    // Surahs already fully on disk — one stat per ayah, off-main.
    val onDisk by produceState<Int?>(null, reciter.id, revision) {
        value = withContext(Dispatchers.IO) {
            QuranDownloads.downloadedSurahCount(context, reciter)
        }
    }
    val isMine = QuranDownloads.reciterId == reciter.id
    val runningMine = QuranDownloads.runningFor(reciter)
    val busyElsewhere = QuranDownloads.running && !isMine
    val complete = !runningMine && onDisk == total
    val estimate = Formatter.formatShortFileSize(context, QuranDownloads.estimatedBytes(reciter))
    val estimateLine = stringResource(R.string.feat_qdl_estimate, estimate)

    val title = stringResource(if (complete) R.string.feat_qdl_complete else R.string.feat_qdl_title)
    val subtitle = when {
        runningMine && QuranDownloads.stopping -> stringResource(R.string.feat_qdl_stopping)
        runningMine -> stringResource(
            R.string.feat_qdl_progress,
            QuranDownloads.surah.localizedDigits(), total.localizedDigits()) + " · " +
            stringResource(R.string.feat_qdl_downloaded_size,
                Formatter.formatShortFileSize(context, QuranDownloads.downloadedBytes))
        busyElsewhere -> stringResource(
            R.string.feat_qdl_busy,
            Reciters.all.firstOrNull { it.id == QuranDownloads.reciterId }?.localizedName.orEmpty())
        complete -> stringResource(R.string.feat_qdl_offline)
        isMine && QuranDownloads.phase == QuranDownloads.Phase.FAILED ->
            stringResource(R.string.feat_qdl_failed, QuranDownloads.surah.localizedDigits())
        (onDisk ?: 0) > 0 -> stringResource(
            R.string.feat_qdl_on_device,
            (onDisk ?: 0).localizedDigits(), total.localizedDigits()) + " · " + estimateLine
        else -> estimateLine
    }
    val enabled = !runningMine && !busyElsewhere && !complete

    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        modifier = modifier.fillMaxWidth()
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier
                .weight(1f)
                .heightIn(min = 48.dp)
                .clip(RoundedCornerShape(10.dp))
                .clickable(enabled = enabled, role = Role.Button) { confirming = true }
                .semantics(mergeDescendants = true) {}
                .padding(vertical = 8.dp)
        ) {
            Icon(
                painterResource(if (complete) R.drawable.ic_check else R.drawable.ic_headphones),
                contentDescription = null,
                tint = if (busyElsewhere) NoorColor.inkSecondary else NoorColor.accentPrimary,
                modifier = Modifier.size(20.dp))
            Column(Modifier.weight(1f)) {
                Text(title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                     color = NoorColor.inkPrimary)
                Text(subtitle, fontSize = 12.sp, lineHeight = 16.sp, color = NoorColor.inkSecondary)
                if (runningMine) {
                    LinearProgressIndicator(
                        progress = { (QuranDownloads.surah - 1).coerceAtLeast(0) / total.toFloat() },
                        color = NoorColor.accentPrimary,
                        trackColor = NoorColor.accentPrimary.copy(alpha = 0.15f),
                        modifier = Modifier.fillMaxWidth().padding(top = 6.dp))
                }
            }
        }
        if (runningMine) {
            val stopLabel = stringResource(R.string.feat_qdl_stop)
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(48.dp)
                    .clip(CircleShape)
                    .clickable(enabled = !QuranDownloads.stopping, role = Role.Button) {
                        QuranDownloads.stop()
                    }
                    .semantics { contentDescription = stopLabel }
            ) {
                Icon(
                    painterResource(R.drawable.ic_close),
                    contentDescription = null,
                    tint = if (QuranDownloads.stopping) NoorColor.inkSecondary else NoorColor.accentPrimary,
                    modifier = Modifier.size(18.dp))
            }
        }
    }

    if (confirming) {
        val mobile = remember { QuranDownloads.onMobileData(context) }
        val message = stringResource(
            R.string.feat_qdl_confirm_message,
            total.localizedDigits(), reciter.localizedName, estimate) +
            if (mobile) "\n\n" + stringResource(R.string.feat_qdl_mobile_data) else ""
        AlertDialog(
            onDismissRequest = { confirming = false },
            containerColor = NoorColor.bgElevated,
            title = {
                Text(stringResource(R.string.feat_qdl_confirm_title),
                     color = NoorColor.inkPrimary, fontWeight = FontWeight.SemiBold)
            },
            text = { Text(message, color = NoorColor.inkSecondary, fontSize = 14.sp) },
            confirmButton = {
                TextButton(onClick = {
                    confirming = false
                    QuranDownloads.start(context, reciter)
                }) {
                    Text(stringResource(R.string.g1_download), color = NoorColor.accentPrimary,
                         fontWeight = FontWeight.SemiBold)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirming = false }) {
                    Text(stringResource(R.string.g2_cancel), color = NoorColor.accentPrimary)
                }
            },
        )
    }
}
