package com.engagendy.noor

import android.net.Uri
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.clickable
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.selection.selectable
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import android.graphics.BitmapFactory
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.withContext
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.work.WorkInfo
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import android.content.Context
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/// App settings — 1:1 port of the iOS App/SettingsView.swift: general
/// (language/appearance), prayer, tools, Quran, and about. Prefs live in
/// the shared "noor" store and are written only inside click handlers.
@Composable
fun SettingsScreen(onBack: () -> Unit, modifier: Modifier = Modifier) {
    var sub by rememberSaveable { mutableStateOf("main") }
    // System back pops sub-screens to main settings; from main, the caller's
    // handler (TodayScreen) closes settings back to Today.
    androidx.activity.compose.BackHandler(enabled = sub != "main") { sub = "main" }
    when (sub) {
        "storage" -> StorageScreen(onBack = { sub = "main" }, modifier = modifier)
        "backup" -> BackupScreen(onBack = { sub = "main" }, modifier = modifier)
        // The tajweed guide moved INTO the learning area; Settings keeps a
        // pointer row (below) so users who learnt to find it here are not
        // stranded — it opens the same hub, one level in.
        "learn" -> LearnScreen(onBack = { sub = "main" }, modifier = modifier)
        "zakat" -> ZakatScreen(onBack = { sub = "main" }, modifier = modifier)
        else -> SettingsMain(
            onBack = onBack,
            openStorage = { sub = "storage" },
            openBackup = { sub = "backup" },
            openLearn = { sub = "learn" },
            openZakat = { sub = "zakat" },
            modifier = modifier)
    }
}

