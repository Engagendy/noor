package com.engagendy.noor

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.text.Layout
import android.text.StaticLayout
import android.text.TextDirectionHeuristics
import android.text.TextPaint
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.res.ResourcesCompat
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.GlanceTheme
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalSize
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.appwidget.updateAll
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import java.text.SimpleDateFormat
import java.time.LocalDate
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/// Widget palette — 1:1 with the iOS Widgets/NoorWidgets.swift WidgetTheme.
/// The prayer widget is "emerald night": a deep emerald gradient, gold for
/// what matters now, cream for the rest. The daily ayah stays on paper.
private object WTheme {
    val paper = Color(0xFFFAF6EE)
    val inkSecondary = Color(0xFF5C6670)
    val gold = Color(0xFFB98A2F)
    val emeraldTop = 0xFF13443B.toInt()
    val emeraldBottom = 0xFF08211C.toInt()
    val nightGold = Color(0xFFD8B25E)
    val cream = Color(0xFFF3EBDD)
    val creamDim = Color(0x73F3EBDD)       // passed prayers, 45 %
    val creamSoft = Color(0xB3F3EBDD)      // tile labels, 70 %
    val creamFaint = Color(0x9EF3EBDD)     // city, 62 %
    val goldPill = Color(0x29D8B25E)       // next-prayer row, 16 %
    val goldRule = Color(0x47D8B25E)       // divider, 28 %
}

private fun Color.provider() = ColorProvider(this)

private data class WidgetPrayer(
    val name: String,
    val time: String,
    val isNext: Boolean,
    val isPassed: Boolean,
    /// Shorouk: listed, never the "next prayer" (as in the app).
    val isSunrise: Boolean,
)

private data class NextPrayerData(
    val city: String,
    val nextName: String,
    /// Time left, "h:mm".
    val countdown: String,
    /// The day's timeline: the five prayers with Shorouk after Fajr.
    val times: List<WidgetPrayer>,
)

/// Same engine + prefs the app uses (PrayerPrefs city/method/madhab).
private fun computeNextPrayer(context: Context): NextPrayerData {
    val prefs = PrayerPrefs(context)
    val city = prefs.location
    val now = Date()
    val todayEntries = PrayerEngine.today(prefs, now)
    // After Isha there is no remaining prayer today: fall back to tomorrow and
    // draw tomorrow's rows too, so the highlighted row is the one in the header.
    val todayNext = PrayerEngine.next(todayEntries, now)
    val tomorrow = if (todayNext == null) Date(now.time + 86_400_000L) else null
    val next = todayNext ?: tomorrow?.let { PrayerEngine.today(prefs, it).firstOrNull() }
    val timeline = PrayerEngine.timeline(prefs, tomorrow ?: now)
    val formatter = SimpleDateFormat("h:mm", Locale.getDefault()).apply {
        timeZone = TimeZone.getTimeZone(city.timeZone)
    }
    if (next == null) {
        // High-latitude polar day/night: the engine has no times to show.
        return NextPrayerData(
            city = city.displayName(),
            nextName = context.getString(R.string.prayer_high_latitude_short),
            countdown = "",
            times = emptyList())
    }
    val remainingMinutes = ((next.time.time - now.time) / 60_000L).coerceAtLeast(0)
    val clock = "${(remainingMinutes / 60).toInt().localizedDigits()}:" +
        String.format(java.util.Locale.ROOT, "%02d", remainingMinutes % 60).map {
            if (it.isDigit() && isArabicLocale()) '٠' + (it - '0') else it
        }.joinToString("")
    return NextPrayerData(
        city = city.displayName(),
        nextName = next.displayName(context),
        countdown = clock,
        times = timeline.map {
            val isNext = it.key == next.key
            WidgetPrayer(
                name = it.displayName(context),
                time = formatter.format(it.time),
                isNext = isNext,
                isPassed = !isNext && !it.time.after(now),
                isSunrise = it.key == PrayerEngine.SUNRISE_KEY)
        })
}

