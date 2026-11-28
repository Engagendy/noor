package com.engagendy.noor

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import java.time.LocalDate
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/// Optional "Did you pray?" reminder (iOS `PrayerLogReminder.swift`; same
/// pref keys). A quiet notification some minutes after each of the five fard
/// prayers; its "Prayed" action marks the prayer log without opening the app.
///
/// Armed from `AdhanScheduler.reschedule` (so settings changes, app opens and
/// reboots all cover it) as inexact allow-while-idle alarms — a reminder does
/// not need to be exact to the second, so no exact-alarm permission matters.
/// Whether a prayer is already marked is checked WHEN THE ALARM FIRES.
object PrayerLogReminder {
    const val KEY = "prayerlog.reminder"
    const val MINUTES_KEY = "prayerlog.reminderMinutes"
    val DELAY_CHOICES = listOf(30, 45, 60, 90)
    const val DEFAULT_DELAY = 45
    /// When the delay would pass the next prayer, fire this long before it.
    const val BEFORE_NEXT_MINUTES = 10

    const val CHANNEL_ID = "prayerlog.reminder"
    const val ACTION_FIRE = "com.engagendy.noor.PRAYERLOG_FIRE"
    const val ACTION_PRAYED = "com.engagendy.noor.PRAYERLOG_PRAYED"
    const val ACTION_NOT_YET = "com.engagendy.noor.PRAYERLOG_NOT_YET"
    const val EXTRA_PRAYER = "logPrayer"
    const val EXTRA_DAY = "logDay"
    private const val OPEN_REQUEST = 4003

    /// Alarm request codes 600..619: 4 days (yesterday … +2) × 5 prayers.
    private const val ALARM_BASE = 600
    private const val FIRST_DAY_OFFSET = -1
    private const val LAST_DAY_OFFSET = 2
    private const val PER_DAY = 5

    // --- pure logic (unit-tested) ---------------------------------------

    /// `delayMinutes` after the prayer; if that is at or past the next
    /// prayer (`nextPrayerMs`, null for Isha — never held back for tomorrow's
    /// Fajr) fire BEFORE_NEXT_MINUTES before that prayer instead.
    fun fireTimeMs(prayerMs: Long, nextPrayerMs: Long?, delayMinutes: Int): Long {
        val delayed = prayerMs + delayMinutes * 60_000L
        if (nextPrayerMs == null || delayed < nextPrayerMs) return delayed
        return maxOf(nextPrayerMs - BEFORE_NEXT_MINUTES * 60_000L, prayerMs)
    }

    /// Fire-time rule: post only while the setting is on and the prayer is
    /// still unmarked (neither prayed nor missed) for the payload's day.
    fun shouldPost(enabled: Boolean, log: PrayerLogData, prayer: Int, dayKey: String): Boolean =
        enabled && prayer in 0..4 && log.mark(prayer, dayKey) == PrayerMark.UNMARKED

    /// "Prayed" action: marks the payload's prayer/day prayed. Never missed.
    fun applyPrayed(log: PrayerLogData, prayer: Int, dayKey: String): PrayerLogData =
        if (prayer !in 0..4 || !isDayKey(dayKey)) log else log.set(PrayerMark.PRAYED, prayer, dayKey)

    fun isDayKey(key: String?): Boolean =
        key != null && Regex("""\d{4}-\d{2}-\d{2}""").matches(key)

    /// One planned reminder: when, for which prayer index, on which day.
    data class Planned(val prayer: Int, val dayKey: String, val fireMs: Long, val code: Int)

    /// Plans the window from already-computed day lists (each: five prayer
    /// instants in ms, Fajr…Isha, plus the day key chosen at planning time).
    fun plan(
        days: List<Pair<String, List<Long>>>, delayMinutes: Int,
        log: PrayerLogData, nowMs: Long,
    ): List<Planned> = buildList {
        days.forEachIndexed { dayIndex, (dayKey, times) ->
            times.forEachIndexed { prayer, time ->
                val fire = fireTimeMs(time, times.getOrNull(prayer + 1), delayMinutes)
                val code = ALARM_BASE + dayIndex * PER_DAY + prayer
                if (fire > nowMs && log.mark(prayer, dayKey) == PrayerMark.UNMARKED)
                    add(Planned(prayer, dayKey, fire, code))
            }
        }
    }

    // --- scheduling ------------------------------------------------------