@Composable
private fun SettingsMain(
    onBack: () -> Unit,
    openStorage: () -> Unit,
    openBackup: () -> Unit,
    openLearn: () -> Unit,
    openZakat: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val prefs = remember { KhatmahPlan.prefs(context) }
    // Bumped after every prefs write (click handlers only) so rows re-read
    // stored values; prefs themselves are never observed from composition.
    var version by remember { mutableIntStateOf(0) }
    // Reactive app language — the whole tree repaints from it (NoorLocale).
    val language = NoorLocale.choice
    val theme = remember(version) { prefs.getString("app.theme", "system") ?: "system" }
    val appFont = remember(version) { NoorFontChoice.from(prefs.getString("ui.font", null)) }
    // Captured in composition for use inside the theme click handler.
    val systemDark = androidx.compose.foundation.isSystemInDarkTheme()
    val notificationsEnabled = remember(version) { prefs.getBoolean("notifications.enabled", true) }
    val fastingReminders = remember(version) { prefs.getBoolean("fasting.reminders", false) }
    val hijriOffset = remember(version) { Hijri.offsetDays }
    val athkarAfterSalah = remember(version) { prefs.getBoolean("athkar.afterSalah", false) }
    val athkarMinutes = remember(version) { prefs.getInt("athkar.afterSalahMinutes", 20) }
    val prayerLogReminder = remember(version) { prefs.getBoolean(PrayerLogReminder.KEY, false) }
    val prayerLogDelay = remember(version) {
        prefs.getInt(PrayerLogReminder.MINUTES_KEY, PrayerLogReminder.DEFAULT_DELAY)
    }
    // Turning the reminder on asks for the notification permission the same
    // way the adhan path does (API 33+); the setting is stored either way
    // and the alarms are re-armed once the answer is in.
    val notifPermission = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.RequestPermission()
    ) { granted ->
        if (!granted) prefs.edit().putBoolean(PrayerLogReminder.KEY, false).apply()
        version++
        AdhanScheduler.reschedule(context)
    }
    val ongoingPrayer = remember(version) { prefs.getBoolean(NextPrayerNotification.PREF_KEY, false) }
    val readingReminder = remember(version) { prefs.getBoolean(AdhanScheduler.READING_KEY, false) }
    val readingMinutes = remember(version) {
        prefs.getInt(AdhanScheduler.READING_MINUTES_KEY, AdhanScheduler.READING_DEFAULT_MINUTES)
            .coerceIn(0, 24 * 60 - 1)
    }
    val sound = remember(version) { PrayerPrefs(context).sound }
    // null = never chosen: the edition follows the interface language
    // (TranslationStore.defaultFor). Keyed on `language` too, so the
    // "Follow app language" row re-labels the moment the language changes.
    val explicitTranslationId = remember(version, language) { TranslationStore.explicitId(context) }
    val defaultTranslationId = remember(version, language) {
        TranslationStore.defaultFor(NoorLanguage.current().code)
    }
    // Same pref the reader's options sheet writes ("reader.translation"),
    // so the two places can never disagree about whether the gloss is on.
    val showTranslation = remember(version) { prefs.getBoolean("reader.translation", false) }
    val mushafAuto = remember(version) { MushafDownloader.autoEnabled(prefs) }
    val mushafWifiOnly = remember(version) { MushafDownloader.wifiOnly(prefs) }

    // Kids mode: the toggle reflects KidsStore's live state (never a prefs
    // read from composition). ON opens the age sheet; OFF asks a grown-up.
    var showKidsAge by remember { mutableStateOf(false) }
    var showKidsGate by remember { mutableStateOf(false) }
    if (showKidsAge) {
        KidsAgeDialog(
            initialAge = KidsStore.age,
            onConfirm = { chosenAge ->
                showKidsAge = false
                // First-ever enable only: confirms the default child's age,
                // writes kids.enabled and enters the shell.
                KidsStore.enable(context, chosenAge)
            },
            onDismiss = { showKidsAge = false })  // cancelled → stays OFF
    }
    if (showKidsGate) {
        // PIN pad when a parent PIN is set, the arithmetic question otherwise.
        KidsGate(
            onPass = { KidsStore.disable(context) },
            onDismiss = { showKidsGate = false })
    }
    var showKidsParent by remember { mutableStateOf(false) }
    if (showKidsParent) KidsParentSheet(onDismiss = { showKidsParent = false })

    var showReciterPicker by remember { mutableStateOf(false) }
    var showAdhanSounds by remember { mutableStateOf(false) }
    var showAppFont by remember { mutableStateOf(false) }
    var showNotificationLog by remember { mutableStateOf(false) }
    var showReadingTime by remember { mutableStateOf(false) }
    if (showReadingTime) {
        ReadingTimeDialog(
            initialMinutes = readingMinutes,
            onConfirm = { minutes ->
                prefs.edit().putInt(AdhanScheduler.READING_MINUTES_KEY, minutes).apply()
                version++
                AdhanScheduler.reschedule(context)
                showReadingTime = false
            },
            onDismiss = { showReadingTime = false })
    }
    if (showAppFont) {
        AppFontSheet(
            selected = appFont,
            onSelect = { choice ->
                prefs.edit().putString("ui.font", choice.id).apply()
                // Instant switch — every NoorFont reader recomposes.
                NoorFont.apply(choice.id)
                version++
            },
            onDismiss = { showAppFont = false })
    }
    DisposableEffect(Unit) { onDispose { AdhanPreview.stop() } }
    if (showReciterPicker) {
        ReciterPickerSheet(onDismiss = { showReciterPicker = false })
    }
    if (showAdhanSounds) {
        // Same as the Prayer tab's sheet: a tap stores the choice AND plays a
        // preview, and the sheet stays open so sounds can be compared by ear.
        AdhanSoundSheet(
            selected = sound,
            onSelect = { choice ->
                PrayerPrefs(context).sound = choice
                version++
                AdhanPreview.play(context, choice)
            },
            onDismiss = { AdhanPreview.stop(); showAdhanSounds = false })
    }
    if (showNotificationLog) {
        NotificationLogSheet(onDismiss = { showNotificationLog = false })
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
            Text(stringResource(R.string.g1_settings), fontSize = 22.sp, fontWeight = FontWeight.Bold,
                 color = NoorColor.inkPrimary)
            Text(stringResource(R.string.g1_done), fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                 color = NoorColor.accentPrimary,
                 modifier = Modifier
                     .clickable(onClick = onBack)
                     .padding(horizontal = 10.dp, vertical = 6.dp))
        }

        // Kids mode — its own section at the top, like iOS.
        SettingsCard {
            ToggleRow(
                title = stringResource(R.string.kids_title),
                subtitle = stringResource(R.string.kids_subtitle),
                checked = KidsStore.enabled,
            ) { on ->
                // Age is per child now: only the first-ever enable, with the
                // untouched default child, confirms the age; otherwise
                // straight in (the shell asks "Who is reading?" when >1 child).
                if (!on) showKidsGate = true
                else if (KidsStore.needsAgeOnEnable(context)) showKidsAge = true
                else KidsStore.enable(context)
            }
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            // Parent PIN, children and backup. Reachable here only while kids
            // mode is off (Settings is hidden behind the shell otherwise).
            NavRow(
                title = stringResource(R.string.kids_parent_title),
                value = KidsStore.profiles.size.takeIf { it > 0 }?.localizedDigits(),
                onClick = { showKidsParent = true })
        }
        // Kids mode has no footer or following SectionTitle, and it is the
        // SectionTitle's top padding that separates every other card, so
        // without this the General card sits flush against it.
        Spacer(Modifier.height(18.dp))

        // General — language & appearance, like the top iOS section.
        SettingsCard {
            // Ten languages plus "system" cannot sit on one line, so the
            // language row is a wrapping grid of endonyms rather than a
            // ChoiceRow. Applies immediately from our own pref; the per-app
            // locale is still set for notifications/widgets/launcher label.
            Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
                Text(
                    stringResource(R.string.g1_language),
                    fontSize = 15.sp,
                    color = NoorColor.inkPrimary,
                    modifier = Modifier.padding(bottom = 8.dp))
                NoorLanguageChips(selectedId = language) { choice ->
                    NoorLocale.set(context, choice)
                }
            }
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            ChoiceRow(
                title = stringResource(R.string.g1_appearance),
                options = listOf(
                    "system" to stringResource(R.string.g1_lang_system),
                    "light" to stringResource(R.string.g1_theme_light),
                    "dark" to stringResource(R.string.g1_theme_dark)),
                selectedId = theme,
                onSelect = {
                    prefs.edit().putString("app.theme", it).apply()
                    // Instant switch — every NoorColor reader recomposes.
                    NoorColor.apply(it, systemDark)
                    version++
                })
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            // Interface font only — Quran text keeps its own verified fonts.
            NavRow(title = stringResource(R.string.feat_app_font),
                   value = appFont.displayName,
                   onClick = { showAppFont = true })
        }
        Footer(stringResource(R.string.g1_general_footer))

        SectionTitle(stringResource(R.string.g1_section_prayer))
        SettingsCard {
            ToggleRow(stringResource(R.string.g1_adhan_notifications), notificationsEnabled) { on ->
                prefs.edit().putBoolean("notifications.enabled", on).apply()
                version++
                AdhanScheduler.reschedule(context)
            }
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            // Ongoing next-prayer card (Android's iOS Live Activity). Off =
            // reschedule -> NextPrayerNotification.update cancels it.
            ToggleRow(stringResource(R.string.feat_ongoing_prayer), ongoingPrayer) { on ->
                prefs.edit().putBoolean(NextPrayerNotification.PREF_KEY, on).apply()
                version++
                AdhanScheduler.reschedule(context)
            }
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            ToggleRow(stringResource(R.string.g1_fasting_reminders), fastingReminders) { on ->
                prefs.edit().putBoolean("fasting.reminders", on).apply()
                version++
                AdhanScheduler.reschedule(context)
            }
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            // Umm al-Qura ± up to two days, for countries whose moon sighting
            // differs from Saudi Arabia (iOS "hijri.offset"). The white-days
            // fasting reminders follow it, hence the reschedule.
            HijriOffsetRow(
                title = stringResource(R.string.feat_hijri_offset),
                offset = hijriOffset,
                today = stringResource(R.string.feat_hijri_today, remember(version) { Hijri.formatted() }),
                onChange = { days ->
                    Hijri.setOffset(context, days)
                    version++
                    AdhanScheduler.reschedule(context)
                })
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            // After-salah athkar nudge (iOS "athkar.afterSalah" keys) —
            // scheduled independently of the adhan master toggle.
            ToggleRow(stringResource(R.string.feat_athkar_after_salah), athkarAfterSalah) { on ->
                prefs.edit().putBoolean("athkar.afterSalah", on).apply()
                version++
                AdhanScheduler.reschedule(context)
            }
            if (athkarAfterSalah) {
                ChoiceRow(
                    title = stringResource(R.string.feat_athkar_after_by),
                    options = listOf(10, 15, 20, 30).map {
                        it.toString() to stringResource(R.string.feat_minutes_short,
                                                        it.localizedDigits())
                    },
                    selectedId = athkarMinutes.toString(),
                    onSelect = { id ->
                        prefs.edit().putInt("athkar.afterSalahMinutes", id.toInt()).apply()
                        version++
                        AdhanScheduler.reschedule(context)
                    })
            }
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            // "Did you pray?" log reminder (iOS "prayerlog.reminder" keys):
            // OFF by default; skipped for a prayer already marked (checked
            // at fire time).
            ToggleRow(stringResource(R.string.plogr_toggle), prayerLogReminder,
                      subtitle = stringResource(R.string.plogr_footer)) { on ->
                prefs.edit().putBoolean(PrayerLogReminder.KEY, on).apply()
                version++
                AdhanScheduler.reschedule(context)
                if (on && android.os.Build.VERSION.SDK_INT >= 33 &&
                    context.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
                    android.content.pm.PackageManager.PERMISSION_GRANTED) {
                    notifPermission.launch(android.Manifest.permission.POST_NOTIFICATIONS)
                }
            }
            if (prayerLogReminder) {
                ChoiceRow(
                    title = stringResource(R.string.plogr_after),
                    options = PrayerLogReminder.DELAY_CHOICES.map {
                        it.toString() to stringResource(R.string.feat_minutes_short,
                                                        it.localizedDigits())
                    },
                    selectedId = prayerLogDelay.toString(),
                    onSelect = { id ->
                        prefs.edit().putInt(PrayerLogReminder.MINUTES_KEY, id.toInt()).apply()
                        version++
                        AdhanScheduler.reschedule(context)
                    })
            }
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            // Daily reading reminder (iOS "reading.reminder" keys) — its own
            // toggle, skipped on days already read (checked at fire time).
            ToggleRow(stringResource(R.string.feat_reading_reminder), readingReminder) { on ->
                prefs.edit().putBoolean(AdhanScheduler.READING_KEY, on).apply()
                version++
                AdhanScheduler.reschedule(context)
            }
            if (readingReminder) {
                NavRow(title = stringResource(R.string.feat_reading_reminder_time),
                       value = remember(readingMinutes) { formatMinutesOfDay(context, readingMinutes) },
                       onClick = { showReadingTime = true })
            }
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            NavRow(title = stringResource(R.string.g1_notification_sound),
                   value = stringResource(sound.nameRes),
                   onClick = { showAdhanSounds = true })
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            NavRow(title = stringResource(R.string.feat_notification_log),
                   onClick = { showNotificationLog = true })
        }
        Footer(stringResource(R.string.g1_prayer_footer))
        Footer(stringResource(R.string.feat_ongoing_prayer_footer))
        Footer(stringResource(R.string.feat_hijri_offset_footer))

        SectionTitle(stringResource(R.string.g1_section_tools))
        SettingsCard {
            NavRow(title = stringResource(R.string.g1_storage), onClick = openStorage)
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            NavRow(title = stringResource(R.string.backup_title), onClick = openBackup)
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            NavRow(title = stringResource(R.string.g1_zakat_calculator), onClick = openZakat)
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            // Marketing share: the bundled poster (QR + store link) plus the
            // link as text, so it works as a WhatsApp status or a message.
            val shareText = stringResource(R.string.feat_share_app_text)
            NavRow(title = stringResource(R.string.feat_share_app), onClick = {
                scope.launch {
                    val bitmap = withContext(Dispatchers.IO) {
                        context.assets.open("share_noor.jpg").use { BitmapFactory.decodeStream(it) }
                    }
                    if (bitmap != null) ShareCard.share(context, bitmap, shareText)
                }
            })
        }

        SectionTitle(stringResource(R.string.g1_section_quran))
        SettingsCard {
            FontSizeRow(prefs = prefs)
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            NavRow(title = stringResource(R.string.g1_reciter), value = NoorPlayer.reciter.localizedName,
                   onClick = { showReciterPicker = true })
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            // Same picker sheet as the reciter row — its pinned top section
            // is the translated-reading chooser (mirrors iOS Settings).
            NavRow(title = stringResource(R.string.g2_translation_audio),
                   value = if (NoorPlayer.translation == TranslationVoice.NONE)
                               stringResource(R.string.g1_off)
                           else NoorPlayer.translation.localizedName,
                   onClick = { showReciterPicker = true })
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            LearnPointerRow(onClick = openLearn)
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            MushafDownloadRow(prefs = prefs, version = version)
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            // Background download of the printed pages (WorkManager — keeps
            // going after the app is closed). On by default; cellular is an
            // explicit opt-in. Written from the click handlers only.
            ToggleRow(
                title = stringResource(R.string.g1_mushaf_auto_download),
                subtitle = stringResource(R.string.g1_mushaf_auto_download_sub),
                checked = mushafAuto,
                onChange = { on ->
                    prefs.edit().putBoolean(MushafDownloader.KEY_AUTO, on).apply()
                    version++
                    MushafDownloader.onSettingsChanged(context)
                })
            if (mushafAuto) {
                HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
                ToggleRow(
                    title = stringResource(R.string.g1_mushaf_wifi_only),
                    checked = mushafWifiOnly,
                    onChange = { on ->
                        prefs.edit().putBoolean(MushafDownloader.KEY_WIFI_ONLY, on).apply()
                        version++
                        MushafDownloader.onSettingsChanged(context)
                    })
            }
        }

        SectionTitle(stringResource(R.string.g1_section_translation))
        SettingsCard {
            // WHETHER, then WHICH. The reader's options sheet used to own the
            // on/off switch alone, so Settings showed a list of editions with
            // no way to tell — or say — that translations were off at all.
            ToggleRow(
                title = stringResource(R.string.g2_show_translation),
                checked = showTranslation,
                subtitle = when {
                    !showTranslation -> null
                    TranslationStore.state == TranslationStore.State.DOWNLOADING ->
                        stringResource(R.string.g2_translation_downloading)
                    TranslationStore.state == TranslationStore.State.FAILED ->
                        stringResource(R.string.g2_translation_failed)
                    else -> null
                },
                onChange = { on ->
                    prefs.edit().putBoolean("reader.translation", on).apply()
                    // A translation line is per-ayah furniture: the mushaf
                    // and Madani pages have nowhere to draw it, so switching
                    // it on takes the reader to ayah mode exactly as the
                    // reader's own toggle does. Without this, turning it on
                    // here would be another switch that appears to do
                    // nothing.
                    if (on) prefs.edit().putString("reader.mode", "ayah").apply()
                    version++
                    // Fetch it now rather than making the reader wait.
                    if (on) scope.launch { TranslationStore.ensure(context) }
                })
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            // First row: follow the interface language (the state a fresh
            // install is in), saying which edition that currently means so
            // a user who changed the language understands why the gloss
            // changed with it. Picking an edition below pins it; picking
            // this row again un-pins (removes the pref) — see
            // TranslationStore.explicitId.
            val defaultEdition = TanzilEditions.first { it.id == defaultTranslationId }
            EditionRow(
                title = stringResource(R.string.g2_translation_follow_language),
                subtitle = stringResource(R.string.g2_translation_default_for,
                                          NoorLanguage.current().endonym,
                                          defaultEdition.displayName),
                selected = explicitTranslationId == null,
                onClick = {
                    prefs.edit().remove("translation.id").apply()
                    version++
                    if (showTranslation) scope.launch { TranslationStore.ensure(context) }
                })
            TanzilEditions.forEach { edition ->
                HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
                EditionRow(
                    title = edition.displayName,
                    subtitle = null,
                    selected = edition.id == explicitTranslationId,
                    onClick = {
                        prefs.edit().putString("translation.id", edition.id).apply()
                        version++
                        // Swap editions live: `ensure` reloads because the
                        // selected id no longer matches the loaded one.
                        if (showTranslation) scope.launch { TranslationStore.ensure(context) }
                    })
            }
        }

        SectionTitle(stringResource(R.string.g1_section_about))
        SettingsCard {
            // versionName alone cannot tell two uploads apart — it stays
            // "1.0.0" across releases — so show the build number too. That
            // is the number that increases every Play upload, and the one
            // to ask a tester for.
            val versionName = remember {
                try {
                    val info = context.packageManager
                        .getPackageInfo(context.packageName, 0)
                    val build = androidx.core.content.pm.PackageInfoCompat
                        .getLongVersionCode(info)
                    "${info.versionName ?: ""} ($build)"
                } catch (e: Exception) { "" }
            }
            // Opens the Play listing (the Play app when installed, else the
            // web page), so people who report an old build can update from
            // here. The PRODUCTION id, never packageName — debug builds carry
            // the ".debug" suffix.
            NavRow(title = stringResource(R.string.feat_check_updates), value = versionName,
                   onClick = {
                       val id = "com.engagendy.noor"
                       val market = Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$id"))
                       try {
                           context.startActivity(market)
                       } catch (_: android.content.ActivityNotFoundException) {
                           context.startActivity(Intent(Intent.ACTION_VIEW,
                               Uri.parse("https://play.google.com/store/apps/details?id=$id")))
                       }
                   })
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                   verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(stringResource(R.string.g1_noor_version, versionName), fontSize = 14.sp,
                     fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
                // Attribution lines — same sources recorded in LICENSES.md.
                listOf(
                    R.string.g1_attr_quran,
                    R.string.g1_attr_fonts,
                    R.string.g1_attr_page_fonts,
                    R.string.g1_attr_translation,
                    R.string.g1_attr_tafsir,
                    R.string.g1_attr_recitations,
                    R.string.g1_attr_hadith,
                    R.string.g1_attr_prayer,
                    R.string.g1_attr_adhan_sounds,
                    R.string.sim_credit,
                ).forEach { line ->
                    Text(stringResource(line), fontSize = 12.5.sp, color = NoorColor.inkSecondary)
                }
            }
        }
        Footer(stringResource(R.string.g1_free_forever))
        Spacer(Modifier.padding(bottom = 24.dp))
    }
}

