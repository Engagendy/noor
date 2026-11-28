package com.engagendy.noor

import android.content.Context
import android.media.MediaPlayer
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.selection.selectable
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/// Prayer Times — 1:1 with the iOS PrayerTimesView (design 1f): city line,
/// 7-day week strip, vertical timeline with the next prayer enlarged
/// (countdown + sound chips + bell toggles), then the adhan-sound, nawafil,
/// and calculation-settings rows. Updates minute-level, calmly.
@Composable
fun PrayerScreen(
    modifier: Modifier = Modifier,
    openQibla: Boolean = false,
    onQiblaConsumed: () -> Unit = {},
) {
    val context = LocalContext.current
    val prefs = remember { PrayerPrefs(context) }
    // Bumped after every prefs write (inside click handlers only) so the UI
    // re-reads stored values; prefs themselves are never observed.
    var version by remember { mutableIntStateOf(0) }
    fun changed() {
        version++
        AdhanScheduler.reschedule(context)
    }

    // Saveable: survives a tab switch (MainActivity's per-tab state holder).
    var dayOffset by rememberSaveable { mutableIntStateOf(0) }
    var showSettings by rememberSaveable { mutableStateOf(false) }
    var showNawafil by remember { mutableStateOf(false) }
    var showSounds by remember { mutableStateOf(false) }
    var showLog by rememberSaveable { mutableStateOf(false) }
    var showQibla by rememberSaveable { mutableStateOf(false) }
    // Deep link `noor://qibla`.
    LaunchedEffect(openQibla) {
        if (openQibla) { showQibla = true; onQiblaConsumed() }
    }

    // Minute-level clock, like the iOS TimelineView(.everyMinute).
    var nowMillis by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) {
        while (true) {
            nowMillis = System.currentTimeMillis()
            kotlinx.coroutines.delay(60_000L - nowMillis % 60_000L + 250)
        }
    }
    DisposableEffect(Unit) { onDispose { AdhanPreview.stop() } }

    // System back closes the full-screen qibla/settings views like their own
    // close buttons; the nawafil/sounds bottom sheets consume back themselves.
    androidx.activity.compose.BackHandler(enabled = showQibla || showSettings || showLog) {
        if (showLog) showLog = false
        else if (showQibla) showQibla = false
        else { version++; showSettings = false }
    }

    if (showQibla) {
        QiblaScreen(onClose = { showQibla = false })
        return
    }
    if (showLog) {
        PrayerLogScreen(prefs, onClose = { showLog = false }, modifier = modifier)
        return
    }
    if (showSettings) {
        PrayerSettingsScreen(modifier, onDone = { version++; showSettings = false })
        return
    }

    val city = remember(version) { prefs.location }
    val useCustomLocation = remember(version) { prefs.useCustomLocation }
    val sound = remember(version) { prefs.sound }
    val method = remember(version) { prefs.method }
    val madhab = remember(version) { prefs.madhab }
    val now = Date(nowMillis)
    val shownDate = remember(nowMillis / 60_000, dayOffset) {
        Calendar.getInstance().apply { time = now; add(Calendar.DAY_OF_YEAR, dayOffset) }.time
    }
    // Five prayers + Shorouk for the list; "next" only ever looks at prayers.
    val timeline = remember(version, nowMillis / 60_000, dayOffset) {
        PrayerEngine.timeline(prefs, shownDate)
    }
    val entries = remember(timeline) { timeline.filter { it.key != PrayerEngine.SUNRISE_KEY } }
    val isToday = dayOffset == 0
    val next = if (isToday) PrayerEngine.next(entries, now) else null
    val zone = remember(version) { TimeZone.getTimeZone(city.timeZone) }
    val timeFormatter = remember(version) {
        SimpleDateFormat("h:mm a", Locale.getDefault()).apply { timeZone = zone }
    }

    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        Column(Modifier.padding(horizontal = 20.dp, vertical = 8.dp)) {
            // Title + qibla entry.
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
                modifier = Modifier.fillMaxWidth()
            ) {
                Text(stringResource(R.string.g1_prayer_times), fontSize = 28.sp, fontWeight = FontWeight.Bold,
                     color = NoorColor.inkPrimary)
                Icon(painterResource(R.drawable.ic_compass), contentDescription = stringResource(R.string.g1_qibla),
                     tint = NoorColor.accentPrimary,
                     modifier = Modifier
                         .size(44.dp)
                         .clip(CircleShape)
                         .clickable { showQibla = true }
                         .padding(10.dp))
            }
            Spacer(Modifier.height(4.dp))

            // City line.
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(painterResource(R.drawable.ic_pin), contentDescription = null,
                     tint = NoorColor.inkSecondary, modifier = Modifier.size(14.dp))
                Spacer(Modifier.width(6.dp))
                Text(
                    if (useCustomLocation) stringResource(R.string.g1_near_city, city.displayName())
                    else city.displayName(),
                    fontSize = 13.sp, color = NoorColor.inkSecondary)
            }
            Spacer(Modifier.height(14.dp))

            val logData = PrayerLogStore.data
            WeekStrip(now = now, dayOffset = dayOffset, onSelect = { dayOffset = it },
                      isComplete = { date -> logData.isComplete(PrayerLogData.dayKey(date)) })
            Spacer(Modifier.height(14.dp))

            // High-latitude polar day/night: adhan-java cannot resolve times.
            if (entries.isEmpty()) {
                Text(stringResource(R.string.prayer_high_latitude_unavailable),
                     fontSize = 14.sp, color = NoorColor.inkSecondary,
                     modifier = Modifier.fillMaxWidth().padding(vertical = 24.dp))
            }
            // Vertical timeline: next prayer enlarged in a highlighted card.
            timeline.forEach { entry ->
                val bellOn = remember(version) { prefs.notificationEnabled(entry.key) }
                val toggleBell = {
                    prefs.setNotificationEnabled(entry.key, !bellOn)
                    changed()
                }
                if (entry === next) {
                    NextPrayerCard(
                        entry = entry, now = now,
                        timeString = timeFormatter.format(entry.time),
                        bellOn = bellOn, onBell = toggleBell,
                        sound = sound,
                        onSound = { chosen ->
                            prefs.sound = chosen
                            changed()
                            AdhanPreview.play(context, chosen)
                        })
                } else {
                    val passed = isToday && !entry.time.after(now)
                    TimelineRow(
                        entry = entry, passed = passed,
                        timeString = timeFormatter.format(entry.time),
                        bellOn = bellOn, onBell = toggleBell,
                        isSunrise = entry.key == PrayerEngine.SUNRISE_KEY,
                        markIndex = if (isToday) FARD_KEYS.indexOf(entry.key) else -1,
                        started = !entry.time.after(now),
                        dayKey = PrayerLogData.dayKey(now))
                }
            }
            Spacer(Modifier.height(16.dp))

            // Adhan sound row — always-visible entry to the sound picker.
            CardRow(
                icon = R.drawable.ic_speaker, tint = NoorColor.accentPrimary,
                title = stringResource(R.string.g1_adhan_sound),
                subtitle = stringResource(sound.nameRes),
                onClick = { showSounds = true })
            Spacer(Modifier.height(10.dp))
            // Nawafil — voluntary prayers reference.
            CardRow(
                icon = R.drawable.ic_moon, tint = NoorColor.accentGold,
                title = stringResource(R.string.g1_nawafil),
                subtitle = stringResource(R.string.g1_nawafil_subtitle),
                onClick = { showNawafil = true })
            Spacer(Modifier.height(10.dp))
            CardRow(
                icon = R.drawable.ic_list, tint = NoorColor.accentPrimary,
                title = stringResource(R.string.plog_title),
                subtitle = stringResource(R.string.plog_row_subtitle),
                onClick = { showLog = true })
            Spacer(Modifier.height(10.dp))
            CardRow(
                icon = R.drawable.ic_gear, tint = NoorColor.accentPrimary,
                title = stringResource(R.string.g1_prayer_settings),
                subtitle = "${method.displayName()} · ${madhab.displayName()}",
                onClick = { showSettings = true })
            Spacer(Modifier.height(24.dp))
        }
    }

    if (showSounds) {
        AdhanSoundSheet(
            selected = sound,
            onSelect = { chosen ->
                prefs.sound = chosen
                changed()
                AdhanPreview.play(context, chosen)
            },
            onDismiss = { AdhanPreview.stop(); showSounds = false })
    }
    if (showNawafil) {
        NawafilSheet(onDismiss = { showNawafil = false })
    }
}

