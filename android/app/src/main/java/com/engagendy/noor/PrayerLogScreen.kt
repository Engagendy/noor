package com.engagendy.noor

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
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
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.GregorianCalendar
import java.util.Locale

private val FARD_NAME_RES = listOf(R.string.g1_fajr, R.string.g1_dhuhr, R.string.g1_asr,
                                    R.string.g1_maghrib, R.string.g1_isha)

@Composable
private fun PrayerMark.title(): String = stringResource(when (this) {
    PrayerMark.UNMARKED -> R.string.plog_not_marked
    PrayerMark.PRAYED -> R.string.plog_prayed
    PrayerMark.MISSED -> R.string.plog_missed
})

/// One small mark: filled = prayed, gold = missed, outline = not marked.
/// Missed is deliberately not red — this is a quiet ledger, not a verdict.
@Composable
fun PrayerMarkDot(mark: PrayerMark, size: Dp = 8.dp) {
    val base = Modifier.size(size)
    when (mark) {
        PrayerMark.PRAYED -> Box(base.background(NoorColor.accentPrimary, CircleShape))
        PrayerMark.MISSED -> Box(base.background(NoorColor.accentGold.copy(alpha = 0.75f), CircleShape))
        PrayerMark.UNMARKED -> Box(base.border(1.dp, NoorColor.inkSecondary.copy(alpha = 0.4f), CircleShape))
    }
}

/// Five dots for one day (log grid + Today). Decorative: callers describe it.
@Composable
fun PrayerDotsRow(marks: List<PrayerMark>, size: Dp = 8.dp, spacing: Dp = 4.dp) {
    Row(horizontalArrangement = Arrangement.spacedBy(spacing)) {
        marks.forEach { PrayerMarkDot(it, size) }
    }
}

private fun gregorianWeekStart(date: Date): Calendar {
    val first = Calendar.getInstance().firstDayOfWeek
    return GregorianCalendar().apply {
        time = date
        set(Calendar.HOUR_OF_DAY, 12); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0)
        while (get(Calendar.DAY_OF_WEEK) != first) add(Calendar.DAY_OF_YEAR, -1)
    }
}

/// Prayer log: a five-week grid (tap a day to edit it), the make-up (qada)
/// counts, and a quiet "days with all five" stat. All data stays on device.
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PrayerLogScreen(prefs: PrayerPrefs, onClose: () -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    BackHandler(onBack = onClose)
    var editingDay by remember { mutableStateOf<Date?>(null) }
    var showCounts by remember { mutableStateOf(false) }
    var nowMillis by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) {
        while (true) {
            nowMillis = System.currentTimeMillis()
            kotlinx.coroutines.delay(60_000L - nowMillis % 60_000L + 250)
        }
    }
    val now = Date(nowMillis)
    val data = PrayerLogStore.data
    val todayKey = PrayerLogData.dayKey(now)

    /// A prayer can be marked once its time has started: earlier days are
    /// open, today only up to the prayers that have begun, the future never.
    fun canMark(prayer: Int, date: Date): Boolean {
        val key = PrayerLogData.dayKey(date)
        if (key < todayKey) return true
        if (key > todayKey) return false
        val entry = PrayerEngine.today(prefs, now).firstOrNull { it.key == FARD_KEYS[prayer] }
            ?: return false
        return !entry.time.after(now)
    }

    Column(modifier.fillMaxSize().background(NoorColor.bgPrimary)) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp)
        ) {
            Text(stringResource(R.string.plog_title), fontSize = 24.sp, fontWeight = FontWeight.Bold,
                 color = NoorColor.inkPrimary, modifier = Modifier.weight(1f))
            Text(stringResource(R.string.g1_done), fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                 color = NoorColor.accentPrimary,
                 modifier = Modifier
                     .heightIn(min = 48.dp).widthIn(min = 48.dp)
                     .clip(RoundedCornerShape(12.dp))
                     .clickable(role = Role.Button, onClick = onClose)
                     .padding(horizontal = 12.dp, vertical = 13.dp))
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 20.dp)) {
            Text(stringResource(R.string.plog_note), fontSize = 13.sp, color = NoorColor.inkSecondary)
            Spacer(Modifier.height(14.dp))
            MonthGrid(now, todayKey, data, onDay = { editingDay = it })
            Spacer(Modifier.height(20.dp))
            StatsCard(now, data)
            Spacer(Modifier.height(20.dp))
            QadaSection(data, onMadeUp = { PrayerLogStore.madeUpOne(context, it) },
                        onEdit = { showCounts = true })
            Spacer(Modifier.height(24.dp))
        }
    }

    editingDay?.let { date ->
        ModalBottomSheet(onDismissRequest = { editingDay = null }, containerColor = NoorColor.bgPrimary) {
            DayEditor(date, data, canMark = { canMark(it, date) },
                      onMark = { prayer, mark ->
                          PrayerLogStore.set(context, mark, prayer, PrayerLogData.dayKey(date))
                      })
        }
    }
    if (showCounts) {
        ModalBottomSheet(onDismissRequest = { showCounts = false }, containerColor = NoorColor.bgPrimary) {
            CountsEditor(data, onSet = { prayer, count -> PrayerLogStore.setOwed(context, prayer, count) })
        }
    }
}