// MARK: building blocks

@Composable
private fun SectionTitle(title: String) {
    Text(title, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
         color = NoorColor.inkSecondary,
         modifier = Modifier.padding(top = 18.dp, bottom = 8.dp))
}

@Composable
private fun Footer(text: String) {
    Text(text, fontSize = 12.sp, color = NoorColor.inkSecondary,
         lineHeight = 18.sp,
         modifier = Modifier.padding(top = 8.dp, start = 4.dp, end = 4.dp))
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun NotificationLogSheet(onDismiss: () -> Unit) {
    val context = LocalContext.current
    // Newest first. The ring is written oldest-first with the newest LAST.
    val lines = remember {
        KhatmahPlan.prefs(context).getString(AdhanScheduler.LOG_KEY, null).orEmpty()
            .lines().filter { it.isNotBlank() }.reversed()
    }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = NoorColor.bgPrimary) {
        Column(
            Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 32.dp)
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.fillMaxWidth()
            ) {
                Text(stringResource(R.string.feat_notification_log), fontSize = 17.sp, fontWeight = FontWeight.Bold,
                     color = NoorColor.inkPrimary, modifier = Modifier.semantics { heading() })
                Spacer(Modifier.weight(1f))
                if (lines.isNotEmpty()) {
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .height(48.dp)
                            .clip(RoundedCornerShape(8.dp))
                            .clickable {
                                val clipboard = context.getSystemService(ClipboardManager::class.java)
                                clipboard.setPrimaryClip(ClipData.newPlainText("noor", lines.joinToString("\n")))
                            }
                            .padding(horizontal = 10.dp)
                    ) {
                        Text(stringResource(R.string.g2_copy), fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                             color = NoorColor.accentPrimary)
                    }
                }
            }

            Spacer(Modifier.height(8.dp))
            if (lines.isEmpty()) {
                Text(stringResource(R.string.feat_notification_log_empty), fontSize = 14.sp,
                     color = NoorColor.inkSecondary,
                     modifier = Modifier.padding(vertical = 16.dp))
            } else {
                lines.forEach { line ->
                    Text(line, fontSize = 13.sp, fontFamily = FontFamily.Monospace,
                         color = NoorColor.inkSecondary,
                         modifier = Modifier.padding(vertical = 4.dp))
                }
            }
        }
    }
}

