package com.engagendy.noor

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import java.util.Date

/// Debug-only: posts the "Did you pray?" reminder for a prayer right now,
/// through the same fire-time path (incl. the already-marked check).
///   adb shell am broadcast -n com.engagendy.noor.debug/com.engagendy.noor.PrayerLogDebugReceiver \
///       -a com.engagendy.noor.PRAYERLOG_DEBUG_FIRE --ei prayer 2 [--es day 2026-11-28]
class PrayerLogDebugReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val prayer = intent.getIntExtra("prayer", 0)
        val day = intent.getStringExtra("day") ?: PrayerLogData.dayKey(Date())
        val posted = PrayerLogReminder.onFire(context, prayer, day)
        android.util.Log.i("NoorPrayerLogDebug", "fire prayer=$prayer day=$day posted=$posted")
    }
}