@Composable
private fun WeekStrip(now: Date, dayOffset: Int, onSelect: (Int) -> Unit,
                      isComplete: (Date) -> Boolean) {
    val weekdayFormat = remember { SimpleDateFormat("EEE", Locale.getDefault()) }
    // Arabic "EEE" is the full weekday name, and "الخميس" wrapped mid-word in
    // a seventh-of-the-row chip (narrow phones, larger display size). One
    // size for the whole row, shrunk until every label fits on one line.
    var labelSize by remember { mutableStateOf(12f) }
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp),
        modifier = Modifier.fillMaxWidth()) {
        for (offset in 0..6) {
            val date = remember(now.time / 60_000, offset) {
                Calendar.getInstance().apply { time = now; add(Calendar.DAY_OF_YEAR, offset) }
            }
            val selected = offset == dayOffset
            val complete = isComplete(date.time)
            val allFive = stringResource(R.string.plog_all_five)
            val dotColor = if (selected) NoorColor.bgPrimary else NoorColor.accentPrimary
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(12.dp))
                    .background(
                        if (selected) NoorColor.accentPrimary else NoorColor.bgPrimary,
                        RoundedCornerShape(12.dp))
                    .selectable(selected = selected, onClick = { onSelect(offset) })
                    .semantics { if (complete) stateDescription = allFive }
                    // Completion mark (5/5 prayed) drawn into the chip's
                    // bottom padding, so the strip's layout is unchanged.
                    .drawBehind {
                        if (complete) drawCircle(dotColor, radius = 2.dp.toPx(),
                            center = Offset(size.width / 2f, size.height - 4.dp.toPx()))
                    }
                    .heightIn(min = 48.dp)
                    .padding(vertical = 8.dp, horizontal = 3.dp)
            ) {
                Text(weekdayFormat.format(date.time), fontSize = labelSize.sp,
                     maxLines = 1, softWrap = false,
                     onTextLayout = { if (it.hasVisualOverflow && labelSize > 8f) labelSize -= 0.5f },
                     color = if (selected) NoorColor.bgPrimary else NoorColor.inkSecondary)
                Spacer(Modifier.height(2.dp))
                Text(date.get(Calendar.DAY_OF_MONTH).localizedDigits(), fontSize = 14.sp,
                     fontWeight = if (selected) FontWeight.Bold else FontWeight.SemiBold,
                     color = if (selected) NoorColor.bgPrimary else NoorColor.inkSecondary)
            }
        }
    }
}