@Composable
private fun SettingsCard(content: @Composable () -> Unit) {
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(NoorColor.bgElevated, RoundedCornerShape(14.dp))
    ) { content() }
}

@Composable
private fun ToggleRow(
    title: String,
    checked: Boolean,
    subtitle: String? = null,
    onChange: (Boolean) -> Unit,
) {
    // The whole row is the switch: TalkBack reads its title with the on/off
    // state as ONE element, and the label is a 48dp+ target too.
    Row(
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .toggleable(value = checked, role = Role.Switch, onValueChange = onChange)
            .padding(horizontal = 16.dp, vertical = 6.dp)
    ) {
        Column(Modifier.weight(1f).padding(end = 12.dp)) {
            Text(title, fontSize = 15.sp, color = NoorColor.inkPrimary)
            if (subtitle != null) {
                Text(subtitle, fontSize = 12.5.sp, lineHeight = 17.sp,
                     color = NoorColor.inkSecondary)
            }
        }
        Switch(
            checked = checked,
            // The row owns the gesture and the accessibility state.
            onCheckedChange = null,
            colors = SwitchDefaults.colors(
                checkedTrackColor = NoorColor.accentPrimary,
                checkedThumbColor = NoorColor.bgElevated))
    }
}

/// The tajweed guide used to live here. It moved into the learning area
/// (Quran tab → تعلّم / Learn) with the matns, the tafsir browser and غريب
/// القرآن; this row stays so anyone who learnt to find it in Settings is not
/// left hunting, and it opens the same screen.
@Composable
private fun LearnPointerRow(onClick: () -> Unit) {
    Row(
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 11.dp)
    ) {
        Column(Modifier.weight(1f)) {
            Text(stringResource(R.string.learn_title), fontSize = 15.sp,
                 color = NoorColor.inkPrimary)
            Text(stringResource(R.string.learn_settings_sub), fontSize = 12.sp,
                 lineHeight = 18.sp, color = NoorColor.inkSecondary)
        }
        Icon(painterResource(NoorIcons.chevronForward()), contentDescription = null,
             tint = NoorColor.accentPrimary, modifier = Modifier.size(16.dp))
    }
}