@Composable
private fun MonthGrid(now: Date, todayKey: String, data: PrayerLogData, onDay: (Date) -> Unit) {
    // Five weeks ending with the week that contains today, aligned to the
    // locale's first weekday so the weekday header is honest.
    val start = remember(todayKey) {
        gregorianWeekStart(now).apply { add(Calendar.DAY_OF_YEAR, -28) }
    }
    val weekdayFormat = remember { SimpleDateFormat("EEEEE", Locale.getDefault()) }
    val a11yFormat = remember { SimpleDateFormat("EEEE d MMMM", Locale.getDefault()) }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (d in 0..6) {
                val date = (start.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, d) }.time
                Text(weekdayFormat.format(date), fontSize = 11.sp, fontWeight = FontWeight.SemiBold,
                     color = NoorColor.inkSecondary, textAlign = TextAlign.Center,
                     modifier = Modifier.weight(1f).clearAndSetSemantics {})
            }
        }
        for (week in 0..4) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                for (d in 0..6) {
                    val cal = (start.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, week * 7 + d) }
                    val date = cal.time
                    val key = PrayerLogData.dayKey(date)
                    val future = key > todayKey
                    val today = key == todayKey
                    val marks = data.marks(key)
                    val prayed = marks.count { it == PrayerMark.PRAYED }
                    val label = a11yFormat.format(date) + ", " +
                        stringResource(R.string.plog_n_of_5, prayed.localizedDigits())
                    val shape = RoundedCornerShape(10.dp)
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.Center,
                        modifier = Modifier
                            .weight(1f)
                            .heightIn(min = 56.dp)
                            .clip(shape)
                            .background(NoorColor.bgElevated.copy(alpha = if (future) 0.35f else 1f), shape)
                            .border(1.dp, if (today) NoorColor.accentPrimary.copy(alpha = 0.5f)
                                          else Color.Transparent, shape)
                            .clickable(enabled = !future, role = Role.Button) { onDay(date) }
                            .semantics { contentDescription = label }
                    ) {
                        Text(cal.get(Calendar.DAY_OF_MONTH).localizedDigits(), fontSize = 13.sp,
                             fontWeight = if (today) FontWeight.Bold else FontWeight.SemiBold,
                             color = (if (today) NoorColor.accentPrimary else NoorColor.inkPrimary)
                                 .copy(alpha = if (future) 0.35f else 1f))
                        Spacer(Modifier.height(5.dp))
                        PrayerDotsRow(marks.take(3), size = 5.dp, spacing = 3.dp)
                        Spacer(Modifier.height(3.dp))
                        PrayerDotsRow(marks.drop(3), size = 5.dp, spacing = 3.dp)
                    }
                }
            }
        }
    }
}