/// The emerald-night background, drawn once per widget size: the gradient,
/// a soft gold glow in the top corner and the app's eight-point star
/// lattice at a whisper (iOS EmeraldNightBackground). A bitmap because
/// Glance has neither gradients nor custom drawing.
private fun emeraldBackground(context: Context, size: DpSize): Bitmap {
    val scale = context.resources.displayMetrics.density.coerceAtMost(2f)
    val w = (size.width.value * scale).toInt().coerceAtLeast(1)
    val h = (size.height.value * scale).toInt().coerceAtLeast(1)
    val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bitmap)
    val radius = 22f * scale
    val rect = android.graphics.RectF(0f, 0f, w.toFloat(), h.toFloat())
    val clip = android.graphics.Path().apply { addRoundRect(rect, radius, radius, android.graphics.Path.Direction.CW) }
    canvas.clipPath(clip)
    canvas.drawRect(rect, android.graphics.Paint().apply {
        shader = android.graphics.LinearGradient(
            0f, 0f, w.toFloat(), h.toFloat(), WTheme.emeraldTop, WTheme.emeraldBottom,
            android.graphics.Shader.TileMode.CLAMP)
    })
    // Gold glow from the top corner where the line starts (right in RTL).
    val glowX = if (isArabicLocale()) 0f else w.toFloat()
    canvas.drawRect(rect, android.graphics.Paint().apply {
        shader = android.graphics.RadialGradient(
            glowX, 0f, 170f * scale, 0x29D8B25E, 0x00D8B25E,
            android.graphics.Shader.TileMode.CLAMP)
    })
    // Star lattice: offset rows of eight-point stars (two squares at 45°).
    val tile = 44f * scale
    val stroke = android.graphics.Paint().apply {
        style = android.graphics.Paint.Style.STROKE
        strokeWidth = 0.8f * scale
        color = 0x0DD8B25E
        isAntiAlias = true
    }
    var row = 0
    var y = -tile / 2
    while (y < h + tile) {
        var x = -tile / 2 + if (row % 2 == 0) 0f else tile / 2
        while (x < w + tile) {
            val half = tile * 0.82f / 2
            val cx = x + half
            val cy = y + half
            val s = half * 0.72f
            canvas.drawRect(cx - s, cy - s, cx + s, cy + s, stroke)
            canvas.save()
            canvas.rotate(45f, cx, cy)
            canvas.drawRect(cx - s, cy - s, cx + s, cy + s, stroke)
            canvas.restore()
            x += tile
        }
        y += tile
        row++
    }
    return bitmap
}

/// Next-prayer widget: every size shows the whole day (Shorouk included) —
/// a list when narrow, six tiles when wide.
class NextPrayerWidget : GlanceAppWidget() {
    companion object {
        private val TALL = DpSize(120.dp, 165.dp)
        private val WIDE = DpSize(250.dp, 110.dp)
    }

    // Exact: the background bitmap is drawn at the widget's real size, so
    // the lattice never stretches, and the layout picks by the true size.
    override val sizeMode = SizeMode.Exact

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val data = withContext(Dispatchers.IO) { computeNextPrayer(context) }
        provideContent {
            GlanceTheme {
                val size = LocalSize.current
                val background = androidx.compose.runtime.remember(size) {
                    emeraldBackground(context, size)
                }
                Box(
                    GlanceModifier
                        .fillMaxSize()
                        .cornerRadius(22.dp)
                        .clickable(actionStartActivity(DeepLink.intent(context, "noor://prayer")))
                ) {
                    Image(
                        provider = ImageProvider(background),
                        contentDescription = null,
                        contentScale = androidx.glance.layout.ContentScale.FillBounds,
                        modifier = GlanceModifier.fillMaxSize())
                    if (size.width >= WIDE.width) WideTilesWidget(context, data)
                    else ListWidget(data, compact = size.height < TALL.height)
                }
            }
        }
    }
}