@Composable
private fun NavRow(title: String, value: String? = null, onClick: () -> Unit) {
    Row(
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .heightIn(min = 48.dp)
            .padding(horizontal = 16.dp, vertical = 13.dp)
    ) {
        Text(title, fontSize = 15.sp, color = NoorColor.inkPrimary)
        Row(verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (value != null) {
                Text(value, fontSize = 14.sp, color = NoorColor.inkSecondary)
            }
            // Disclosure points forward: LEFT in RTL, RIGHT in LTR.
            Icon(painterResource(NoorIcons.chevronForward()), contentDescription = null,
                 tint = NoorColor.accentPrimary, modifier = Modifier.size(16.dp))
        }
    }
}

/// "21:00" / "9:00 PM" for minutes after midnight, following the device's
/// 12/24-hour setting and the per-app locale (display only — never a key).
private fun formatMinutesOfDay(context: Context, minutes: Int): String {
    val calendar = java.util.Calendar.getInstance().apply {
        set(java.util.Calendar.HOUR_OF_DAY, minutes / 60)
        set(java.util.Calendar.MINUTE, minutes % 60)
    }
    return android.text.format.DateFormat.getTimeFormat(context).format(calendar.time)
}

/// Reminder time: Material3 clock picker in the house palette, with the
/// same rounded Cancel / Done buttons as the other Noor dialogs.
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ReadingTimeDialog(initialMinutes: Int, onConfirm: (Int) -> Unit, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val state = androidx.compose.material3.rememberTimePickerState(
        initialHour = initialMinutes / 60,
        initialMinute = initialMinutes % 60,
        is24Hour = android.text.format.DateFormat.is24HourFormat(context))
    androidx.compose.ui.window.Dialog(onDismissRequest = onDismiss) {
        androidx.compose.material3.Surface(shape = RoundedCornerShape(20.dp), color = NoorColor.bgPrimary) {
            Column(Modifier.padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(stringResource(R.string.feat_reading_reminder_time), fontSize = 18.sp,
                     fontWeight = FontWeight.Bold, color = NoorColor.inkPrimary,
                     modifier = Modifier.fillMaxWidth())
                Spacer(Modifier.height(16.dp))
                androidx.compose.material3.TimePicker(
                    state = state,
                    colors = androidx.compose.material3.TimePickerDefaults.colors(
                        clockDialColor = NoorColor.bgElevated,
                        selectorColor = NoorColor.accentPrimary,
                        containerColor = NoorColor.bgPrimary,
                        periodSelectorSelectedContainerColor = NoorColor.stateReciting,
                        periodSelectorSelectedContentColor = NoorColor.accentPrimary,
                        periodSelectorUnselectedContentColor = NoorColor.inkSecondary,
                        timeSelectorSelectedContainerColor = NoorColor.stateReciting,
                        timeSelectorSelectedContentColor = NoorColor.accentPrimary,
                        timeSelectorUnselectedContainerColor = NoorColor.bgElevated,
                        timeSelectorUnselectedContentColor = NoorColor.inkPrimary,
                        clockDialSelectedContentColor = NoorColor.bgElevated,
                        clockDialUnselectedContentColor = NoorColor.inkPrimary))
                Spacer(Modifier.height(12.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    @Composable
                    fun DialogButton(label: String, filled: Boolean, onClick: () -> Unit) {
                        val shape = RoundedCornerShape(14.dp)
                        Box(
                            contentAlignment = Alignment.Center,
                            modifier = Modifier
                                .weight(1f)
                                .heightIn(min = 48.dp)
                                .clip(shape)
                                .background(if (filled) NoorColor.accentPrimary else NoorColor.bgElevated, shape)
                                .clickable(onClick = onClick)
                                .padding(horizontal = 16.dp, vertical = 12.dp)
                        ) {
                            Text(label, fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                                 color = if (filled) NoorColor.bgElevated else NoorColor.accentPrimary)
                        }
                    }
                    DialogButton(stringResource(R.string.g2_cancel), filled = false, onClick = onDismiss)
                    DialogButton(stringResource(R.string.g2_done), filled = true) {
                        onConfirm(state.hour * 60 + state.minute)
                    }
                }
            }
        }
    }
}

/// One-line multiple choice — chips on the trailing side, like a segmented
/// Hijri day adjustment: a −/+ stepper with the signed value, and the
/// resulting Hijri date for today right under it so the effect is visible
/// as it changes (iOS: Stepper + "Today:" caption).
@Composable
private fun HijriOffsetRow(title: String, offset: Int, today: String, onChange: (Int) -> Unit) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
            Text(title, fontSize = 15.sp, color = NoorColor.inkPrimary, modifier = Modifier.weight(1f))
            @Composable
            fun StepButton(label: String, description: String, enabled: Boolean, onClick: () -> Unit) {
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .size(48.dp)
                        .clip(CircleShape)
                        .background(NoorColor.bgPrimary)
                        .clickable(enabled = enabled, onClick = onClick)
                        .semantics { contentDescription = description }
                ) {
                    Text(label, fontSize = 20.sp, fontWeight = FontWeight.SemiBold,
                         color = if (enabled) NoorColor.accentPrimary
                                 else NoorColor.inkSecondary.copy(alpha = 0.4f))
                }
            }
            StepButton("−", stringResource(R.string.feat_a11y_decrease, title),
                       offset > Hijri.OFFSET_RANGE.first) { onChange(offset - 1) }
            Text(
                (if (offset > 0) "+" else "") + offset.localizedDigits(),
                fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                color = if (offset == 0) NoorColor.inkSecondary else NoorColor.accentPrimary,
                textAlign = TextAlign.Center,
                modifier = Modifier.width(40.dp))
            StepButton("+", stringResource(R.string.feat_a11y_increase, title),
                       offset < Hijri.OFFSET_RANGE.last) { onChange(offset + 1) }
        }
        Text(today, fontSize = 13.sp, color = NoorColor.inkSecondary,
             modifier = Modifier.padding(top = 4.dp))
    }
}