@Composable
private fun StatsCard(now: Date, data: PrayerLogData) {
    val todayKey = PrayerLogData.dayKey(now)
    val weekKeys = remember(todayKey) {
        val c = gregorianWeekStart(now)
        buildList {
            while (PrayerLogData.dayKey(c.time) <= todayKey) {
                add(PrayerLogData.dayKey(c.time)); c.add(Calendar.DAY_OF_YEAR, 1)
            }
        }
    }
    val monthKeys = remember(todayKey) {
        val c = GregorianCalendar().apply { time = now; set(Calendar.DAY_OF_MONTH, 1) }
        buildList {
            while (PrayerLogData.dayKey(c.time) <= todayKey) {
                add(PrayerLogData.dayKey(c.time)); c.add(Calendar.DAY_OF_YEAR, 1)
            }
        }
    }
    Column(
        Modifier.fillMaxWidth()
            .background(NoorColor.bgElevated, RoundedCornerShape(16.dp))
            .padding(16.dp)
            .semantics(mergeDescendants = true) {}
    ) {
        Text(stringResource(R.string.plog_stat_title), fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
             color = NoorColor.inkPrimary)
        Spacer(Modifier.height(8.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(24.dp)) {
            StatFigure(data.completeDays(weekKeys), stringResource(R.string.plog_this_week))
            StatFigure(data.completeDays(monthKeys), stringResource(R.string.plog_this_month))
        }
    }
}

@Composable
private fun StatFigure(value: Int, label: String) {
    Column {
        Text(value.localizedDigits(), fontSize = 24.sp, fontWeight = FontWeight.SemiBold,
             color = NoorColor.accentPrimary)
        Text(label, fontSize = 13.sp, color = NoorColor.inkSecondary)
    }
}

@Composable
private fun QadaSection(data: PrayerLogData, onMadeUp: (Int) -> Unit, onEdit: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
        Text(stringResource(R.string.plog_qada_title), fontSize = 17.sp, fontWeight = FontWeight.SemiBold,
             color = NoorColor.inkPrimary, modifier = Modifier.weight(1f))
        Text(stringResource(R.string.plog_edit_counts), fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
             color = NoorColor.accentPrimary,
             modifier = Modifier
                 .heightIn(min = 48.dp)
                 .clip(RoundedCornerShape(12.dp))
                 .clickable(role = Role.Button, onClick = onEdit)
                 .padding(horizontal = 8.dp, vertical = 13.dp))
    }
    Spacer(Modifier.height(6.dp))
    Column(Modifier.fillMaxWidth().background(NoorColor.bgElevated, RoundedCornerShape(16.dp))) {
        for (prayer in 0..4) {
            val owed = data.owed(prayer)
            val name = stringResource(FARD_NAME_RES[prayer])
            if (prayer > 0) HorizontalDivider(color = NoorColor.inkSecondary.copy(alpha = 0.15f))
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(start = 16.dp, end = 4.dp)
            ) {
                Text(name, fontSize = 16.sp, color = NoorColor.inkPrimary, modifier = Modifier.weight(1f))
                Text(owed.localizedDigits(), fontSize = 18.sp, fontWeight = FontWeight.SemiBold,
                     color = if (owed == 0) NoorColor.inkSecondary else NoorColor.inkPrimary,
                     modifier = Modifier.padding(horizontal = 8.dp).semantics {
                         contentDescription = name + ", " +
                             "${owed.localizedDigits()}"
                     })
                val madeUp = stringResource(R.string.plog_made_up_one)
                Text(madeUp, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                     color = if (owed == 0) NoorColor.inkSecondary.copy(alpha = 0.5f)
                             else NoorColor.accentPrimary,
                     modifier = Modifier
                         .heightIn(min = 48.dp)
                         .clip(RoundedCornerShape(12.dp))
                         .clickable(enabled = owed > 0, role = Role.Button) { onMadeUp(prayer) }
                         .padding(horizontal = 12.dp, vertical = 14.dp)
                         .semantics { contentDescription = "$madeUp, $name" })
            }
        }
    }
}

