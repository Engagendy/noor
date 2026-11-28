package com.engagendy.noor

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Log
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/// Exact adhan alarms via AlarmManager — the Android counterpart of the iOS
/// AdhanNotificationScheduler (UNUserNotificationCenter). Reschedule on every
/// app open, settings change, and device boot so the window rolls forward.
///
/// Notification sound is a channel property fixed at creation, so each
/// AdhanSound gets its own channel ("adhan.MADINAH" …); the receiver posts
/// to the channel matching the current preference.
object AdhanScheduler {
    private const val DAYS_AHEAD = 2
    /// Request code 100 is the daily Quran reading reminder (one alarm,
    /// re-armed for the next day every time it fires or is skipped).
    private const val READING_BASE = 100
    // 5 adhans + 5 pre-alerts per day.
    private const val REQUESTS_PER_DAY = 10
    private const val PREALERT_BASE = 1000
    /// Request codes 200.. are the sunnah-fasting eve reminders.
    private const val FASTING_BASE = 200
    /// Request code for the home-widget refresh tick.
    private const val WIDGET_BASE = 300
    /// Request codes 400.. are the after-salah athkar reminders: one per
    /// prayer per day within DAYS_AHEAD (5 × 3 = 15 codes).
    private const val ATHKAR_BASE = 400
    private const val ATHKAR_PER_DAY = 5
    /// Request codes 500.. are the Shorouk (end of Fajr) alerts, one per
    /// day within DAYS_AHEAD. Plain notification on its own channel — never
    /// the adhan sound (iOS `PlannedNotification.Kind.sunrise`).
    private const val SUNRISE_BASE = 500
    const val SUNRISE_CHANNEL_ID = "sunrise"
    const val ATHKAR_ACTION = "com.engagendy.noor.ATHKAR"
    const val ATHKAR_CHANNEL_ID = "athkar"
    /// Content-intent request code for the athkar tap (distinct from the
    /// adhan/fasting taps, which share requestCode 0 and no extras).
    const val ATHKAR_OPEN_REQUEST = 4001
    /// Daily reading reminder (iOS ReadingReminderScheduler; same keys).
    const val READING_ACTION = "com.engagendy.noor.READING"
    const val READING_CHANNEL_ID = "reading"
    const val READING_OPEN_REQUEST = 4002
    const val OPEN_READING = "reading_reminder"
    const val READING_KEY = "reading.reminder"
    const val READING_MINUTES_KEY = "reading.reminderMinutes"
    /// 21:00, in minutes after local midnight.
    const val READING_DEFAULT_MINUTES = 21 * 60
    /// Inexact window: no exact-alarm permission needed, battery-friendly.
    /// MainActivity extra naming the screen a notification tap opens.
    const val EXTRA_OPEN = "open"
    const val OPEN_ATHKAR_AFTER_SALAH = "athkar_after_salah"
    /// Prayer tab — the ongoing next-prayer card's tap.
    const val OPEN_PRAYER = "prayer"
    /// Exact category title in assets/athkar.json.
    const val ATHKAR_AFTER_SALAH_TITLE = "الأذكار بعد السلام من الصلاة"
    /// Widgets show a countdown, so they need a tick of their own; anything
    /// finer drains the battery for a surface that is only read at a glance.
    private const val WIDGET_TICK_MS = 5 * 60_000L
    const val WIDGET_ACTION = "com.engagendy.noor.WIDGET_REFRESH"

    /// Channel IDs are versioned: a channel's sound is immutable once created,
    /// so any change to how the sound URI is built needs a new ID (and the old
    /// one deleted in ensureChannels) for existing installs to pick it up.
    /// v2: name-based resource URI (v1 baked in the numeric R.raw ID, which
    /// shifts between builds and pointed old channels at the wrong resource).
    /// v3: the adhan now plays on the ALARM stream. Channels are immutable once
    /// created, so a sound/attribute change needs a new id (v2 is deleted below).
    fun channelId(sound: AdhanSound): String = "adhan.${sound.name}.v3"

