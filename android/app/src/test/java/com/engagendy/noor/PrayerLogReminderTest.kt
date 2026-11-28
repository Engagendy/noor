package com.engagendy.noor

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.GregorianCalendar
import java.util.TimeZone

class PrayerLogReminderTest {
    private val min = 60_000L
    private val t0 = 1_000_000_000_000L

    @Test fun delayIsAddedWhenItFitsBeforeTheNextPrayer() {
        for (d in PrayerLogReminder.DELAY_CHOICES)
            assertEquals(t0 + d * min, PrayerLogReminder.fireTimeMs(t0, t0 + 4 * 60 * min, d))
    }

    @Test fun delayPastTheNextPrayerFiresTenMinutesBefore() {
        val next = t0 + 60 * min
        assertEquals(t0 + 45 * min, PrayerLogReminder.fireTimeMs(t0, next, 45))
        assertEquals(t0 + 50 * min, PrayerLogReminder.fireTimeMs(t0, next, 90))
        assertEquals(t0 + 50 * min, PrayerLogReminder.fireTimeMs(t0, next, 60)) // exactly at next
    }

    @Test fun ishaUsesTheChosenDelayAsIs() {
        assertEquals(t0 + 90 * min, PrayerLogReminder.fireTimeMs(t0, null, 90))
    }

    @Test fun markedPrayersAreNotPosted() {
        val day = "2026-11-28"
        var log = PrayerLogData()
        assertTrue(PrayerLogReminder.shouldPost(true, log, 2, day))
        assertFalse(PrayerLogReminder.shouldPost(false, log, 2, day))
        log = log.set(PrayerMark.PRAYED, 2, day)
        assertFalse(PrayerLogReminder.shouldPost(true, log, 2, day))
        log = log.set(PrayerMark.MISSED, 3, day)
        assertFalse(PrayerLogReminder.shouldPost(true, log, 3, day))
        assertTrue(PrayerLogReminder.shouldPost(true, log, 4, day))
        // Unmarked again -> posts again.
        assertTrue(PrayerLogReminder.shouldPost(true, log.set(PrayerMark.UNMARKED, 2, day), 2, day))
    }

    @Test fun planSkipsMarkedAndPastAndKeepsPayloadDay() {
        val times = List(5) { t0 + it * 3 * 60 * min }
        var log = PrayerLogData().set(PrayerMark.PRAYED, 1, "2026-11-28")
        val plan = PrayerLogReminder.plan(listOf("2026-11-28" to times), 45, log, t0)
        assertEquals(listOf(0, 2, 3, 4), plan.map { it.prayer })
        assertTrue(plan.all { it.dayKey == "2026-11-28" })
        // Past reminders (now after the fire time) are dropped.
        val later = PrayerLogReminder.plan(listOf("2026-11-28" to times), 45, PrayerLogData(), t0 + 50 * min)
        assertEquals(listOf(1, 2, 3, 4), later.map { it.prayer })
    }

    @Test fun prayedActionMarksThePayloadDayNeverMissed() {
        val after = PrayerLogReminder.applyPrayed(PrayerLogData(), 4, "2020-01-01")
        assertEquals(PrayerMark.PRAYED, after.mark(4, "2020-01-01"))
        assertEquals(setOf("2020-01-01"), after.days.keys)
        assertEquals(List(5) { 0 }, after.qada)
        assertTrue(after.days.values.none { it.contains('2') })
        // Bad payloads change nothing.
        val log = PrayerLogData()
        assertTrue(PrayerLogReminder.applyPrayed(log, 9, "2020-01-01") === log)
        assertTrue(PrayerLogReminder.applyPrayed(log, 1, "bogus") === log)
    }

    @Test fun dayKeyIsFixedAtSchedulingTimeNotAtActionTime() {
        val tz = TimeZone.getDefault()
        val isha = GregorianCalendar(tz).apply { set(2026, 10, 28, 23, 30, 0) }.timeInMillis
        val fire = PrayerLogReminder.fireTimeMs(isha, null, 90)
        assertEquals("2026-11-28", PrayerLogData.dayKey(java.util.Date(isha)))
        assertEquals("2026-11-29", PrayerLogData.dayKey(java.util.Date(fire)))
        // Acting on that reminder uses the payload key ("2026-11-28").
        val marked = PrayerLogReminder.applyPrayed(PrayerLogData(), 4, "2026-11-28")
        assertEquals(PrayerMark.PRAYED, marked.mark(4, "2026-11-28"))
        assertEquals(PrayerMark.UNMARKED, marked.mark(4, "2026-11-29"))
    }

    @Test fun springForwardDayKeepsElapsedDelay() {
        val ny = TimeZone.getTimeZone("America/New_York")
        // 2026-03-08 01:30 EST; +45 min elapsed crosses the 2:00 jump -> 03:15 EDT.
        val t = GregorianCalendar(ny).apply { set(2026, 2, 8, 1, 30, 0); set(java.util.Calendar.MILLISECOND, 0) }.timeInMillis
        val fire = PrayerLogReminder.fireTimeMs(t, null, 45)
        assertEquals(45 * min, fire - t)
        val c = GregorianCalendar(ny).apply { timeInMillis = fire }
        assertEquals(3, c.get(java.util.Calendar.HOUR_OF_DAY))
        assertEquals(15, c.get(java.util.Calendar.MINUTE))
    }
}
