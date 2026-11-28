package com.engagendy.noor

import android.app.PendingIntent
import android.content.Context
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/// Quick Settings tile: next prayer name + time, tap opens the Prayer tab
/// (`noor://prayer`). Same engine and prefs as the widget and the ongoing
/// notification (PrayerEngine.upcoming); it is a shortcut, never a toggle, so
/// the state is always INACTIVE. Before any location/onboarding it shows the
/// app name and just opens the app.
class NextPrayerTileService : TileService() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var refresh: Job? = null

    /// Resolve strings and `Locale.getDefault()` in the app's own language,
    /// like NoorApplication (a Service gets the system locale otherwise).
    override fun attachBaseContext(base: Context) {
        super.attachBaseContext(NoorLocale.wrapBase(base))
    }

    override fun onStartListening() {
        super.onStartListening()
        refresh?.cancel()
        refresh = scope.launch {
            val content = withContext(Dispatchers.Default) { compute(this@NextPrayerTileService) }
            val tile = qsTile ?: return@launch
            tile.state = Tile.STATE_INACTIVE
            tile.label = content.label
            if (Build.VERSION.SDK_INT >= 29) tile.subtitle = content.subtitle
            tile.updateTile()
        }
    }

    override fun onStopListening() {
        refresh?.cancel()
        super.onStopListening()
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    override fun onClick() {
        super.onClick()
        val open = DeepLink.intent(this, "noor://prayer")
        if (Build.VERSION.SDK_INT >= 34) {
            startActivityAndCollapse(PendingIntent.getActivity(
                this, 0, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(open)
        }
    }

    private class TileContent(val label: String, val subtitle: String?)

    private fun compute(context: Context): TileContent {
        val appName = context.getString(R.string.app_name)
        val prefs = PrayerPrefs(context)
        val configured = KhatmahPlan.prefs(context).getBoolean("onboarding.done", false) ||
            prefs.cityId != 0 || prefs.hasCustomFix
        if (!configured) return TileContent(appName, null)
        val next = PrayerEngine.upcoming(prefs, Date())
            ?: return TileContent(appName, null) // polar day/night: no times
        val time = SimpleDateFormat("h:mm a", Locale.getDefault()).apply {
            timeZone = TimeZone.getTimeZone(prefs.location.timeZone)
        }.format(next.time)
        val name = next.displayName(context)
        // Before API 29 there is no subtitle line: fold the time into the label.
        return if (Build.VERSION.SDK_INT >= 29) TileContent(name, time)
        else TileContent("$name $time", null)
    }
}
