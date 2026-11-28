package com.engagendy.noor

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Date

/// Settings > Backup & restore — the Android twin of iOS
/// App/BackupRestoreView.swift. Export and import use the Storage Access
/// Framework (no storage permission). Both launchers are registered HERE, in
/// the screen that stays composed while the system picker is on top (the
/// launcher helper itself always calls the latest result handler).
/// Parsing happens off the main thread; nothing is written until the user
/// presses Merge or Replace.
private sealed interface BackupPhase {
    data object Idle : BackupPhase
    data object Reading : BackupPhase
    class Summary(val file: BackupFile) : BackupPhase
    class Failed(val message: Int) : BackupPhase
    data object Restored : BackupPhase
}

@Composable
fun BackupScreen(onBack: () -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var phase by remember { mutableStateOf<BackupPhase>(BackupPhase.Idle) }
    var exported by remember { mutableStateOf(false) }
    var confirmReplace by remember { mutableStateOf(false) }
    // The encoded file waiting for the user to pick where it goes.
    var pendingExport by remember { mutableStateOf<String?>(null) }

    val exportLauncher = rememberLauncherForActivityResult(
        // Not application/json: some providers would append ".json" to the name.
        ActivityResultContracts.CreateDocument("application/octet-stream")
    ) { uri: Uri? ->
        val text = pendingExport
        pendingExport = null
        if (uri != null && text != null) {
            scope.launch {
                val ok = withContext(Dispatchers.IO) {
                    runCatching {
                        context.contentResolver.openOutputStream(uri, "wt")!!.use {
                            it.write(text.toByteArray(Charsets.UTF_8))
                        }
                    }.isSuccess
                }
                exported = ok
                if (ok) phase = BackupPhase.Idle
                else phase = BackupPhase.Failed(R.string.backup_err_open)
            }
        }
    }

    val importLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocument()
    ) { uri: Uri? ->
        if (uri != null) {
            exported = false
            phase = BackupPhase.Reading
            scope.launch {
                phase = withContext(Dispatchers.IO) {
                    try {
                        val bytes = context.contentResolver.openInputStream(uri)!!.use { BackupFile.readBytes(it) }
                        val counts = QuranDb.get(context).surahs().map { it.ayahCount }
                        BackupPhase.Summary(BackupFile.decode(bytes, counts))
                    } catch (e: BackupException) {
                        BackupPhase.Failed(messageFor(e))
                    } catch (_: Exception) {
                        BackupPhase.Failed(R.string.backup_err_open)
                    }
                }
            }
        }
    }

    androidx.activity.compose.BackHandler(enabled = true, onBack = onBack)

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
            Text(stringResource(R.string.backup_title), fontSize = 22.sp, fontWeight = FontWeight.Bold,
                 color = NoorColor.inkPrimary, modifier = Modifier.weight(1f))
            Text(stringResource(R.string.g1_back), fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                 color = NoorColor.accentPrimary,
                 modifier = Modifier
                     .clip(RoundedCornerShape(10.dp))
                     .clickable(role = Role.Button, onClick = onBack)
                     .heightIn(min = 44.dp)
                     .padding(horizontal = 10.dp, vertical = 10.dp))
        }

        Card {
            for (id in listOf(R.string.backup_intro, R.string.backup_included,
                              R.string.backup_hifz_included, R.string.backup_excluded, R.string.backup_privacy)) {
                Text(stringResource(id), fontSize = 13.sp, lineHeight = 19.sp, color = NoorColor.inkSecondary,
                     modifier = Modifier.padding(vertical = 6.dp))
            }
        }
        Spacer(Modifier.padding(top = 12.dp))

        Card {
            ActionRow(stringResource(R.string.backup_export)) {
                val file = BackupApplier.makeFile(context, appVersionName(context), System.currentTimeMillis() / 1000)
                pendingExport = BackupFile.encode(file)
                exportLauncher.launch(BackupFile.fileName())
            }
            ActionRow(stringResource(R.string.backup_import), enabled = phase !is BackupPhase.Reading) {
                importLauncher.launch(arrayOf("*/*"))
            }
            if (exported) {
                Text(stringResource(R.string.backup_saved), fontSize = 14.sp, color = NoorColor.accentPrimary,
                     modifier = Modifier.padding(horizontal = 4.dp, vertical = 10.dp))
            }
        }

        when (val current = phase) {
            BackupPhase.Idle -> {}
            BackupPhase.Reading -> {
                Spacer(Modifier.padding(top = 12.dp))
                androidx.compose.material3.CircularProgressIndicator(color = NoorColor.accentPrimary)
            }
            is BackupPhase.Failed -> {
                Spacer(Modifier.padding(top = 12.dp))
                Text(stringResource(current.message), fontSize = 14.sp, color = NoorColor.accentPrimary,
                     modifier = Modifier.padding(horizontal = 4.dp))
            }
            BackupPhase.Restored -> {
                Spacer(Modifier.padding(top = 12.dp))
                Card {
                    Text(stringResource(R.string.backup_done_title), fontSize = 16.sp,
                         fontWeight = FontWeight.SemiBold, color = NoorColor.accentPrimary,
                         modifier = Modifier.padding(top = 8.dp))
                    Text(stringResource(R.string.backup_done_body), fontSize = 13.sp,
                         color = NoorColor.inkSecondary, modifier = Modifier.padding(vertical = 6.dp))
                }
            }
            is BackupPhase.Summary -> {
                val summary = remember(current.file) { BackupSummary.of(current.file) }
                Spacer(Modifier.padding(top = 12.dp))
                SummaryCard(summary)
                Spacer(Modifier.padding(top = 12.dp))
                Card {
                    if (!summary.isEmpty) {
                        ChoiceRow(stringResource(R.string.backup_merge), stringResource(R.string.backup_merge_help)) {
                            // Applied in the click handler, never from composition.
                            BackupApplier.apply(context, current.file, BackupMode.MERGE)
                            phase = BackupPhase.Restored
                        }
                        ChoiceRow(stringResource(R.string.backup_replace), stringResource(R.string.backup_replace_help)) {
                            confirmReplace = true
                        }
                    }
                    ActionRow(stringResource(R.string.backup_cancel)) { phase = BackupPhase.Idle }
                }
                if (confirmReplace) {
                    NoorLocaleProvider {
                        Dialog(onDismissRequest = { confirmReplace = false }) {
                            androidx.compose.material3.Surface(
                                shape = RoundedCornerShape(16.dp), color = NoorColor.bgPrimary) {
                                Column(Modifier.padding(18.dp)) {
                                    Text(stringResource(R.string.backup_replace_title), fontSize = 16.sp,
                                         fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
                                    Text(stringResource(R.string.backup_replace_help), fontSize = 13.sp,
                                         lineHeight = 19.sp, color = NoorColor.inkSecondary,
                                         modifier = Modifier.padding(vertical = 10.dp))
                                    Row(horizontalArrangement = Arrangement.End, modifier = Modifier.fillMaxWidth()) {
                                        DialogButton(stringResource(R.string.backup_cancel), accent = false) {
                                            confirmReplace = false
                                        }
                                        DialogButton(stringResource(R.string.backup_replace)) {
                                            confirmReplace = false
                                            BackupApplier.apply(context, current.file, BackupMode.REPLACE)
                                            phase = BackupPhase.Restored
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        Spacer(Modifier.padding(top = 24.dp))
    }
}

private fun messageFor(e: BackupException): Int = when (e.kind) {
    BackupException.Kind.TOO_LARGE -> R.string.backup_err_large
    BackupException.Kind.NOT_JSON -> R.string.backup_err_json
    BackupException.Kind.WRONG_FORMAT -> R.string.backup_err_format
    BackupException.Kind.UNSUPPORTED_VERSION -> R.string.backup_err_version
    BackupException.Kind.MALFORMED -> R.string.backup_err_damaged
}

private fun appVersionName(context: android.content.Context): String =
    runCatching { context.packageManager.getPackageInfo(context.packageName, 0).versionName }
        .getOrNull()?.removeSuffix("-debug") ?: ""

@Composable
private fun Card(content: @Composable () -> Unit) {
    Column(
        Modifier
            .fillMaxWidth()
            .background(NoorColor.bgElevated, RoundedCornerShape(14.dp))
            .padding(horizontal = 16.dp, vertical = 4.dp)
    ) { content() }
}

@Composable
private fun ActionRow(title: String, enabled: Boolean = true, onClick: () -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clip(RoundedCornerShape(10.dp))
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
    ) {
        Text(title, fontSize = 15.sp, fontWeight = FontWeight.Medium,
             color = if (enabled) NoorColor.accentPrimary else NoorColor.inkSecondary)
    }
}

@Composable
private fun ChoiceRow(title: String, help: String, onClick: () -> Unit) {
    Column(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clip(RoundedCornerShape(10.dp))
            .clickable(role = Role.Button, onClick = onClick)
            .padding(vertical = 8.dp)
    ) {
        Text(title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = NoorColor.accentPrimary)
        Text(help, fontSize = 12.sp, lineHeight = 17.sp, color = NoorColor.inkSecondary)
    }
}

@Composable
private fun DialogButton(label: String, accent: Boolean = true, onClick: () -> Unit) {
    Text(
        label, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
        color = if (accent) NoorColor.accentPrimary else NoorColor.inkSecondary,
        modifier = Modifier
            .heightIn(min = 44.dp)
            .clip(RoundedCornerShape(10.dp))
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 12.dp))
}

@Composable
private fun SummaryCard(s: BackupSummary) {
    @Composable
    fun line(label: String, value: String? = null) {
        Row(
            horizontalArrangement = Arrangement.SpaceBetween,
            modifier = Modifier.fillMaxWidth().heightIn(min = 40.dp).padding(vertical = 8.dp)
        ) {
            Text(label, fontSize = 14.sp, color = NoorColor.inkPrimary, modifier = Modifier.weight(1f))
            if (value != null) Text(value, fontSize = 14.sp, color = NoorColor.inkSecondary)
        }
    }
    Text(stringResource(R.string.backup_summary_title), fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
         color = NoorColor.inkSecondary, modifier = Modifier.padding(start = 4.dp, bottom = 6.dp))
    Card {
        if (s.createdAt > 0) {
            line(stringResource(R.string.backup_created),
                 java.text.DateFormat.getDateInstance(java.text.DateFormat.MEDIUM)
                     .format(Date(s.createdAt * 1000)))
        }
        when (s.platform) {
            "ios" -> line(stringResource(R.string.backup_made_in), stringResource(R.string.backup_platform_ios))
            "android" -> line(stringResource(R.string.backup_made_in), stringResource(R.string.backup_platform_android))
        }
        if (s.bookmarks > 0) line(stringResource(R.string.backup_bookmarks), s.bookmarks.localizedDigits())
        if (s.notes > 0) line(stringResource(R.string.backup_notes), s.notes.localizedDigits())
        if (s.highlights > 0) line(stringResource(R.string.backup_highlights), s.highlights.localizedDigits())
        if (s.folders > 0) line(stringResource(R.string.backup_folders), s.folders.localizedDigits())
        if (s.loggedDays > 0) line(stringResource(R.string.backup_days), s.loggedDays.localizedDigits())
        if (s.qadaOwed > 0) line(stringResource(R.string.backup_qada), s.qadaOwed.localizedDigits())
        if (s.athkarFavorites > 0) line(stringResource(R.string.backup_athkar), s.athkarFavorites.localizedDigits())
        if (s.hadithBookmarks > 0) line(stringResource(R.string.backup_hadith), s.hadithBookmarks.localizedDigits())
        if (s.hifzAyat > 0) line(stringResource(R.string.backup_hifz_ayat), s.hifzAyat.localizedDigits())
        if (s.hasResume) line(stringResource(R.string.backup_positions))
        if (s.hasKhatmah) line(stringResource(R.string.backup_khatmah))
        if (s.skipped > 0) {
            Text(stringResource(R.string.backup_skipped, s.skipped.localizedDigits()), fontSize = 13.sp,
                 color = NoorColor.accentPrimary, modifier = Modifier.padding(vertical = 8.dp))
        }
        if (s.isEmpty) {
            Text(stringResource(R.string.backup_nothing), fontSize = 13.sp, color = NoorColor.inkSecondary,
                 modifier = Modifier.padding(vertical = 8.dp))
        }
    }
}
