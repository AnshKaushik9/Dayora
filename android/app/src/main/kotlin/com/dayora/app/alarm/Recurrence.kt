package com.dayora.app.alarm

import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.YearMonth
import java.time.ZoneId
import java.util.UUID

internal enum class RepeatRule { ONCE, DAILY, WEEKLY, MONTHLY, CUSTOM }

internal data class Occurrence(
    val id: UUID,
    val nominal: LocalDateTime,
    val due: Instant
)

internal class Recurrence(
    private val schedule: UUID,
    private val anchor: LocalDateTime,
    private val zone: ZoneId,
    private val rule: RepeatRule,
    weekdays: Set<DayOfWeek> = emptySet()
) {
    private val days = weekdays.toSet()

    init {
        require(anchor.second == 0 && anchor.nano == 0)
        require((rule == RepeatRule.CUSTOM) == days.isNotEmpty())
    }

    private fun matches(date: LocalDate): Boolean = when (rule) {
        RepeatRule.ONCE -> date == anchor.toLocalDate()
        RepeatRule.DAILY -> true
        RepeatRule.WEEKLY -> date.dayOfWeek == anchor.dayOfWeek
        RepeatRule.MONTHLY -> date.dayOfMonth == minOf(anchor.dayOfMonth, date.lengthOfMonth())
        RepeatRule.CUSTOM -> date.dayOfWeek in days
    }

    // The one time of a single reminder, or the time in [from, to) and the first one after it.
    fun around(from: Instant, to: Instant): List<Occurrence> =
        if (rule == RepeatRule.ONCE) listOfNotNull(next(Instant.EPOCH))
        else listOfNotNull(next(from.minusMillis(1))?.takeIf { it.due < to }, next(to.minusMillis(1)))

    // Exclusive cursor. Always derive the candidate from the original wall clock.
    fun next(after: Instant): Occurrence? {
        val start = anchor.toLocalDate()
        var date = maxOf(start, after.atZone(zone).toLocalDate())
        if (rule == RepeatRule.ONCE && date != start) return null
        if (rule == RepeatRule.MONTHLY) {
            val month = YearMonth.from(date)
            date = month.atDay(minOf(anchor.dayOfMonth, month.lengthOfMonth()))
        }
        while (true) {
            if (matches(date)) {
                val nominal = date.atTime(anchor.toLocalTime())
                val offsets = zone.rules.getValidOffsets(nominal)
                val due = if (offsets.isEmpty()) {
                    zone.rules.getTransition(nominal).instant
                } else {
                    nominal.toInstant(offsets.first())
                }
                if (due > after) {
                    val key = "dayora/v1/$schedule/${zone.id}/$nominal"
                    return Occurrence(UUID.nameUUIDFromBytes(key.toByteArray()), nominal, due)
                }
            }
            if (rule == RepeatRule.ONCE) return null
            date = date.plusDays(1)
        }
    }
}