/// Narrow: next prayer + countdown, then the day as a list.
@androidx.compose.runtime.Composable
private fun ListWidget(data: NextPrayerData, compact: Boolean) {
    // A short 2×2 cell still fits all six rows: smaller type, no row padding.
    val rowSize = if (compact) 10.sp else 12.sp
    val rowPad = if (compact) 0.dp else 2.dp
    Column(GlanceModifier.fillMaxSize().padding(horizontal = 12.dp, vertical = if (compact) 8.dp else 11.dp)) {
        Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(
                data.nextName,
                maxLines = 1,
                style = TextStyle(color = WTheme.cream.provider(), fontSize = 13.sp,
                                  fontWeight = FontWeight.Bold))
            Spacer(GlanceModifier.defaultWeight())
            Text(
                data.countdown,
                style = TextStyle(color = WTheme.nightGold.provider(), fontSize = 13.sp,
                                  fontWeight = FontWeight.Bold))
        }
        Spacer(GlanceModifier.height(if (compact) 3.dp else 5.dp))
        Box(GlanceModifier.fillMaxWidth().height(1.dp).background(WTheme.goldRule.provider())) {}
        Spacer(GlanceModifier.height(if (compact) 2.dp else 4.dp))
        data.times.forEach { item ->
            val color = when {
                item.isNext -> WTheme.nightGold
                item.isPassed -> WTheme.creamDim
                else -> WTheme.cream
            }
            val weight = if (item.isNext) FontWeight.Bold else FontWeight.Medium
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = GlanceModifier
                    .fillMaxWidth()
                    .cornerRadius(5.dp)
                    .background((if (item.isNext) WTheme.goldPill else Color.Transparent).provider())
                    .padding(horizontal = 5.dp, vertical = rowPad)
            ) {
                if (item.isSunrise) {
                    Image(
                        ImageProvider(R.drawable.ic_sun), contentDescription = null,
                        colorFilter = androidx.glance.ColorFilter.tint(WTheme.nightGold.provider()),
                        modifier = GlanceModifier.width(9.dp).height(9.dp))
                    Spacer(GlanceModifier.width(3.dp))
                }
                Text(item.name, maxLines = 1,
                     style = TextStyle(color = color.provider(), fontSize = rowSize, fontWeight = weight))
                Spacer(GlanceModifier.defaultWeight())
                Text(item.time,
                     style = TextStyle(color = color.provider(), fontSize = rowSize, fontWeight = weight))
            }
        }
    }
}