    private fun alarmIntent(context: Context, code: Int, prayer: Int, dayKey: String?): PendingIntent =
        PendingIntent.getBroadcast(
            context, code,
            Intent(context, PrayerLogReminderReceiver::class.java).apply {
                action = ACTION_FIRE
                putExtra(EXTRA_PRAYER, prayer)
                putExtra(EXTRA_DAY, dayKey)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    /// Arms (or cancels) every reminder alarm. Called from
    /// `AdhanScheduler.reschedule`; the log is read from prefs, not the
    /// Compose holder, so this is safe from any thread/receiver.
    fun schedule(context: Context, alarmManager: AlarmManager, prefs: PrayerPrefs, now: Date) {
        val noor = KhatmahPlan.prefs(context)
        val enabled = noor.getBoolean(KEY, false)
        val delay = noor.getInt(MINUTES_KEY, DEFAULT_DELAY).coerceIn(1, 240)
        val log = PrayerLogData.fromJson(noor.getString("prayer.log", null))
        val zone = TimeZone.getTimeZone(prefs.location.timeZone)
        val days = (FIRST_DAY_OFFSET..LAST_DAY_OFFSET).map { offset ->
            val day = Calendar.getInstance(zone).apply {
                time = now
                add(Calendar.DAY_OF_YEAR, offset)
            }.time
            PrayerLogData.dayKey(day) to PrayerEngine.today(prefs, day).map { it.time.time }
        }
        val planned = if (enabled) plan(days, delay, log, now.time) else emptyList()
        val armed = planned.associateBy { it.code }
        for (code in ALARM_BASE until ALARM_BASE + days.size * PER_DAY) {
            val item = armed[code]
            // Cancel matches on action/component/code, not extras.
            val pending = alarmIntent(context, code, item?.prayer ?: 0, item?.dayKey)
            if (item != null) {
                alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, item.fireMs, pending)
            } else {
                alarmManager.cancel(pending)
            }
        }
    }

    fun ensureChannel(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(CHANNEL_ID) == null) {
            // Default importance + default sound — never the adhan.
            manager.createNotificationChannel(NotificationChannel(
                CHANNEL_ID, context.getString(R.string.plogr_channel),
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply { description = context.getString(R.string.plogr_channel_desc) })
        }
    }

    private fun notificationId(dayKey: String, prayer: Int) = "plogr-$dayKey-$prayer".hashCode()

    /// 100000 + epochDay*10 + prayer*2 + (0 prayed / 1 not yet): unique per
    /// prayer, day and action, so PendingIntents never collide or get reused.
    private fun actionCode(dayKey: String, prayer: Int, notYet: Boolean): Int {
        val epochDay = try { LocalDate.parse(dayKey).toEpochDay().toInt() } catch (e: Exception) { 0 }
        return 100_000 + epochDay * 10 + prayer * 2 + if (notYet) 1 else 0
    }

    private fun actionIntent(context: Context, action: String, prayer: Int, dayKey: String, notYet: Boolean) =
        PendingIntent.getBroadcast(
            context, actionCode(dayKey, prayer, notYet),
            Intent(context, PrayerLogReminderReceiver::class.java).apply {
                this.action = action
                putExtra(EXTRA_PRAYER, prayer)
                putExtra(EXTRA_DAY, dayKey)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    /// Alarm fired (or the debug trigger): posts unless the setting is off
    /// or the prayer is already marked for the payload's day. Returns whether
    /// it posted.
    fun onFire(context: Context, prayer: Int, dayKey: String?): Boolean {
        if (dayKey == null || !isDayKey(dayKey)) return false
        val noor = KhatmahPlan.prefs(context)
        val log = PrayerLogData.fromJson(noor.getString("prayer.log", null))
        val enabled = noor.getBoolean(KEY, false)
        if (!shouldPost(enabled, log, prayer, dayKey)) {
            AdhanScheduler.logDelivery(context, "prayer-log reminder skipped $dayKey/$prayer")
            return false
        }
        val nameRes = when (prayer) {
            0 -> R.string.g1_fajr
            1 -> R.string.g1_dhuhr
            2 -> R.string.g1_asr
            3 -> R.string.g1_maghrib
            else -> R.string.g1_isha
        }
        ensureChannel(context)
        val open = Intent(context, MainActivity::class.java).apply {
            putExtra(AdhanScheduler.EXTRA_OPEN, AdhanScheduler.OPEN_PRAYER)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val notification = Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_check)
            .setContentTitle(context.getString(R.string.plogr_title, context.getString(nameRes)))
            .setContentText(context.getString(R.string.plogr_body))
            .setContentIntent(PendingIntent.getActivity(
                context, OPEN_REQUEST, open,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
            .addAction(Notification.Action.Builder(
                null, context.getString(R.string.plog_prayed),
                actionIntent(context, ACTION_PRAYED, prayer, dayKey, false)).build())
            .addAction(Notification.Action.Builder(
                null, context.getString(R.string.plogr_not_yet),
                actionIntent(context, ACTION_NOT_YET, prayer, dayKey, true)).build())
            .setAutoCancel(true)
            .build()
        context.getSystemService(NotificationManager::class.java)
            .notify(notificationId(dayKey, prayer), notification)
        AdhanScheduler.logDelivery(context, "prayer-log reminder $dayKey/$prayer")
        return true
    }

    /// "Prayed": writes the log synchronously (the receiver may be the only
    /// thing alive), refreshes the in-process holder, dismisses the notification.
    fun onPrayed(context: Context, prayer: Int, dayKey: String?) {
        if (dayKey != null && isDayKey(dayKey) && prayer in 0..4) {
            val noor = KhatmahPlan.prefs(context)
            val log = PrayerLogData.fromJson(noor.getString("prayer.log", null))
            val next = applyPrayed(log, prayer, dayKey)
            if (next !== log) noor.edit().putString("prayer.log", next.toJson()).commit()
            // Same-process UI (if open) re-reads the stored value.
            PrayerLogStore.load(context)
            context.getSystemService(NotificationManager::class.java)
                .cancel(notificationId(dayKey, prayer))
        }
    }

    fun onNotYet(context: Context, prayer: Int, dayKey: String?) {
        if (dayKey != null && prayer in 0..4)
            context.getSystemService(NotificationManager::class.java)
                .cancel(notificationId(dayKey, prayer))
    }
}

class PrayerLogReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val prayer = intent.getIntExtra(PrayerLogReminder.EXTRA_PRAYER, -1)
        val day = intent.getStringExtra(PrayerLogReminder.EXTRA_DAY)
        when (intent.action) {
            PrayerLogReminder.ACTION_FIRE -> {
                PrayerLogReminder.onFire(context, prayer, day)
                AdhanScheduler.reschedule(context)
            }
            PrayerLogReminder.ACTION_PRAYED -> PrayerLogReminder.onPrayed(context, prayer, day)
            PrayerLogReminder.ACTION_NOT_YET -> PrayerLogReminder.onNotYet(context, prayer, day)
        }
    }
}
