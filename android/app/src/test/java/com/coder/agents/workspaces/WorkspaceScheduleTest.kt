package com.coder.agents.workspaces

import com.coder.agents.R
import java.time.Instant
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class WorkspaceScheduleTest {
    private val now = Instant.parse("2026-06-01T12:00:00Z")

    private fun workspace(
        status: String = "running",
        transition: String = "start",
        jobStatus: String? = "succeeded",
        created: String? = null,
        deadline: String? = null,
        maxDeadline: String? = null,
        updated: String? = null,
        lastUsed: String? = null,
        healthy: Boolean = true,
    ) = decodeWorkspace(
        JSONObject()
            .put("id", "w").put("name", "dev").put("owner_id", "me").put("owner_name", "demo")
            .put("template_id", "t").put("template_name", "linux")
            .put("latest_build", JSONObject()
                .put("workspace_id", "w").put("id", "b").put("status", status).put("transition", transition)
                .put("job", if (jobStatus == null) JSONObject.NULL else JSONObject().put("status", jobStatus))
                .put("created_at", created ?: JSONObject.NULL)
                .put("deadline", deadline ?: JSONObject.NULL)
                .put("max_deadline", maxDeadline ?: JSONObject.NULL)
                .put("updated_at", updated ?: JSONObject.NULL))
            .put("last_used_at", lastUsed ?: JSONObject.NULL)
            .put("health", JSONObject().put("healthy", healthy)),
    )

    @Test fun `the deadline row exists only while the workspace is on and has a deadline`() {
        val on = workspace(deadline = "2026-06-01T16:00:00Z")
        assertEquals(now.plusSeconds(4 * 3600), WorkspaceSchedule.deadline(on))
        assertTrue(isWorkspaceOn(on))
        // The web checks the build transition and job, never the build status.
        assertEquals(null, WorkspaceSchedule.deadline(workspace(deadline = "2026-06-01T16:00:00Z", transition = "stop")))
        assertEquals(null, WorkspaceSchedule.deadline(workspace(deadline = "2026-06-01T16:00:00Z", jobStatus = "failed")))
        assertEquals(null, WorkspaceSchedule.deadline(workspace()))
        assertFalse(isWorkspaceOn(workspace(deadline = "2026-06-01T16:00:00Z", jobStatus = "failed")))
    }

    @Test fun `the stop text follows the time left`() {
        fun stop(deadline: String) = workspace(deadline = deadline).let { autostop(it, it.build.deadline!!, now) }
        assertEquals(Autostop.Stop, stop("2026-06-01T13:00:00Z"))
        assertEquals(Autostop.StopSoon, stop("2026-06-01T12:59:59Z"))
        assertEquals(Autostop.ShuttingDown, stop("2026-06-01T11:59:00Z"))
    }

    @Test fun `only a workspace in use near its maximum must stop soon`() {
        fun stop(max: String?, used: String) =
            workspace(deadline = "2026-06-01T20:00:00Z", maxDeadline = max, lastUsed = used).let { autostop(it, it.build.deadline!!, now) }
        assertEquals(Autostop.RequiredSoon, stop("2026-06-01T21:59:00Z", "2026-06-01T11:59:30Z"))
        assertEquals(Autostop.Stop, stop("2026-06-01T22:30:00Z", "2026-06-01T11:59:30Z"))
        assertEquals(Autostop.Stop, stop("2026-06-01T21:59:00Z", "2026-06-01T10:00:00Z"))
        assertEquals(Autostop.Stop, stop(null, "2026-06-01T11:59:30Z"))
    }

    @Test fun `activity follows the web connected ready and inactive rules`() {
        val connected = workspace(lastUsed = "2026-06-01T11:59:00Z", updated = "2026-06-01T11:00:00Z")
        assertEquals(WorkspaceActivity.Connected, workspaceActivity(connected, now))
        val ready = workspace(lastUsed = "2026-06-01T11:59:00Z", created = "2026-06-01T11:59:30Z")
        assertEquals(WorkspaceActivity.Ready, workspaceActivity(ready, now))
        val stale = workspace(lastUsed = "2026-06-01T10:00:00Z")
        assertEquals(WorkspaceActivity.Inactive, workspaceActivity(stale, now))
        assertEquals(WorkspaceActivity.NotRunning, workspaceActivity(workspace(status = "stopped"), now))
        // An unhealthy agent never reads as ready.
        val sick = workspace(lastUsed = "2026-06-01T11:59:00Z", created = "2026-06-01T11:59:30Z", healthy = false)
        assertEquals(WorkspaceActivity.Connected, workspaceActivity(sick, now))
    }

    @Test fun `one more hour fits only while a whole hour remains before the limit`() {
        val row = workspace(deadline = "2026-06-01T14:00:00Z", updated = "2026-06-01T11:00:00Z")
        val max = requireNotNull(WorkspaceSchedule.maxDeadline(row))
        assertEquals("2026-06-02T11:00:00Z", max.toString())
        assertTrue(WorkspaceSchedule.canAddHour(max.minusSeconds(2 * 3600), row))
        assertTrue(WorkspaceSchedule.canAddHour(max.minusSeconds(3600), row))
        assertFalse(WorkspaceSchedule.canAddHour(max.minusSeconds(3599), row))
        assertFalse(WorkspaceSchedule.canAddHour(max, row))
        // Without the build's updated_at there is no client maximum to add against.
        assertFalse(WorkspaceSchedule.canAddHour(max, workspace(deadline = "2026-06-01T14:00:00Z")))
    }

    @Test fun `one hour comes off only while a whole hour remains above the minimum`() {
        val deadline = now.plusSeconds(2 * 3600)
        assertTrue(WorkspaceSchedule.canSubtractHour(deadline, now))
        assertTrue(WorkspaceSchedule.canSubtractHour(deadline, now.plusSeconds(1800)))
        assertFalse(WorkspaceSchedule.canSubtractHour(deadline, now.plusSeconds(1801)))
        assertEquals(now.plusSeconds(1800), WorkspaceSchedule.minDeadline(now))
    }

    @Test fun `the time left follows the dayjs thresholds`() {
        fun left(seconds: Long) = timeLeft(now, now.plusSeconds(seconds))
        assertEquals(TimeLeft(R.string.ws_stop_in_seconds), left(44))
        assertEquals(TimeLeft(R.string.ws_stop_in_minute), left(60))
        assertEquals(TimeLeft(R.string.ws_stop_in_minutes, 30), left(30 * 60))
        assertEquals(TimeLeft(R.string.ws_stop_in_hour), left(3600))
        assertEquals(TimeLeft(R.string.ws_stop_in_hours, 3), left(3 * 3600 + 30))
        assertEquals(TimeLeft(R.string.ws_stop_in_day), left(86_400))
        assertEquals(TimeLeft(R.string.ws_stop_in_days, 3), left(3 * 86_400))
        assertEquals(TimeLeft(R.string.ws_stop_in_month), left(35 * 86_400))
        assertEquals(TimeLeft(R.string.ws_stop_in_year), left(400 * 86_400))
        assertEquals(TimeLeft(R.string.ws_stop_in_years, 2), left(550 * 86_400))
    }
}