@Composable
private fun BellToggle(on: Boolean, prayerName: String, onClick: () -> Unit) {
    // A switch to TalkBack ("Dhuhr adhan alert, on, switch"), 48dp target.
    Icon(
        painterResource(if (on) R.drawable.ic_bell else R.drawable.ic_bell_off),
        contentDescription = stringResource(R.string.feat_a11y_bell_for, prayerName),
        tint = if (on) NoorColor.accentPrimary else NoorColor.inkSecondary.copy(alpha = 0.5f),
        modifier = Modifier
            .size(48.dp)
            .clip(CircleShape)
            .toggleable(value = on, role = Role.Switch, onValueChange = { onClick() })
            .padding(15.dp))
}

/// `isSunrise`: Shorouk is a boundary, not a prayer — a sun glyph instead
/// of the timeline dot and a quieter label (iOS timeline does the same).
@Composable
private fun TimelineRow(
    entry: PrayerEntry,
    passed: Boolean,
    timeString: String,
    bellOn: Boolean,
    onBell: () -> Unit,
    isSunrise: Boolean = false,
    markIndex: Int = -1,
    started: Boolean = false,
    dayKey: String = "",
) {
    Column {
        HorizontalDivider(color = NoorColor.inkSecondary.copy(alpha = 0.15f))
        // One TalkBack stop per prayer — "Asr, 15:30, passed" — with the
        // bell as its own switch after it.
        val passedLabel = stringResource(R.string.feat_a11y_passed)
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 4.dp, vertical = 9.dp)
                .semantics(mergeDescendants = true) {
                    if (passed) stateDescription = passedLabel
                }
        ) {
            if (isSunrise) {
                Icon(painterResource(R.drawable.ic_sun), contentDescription = null,
                     tint = if (passed) NoorColor.accentPrimary
                            else NoorColor.inkSecondary.copy(alpha = 0.7f),
                     modifier = Modifier.size(10.dp))
            } else {
                Box(
                    Modifier.size(10.dp).background(
                        if (passed) NoorColor.accentPrimary else NoorColor.bgPrimary, CircleShape)
                        .border(1.5.dp,
                                if (passed) NoorColor.accentPrimary
                                else NoorColor.inkSecondary.copy(alpha = 0.4f), CircleShape))
            }
            Spacer(Modifier.width(14.dp))
            Text(entry.displayName(), fontSize = if (isSunrise) 15.sp else 16.sp,
                 color = (if (isSunrise) NoorColor.inkSecondary else NoorColor.inkPrimary)
                     .copy(alpha = if (passed) 0.6f else 1f),
                 modifier = Modifier.weight(1f))
            Text(timeString, fontSize = 15.sp,
                 color = NoorColor.inkSecondary.copy(alpha = if (passed) 0.6f else 1f))
            // Today's fard rows only: tap toggles prayed / not marked;
            // long-press (and TalkBack actions) offer Prayed / Missed / Clear.
            if (markIndex >= 0) {
                PrayerMarkControl(entry.displayName(), markIndex, dayKey, started)
            }
            BellToggle(on = bellOn, prayerName = entry.displayName(), onClick = onBell)
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun PrayerMarkControl(prayerName: String, index: Int, dayKey: String, started: Boolean) {
    val context = LocalContext.current
    val mark = PrayerLogStore.data.mark(index, dayKey)
    var menu by remember { mutableStateOf(false) }
    val prayed = stringResource(R.string.plog_prayed)
    val missed = stringResource(R.string.plog_missed)
    val clear = stringResource(R.string.plog_clear)
    val statusLabel = stringResource(R.string.plog_status)
    val state = stringResource(when (mark) {
        PrayerMark.UNMARKED -> R.string.plog_not_marked
        PrayerMark.PRAYED -> R.string.plog_prayed
        PrayerMark.MISSED -> R.string.plog_missed
    })
    fun set(value: PrayerMark) { if (started) PrayerLogStore.set(context, value, index, dayKey) }
    Box {
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .size(48.dp)
                .clip(CircleShape)
                .combinedClickable(
                    enabled = started, role = Role.Button,
                    onLongClickLabel = "$prayed / $missed / $clear",
                    onLongClick = { menu = true },
                    onClick = { set(if (mark == PrayerMark.PRAYED) PrayerMark.UNMARKED else PrayerMark.PRAYED) })
                .semantics {
                    contentDescription = "$statusLabel: $prayerName"
                    stateDescription = state
                    customActions = listOf(
                        CustomAccessibilityAction(prayed) { set(PrayerMark.PRAYED); true },
                        CustomAccessibilityAction(missed) { set(PrayerMark.MISSED); true },
                        CustomAccessibilityAction(clear) { set(PrayerMark.UNMARKED); true })
                }
        ) {
            val alpha = if (started) 1f else 0.35f
            when (mark) {
                PrayerMark.PRAYED -> Box(Modifier.size(22.dp)
                    .background(NoorColor.accentPrimary.copy(alpha = alpha), CircleShape),
                    contentAlignment = Alignment.Center) {
                    Icon(painterResource(R.drawable.ic_check), contentDescription = null,
                         tint = NoorColor.bgPrimary, modifier = Modifier.size(13.dp))
                }
                PrayerMark.MISSED -> Box(Modifier.size(22.dp)
                    .background(NoorColor.accentGold.copy(alpha = 0.8f * alpha), CircleShape),
                    contentAlignment = Alignment.Center) {
                    Box(Modifier.size(width = 10.dp, height = 2.dp)
                        .background(NoorColor.bgPrimary, RoundedCornerShape(1.dp)))
                }
                PrayerMark.UNMARKED -> Box(Modifier.size(22.dp)
                    .border(1.5.dp, NoorColor.inkSecondary.copy(alpha = 0.5f * alpha), CircleShape))
            }
        }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            DropdownMenuItem(text = { Text(prayed) }, onClick = { set(PrayerMark.PRAYED); menu = false })
            DropdownMenuItem(text = { Text(missed) }, onClick = { set(PrayerMark.MISSED); menu = false })
            DropdownMenuItem(text = { Text(clear) }, onClick = { set(PrayerMark.UNMARKED); menu = false })
        }
    }
}