    /// Whether adhans can fire on the minute. False only on Android 12/12L
    /// when the user revoked "Alarms & reminders" (API 33+ holds
    /// USE_EXACT_ALARM from the manifest); alarms then degrade to inexact.
    fun canScheduleExact(context: Context): Boolean =
        Build.VERSION.SDK_INT < 31 ||
            context.getSystemService(AlarmManager::class.java).canScheduleExactAlarms()

    /// System screen where the user grants "Alarms & reminders" for Noor.
    fun exactAlarmSettingsIntent(context: Context): Intent =
        Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
               Uri.parse("package:${context.packageName}"))
    const val PREALERT_CHANNEL_ID = "prealert"
    const val REMINDER_CHANNEL_ID = "reminders"

    /// Two deliveries of the same prayer's adhan inside this window are one
    /// adhan: the second is dropped by `claimAdhan`. Prayers are never this
    /// close to each other, so a real adhan can never be swallowed.
    private const val DUPLICATE_WINDOW_MS = 3 * 60_000L
    /// Ring of the last alarm deliveries (newest last), for support: users
    /// who report a doubled adhan can be read from it.
    const val LOG_KEY = "adhan.log"
    private const val LOG_LINES = 40

    /// Records that `prayerKey`'s adhan is being posted now. Returns false —
    /// and logs the drop — when the same prayer was already posted within
    /// DUPLICATE_WINDOW_MS, whatever delivered it a second time (a clock
    /// correction re-arming a just-fired slot, an OEM redelivery, …).
    fun claimAdhan(context: Context, prayerKey: String, at: Long): Boolean {
        val prefs = KhatmahPlan.prefs(context)
        val key = "adhan.lastFired.$prayerKey"
        val last = prefs.getLong(key, 0L)
        val duplicate = at - last in 0 until DUPLICATE_WINDOW_MS
        if (!duplicate) prefs.edit().putLong(key, at).apply()
        logDelivery(context, (if (duplicate) "DROPPED duplicate " else "adhan ") + prayerKey, at)
        return !duplicate
    }

    fun logDelivery(context: Context, what: String, at: Long = System.currentTimeMillis()) {
        val stamp = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.ROOT).format(Date(at))
        val line = "$stamp $what"
        Log.i("NoorAdhan", line)
        val prefs = KhatmahPlan.prefs(context)
        val lines = (prefs.getString(LOG_KEY, null) ?: "").lines().filter { it.isNotBlank() }
        prefs.edit().putString(LOG_KEY, (lines + line).takeLast(LOG_LINES).joinToString("\n")).apply()
    }

    fun ensureChannels(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        // Legacy channels from earlier releases — superseded by per-sound
        // channels, then by v2 IDs whose sound URI survives resource renumbering.
        manager.deleteNotificationChannel("adhan")
        for (sound in AdhanSound.entries) {
            manager.deleteNotificationChannel("adhan.${sound.name}")
            manager.deleteNotificationChannel("adhan.${sound.name}.v2")
        }
        for (sound in AdhanSound.entries) {
            val id = channelId(sound)
            if (manager.getNotificationChannel(id) != null) continue
            val importance = if (sound == AdhanSound.SILENT)
                NotificationManager.IMPORTANCE_LOW else NotificationManager.IMPORTANCE_HIGH
            val channel = NotificationChannel(
                id,
                context.getString(R.string.g1_channel_adhan, context.getString(sound.nameRes)),
                importance
            ).apply {
                description = context.getString(R.string.g1_channel_adhan_desc)
                when {
                    // Name-based URI: numeric resource IDs are not stable across
                    // app updates, but the channel (and its sound) is immutable.
                    sound.rawRes != null -> setSound(
                        Uri.parse("android.resource://${context.packageName}/raw/" +
                            context.resources.getResourceEntryName(sound.rawRes)),
                        // ALARM, not NOTIFICATION: a notification-stream sound is
                        // silenced whenever the ringer is on mute/vibrate, which
                        // is how most phones sit all day — so the adhan never
                        // played for them. The alarm stream is exempt from the
                        // ringer (still subject to Do Not Disturb), exactly like
                        // a clock alarm, and follows the alarm volume.
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ALARM)
                            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                            .build())
                    sound == AdhanSound.SILENT -> setSound(null, null)
                    // BELL keeps the system default notification sound.
                }
            }
            manager.createNotificationChannel(channel)
        }
        if (manager.getNotificationChannel(PREALERT_CHANNEL_ID) == null) {
            manager.createNotificationChannel(NotificationChannel(
                PREALERT_CHANNEL_ID, context.getString(R.string.g1_channel_prealert),
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply { description = context.getString(R.string.g1_channel_prealert_desc) })
        }
        if (manager.getNotificationChannel(SUNRISE_CHANNEL_ID) == null) {
            manager.createNotificationChannel(NotificationChannel(
                SUNRISE_CHANNEL_ID, context.getString(R.string.g1_channel_sunrise),
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply { description = context.getString(R.string.g1_channel_sunrise_desc) })
        }
        if (manager.getNotificationChannel(REMINDER_CHANNEL_ID) == null) {
            manager.createNotificationChannel(NotificationChannel(
                REMINDER_CHANNEL_ID, context.getString(R.string.g1_channel_reminders),
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply { description = context.getString(R.string.g1_channel_reminders_desc) })
        }
        if (manager.getNotificationChannel(READING_CHANNEL_ID) == null) {
            // Default system sound — a gentle daily nudge, not an alarm.
            manager.createNotificationChannel(NotificationChannel(
                READING_CHANNEL_ID, context.getString(R.string.feat_channel_reading),
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply { description = context.getString(R.string.feat_channel_reading_desc) })
        }
        if (manager.getNotificationChannel(ATHKAR_CHANNEL_ID) == null) {
            // Silent by design: a nudge minutes after the adhan, not another adhan.
            manager.createNotificationChannel(NotificationChannel(
                ATHKAR_CHANNEL_ID, context.getString(R.string.feat_channel_athkar),
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = context.getString(R.string.feat_channel_athkar_desc)
                setSound(null, null)
            })
        }
        if (manager.getNotificationChannel(NextPrayerNotification.CHANNEL_ID) == null) {
            // Ongoing next-prayer card: LOW = shown everywhere, never heard.
            manager.createNotificationChannel(NotificationChannel(
                NextPrayerNotification.CHANNEL_ID, context.getString(R.string.feat_channel_nextprayer),
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = context.getString(R.string.feat_channel_nextprayer_desc)
                setSound(null, null)
                enableVibration(false)
                setShowBadge(false)
            })
        }
    }

    /// Schedules the next ~2 days of prayers (and optional pre-alerts) as
    /// exact alarms, honoring the master toggle and per-prayer bells.
    fun reschedule(context: Context) {
        ensureChannels(context)
        val alarmManager = context.getSystemService(AlarmManager::class.java)
        val canExact = canScheduleExact(context)

        val noorPrefs = KhatmahPlan.prefs(context)
        val notificationsEnabled = noorPrefs.getBoolean("notifications.enabled", true)
        // Fasting reminders are their own toggle on iOS (MainTabView keys them
        // off "fasting.reminders" alone), so the adhan master switch must not
        // silence them here either.
        val fastingEnabled = noorPrefs.getBoolean("fasting.reminders", false)
        val prefs = PrayerPrefs(context)
        val city = prefs.location
        val zone = TimeZone.getTimeZone(city.timeZone)
        val now = Date()
        val preAlert = prefs.preAlertMinutes
        val formatter = SimpleDateFormat("h:mm a", Locale.getDefault()).apply { timeZone = zone }

        fun pending(requestCode: Int, build: (Intent.() -> Unit)? = null): PendingIntent {
            val intent = Intent(context, AdhanAlarmReceiver::class.java).apply {
                action = "com.engagendy.noor.ADHAN"
                build?.invoke(this)
            }
            return PendingIntent.getBroadcast(
                context, requestCode, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }

        fun schedule(at: Date, pendingIntent: PendingIntent) {
            if (canExact) {
                alarmManager.setExactAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP, at.time, pendingIntent)
            } else {
                alarmManager.setAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP, at.time, pendingIntent)
            }
        }

        var slot = 0
        for (dayOffset in 0..DAYS_AHEAD) {
            val day = Calendar.getInstance(zone).apply {
                time = now
                add(Calendar.DAY_OF_YEAR, dayOffset)
            }.time
            val timeline = PrayerEngine.timeline(prefs, day)
            // Shorouk: one fixed code per day, gated by its own bell.
            timeline.firstOrNull { it.key == PrayerEngine.SUNRISE_KEY }.let { sunrise ->
                val sunrisePending = pending(SUNRISE_BASE + dayOffset) {
                    putExtra("sunrise", true)
                    putExtra("nameArabic", sunrise?.displayName(context))
                    putExtra("timeString", sunrise?.let { formatter.format(it.time) })
                }
                val sunriseOn = notificationsEnabled &&
                    prefs.notificationEnabled(PrayerEngine.SUNRISE_KEY)
                if (sunrise != null && sunriseOn && sunrise.time.after(now)) {
                    schedule(sunrise.time, sunrisePending)
                } else {
                    alarmManager.cancel(sunrisePending)
                }
            }
            for (entry in timeline.filter { it.key != PrayerEngine.SUNRISE_KEY }) {
                val adhanCode = slot
                val preCode = PREALERT_BASE + slot
                slot++
                val enabled = notificationsEnabled && prefs.notificationEnabled(entry.key)
                // Adhan itself.
                val adhanPending = pending(adhanCode) {
                    putExtra("prayerKey", entry.key)
                    putExtra("nameArabic", entry.displayName(context))
                    putExtra("timeString", formatter.format(entry.time))
                }
                if (enabled && entry.time.after(now)) {
                    schedule(entry.time, adhanPending)
                } else {
                    alarmManager.cancel(adhanPending)
                }
                // Gentle pre-adhan reminder.
                val preTime = Date(entry.time.time - preAlert * 60_000L)
                val prePending = pending(preCode) {
                    putExtra("nameArabic", entry.displayName(context))
                    putExtra("timeString", formatter.format(entry.time))
                    putExtra("preAlertMinutes", preAlert)
                }
                if (enabled && preAlert > 0 && preTime.after(now)) {
                    schedule(preTime, prePending)
                } else {
                    alarmManager.cancel(prePending)
                }
            }
        }
        // Cancel any leftover slots beyond what we just scheduled.
        while (slot < (DAYS_AHEAD + 1) * REQUESTS_PER_DAY / 2) {
            alarmManager.cancel(pending(slot))
            alarmManager.cancel(pending(PREALERT_BASE + slot))
            slot++
        }

        // Sunnah-fasting eve reminders (Monday, Thursday & the white days
        // 13–15 hijri, matching iOS FastingReminderScheduler): a nudge at
        // 20:30 the evening before, rolling forward with the same window.
        // Fasting follows the user's own civil day, so this uses the DEVICE
        // zone — not the prayer city's zone (a traveller keeping the Makkah
        // preset must still be nudged at 20:30 where they actually are).
        for (dayOffset in 0..DAYS_AHEAD) {
            val eve = Calendar.getInstance().apply {
                time = now
                add(Calendar.DAY_OF_YEAR, dayOffset)
                set(Calendar.HOUR_OF_DAY, 20)
                set(Calendar.MINUTE, 30)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }
            val next = (eve.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, 1) }
            val hijriDay = Hijri.components(next.time).first
            val dayName = when {
                hijriDay in 13..15 ->
                    context.getString(R.string.prayer_fasting_white_day, hijriDay)
                next.get(Calendar.DAY_OF_WEEK) == Calendar.MONDAY ->
                    context.getString(R.string.g1_monday)
                next.get(Calendar.DAY_OF_WEEK) == Calendar.THURSDAY ->
                    context.getString(R.string.g1_thursday)
                else -> null
            }
            val intent = Intent(context, AdhanAlarmReceiver::class.java).apply {
                action = "com.engagendy.noor.FASTING"
                putExtra("dayName", dayName)
            }
            val pending = PendingIntent.getBroadcast(
                context, FASTING_BASE + dayOffset, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            if (fastingEnabled && dayName != null && eve.time.after(now)) {
                alarmManager.setAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP, eve.timeInMillis, pending)
            } else {
                alarmManager.cancel(pending)
            }
        }

        scheduleAthkarReminders(context, alarmManager, prefs, now)
        scheduleReadingReminder(context, alarmManager, now)
        PrayerLogReminder.schedule(context, alarmManager, prefs, now)
        scheduleWidgetRefresh(context)
        // Ongoing next-prayer card (posts, refreshes, or cancels when off).
        NextPrayerNotification.update(context)
    }

    /// True once the reader has counted today (ReadingProgress writes
    /// "streak.lastDay" from both the Madani and the flow reader).
    fun readToday(context: Context): Boolean =
        KhatmahPlan.prefs(context).getLong("streak.lastDay", 0L) ==
            java.time.LocalDate.now().toEpochDay()

    /// Daily reading reminder at "reading.reminderMinutes" past local
    /// midnight (device zone, like the fasting nudge: it follows the user's
    /// own day). One inexact alarm — no exact-alarm permission needed —
    /// armed for today if that time is still ahead and nothing was read
    /// yet, else for tomorrow. The receiver checks again at fire time and
    /// skips a day already read. Independent of the adhan master toggle.
    private fun scheduleReadingReminder(context: Context, alarmManager: AlarmManager, now: Date) {
        val noorPrefs = KhatmahPlan.prefs(context)
        val pending = PendingIntent.getBroadcast(
            context, READING_BASE,
            Intent(context, AdhanAlarmReceiver::class.java).apply { action = READING_ACTION },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        if (!noorPrefs.getBoolean(READING_KEY, false)) {
            alarmManager.cancel(pending)
            return
        }
        val minutes = noorPrefs.getInt(READING_MINUTES_KEY, READING_DEFAULT_MINUTES).coerceIn(0, 24 * 60 - 1)
        val at = Calendar.getInstance().apply {
            time = now
            set(Calendar.HOUR_OF_DAY, minutes / 60)
            set(Calendar.MINUTE, minutes % 60)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        if (!at.time.after(now) || readToday(context)) at.add(Calendar.DAY_OF_YEAR, 1)
        alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at.timeInMillis, pending)
    }

    /// After-salah athkar reminder N minutes after each of the five daily
    /// prayers (iOS AthkarReminderScheduler; keys "athkar.afterSalah" and
    /// "athkar.afterSalahMinutes"). Independent of the adhan master toggle
    /// and the per-prayer bells. Inexact with a 10-minute window — needs no
    /// exact-alarm permission. Every code is cancelled when off.
    private fun scheduleAthkarReminders(
        context: Context, alarmManager: AlarmManager, prefs: PrayerPrefs, now: Date,
    ) {
        val noorPrefs = KhatmahPlan.prefs(context)
        val enabled = noorPrefs.getBoolean("athkar.afterSalah", false)
        val minutes = noorPrefs.getInt("athkar.afterSalahMinutes", 20).coerceIn(1, 120)
        val zone = TimeZone.getTimeZone(prefs.location.timeZone)
        for (dayOffset in 0..DAYS_AHEAD) {
            val day = Calendar.getInstance(zone).apply {
                time = now
                add(Calendar.DAY_OF_YEAR, dayOffset)
            }.time
            val entries = if (enabled) PrayerEngine.today(prefs, day) else emptyList()
            for (index in 0 until ATHKAR_PER_DAY) {
                val entry = entries.getOrNull(index)
                val pending = PendingIntent.getBroadcast(
                    context, ATHKAR_BASE + dayOffset * ATHKAR_PER_DAY + index,
                    Intent(context, AdhanAlarmReceiver::class.java).apply {
                        action = ATHKAR_ACTION
                        putExtra("prayerKey", entry?.key)
                    },
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                val at = entry?.let { it.time.time + minutes * 60_000L }
                if (enabled && at != null && at > now.time) {
                    // Inexact (batched, no exact-alarm permission) but Doze-exempt:
                    // setWindow is deferred to the next maintenance window once the
                    // phone dozes after Isha, which is exactly when this fires.
                    alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
                } else {
                    alarmManager.cancel(pending)
                }
            }
        }
    }

    /// Home widgets must keep their countdown and next-prayer name honest
    /// even when every notification toggle is off, so their refresh tick is
    /// armed independently of the adhan alarms above. Fires at the earlier of
    /// the tick, the next prayer, and local midnight (the daily-ayah rollover)
    /// — and stays cancelled while no widget is placed AND the ongoing
    /// next-prayer card (`NextPrayerNotification`, "prayer.ongoing") is off.
    /// The card's countdown is drawn by the system, so with no widget the
    /// 5-minute tick is skipped: it only needs to roll over at the prayer
    /// time (and at midnight).
    fun scheduleWidgetRefresh(context: Context) {
        val alarmManager = context.getSystemService(AlarmManager::class.java)
        val pending = PendingIntent.getBroadcast(
            context, WIDGET_BASE,
            Intent(context, AdhanAlarmReceiver::class.java).apply { action = WIDGET_ACTION },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val widgets = NoorWidgets.hasPlacedWidgets(context)
        if (!widgets && !NextPrayerNotification.enabled(context)) {
            alarmManager.cancel(pending)
            return
        }
        val prefs = PrayerPrefs(context)
        val zone = TimeZone.getTimeZone(prefs.location.timeZone)
        val now = Date()
        val midnight = Calendar.getInstance(zone).apply {
            time = now
            add(Calendar.DAY_OF_YEAR, 1)
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        val nextPrayer = PrayerEngine.next(PrayerEngine.today(prefs, now), now)
            ?.time?.time?.plus(1_000L) ?: Long.MAX_VALUE
        val tick = if (widgets) now.time + WIDGET_TICK_MS else Long.MAX_VALUE
        val at = minOf(tick, nextPrayer, midnight)
        // Inexact: a glanceable countdown never justifies an exact alarm.
        alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
    }
}

/// Fires at prayer time: posts the adhan notification, then rolls the
/// scheduling window forward.
class AdhanAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == AdhanScheduler.WIDGET_ACTION) {
            NoorWidgets.refresh(context)
            // The tick lands at nextPrayer + 1s: roll the ongoing card over.
            NextPrayerNotification.update(context)
            return
        }
        AdhanScheduler.ensureChannels(context)
        if (intent.action == AdhanScheduler.READING_ACTION) {
            val enabled = KhatmahPlan.prefs(context).getBoolean(AdhanScheduler.READING_KEY, false)
            if (enabled && AdhanScheduler.readToday(context)) {
                // Already read today: stay quiet; the reschedule below arms tomorrow.
                AdhanScheduler.logDelivery(context, "reading reminder skipped (read today)")
            } else if (enabled) {
                val open = Intent(context, MainActivity::class.java).apply {
                    putExtra(AdhanScheduler.EXTRA_OPEN, AdhanScheduler.OPEN_READING)
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                }
                // Calm microcopy like iOS — no exclamation marks.
                val notification = android.app.Notification
                    .Builder(context, AdhanScheduler.READING_CHANNEL_ID)
                    .setSmallIcon(R.drawable.ic_book)
                    .setContentTitle(context.getString(R.string.feat_reading_title))
                    .setContentText(context.getString(R.string.feat_reading_text))
                    .setContentIntent(PendingIntent.getActivity(
                        context, AdhanScheduler.READING_OPEN_REQUEST, open,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
                    .setAutoCancel(true)
                    .build()
                context.getSystemService(NotificationManager::class.java)
                    .notify("reading-reminder".hashCode(), notification)
                AdhanScheduler.logDelivery(context, "reading reminder")
            }
            AdhanScheduler.reschedule(context)
            return
        }
        if (intent.action == AdhanScheduler.ATHKAR_ACTION) {
            // Prayer name resolved NOW from resources, like the adhan title,
            // so it follows the per-app locale in force when it fires.
            val prayerKey = intent.getStringExtra("prayerKey") ?: return
            val nameRes = when (prayerKey) {
                "fajr" -> R.string.g1_fajr
                "dhuhr" -> R.string.g1_dhuhr
                "asr" -> R.string.g1_asr
                "maghrib" -> R.string.g1_maghrib
                "isha" -> R.string.g1_isha
                else -> return
            }
            val prayerName = context.getString(nameRes)
            val open = Intent(context, MainActivity::class.java).apply {
                putExtra(AdhanScheduler.EXTRA_OPEN, AdhanScheduler.OPEN_ATHKAR_AFTER_SALAH)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val notification = android.app.Notification
                .Builder(context, AdhanScheduler.ATHKAR_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_sparkle)
                .setContentTitle(context.getString(R.string.feat_athkar_after_salah))
                .setContentText(context.getString(R.string.feat_athkar_after_salah_text, prayerName))
                .setContentIntent(PendingIntent.getActivity(
                    context, AdhanScheduler.ATHKAR_OPEN_REQUEST, open,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
                .setAutoCancel(true)
                .build()
            context.getSystemService(NotificationManager::class.java)
                .notify("athkar-after-salah".hashCode(), notification)
            AdhanScheduler.reschedule(context)
            return
        }
        if (intent.action == "com.engagendy.noor.FASTING") {
            val dayName = intent.getStringExtra("dayName") ?: return
            val notification = android.app.Notification
                .Builder(context, AdhanScheduler.REMINDER_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_sparkle)
                .setContentTitle(context.getString(R.string.g1_fasting_title))
                .setContentText(context.getString(R.string.g1_fasting_text, dayName))
                .setContentIntent(PendingIntent.getActivity(
                    context, 0, DeepLink.intent(context, "noor://today"),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
                .setAutoCancel(true)
                .build()
            context.getSystemService(NotificationManager::class.java)
                .notify(dayName.hashCode(), notification)
            AdhanScheduler.reschedule(context)
            return
        }
        val nameArabic = intent.getStringExtra("nameArabic") ?: return
        val timeString = intent.getStringExtra("timeString") ?: ""
        val preAlert = intent.getIntExtra("preAlertMinutes", 0)
        val isPreAlert = preAlert > 0
        if (intent.getBooleanExtra("sunrise", false)) {
            // Shorouk: Fajr is over. Informational — default sound, never the adhan.
            val notification = android.app.Notification
                .Builder(context, AdhanScheduler.SUNRISE_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_sun)
                .setContentTitle(context.getString(R.string.g1_sunrise_title))
                .setContentText("$nameArabic · $timeString")
                .setContentIntent(PendingIntent.getActivity(
                    context, 0, DeepLink.intent(context, "noor://prayer"),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
                .setAutoCancel(true)
                .build()
            context.getSystemService(NotificationManager::class.java)
                .notify("sunrise".hashCode(), notification)
            AdhanScheduler.reschedule(context)
            return
        }
        if (!isPreAlert) {
            // Guard against a doubled adhan (same prayer, seconds apart):
            // whatever delivered this slot twice, only the first one posts.
            val prayerKey = intent.getStringExtra("prayerKey") ?: nameArabic
            if (!AdhanScheduler.claimAdhan(context, prayerKey, System.currentTimeMillis())) {
                AdhanScheduler.reschedule(context)
                return
            }
        }
        val channel = if (isPreAlert) AdhanScheduler.PREALERT_CHANNEL_ID
            else AdhanScheduler.channelId(PrayerPrefs(context).sound)
        // Calm microcopy like iOS — no exclamation marks.
        val title = if (isPreAlert) context.getString(R.string.g1_prealert_title, nameArabic)
            else context.getString(R.string.g1_adhan_title, nameArabic)
        val text = if (isPreAlert)
            context.getString(R.string.g1_prealert_text,
                              preAlert.localizedDigits(), timeString)
            else "$nameArabic · $timeString"
        val notification = android.app.Notification.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_clock)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(PendingIntent.getActivity(
                context, 0, DeepLink.intent(context, "noor://prayer"),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
            .setAutoCancel(true)
            .build()
        context.getSystemService(NotificationManager::class.java)
            .notify(if (isPreAlert) "pre-$nameArabic".hashCode() else nameArabic.hashCode(),
                    notification)
        if (!isPreAlert) {
            AdhanScheduler.reschedule(context)
            // A prayer just passed — the home widgets show the next one now.
            NoorWidgets.refresh(context)
        }
    }
}

/// Alarms don't survive a reboot, an app update, or the user revoking
/// "Alarms & reminders" (Android 12+ cancels every alarm and force-stops the
/// app). Re-arm on all of those, plus when the permission is granted back
/// (upgrade inexact → exact) and when the device clock/time-zone changes
/// (the scheduled window was computed against the old zone).
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_TIME_CHANGED,
            AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED -> {
                AdhanScheduler.reschedule(context)
                NoorWidgets.refresh(context)
            }
        }
    }
}
