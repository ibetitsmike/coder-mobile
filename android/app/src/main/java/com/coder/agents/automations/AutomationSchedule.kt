package com.coder.agents.automations

import com.coder.agents.workspaces.cronDay
import com.coder.agents.workspaces.cronDays
import java.time.DayOfWeek
import java.time.LocalTime

internal sealed interface ScheduleText {
    data class Days(val days: Set<DayOfWeek>, val time: LocalTime) : ScheduleText
    data class EveryMinutes(val count: Int) : ScheduleText
    data class EveryHour(val minute: Int) : ScheduleText
    data class MonthDay(val day: Int, val time: LocalTime) : ScheduleText
}

private val digits = Regex("^[0-9]+$")
private val minuteStep = Regex("^\\*/([0-9]+)$")

private fun number(text: String, first: Int, last: Int): Int? =
    text.takeIf(digits::matches)?.toIntOrNull()?.takeIf { it in first..last }

private fun validDayExpression(field: String): Boolean {
    if (field.isBlank()) return false
    return field.split(',').all { part ->
        val pieces = part.split('/')
        if (pieces.size > 2 || pieces[0].isBlank()) return@all false
        val range = pieces[0]
        if (range != "*" && range != "?") {
            val ends = range.split('-')
            if (ends.size > 2 || ends.any { cronDay(it) == null }) return@all false
        }
        if (pieces.size == 2 && pieces[1].toIntOrNull()?.let { it < 1 } != false) return@all false
        true
    }
}

private fun days(field: String): Set<DayOfWeek>? {
    if (!validDayExpression(field)) return null
    return try {
        cronDays(field).ifEmpty { null }
    } catch (_: IllegalArgumentException) {
        null
    }
}

internal fun scheduleText(cron: String?): ScheduleText? {
    if (cron.isNullOrBlank()) return null
    val fields = cron.trim().split(Regex("\\s+"))
    if (fields.size != 5) return null
    val (minuteField, hourField, monthDayField, monthField, dayField) = fields
    val everyDay = hourField == "*" && monthDayField == "*" && monthField == "*" && dayField == "*"
    minuteStep.matchEntire(minuteField)?.let { match ->
        if (!everyDay) return null
        val count = match.groupValues[1].toIntOrNull() ?: return null
        return if (count > 0 && 60 % count == 0) ScheduleText.EveryMinutes(count) else null
    }
    val minute = number(minuteField, 0, 59) ?: return null
    if (everyDay) return ScheduleText.EveryHour(minute)
    val hour = number(hourField, 0, 23) ?: return null
    val time = LocalTime.of(hour, minute)
    if (monthDayField == "*" && monthField == "*") {
        val days = days(dayField) ?: return null
        return ScheduleText.Days(days, time)
    }
    if (monthField == "*" && dayField == "*") {
        val day = number(monthDayField, 1, 31) ?: return null
        return ScheduleText.MonthDay(day, time)
    }
    return null
}

internal fun scheduleForm(cron: String?): Pair<Set<DayOfWeek>, LocalTime>? {
    val days = scheduleText(cron) as? ScheduleText.Days ?: return null
    return days.days to days.time
}
