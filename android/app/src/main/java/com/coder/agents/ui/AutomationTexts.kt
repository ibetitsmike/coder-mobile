package com.coder.agents.ui

import android.text.format.DateFormat
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import com.coder.agents.R
import com.coder.agents.automations.Automation
import com.coder.agents.automations.AutomationDetail
import com.coder.agents.automations.AutomationKind
import com.coder.agents.automations.AutomationRun
import com.coder.agents.automations.RunOutcome
import com.coder.agents.automations.detail
import com.coder.agents.automations.ScheduleText
import com.coder.agents.automations.scheduleText
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.DateTimeException
import java.time.format.TextStyle
import java.util.Locale

private val allDays = DayOfWeek.entries.toSet()
private val weekdays = setOf(
    DayOfWeek.MONDAY, DayOfWeek.TUESDAY, DayOfWeek.WEDNESDAY,
    DayOfWeek.THURSDAY, DayOfWeek.FRIDAY,
)

/** The date and time in the schedule's zone, or the phone's zone for an event. */
internal fun automationDateLabel(
    at: Instant,
    now: Instant,
    zone: String?,
    locale: Locale,
    clock24: Boolean,
    pattern: (String) -> String,
    weekday: Boolean = false,
): String? {
    val zoneId = try {
        if (zone.isNullOrBlank()) ZoneId.systemDefault() else ZoneId.of(zone)
    } catch (_: DateTimeException) {
        return null
    }
    val date = at.atZone(zoneId).toLocalDate()
    val today = now.atZone(zoneId).toLocalDate()
    val dateSkeleton = if (date.year == today.year) {
        if (weekday) "EEEEMMMd" else "MMMd"
    } else {
        if (weekday) "yEEEEMMMd" else "yMMMd"
    }
    val timeSkeleton = if (clock24) "Hm" else "hm"
    val formatter = DateTimeFormatter.ofPattern(
        "${pattern(dateSkeleton)}, ${pattern(timeSkeleton)}", locale,
    ).withZone(zoneId)
    return formatter.format(at)
}

internal fun automationOutcomeLabel(
    run: AutomationRun?,
    accepted: String,
    skipped: String,
    failed: String,
    noRuns: String,
): String {
    if (run == null) return noRuns
    return when (run.runOutcome) {
        RunOutcome.Accepted -> accepted
        RunOutcome.Skipped -> skipped
        RunOutcome.Failed -> failed
        RunOutcome.Other -> run.outcome.replace('_', ' ')
    }
}

internal fun automationReasonResource(reason: String): Int? = when (reason) {
    "chat_busy" -> R.string.automations_reason_chat_busy
    "missed" -> R.string.automations_reason_missed
    "overlap" -> R.string.automations_reason_overlap
    "owner_inactive" -> R.string.automations_reason_owner_inactive
    "experiment_disabled" -> R.string.automations_reason_experiment_disabled
    "target_unavailable" -> R.string.automations_reason_target_unavailable
    "target_forbidden" -> R.string.automations_reason_target_forbidden
    "model_unavailable" -> R.string.automations_reason_model_unavailable
    "prompt_hook_denied" -> R.string.automations_reason_prompt_hook_denied
    "prompt_hook_failed" -> R.string.automations_reason_prompt_hook_failed
    "mcp_auth_required" -> R.string.automations_reason_mcp_auth_required
    "mcp_forbidden" -> R.string.automations_reason_mcp_forbidden
    "mcp_event_not_found" -> R.string.automations_reason_mcp_event_not_found
    "mcp_event_unsupported" -> R.string.automations_reason_mcp_event_unsupported
    "mcp_invalid_arguments" -> R.string.automations_reason_mcp_invalid_arguments
    "mcp_server_unavailable" -> R.string.automations_reason_mcp_server_unavailable
    "mcp_terminated" -> R.string.automations_reason_mcp_terminated
    else -> null
}

internal fun automationReasonFallback(reason: String): String = reason.replace('_', ' ')

internal fun automationRunIcon(outcome: RunOutcome?): Int? = when (outcome) {
    RunOutcome.Accepted -> R.drawable.ic_check
    RunOutcome.Failed -> R.drawable.ic_cross
    RunOutcome.Skipped -> R.drawable.ic_minus
    else -> null
}