/// Countdown to the next prayer: "بعد ساعتين و٥ دقائق" / "in 2 hr 5 min".
private fun countdownText(context: android.content.Context, from: Date, to: Date): String {
    val totalMinutes = ((to.time - from.time) / 60_000L).coerceAtLeast(0)
    val hours = totalMinutes / 60
    val minutes = totalMinutes % 60
    if (!isArabicLocale()) {
        val parts = listOfNotNull(
            if (hours > 0) "$hours hr" else null,
            if (minutes > 0) "$minutes min" else null)
        return if (parts.isEmpty()) context.getString(R.string.g1_now)
               else "in " + parts.joinToString(" ")
    }
    val hourPart = when (hours) {
        0L -> null
        1L -> "ساعة"
        2L -> "ساعتين"
        else -> "${hours.toInt().arabicIndic()} ساعات"
    }
    val minutePart = when (minutes) {
        0L -> null
        1L -> "دقيقة"
        2L -> "دقيقتين"
        in 3..10 -> "${minutes.toInt().arabicIndic()} دقائق"
        else -> "${minutes.toInt().arabicIndic()} دقيقة"
    }
    val parts = listOfNotNull(hourPart, minutePart)
    return if (parts.isEmpty()) context.getString(R.string.g1_now)
           else "بعد " + parts.joinToString(" و")
}

