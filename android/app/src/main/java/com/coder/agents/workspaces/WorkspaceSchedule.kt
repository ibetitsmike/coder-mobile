package com.coder.agents.workspaces

import com.coder.agents.R
import java.time.Duration
import java.time.Instant
import kotlin.math.roundToInt

internal enum class WorkspaceActivity { Ready, Connected, Inactive, NotRunning }

// WorkspaceActivityStatus (site/src/modules/workspaces/activity.ts:11-45).
internal fun workspaceActivity(workspace: Workspace, now: Instant): WorkspaceActivity {
    if (workspace.build.status != "running") return WorkspaceActivity.NotRunning
    val used = workspace.lastUsed
    val usedRecently = used?.isAfter(now.minusSeconds(120)) == true
    val builtRecently = used != null && workspace.build.created?.isAfter(used.minusSeconds(1)) == true
    return when {
        usedRecently && builtRecently && workspace.health.healthy -> WorkspaceActivity.Ready
        usedRecently -> WorkspaceActivity.Connected
        else -> WorkspaceActivity.Inactive
    }
}

// isWorkspaceOn (site/src/utils/workspace.tsx:155-159).
internal fun isWorkspaceOn(workspace: Workspace) =
    workspace.build.transition == "start" && workspace.build.jobStatus == "succeeded"

// autostopDisplay (site/src/utils/schedule.tsx:81-175) for a workspace that is
// on and has a deadline, the only time the row shows.
internal enum class Autostop { RequiredSoon, ShuttingDown, StopSoon, Stop }

internal fun autostop(workspace: Workspace, deadline: Instant, now: Instant): Autostop {
    // The web compares the maximum with the deadline plus two hours, not with
    // now (schedule.tsx:100-106).
    val max = workspace.build.maxDeadline
    return when {
        workspaceActivity(workspace, now) == WorkspaceActivity.Connected && max != null &&
            max.isBefore(deadline.plusSeconds(2 * 3600)) -> Autostop.RequiredSoon
        now.isAfter(deadline) -> Autostop.ShuttingDown
        Duration.between(now, deadline) < Duration.ofHours(1) -> Autostop.StopSoon
        else -> Autostop.Stop
    }
}

// dayjs fromNow with its default thresholds, so the text reads like the web's.
// The count fills the string's placeholder; the others have none.
internal data class TimeLeft(val text: Int, val count: Int = 1)

internal fun timeLeft(now: Instant, deadline: Instant): TimeLeft {
    val seconds = Duration.between(now, deadline).toMillis() / 1000.0
    fun per(unit: Double) = (seconds / unit).roundToInt()
    val minutes = per(60.0)
    val hours = per(3_600.0)
    val days = per(86_400.0)
    val months = per(2_629_746.0)
    return when {
        seconds < 45 -> TimeLeft(R.string.ws_stop_in_seconds)
        seconds < 90 -> TimeLeft(R.string.ws_stop_in_minute)
        minutes < 45 -> TimeLeft(R.string.ws_stop_in_minutes, minutes)
        minutes < 90 -> TimeLeft(R.string.ws_stop_in_hour)
        hours < 22 -> TimeLeft(R.string.ws_stop_in_hours, hours)
        hours < 36 -> TimeLeft(R.string.ws_stop_in_day)
        days < 26 -> TimeLeft(R.string.ws_stop_in_days, days)
        days < 46 -> TimeLeft(R.string.ws_stop_in_month)
        months < 11 -> TimeLeft(R.string.ws_stop_in_months, months)
        months < 18 -> TimeLeft(R.string.ws_stop_in_year)
        else -> TimeLeft(R.string.ws_stop_in_years, per(31_556_952.0).coerceAtLeast(2))
    }
}

internal object WorkspaceSchedule {
    // deadlineExtensionMin and deadlineExtensionMax (schedule.tsx:189-190).
    const val extensionMinSeconds = 30L * 60
    const val extensionMaxSeconds = 24L * 3600

    // The deadline the row shows: only while the workspace is on and has one
    // (WorkspaceScheduleControls.tsx:292-308).
    fun deadline(workspace: Workspace): Instant? = workspace.build.deadline.takeIf { isWorkspaceOn(workspace) }

    // getMaxDeadline (schedule.tsx:197-207): the build's updated_at plus 24 hours.
    fun maxDeadline(workspace: Workspace): Instant? = workspace.build.updated?.plusSeconds(extensionMaxSeconds)

    // getMinDeadline (schedule.tsx:213-215).
    fun minDeadline(now: Instant): Instant = now.plusSeconds(extensionMinSeconds)

    // getMaxDeadlineChange (schedule.tsx:223-226): whole hours between two deadlines.
    fun maxDeadlineChange(deadline: Instant, extreme: Instant): Int =
        (Math.abs(Duration.between(deadline, extreme).toMillis()) / 3_600_000.0).toInt()

    // The plus button works while at least one whole hour fits before the
    // maximum (WorkspaceScheduleControls.tsx:124-130).
    fun canAddHour(deadline: Instant, workspace: Workspace): Boolean {
        val max = maxDeadline(workspace) ?: return false
        return maxDeadlineChange(deadline, max) >= 1
    }

    // The minus button the same way against the minimum, half an hour from now.
    fun canSubtractHour(deadline: Instant, now: Instant): Boolean = maxDeadlineChange(deadline, minDeadline(now)) >= 1
}