/// picker (keeps the screen compact where iOS uses menu pickers).
@Composable
private fun ChoiceRow(
    title: String,
    options: List<Pair<String, String>>,
    selectedId: String,
    onSelect: (String) -> Unit,
) {
    Row(
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp)
    ) {
        Text(title, fontSize = 15.sp, color = NoorColor.inkPrimary)
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            options.forEach { (id, label) ->
                val selected = id == selectedId
                Text(
                    label,
                    fontSize = 13.sp,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (selected) NoorColor.accentPrimary else NoorColor.inkSecondary,
                    modifier = Modifier
                        .clip(RoundedCornerShape(10.dp))
                        .background(
                            if (selected) NoorColor.stateReciting else NoorColor.bgPrimary,
                            RoundedCornerShape(10.dp))
                        .selectable(selected = selected, role = Role.RadioButton) { onSelect(id) }
                        .heightIn(min = 44.dp)
                        .wrapContentHeight(Alignment.CenterVertically)
                        .padding(horizontal = 10.dp, vertical = 6.dp))
            }
        }
    }
}

/// Quran text size for the flow reader — "reader.fontSize" (20–44 pt,
/// same range as iOS NoorMetrics.quranSizeRange). Written on release only.
@Composable
private fun FontSizeRow(prefs: android.content.SharedPreferences) {
    var size by remember { mutableFloatStateOf(prefs.getFloat("reader.fontSize", 26f)) }
    Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
        Row(
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth()
        ) {
            Text(stringResource(R.string.g1_quran_font_size), fontSize = 15.sp, color = NoorColor.inkPrimary)
            Text(size.toInt().localizedDigits(), fontSize = 13.sp, color = NoorColor.inkSecondary)
        }
        val sliderLabel = stringResource(R.string.g1_quran_font_size)
        Slider(
            modifier = Modifier.semantics { contentDescription = sliderLabel },
            value = size,
            onValueChange = { size = it },
            // Writing on release keeps drags cheap; the drag itself is a
            // user action, never a composition-time write.
            onValueChangeFinished = {
                prefs.edit().putFloat("reader.fontSize", size).apply()
            },
            valueRange = 20f..44f,
            steps = 23,
            colors = SliderDefaults.colors(
                thumbColor = NoorColor.accentPrimary,
                activeTrackColor = NoorColor.accentPrimary,
                inactiveTrackColor = NoorColor.inkSecondary.copy(alpha = 0.2f),
                activeTickColor = NoorColor.accentPrimary,
                inactiveTickColor = NoorColor.inkSecondary.copy(alpha = 0.2f)))
    }
}

