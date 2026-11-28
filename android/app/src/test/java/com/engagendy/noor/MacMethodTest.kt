package com.engagendy.noor

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.GregorianCalendar
import java.util.TimeZone
import kotlin.math.abs

/// Muslim Association of Canada method, checked against MAC Masjid Toronto's
/// own published adhan times (centres.macnet.ca/masjidtoronto, read
/// 2026-11-28): Fajr 15°, Isha exactly 80 minutes after Maghrib. Mirrors the
/// iOS `testMuslimAssociationOfCanadaMatchesMasjidTorontoTimetable`.
class MacMethodTest {
    private val zone = TimeZone.getTimeZone("America/Toronto")
    private val toronto = CityPreset("Toronto", "تورنتو", 43.6551, -79.3855, "America/Toronto")

    private fun at(month: Int, day: Int, hour: Int, minute: Int) =
        GregorianCalendar(zone).apply {
            clear(); set(2026, month - 1, day, hour, minute)
        }.time

    @Test fun matchesMasjidTorontoTimetable() {
        // month, day, fajr, maghrib, isha — as published, local wall-clock.
        val published = listOf(
            listOf(6, 1, 3, 54, 20, 52, 22, 12),
            listOf(6, 21, 3, 46, 21, 3, 22, 23),
            listOf(11, 1, 5, 35, 17, 9, 18, 29),
            listOf(11, 28, 6, 4, 16, 44, 18, 4))
        for (row in published) {
            val (month, day) = row
            val entries = PrayerEngine.today(
                toronto, at(month, day, 12, 0),
                CalculationMethodChoice.MUSLIM_ASSOCIATION_OF_CANADA, MadhabChoice.SHAFI)
            assertEquals(5, entries.size)
            val fajr = entries[0].time; val maghrib = entries[3].time; val isha = entries[4].time
            fun near(actual: java.util.Date, h: Int, m: Int) =
                abs(actual.time - at(month, day, h, m).time) <= 120_000L
            assertTrue("Fajr $month/$day", near(fajr, row[2], row[3]))
            assertTrue("Maghrib $month/$day", near(maghrib, row[4], row[5]))
            assertTrue("Isha $month/$day", near(isha, row[6], row[7]))
            assertTrue("Isha is Maghrib + 80 min", abs(isha.time - maghrib.time - 80 * 60_000L) <= 61_000L)
        }
    }
}