@Composable
private fun DayEditor(date: Date, data: PrayerLogData, canMark: (Int) -> Boolean,
                      onMark: (Int, PrayerMark) -> Unit) {
    val key = PrayerLogData.dayKey(date)
    val title = remember(date) { SimpleDateFormat("EEEE d MMMM", Locale.getDefault()).format(date) }
    Column(Modifier.padding(horizontal = 16.dp).padding(bottom = 24.dp)) {
        Text(title, fontSize = 18.sp, fontWeight = FontWeight.Bold, color = NoorColor.inkPrimary)
        Spacer(Modifier.height(10.dp))
        for (prayer in 0..4) {
            val enabled = canMark(prayer)
            val current = data.mark(prayer, key)
            Text(stringResource(FARD_NAME_RES[prayer]), fontSize = 16.sp,
                 color = NoorColor.inkPrimary.copy(alpha = if (enabled) 1f else 0.4f),
                 modifier = Modifier.padding(top = 6.dp, bottom = 4.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                PrayerMark.entries.forEach { mark ->
                    val on = mark == current
                    val shape = RoundedCornerShape(50)
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .weight(1f)
                            .heightIn(min = 48.dp)
                            .clip(shape)
                            .background(if (on) NoorColor.stateReciting else NoorColor.bgElevated, shape)
                            .border(1.dp, if (on) NoorColor.accentPrimary.copy(alpha = 0.5f)
                                          else NoorColor.inkSecondary.copy(alpha = 0.25f), shape)
                            .selectable(selected = on, enabled = enabled, role = Role.RadioButton) {
                                onMark(prayer, mark)
                            }
                            .padding(horizontal = 6.dp)
                    ) {
                        Text(mark.title(), fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                             textAlign = TextAlign.Center, maxLines = 2,
                             color = (if (on) NoorColor.accentPrimary else NoorColor.inkSecondary)
                                 .copy(alpha = if (enabled) 1f else 0.4f))
                    }
                }
            }
        }
    }
}

@Composable
private fun CountsEditor(data: PrayerLogData, onSet: (Int, Int) -> Unit) {
    Column(Modifier.padding(horizontal = 16.dp).padding(bottom = 24.dp)) {
        Text(stringResource(R.string.plog_edit_counts), fontSize = 18.sp, fontWeight = FontWeight.Bold,
             color = NoorColor.inkPrimary)
        Spacer(Modifier.height(4.dp))
        Text(stringResource(R.string.plog_counts_footer), fontSize = 13.sp, color = NoorColor.inkSecondary)
        Spacer(Modifier.height(10.dp))
        for (prayer in 0..4) {
            val owed = data.owed(prayer)
            val name = stringResource(FARD_NAME_RES[prayer])
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text(name, fontSize = 16.sp, color = NoorColor.inkPrimary, modifier = Modifier.weight(1f))
                StepButton("−", "${stringResource(R.string.plog_decrease)}, $name", owed > 0) {
                    onSet(prayer, owed - 1)
                }
                Text(owed.localizedDigits(), fontSize = 18.sp, fontWeight = FontWeight.SemiBold,
                     color = NoorColor.inkPrimary, textAlign = TextAlign.Center,
                     modifier = Modifier.widthIn(min = 56.dp))
                StepButton("+", "${stringResource(R.string.plog_increase)}, $name",
                           owed < PrayerLogData.MAX_QADA) { onSet(prayer, owed + 1) }
            }
        }
    }
}

@Composable
private fun StepButton(symbol: String, description: String, enabled: Boolean, onClick: () -> Unit) {
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(48.dp)
            .clip(CircleShape)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics { contentDescription = description }
    ) {
        Text(symbol, fontSize = 22.sp, color = NoorColor.accentPrimary.copy(alpha = if (enabled) 1f else 0.35f),
             modifier = Modifier.clearAndSetSemantics {})
    }
}