@Composable
internal fun automationScheduleText(automation: Automation): String {
    val context = LocalContext.current
    val locale = LocalConfiguration.current.locales[0]
    val clock24 = DateFormat.is24HourFormat(context)
    val pattern: (String) -> String = { DateFormat.getBestDateTimePattern(locale, it) }
    fun time(value: LocalTime): String {
        val skeleton = if (clock24) "Hm" else "hma"
        return value.format(DateTimeFormatter.ofPattern(pattern(skeleton), locale))
    }
    return when (val schedule = scheduleText(automation.cron)) {
        null -> automation.cron?.takeIf { it.isNotBlank() }
            ?: stringResource(R.string.automations_schedule_unavailable)
        is ScheduleText.Days -> {
            val days = when (schedule.days) {
                allDays -> stringResource(R.string.automations_every_day)
                weekdays -> stringResource(R.string.automations_weekdays)
                else -> schedule.days.sorted().joinToString(", ") {
                    it.getDisplayName(TextStyle.SHORT_STANDALONE, locale)
                }
            }
            stringResource(R.string.automations_schedule_at, days, time(schedule.time))
        }
        is ScheduleText.EveryMinutes -> pluralStringResource(
            R.plurals.automations_every_minutes, schedule.count, schedule.count,
        )
        is ScheduleText.EveryHour -> if (schedule.minute == 0) {
            stringResource(R.string.automations_every_hour)
        } else {
            stringResource(R.string.automations_every_hour_at,
                schedule.minute.toString().padStart(2, '0'))
        }
        is ScheduleText.MonthDay -> stringResource(R.string.automations_month_day,
            schedule.day, time(schedule.time))
    }
}

@Composable
internal fun automationScheduleLine(automation: Automation, ownZone: Boolean = true): String = when (automation.kind) {
    AutomationKind.Schedule -> {
        val schedule = automationScheduleText(automation)
        automation.zone?.takeIf { it.isNotBlank() && (ownZone || it != ZoneId.systemDefault().id) }?.let {
            stringResource(R.string.automations_schedule_with_zone, schedule, it)
        } ?: schedule
    }
    AutomationKind.Event -> automation.eventName?.takeIf { it.isNotBlank() } ?: stringResource(R.string.automations_mcp_event)
    AutomationKind.Unknown -> stringResource(R.string.automations_unknown_kind)
}

@Composable
internal fun automationDateText(automation: Automation, at: Instant, now: Instant): String {
    val context = LocalContext.current
    val locale = LocalConfiguration.current.locales[0]
    val zone = if (automation.kind == AutomationKind.Event) ZoneId.systemDefault().id else automation.zone
    return automationDateLabel(at, now, zone, locale, DateFormat.is24HourFormat(context),
        pattern = { DateFormat.getBestDateTimePattern(locale, it) })
        ?: stringResource(R.string.automations_date_unavailable)
}

@Composable
internal fun automationNextRunText(automation: Automation, at: Instant, now: Instant): String {
    val context = LocalContext.current
    val locale = LocalConfiguration.current.locales[0]
    val clock24 = DateFormat.is24HourFormat(context)
    val pattern: (String) -> String = { DateFormat.getBestDateTimePattern(locale, it) }
    return automationDateLabel(at, now, automation.zone, locale, clock24, pattern, weekday = true)
        ?: stringResource(R.string.automations_date_unavailable)
}

@Composable
internal fun automationDetailText(automation: Automation, now: Instant): String? {
    val detail = automation.detail()
    return when (detail) {
        null -> null
        is AutomationDetail.NextRun -> stringResource(R.string.automations_next_run,
            automationDateText(automation, detail.at, now))
        is AutomationDetail.FirstRun -> stringResource(R.string.automations_first_run,
            automationDateText(automation, detail.at, now))
        AutomationDetail.NoUpcomingRun -> stringResource(R.string.automations_no_upcoming)
        AutomationDetail.Paused -> stringResource(R.string.automations_paused)
        AutomationDetail.Ended -> stringResource(R.string.automations_ended)
    }
}

@Composable
internal fun automationOutcomeText(run: AutomationRun?): String = automationOutcomeLabel(
    run,
    stringResource(R.string.automations_accepted),
    stringResource(R.string.automations_skipped),
    stringResource(R.string.automations_failed),
    stringResource(R.string.automations_no_runs),
)

@Composable
internal fun automationRunText(automation: Automation, run: AutomationRun?, now: Instant): String {
    val outcome = automationOutcomeText(run)
    val runTime = run?.at?.let { automationDateText(automation, it, now) }
    return if (runTime == null) outcome else stringResource(R.string.automations_run_time, outcome, runTime)
}

@Composable
internal fun automationReasonText(reason: String?): String? {
    if (reason.isNullOrEmpty()) return null
    val resource = automationReasonResource(reason)
    return if (resource == null) automationReasonFallback(reason) else stringResource(resource)
}
