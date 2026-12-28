package com.dayora.app.alarm

import java.time.DayOfWeek.*
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.UUID
import org.junit.Assert.*
import org.junit.Test

class RecurrenceTest {
    private val id = UUID.fromString("05130523-2000-4000-9000-000000000001")

    private fun series(rule: RepeatRule, anchor: String = "2024-01-31T09:00") =
        Recurrence(id, LocalDateTime.parse(anchor), ZoneId.of("UTC"), rule)

    @Test fun exclusiveCursorAndWeeklyAnchor() {
        val anchor = Instant.parse("2024-01-31T09:00:00Z")
        val once = series(RepeatRule.ONCE)
        assertEquals(anchor, once.next(anchor.minusMillis(1))!!.due)
        assertNull(once.next(anchor))
        assertEquals(anchor.plusSeconds(604800), series(RepeatRule.WEEKLY).next(anchor)!!.due)
        val daily = series(RepeatRule.DAILY)
        assertEquals(daily.next(anchor), daily.next(anchor.plusSeconds(1800)))
    }

    @Test fun clampingPreservesOriginalAnchor() {
        val monthly = series(RepeatRule.MONTHLY)
        val feb = monthly.next(Instant.parse("2024-01-31T09:00:00Z"))!!
        assertEquals("2024-02-29T09:00", feb.nominal.toString())
        assertEquals("2024-03-31T09:00", monthly.next(feb.due)!!.nominal.toString())
        assertEquals("2025-02-28T09:00", monthly.next(Instant.parse("2025-02-01T00:00:00Z"))!!.nominal.toString())
    }

    @Test fun weekdaysAndWeekends() {
        fun next(vararg days: java.time.DayOfWeek) = Recurrence(
            id, LocalDateTime.parse("2024-01-01T09:00"), ZoneId.of("UTC"),
            RepeatRule.CUSTOM, days.toSet()
        ).next(Instant.parse("2024-02-02T10:00:00Z"))!!.nominal.dayOfWeek
        assertEquals(MONDAY, next(MONDAY, TUESDAY, WEDNESDAY, THURSDAY, FRIDAY))
        assertEquals(SATURDAY, next(SATURDAY, SUNDAY))
        assertEquals(WEDNESDAY, next(WEDNESDAY))
    }

    @Test fun gapUsesFirstValidMinuteAndOverlapFiresOnce() {
        val daily = Recurrence(id, LocalDateTime.parse("2024-01-01T02:30"),
            ZoneId.of("Europe/Zurich"), RepeatRule.DAILY)
        val spring = daily.next(Instant.parse("2024-03-30T12:00:00Z"))!!
        assertEquals(Instant.parse("2024-03-31T01:00:00Z"), spring.due)
        val autumn = daily.next(Instant.parse("2024-10-26T12:00:00Z"))!!
        assertEquals(Instant.parse("2024-10-27T00:30:00Z"), autumn.due)
        assertEquals(Instant.parse("2024-10-28T01:30:00Z"), daily.next(autumn.due)!!.due)
    }

    @Test fun dayHasItsOwnTimeAndTheOneAfter() {
        val from = Instant.parse("2024-02-10T00:00:00Z")
        val to = Instant.parse("2024-02-11T00:00:00Z")
        fun days(rule: RepeatRule) = series(rule).around(from, to).map { it.nominal.toString() }
        assertEquals(listOf("2024-02-10T09:00", "2024-02-11T09:00"), days(RepeatRule.DAILY))
        assertEquals(listOf("2024-02-14T09:00"), days(RepeatRule.WEEKLY))
        assertEquals("a single time stays known once it has passed", listOf("2024-01-31T09:00"), days(RepeatRule.ONCE))
        // The same identity as the one that is scheduled.
        assertEquals(series(RepeatRule.DAILY).next(from), series(RepeatRule.DAILY).around(from, to).first())
        val midnight = series(RepeatRule.DAILY, "2024-01-31T00:00").around(from, to)
        assertEquals(listOf(from, to), midnight.map { it.due })
    }

    @Test fun timesWhileOffAreNotDue() {
        fun follow(old: Watch?, on: Boolean, now: Long, today: Long? = 900, timing: String = "a") =
            Watch.follow(old, timing, on, now, today)
        val on = follow(null, true, 100)
        assertEquals(Watch("a", 100), on)
        assertEquals(on, follow(on, true, 1000))
        assertEquals("off and on again after it was due", on, follow(follow(on, false, 1000), true, 1100))
        assertEquals("due while it was off", Watch("a", 1000), follow(follow(on, false, 800), true, 1000))
        assertEquals("on again before it is due", on, follow(follow(on, false, 700), true, 800))
        assertEquals("the first pause counts", 700L, follow(follow(on, false, 700), false, 950).off)
        assertEquals("new times start now", Watch("b", 1000), follow(on, true, 1000, timing = "b"))
        assertEquals("created while off", Watch("a", 1000), follow(follow(null, false, 500), true, 1000))
    }
}