/// Wide: "Next prayer" label, name + countdown and the city on top; the
/// whole day as six tiles, the next one gold-framed.
@androidx.compose.runtime.Composable
private fun WideTilesWidget(context: Context, data: NextPrayerData) {
    Column(GlanceModifier.fillMaxSize().padding(14.dp)) {
        Row(GlanceModifier.fillMaxWidth()) {
            Column {
                Text(
                    context.getString(R.string.widget_next_prayer_label),
                    style = TextStyle(color = WTheme.nightGold.provider(), fontSize = 10.sp,
                                      fontWeight = FontWeight.Bold))
                Row(verticalAlignment = Alignment.Bottom) {
                    Text(
                        data.nextName,
                        maxLines = 1,
                        style = TextStyle(color = WTheme.cream.provider(), fontSize = 19.sp,
                                          fontWeight = FontWeight.Bold))
                    Spacer(GlanceModifier.width(8.dp))
                    Text(
                        data.countdown,
                        style = TextStyle(color = WTheme.nightGold.provider(), fontSize = 15.sp,
                                          fontWeight = FontWeight.Medium))
                }
            }
            Spacer(GlanceModifier.defaultWeight())
            Column(horizontalAlignment = Alignment.End) {
                Image(
                    ImageProvider(R.drawable.ic_moon), contentDescription = null,
                    colorFilter = androidx.glance.ColorFilter.tint(WTheme.nightGold.provider()),
                    modifier = GlanceModifier.width(14.dp).height(14.dp))
                Spacer(GlanceModifier.height(3.dp))
                Text(data.city, maxLines = 1,
                     style = TextStyle(color = WTheme.creamFaint.provider(), fontSize = 11.sp))
            }
        }
        Spacer(GlanceModifier.defaultWeight())
        // No spacers between the tiles: a Glance Row keeps at most ten
        // children, and six tiles with five gaps silently lost Isha. Each
        // tile carries its own side padding instead.
        Row(GlanceModifier.fillMaxWidth()) {
            data.times.forEach { item ->
                val labelColor = when {
                    item.isNext -> WTheme.nightGold
                    item.isPassed -> WTheme.creamDim
                    else -> WTheme.creamSoft
                }
                val timeColor = when {
                    item.isNext -> WTheme.nightGold
                    item.isPassed -> WTheme.creamDim
                    else -> WTheme.cream
                }
                Box(GlanceModifier.defaultWeight().padding(horizontal = 2.dp)) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    modifier = GlanceModifier
                        .fillMaxWidth()
                        .background(ImageProvider(
                            if (item.isNext) R.drawable.widget_tile_next else R.drawable.widget_tile))
                        .padding(vertical = 8.dp)
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (item.isSunrise) {
                            Image(
                                ImageProvider(R.drawable.ic_sun), contentDescription = null,
                                colorFilter = androidx.glance.ColorFilter.tint(labelColor.provider()),
                                modifier = GlanceModifier.width(8.dp).height(8.dp))
                            Spacer(GlanceModifier.width(2.dp))
                        }
                        Text(item.name, maxLines = 1,
                             style = TextStyle(color = labelColor.provider(), fontSize = 10.sp,
                                               fontWeight = if (item.isNext) FontWeight.Bold else FontWeight.Medium))
                    }
                    Text(item.time, maxLines = 1,
                         style = TextStyle(color = timeColor.provider(), fontSize = 14.sp,
                                           fontWeight = FontWeight.Bold))
                }
                }
            }
        }
    }
}

class NextPrayerWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = NextPrayerWidget()

    override fun onEnabled(context: Context) {
        super.onEnabled(context)
        AdhanScheduler.scheduleWidgetRefresh(context)
    }

    override fun onDisabled(context: Context) {
        super.onDisabled(context)
        AdhanScheduler.scheduleWidgetRefresh(context)
    }
}

// MARK: — Daily ayah

private data class DailyAyahData(
    val bitmap: Bitmap?,
    val reference: String,
    /// Deep link to this exact ayah (the reader opens at it).
    val url: String = "noor://today",
)

/// Same deterministic pick as the Today card and iOS DailyAyahWidget:
/// (dayOfYear·271 + year) mod verse count — text only from the verified DB.
private fun computeDailyAyah(context: Context, widthPx: Int): DailyAyahData {
    val db = QuranDb.get(context)
    val today = LocalDate.now()
    val index = (today.dayOfYear * 271 + today.year) % maxOf(db.verseCount(), 1)
    val (verse, surahName) = db.verseAt(index) ?: return DailyAyahData(null, "")
    val name = if (isArabicLocale()) surahName
        else db.surahs().firstOrNull { it.id == verse.surahId }?.nameTransliterated ?: surahName
    return DailyAyahData(
        bitmap = renderQuranBitmap(context, verse.text, widthPx),
        reference = "$name ${verse.surahId.localizedDigits()}:${verse.ayah.localizedDigits()}",
        url = DeepLink.quranUrl(verse.surahId, verse.ayah))
}