@Composable
private fun NextPrayerCard(
    entry: PrayerEntry,
    now: Date,
    timeString: String,
    bellOn: Boolean,
    onBell: () -> Unit,
    sound: AdhanSound,
    onSound: (AdhanSound) -> Unit,
) {
    Column(
        Modifier
            .fillMaxWidth()
            .padding(vertical = 8.dp)
            .background(NoorColor.bgElevated, RoundedCornerShape(18.dp))
            .border(1.dp, NoorColor.accentPrimary.copy(alpha = 0.35f), RoundedCornerShape(18.dp))
            .padding(18.dp)
    ) {
        // Read as one: "Dhuhr, next · in 1 h 20 min, 12:15", then the bell.
        Row(verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.semantics(mergeDescendants = true) {}) {
            Box(Modifier.size(10.dp).background(NoorColor.accentPrimary, CircleShape))
            Spacer(Modifier.width(10.dp))
            Text(entry.displayName(), fontSize = 19.sp, fontWeight = FontWeight.SemiBold,
                 color = NoorColor.inkPrimary)
            Spacer(Modifier.width(10.dp))
            val context = androidx.compose.ui.platform.LocalContext.current
            Text(stringResource(R.string.g1_next_countdown, countdownText(context, now, entry.time)),
                 fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                 color = NoorColor.accentPrimary, modifier = Modifier.weight(1f))
            Text(timeString, fontSize = 19.sp, fontWeight = FontWeight.SemiBold,
                 color = NoorColor.inkPrimary)
            BellToggle(on = bellOn, prayerName = entry.displayName(), onClick = onBell)
        }
        Spacer(Modifier.height(10.dp))
        // Sound chips: tapping stores the choice AND plays a preview.
        Row(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.horizontalScroll(rememberScrollState())
        ) {
            AdhanSound.entries.forEach { choice ->
                val on = choice == sound
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .clip(RoundedCornerShape(50))
                        .background(
                            if (on) NoorColor.stateReciting else NoorColor.bgElevated,
                            RoundedCornerShape(50))
                        .border(1.dp,
                                if (on) NoorColor.accentPrimary.copy(alpha = 0.5f)
                                else NoorColor.inkSecondary.copy(alpha = 0.25f),
                                RoundedCornerShape(50))
                        .selectable(selected = on, role = Role.RadioButton) { onSound(choice) }
                        .heightIn(min = 44.dp)
                        .padding(horizontal = 13.dp, vertical = 7.dp)
                ) {
                    if (choice.rawRes != null) {
                        Icon(painterResource(R.drawable.ic_speaker), contentDescription = null,
                             tint = if (on) NoorColor.accentPrimary else NoorColor.inkSecondary,
                             modifier = Modifier.size(12.dp))
                        Spacer(Modifier.width(5.dp))
                    }
                    Text(stringResource(choice.nameRes), fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
                         color = if (on) NoorColor.accentPrimary else NoorColor.inkSecondary)
                }
            }
        }
    }
}

@Composable
private fun CardRow(icon: Int, tint: androidx.compose.ui.graphics.Color,
                    title: String, subtitle: String, onClick: () -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(NoorColor.bgElevated, RoundedCornerShape(16.dp))
            .clickable(onClick = onClick)
            .padding(16.dp)
    ) {
        Icon(painterResource(icon), contentDescription = null, tint = tint,
             modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                 color = NoorColor.inkPrimary)
            Spacer(Modifier.height(2.dp))
            Text(subtitle, fontSize = 13.sp, color = NoorColor.inkSecondary)
        }
        // Disclosure points forward: LEFT in RTL, RIGHT in LTR.
        Icon(painterResource(NoorIcons.chevronForward()), contentDescription = null,
             tint = NoorColor.inkSecondary.copy(alpha = 0.6f),
             modifier = Modifier.size(16.dp))
    }
}