/// Download the full printed mushaf — all 604 QCF v2 page fonts (~350 MB),
/// like the iOS MushafDownloadRow. Drives the same WorkManager job as the
/// automatic background download (MushafDownloader), and reads its state
/// live: running (with the page count), waiting for the network the
/// constraint asks for, or idle.
@Composable
private fun MushafDownloadRow(prefs: android.content.SharedPreferences, version: Int) {
    val context = LocalContext.current
    val cached = MushafDownloader.cached
    val infos by remember { MushafDownloader.workInfos(context) }
        .collectAsState(initial = emptyList())
    val state = infos.firstOrNull { !it.state.isFinished }?.state
    val running = state == WorkInfo.State.RUNNING
    val waiting = state == WorkInfo.State.ENQUEUED || state == WorkInfo.State.BLOCKED
    val wifiOnly = remember(version) { MushafDownloader.wifiOnly(prefs) }
    // Re-count on every state change and every landed file (worker or
    // reader), so the figure is never a page behind when a job stops.
    val landed = PageFontStore.landedGeneration
    LaunchedEffect(state, landed) { MushafDownloader.refresh(context) }
    val total = PageLayoutDb.PAGE_COUNT
    val complete = cached >= total
    Row(
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 13.dp)
    ) {
        Column(Modifier.weight(1f).padding(end = 12.dp)) {
            Text(stringResource(R.string.g1_download_full_mushaf), fontSize = 15.sp, color = NoorColor.inkPrimary)
            Text(
                when {
                    cached < 0 -> "…"
                    complete -> stringResource(R.string.g1_all_pages_offline,
                                               total.localizedDigits())
                    else -> stringResource(R.string.g1_mushaf_progress,
                                           cached.localizedDigits(), total.localizedDigits())
                },
                fontSize = 12.sp, color = NoorColor.inkSecondary)
            if (!complete && (running || waiting)) {
                Text(
                    when {
                        running -> stringResource(R.string.g1_mushaf_downloading)
                        wifiOnly -> stringResource(R.string.g1_mushaf_waiting_wifi)
                        else -> stringResource(R.string.g1_mushaf_waiting_network)
                    },
                    fontSize = 12.sp,
                    color = if (running) NoorColor.accentPrimary else NoorColor.accentGold)
            }
        }
        when {
            complete -> Icon(painterResource(R.drawable.ic_check), contentDescription = null,
                             tint = NoorColor.accentPrimary, modifier = Modifier.size(17.dp))
            running || waiting ->
                Text(stringResource(R.string.g1_stop), fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                     color = NoorColor.accentGold,
                     modifier = Modifier
                         .clip(RoundedCornerShape(8.dp))
                         .clickable { MushafDownloader.stop(context) }
                         .padding(6.dp))
            else -> Text(stringResource(R.string.g1_download), fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                         color = NoorColor.accentPrimary,
                         modifier = Modifier
                             .clip(RoundedCornerShape(8.dp))
                             .clickable { MushafDownloader.start(context) }
                             .padding(6.dp))
        }
    }
}