/// Glance can't use custom fonts, so the ayah renders to a bitmap with the
/// bundled Amiri Quran font (the only verified flow-mode font — CLAUDE.md).
private fun renderQuranBitmap(context: Context, text: String, widthPx: Int): Bitmap? {
    val typeface = ResourcesCompat.getFont(context, R.font.amiri_quran) ?: return null
    val maxHeightPx = (widthPx * 0.62f).toInt()
    var textSize = widthPx / 13f
    var layout: StaticLayout
    do {
        val paint = TextPaint().apply {
            this.typeface = typeface
            this.textSize = textSize
            color = android.graphics.Color.argb(0xFF, 0x1F, 0x29, 0x33) // ink
            isAntiAlias = true
        }
        layout = StaticLayout.Builder
            .obtain(text, 0, text.length, paint, widthPx)
            .setAlignment(Layout.Alignment.ALIGN_NORMAL)
            .setTextDirection(TextDirectionHeuristics.RTL)
            .setLineSpacing(0f, 1.35f)
            .build()
        textSize *= 0.88f
    } while (layout.height > maxHeightPx && textSize > 8f)
    val bitmap = Bitmap.createBitmap(widthPx, layout.height, Bitmap.Config.ARGB_8888)
    layout.draw(Canvas(bitmap))
    return bitmap
}

/// Daily ayah on paper (iOS design 6.7): gold label, ayah, reference.
class DailyAyahWidget : GlanceAppWidget() {
    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val data = withContext(Dispatchers.IO) { computeDailyAyah(context, 760) }
        provideContent {
            GlanceTheme {
                Column(
                    modifier = GlanceModifier
                        .fillMaxSize()
                        // Paper with a gold hairline frame inset from the edge,
                        // like the border of a printed mushaf page (iOS).
                        .background(ImageProvider(R.drawable.widget_paper_frame))
                        .cornerRadius(18.dp)
                        .clickable(actionStartActivity(DeepLink.intent(context, data.url)))
                        .padding(16.dp)
                ) {
                    Text(
                        context.getString(R.string.g1_daily_ayah),
                        style = TextStyle(
                            color = WTheme.gold.provider(),
                            fontSize = 10.sp,
                            fontWeight = FontWeight.Bold))
                    Spacer(GlanceModifier.defaultWeight())
                    data.bitmap?.let {
                        Image(
                            provider = ImageProvider(it),
                            contentDescription = data.reference,
                            modifier = GlanceModifier.fillMaxWidth())
                    }
                    Spacer(GlanceModifier.defaultWeight())
                    Text(
                        data.reference,
                        style = TextStyle(color = WTheme.inkSecondary.provider(), fontSize = 10.sp))
                }
            }
        }
    }
}

class DailyAyahWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = DailyAyahWidget()

    override fun onEnabled(context: Context) {
        super.onEnabled(context)
        AdhanScheduler.scheduleWidgetRefresh(context)
    }

    override fun onDisabled(context: Context) {
        super.onDisabled(context)
        AdhanScheduler.scheduleWidgetRefresh(context)
    }
}

/// Push fresh data to every placed widget — called on app open, after
/// onboarding/settings changes, when an adhan alarm fires, and from the
/// widget refresh tick (`AdhanScheduler.scheduleWidgetRefresh`), which every
/// refresh re-arms so the countdown keeps up regardless of the notification
/// toggles. The OS hourly `updatePeriodMillis` is only a backstop.
object NoorWidgets {
    fun refresh(context: Context) {
        val app = context.applicationContext
        CoroutineScope(Dispatchers.Default).launch {
            NextPrayerWidget().updateAll(app)
            DailyAyahWidget().updateAll(app)
            AdhanScheduler.scheduleWidgetRefresh(app)
        }
    }

    /// True while at least one Noor widget sits on a home screen — the tick
    /// is armed only then, and cancelled once the last one is removed.
    fun hasPlacedWidgets(context: Context): Boolean {
        val manager = AppWidgetManager.getInstance(context) ?: return false
        return listOf(NextPrayerWidgetReceiver::class.java, DailyAyahWidgetReceiver::class.java)
            .any { manager.getAppWidgetIds(ComponentName(context, it)).isNotEmpty() }
    }
}