/// Adhan sound list — tapping a row selects it AND plays it immediately,
/// like the iOS AdhanSoundPickerView.
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AdhanSoundSheet(
    selected: AdhanSound,
    onSelect: (AdhanSound) -> Unit,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = NoorColor.bgPrimary) {
        Column(Modifier.padding(horizontal = 16.dp).padding(bottom = 24.dp)) {
            Text(stringResource(R.string.g1_adhan_sound), fontSize = 18.sp, fontWeight = FontWeight.Bold,
                 color = NoorColor.inkPrimary)
            Spacer(Modifier.height(4.dp))
            Text(stringResource(R.string.g1_tap_to_hear), fontSize = 13.sp, color = NoorColor.inkSecondary)
            Spacer(Modifier.height(10.dp))
            AdhanSound.entries.forEach { choice ->
                val on = choice == selected
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 2.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(
                            if (on) NoorColor.stateReciting else NoorColor.bgPrimary,
                            RoundedCornerShape(12.dp))
                        .selectable(selected = on, role = Role.RadioButton) { onSelect(choice) }
                        .padding(horizontal = 12.dp, vertical = 12.dp)
                ) {
                    Icon(
                        painterResource(when {
                            choice.rawRes != null -> R.drawable.ic_play
                            choice == AdhanSound.BELL -> R.drawable.ic_bell
                            else -> R.drawable.ic_bell_off
                        }),
                        contentDescription = null,
                        tint = if (choice.rawRes != null) NoorColor.accentPrimary
                               else NoorColor.inkSecondary,
                        modifier = Modifier.size(22.dp))
                    Spacer(Modifier.width(12.dp))
                    Text(stringResource(choice.nameRes), fontSize = 16.sp,
                         fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal,
                         color = NoorColor.inkPrimary, modifier = Modifier.weight(1f))
                    if (on) {
                        Icon(painterResource(R.drawable.ic_check), contentDescription = null,
                             tint = NoorColor.accentPrimary, modifier = Modifier.size(16.dp))
                    }
                }
            }
        }
    }
}

/// Plays a bundled adhan clip when a sound is tapped, so the choice can be
/// made by ear. Stopped when the picker/screen goes away.
///
/// Never a second voice: starting a preview pauses the recitation and stops
/// any athkar recording, and `NoorPlayer` / `AthkarPlayer` call [stop] when
/// THEY start — player to player, so it holds with no screen composed.
object AdhanPreview {
    private var player: MediaPlayer? = null
    private var appContext: Context? = null
    private var hasFocus = false

    // Same stream as the real adhan (ALARM), so the preview is audible in
    // silent mode and previews the volume the adhan will actually use.
    private val attrs = android.media.AudioAttributes.Builder()
        .setUsage(android.media.AudioAttributes.USAGE_ALARM)
        .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MUSIC)
        .build()
    private val focusListener = android.media.AudioManager.OnAudioFocusChangeListener { change ->
        // A clip of a few seconds: any loss simply ends it.
        if (change < 0) stop()
    }
    private val focusRequest: android.media.AudioFocusRequest by lazy {
        android.media.AudioFocusRequest.Builder(android.media.AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
            .setAudioAttributes(attrs)
            .setOnAudioFocusChangeListener(
                focusListener, android.os.Handler(android.os.Looper.getMainLooper()))
            .build()
    }

    fun play(context: Context, sound: AdhanSound) {
        stop()
        val res = sound.rawRes ?: return
        appContext = context.applicationContext
        // Explicit, before asking for focus: pause() clears the reciter's
        // auto-resume flag, so it stays paused once the clip has ended.
        if (NoorPlayer.isPlaying) NoorPlayer.pause()
        AthkarPlayer.stop()
        val manager = context.getSystemService(android.media.AudioManager::class.java)
        if (manager != null) {
            // Refused (e.g. a phone call): do not play over it.
            if (manager.requestAudioFocus(focusRequest) !=
                android.media.AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return
            hasFocus = true
        }
        player = MediaPlayer.create(context, res, attrs, 0)?.apply {
            setOnCompletionListener { stop() }
            start()
        }
        if (player == null) stop()
    }

    fun stop() {
        player?.release()
        player = null
        if (hasFocus) {
            hasFocus = false
            appContext?.getSystemService(android.media.AudioManager::class.java)
                ?.abandonAudioFocusRequest(focusRequest)
        }
    }
}
