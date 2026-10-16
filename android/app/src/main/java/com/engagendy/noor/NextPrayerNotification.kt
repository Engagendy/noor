package com.engagendy.noor

import android.Manifest
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/// Optional persistent "next prayer" card on the status bar / lock screen —
/// the Android counterpart of the iOS prayer Live Activity.
///
/// The countdown is drawn by the SYSTEM (a count-down chronometer anchored
/// at the prayer time via `setWhen`), so nothing here ticks: the card is
/// re-posted only when the next prayer changes — from
/// `AdhanScheduler.reschedule` (app open, settings, boot, time-zone, every
/// alarm delivery) and the refresh tick, which `scheduleWidgetRefresh`
/// arms at `nextPrayer + 1s` while this is on. Silent channel, posted with
/// `setOnlyAlertOnce`, so a re-post never makes a sound.
object NextPrayerNotification {
    const val PREF_KEY = "prayer.ongoing"
    const val CHANNEL_ID = "nextprayer"
    private val NOTIFICATION_ID = "next-prayer".hashCode()
    /// Content-intent request code (distinct from the other notification taps).
    private const val OPEN_REQUEST = 4003

    fun enabled(context: Context): Boolean =
        KhatmahPlan.prefs(context).getBoolean(PREF_KEY, false)

    /// Posts (or refreshes) the card for the upcoming prayer; cancels it when
    /// the toggle is off, notifications are not allowed, or the engine has no
    /// times for this location (polar day/night).
    fun update(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        if (!enabled(context) || !canPost(context, manager)) {
            cancel(context)
            return
        }
        val prefs = PrayerPrefs(context)
        val now = Date()
        val next = PrayerEngine.upcoming(prefs, now)
        if (next == null) {
            cancel(context)
            return
        }
        AdhanScheduler.ensureChannels(context)
        val formatter = SimpleDateFormat("h:mm a", Locale.getDefault()).apply {
            timeZone = TimeZone.getTimeZone(prefs.location.timeZone)
        }
        val name = next.displayName(context)
        val time = formatter.format(next.time)
        val remaining = context.getString(R.string.feat_ongoing_remaining)
        val open = Intent(context, MainActivity::class.java).apply {
            putExtra(AdhanScheduler.EXTRA_OPEN, AdhanScheduler.OPEN_PRAYER)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val builder = Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_clock)
            .setContentTitle("$name · $time")
            .setContentText(remaining)
            // BigTextStyle: one of the styles Android 16 accepts for promotion.
            .setStyle(Notification.BigTextStyle().bigText(remaining))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            // The system renders a live countdown to `when` — no periodic
            // updates (and no battery) from us.
            .setWhen(next.time.time)
            .setUsesChronometer(true)
            .setChronometerCountDown(true)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setCategory(Notification.CATEGORY_STATUS)
            .setContentIntent(PendingIntent.getActivity(
                context, OPEN_REQUEST, open,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
        if (Build.VERSION.SDK_INT >= 36) {
            // Android 16 Live Updates: ask to be promoted to a status-bar chip.
            // compileSdk 36 has no `setRequestPromotedOngoing` (that arrives in
            // 36.1), so set the extra it writes — what NotificationCompat does.
            builder.addExtras(Bundle().apply {
                putBoolean("android.requestPromotedOngoing", true)
            })
            builder.setShortCriticalText(time)
        }
        manager.notify(NOTIFICATION_ID, builder.build())
    }

    fun cancel(context: Context) {
        context.getSystemService(NotificationManager::class.java).cancel(NOTIFICATION_ID)
    }

    private fun canPost(context: Context, manager: NotificationManager): Boolean {
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED) return false
        return manager.areNotificationsEnabled()
    }
}