/// Adhan notification sound — same five options as the iOS AdhanSound picker.
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AdhanSoundSheet(
    selected: AdhanSound,
    onSelect: (AdhanSound) -> Unit,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = NoorColor.bgPrimary) {
        Column(Modifier.padding(horizontal = 16.dp)) {
            Text(stringResource(R.string.g1_notification_sound), fontSize = 17.sp, fontWeight = FontWeight.Bold,
                 color = NoorColor.inkPrimary,
                 modifier = Modifier.padding(bottom = 10.dp))
            LazyColumn(Modifier.heightIn(max = 420.dp)) {
                items(AdhanSound.entries) { choice ->
                    val isSelected = choice == selected
                    Row(
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 2.dp)
                            .clip(RoundedCornerShape(12.dp))
                            .background(
                                if (isSelected) NoorColor.stateReciting else NoorColor.bgElevated,
                                RoundedCornerShape(12.dp))
                            .clickable { onSelect(choice) }
                            .padding(horizontal = 16.dp, vertical = 13.dp)
                    ) {
                        Text(stringResource(choice.nameRes), fontSize = 15.sp,
                             fontWeight = if (isSelected) FontWeight.SemiBold
                                          else FontWeight.Normal,
                             color = if (isSelected) NoorColor.accentPrimary
                                     else NoorColor.inkPrimary)
                        if (isSelected) {
                            Icon(painterResource(R.drawable.ic_check),
                                 contentDescription = null,
                                 tint = NoorColor.accentPrimary,
                                 modifier = Modifier.size(16.dp))
                        }
                    }
                }
                item { Spacer(Modifier.padding(bottom = 20.dp)) }
            }
        }
    }
}

/// Interface-font picker. Every row renders its own family name AND a short
/// sample IN that family, so the difference is visible before choosing.
/// Quran fonts are untouched by this setting.
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AppFontSheet(
    selected: NoorFontChoice,
    onSelect: (NoorFontChoice) -> Unit,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = NoorColor.bgPrimary) {
        Column(Modifier.padding(horizontal = 16.dp).padding(bottom = 24.dp)) {
            Text(stringResource(R.string.feat_app_font), fontSize = 17.sp,
                 fontWeight = FontWeight.Bold, color = NoorColor.inkPrimary,
                 modifier = Modifier.padding(bottom = 10.dp))
            NoorFontChoice.entries.forEach { choice ->
                val isSelected = choice == selected
                Row(
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 3.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(
                            if (isSelected) NoorColor.stateReciting else NoorColor.bgElevated,
                            RoundedCornerShape(12.dp))
                        .clickable { onSelect(choice) }
                        .padding(horizontal = 16.dp, vertical = 12.dp)
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(choice.displayName,
                             fontFamily = choice.family,
                             fontSize = 16.sp,
                             fontWeight = FontWeight.SemiBold,
                             color = if (isSelected) NoorColor.accentPrimary
                                     else NoorColor.inkPrimary)
                        // Left as the ambient paragraph direction: the string
                        // is a pure Arabic run, so it shapes RTL either way and
                        // stays aligned with the Latin name above it.
                        Text(choice.arabicSample,
                             fontFamily = choice.family,
                             fontSize = 13.sp,
                             color = NoorColor.inkSecondary)
                    }
                    if (isSelected) {
                        Icon(painterResource(R.drawable.ic_check),
                             contentDescription = null,
                             tint = NoorColor.accentPrimary,
                             modifier = Modifier.size(16.dp))
                    }
                }
            }
        }
    }
}

/// One row of the translation-edition picker: a title (the edition's own
/// name), an optional explanatory subtitle, and the check when selected.
@Composable
private fun EditionRow(
    title: String,
    subtitle: String?,
    selected: Boolean,
    onClick: () -> Unit,
) {
    Row(
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 13.dp)
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, fontSize = 15.sp,
                 fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                 color = if (selected) NoorColor.accentPrimary else NoorColor.inkPrimary)
            if (subtitle != null) {
                Text(subtitle, fontSize = 12.5.sp, color = NoorColor.inkSecondary)
            }
        }
        if (selected) {
            Icon(painterResource(R.drawable.ic_check), contentDescription = null,
                 tint = NoorColor.accentPrimary, modifier = Modifier.size(16.dp))
        }
    }
}
