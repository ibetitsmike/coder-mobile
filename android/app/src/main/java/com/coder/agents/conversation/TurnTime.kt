package com.coder.agents.conversation

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale

/**
 * The time for today, the weekday for the past six days, then the date, with the year when it differs
 * (formatTurnTimestamp, MessageActions.tsx). [pattern] turns a skeleton into the device's own order and
 * separators, where the web is always en-US.
 */
internal fun turnTimeLabel(at: Instant, now: Instant, zone: ZoneId, locale: Locale, clock24: Boolean, pattern: (skeleton: String) -> String): String {
    val day = LocalDate.ofInstant(at, zone)
    val today = LocalDate.ofInstant(now, zone)
    val skeleton = when {
        ChronoUnit.DAYS.between(day, today) <= 0 -> if (clock24) "Hm" else "hm"
        ChronoUnit.DAYS.between(day, today) < 7 -> "EEE"
        day.year == today.year -> "MMMd"
        else -> "yMMMd"
    }
    return DateTimeFormatter.ofPattern(pattern(skeleton), locale).withZone(zone).format(at)
}
