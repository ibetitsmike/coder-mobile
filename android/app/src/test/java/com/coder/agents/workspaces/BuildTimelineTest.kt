package com.coder.agents.workspaces

import java.time.Instant
import java.util.Locale
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class BuildTimelineTest {
    private val base = 1_795_000_000_000L
    private val zero = "0001-01-01T00:00:00Z"

    private fun at(seconds: Double) = Instant.ofEpochMilli(base + (seconds * 1000).toLong()).toString()
    private fun range(start: Int, end: Int) = TimeRange(base + start * 1000L, base + end * 1000L)

    private fun provisioner(stage: String, resource: String, start: Double, end: Double, action: String = "create", startedAt: String = at(start)) =
        JSONObject().put("started_at", startedAt).put("ended_at", at(end)).put("stage", stage)
            .put("source", "docker").put("action", action).put("resource", resource)

    private fun connection(agent: String, name: String, start: Double, end: Double) =
        JSONObject().put("started_at", at(start)).put("ended_at", at(end)).put("stage", "connect")
            .put("workspace_agent_id", agent).put("workspace_agent_name", name)

    private fun script(agent: String, name: String, start: Double, end: Double, status: String = "ok", code: Int = 0) =
        JSONObject().put("started_at", at(start)).put("ended_at", at(end)).put("stage", "start").put("status", status)
            .put("exit_code", code).put("display_name", name).put("workspace_agent_id", agent)

    private fun timeline(provisioner: List<JSONObject> = emptyList(), scripts: List<JSONObject> = emptyList(),
        connections: List<JSONObject> = emptyList()) = decodeBuildTimeline(JSONObject().put("provisioner_timings", JSONArray(provisioner))
        .put("agent_script_timings", JSONArray(scripts)).put("agent_connection_timings", JSONArray(connections)).toString())

    private fun BuildTimeline.stage(stage: TimingStage) = stages.first { it.stage == stage }

    private val full = timeline(
        provisioner = listOf(
            provisioner("init", "coder_stage_init", 0.0, 2.0),
            provisioner("plan", "coder_stage_plan", 2.0, 5.0),
            provisioner("plan", "docker_image.main", 2.0, 4.0, action = "read"),
            provisioner("apply", "coder_stage_apply", 5.0, 9.0),
            provisioner("apply", "docker_container.workspace", 5.0, 9.0),
            provisioner("apply", "docker_volume.home", 5.0, 6.0),
            provisioner("apply", "coder_agent.main", 5.0, 5.5),
            provisioner("apply", "data.coder_workspace.me", 5.0, 5.2),
            provisioner("apply", "module.coder-login.coder_script.x", 5.0, 5.1),
            provisioner("graph", "coder_stage_graph", 9.0, 10.0),
        ),
        scripts = listOf(script("a-1", "Install tools", 12.0, 15.0), script("a-1", "Clone repo", 11.0, 20.0, "exit_failure", 2)),
        connections = listOf(connection("a-1", "main", 10.0, 11.0)),
    )

    @Test fun `provisioning comes first, then connect and startup scripts for each agent once`() {
        val timeline = timeline(listOf(provisioner("init", "coder_stage_init", 0.0, 1.0)), connections = listOf(
            connection("a-1", "main", 1.0, 2.0), connection("a-1", "main", 1.0, 3.0), connection("a-2", "sidecar", 1.0, 2.0)))
        assertEquals(listOf(null to TimingStage.Init, null to TimingStage.Plan, null to TimingStage.Apply, null to TimingStage.Graph,
            "main" to TimingStage.Connect, "main" to TimingStage.Start, "sidecar" to TimingStage.Connect, "sidecar" to TimingStage.Start),
            timeline.stages.map { stage -> stage.agentName.takeIf { stage.agentId != null } to stage.stage })
        assertEquals(range(1, 3), timeline.stage(TimingStage.Connect).range)
        assertNull(timeline.stage(TimingStage.Plan).range)
    }

    @Test fun `a stage spans its timings and the total spans every timing`() {
        assertEquals(range(5, 9), full.stage(TimingStage.Apply).range)
        assertEquals(range(0, 20), full.total)
        assertEquals(range(0, 20), full.range)
    }

    @Test fun `a zero start is skipped and a stage with only zero starts is an instant at its end`() {
        val timeline = timeline(listOf(
            provisioner("init", "coder_stage_init", 0.0, 4.0, startedAt = zero),
            provisioner("plan", "a", 0.0, 6.0, startedAt = zero),
            provisioner("plan", "b", 2.0, 5.0),
        ), connections = listOf(connection("a-1", "main", 6.0, 7.0)))
        assertEquals(range(4, 4), timeline.stage(TimingStage.Init).range)
        assertNull(timeline.stage(TimingStage.Init).duration)
        assertEquals(range(2, 6), timeline.stage(TimingStage.Plan).range)
    }

    @Test fun `a stage hides Coder's own resources, keeps its boundary and opens with more than one other row`() {
        val apply = full.stage(TimingStage.Apply)
        assertEquals(listOf("coder_stage_apply", "docker_container.workspace", "docker_volume.home"), apply.resources.map { it.name })
        assertEquals(listOf(true, false, false), apply.resources.map { it.boundary })
        assertTrue(apply.opens)
        assertFalse(full.stage(TimingStage.Plan).opens)
        assertFalse(full.stage(TimingStage.Connect).opens)
        assertTrue(full.stage(TimingStage.Start).opens)
    }

    @Test fun `a script reported twice keeps its latest run in start order`() {
        val timeline = timeline(listOf(provisioner("init", "x", 0.0, 1.0)), listOf(
            script("a-1", "Install", 2.0, 3.0, "exit_failure", 1), script("a-1", "Clone", 4.0, 5.0), script("a-1", "Install", 6.0, 8.0)),
            listOf(connection("a-1", "main", 1.0, 2.0)))
        val start = timeline.stage(TimingStage.Start)
        assertEquals(listOf("Clone" to "ok", "Install" to "ok"), start.scripts.map { it.name to it.status })
        assertFalse(start.failed)
        assertEquals(3, timeline.reported)
    }

    @Test fun `a failed script marks the startup stage`() {
        val start = full.stage(TimingStage.Start)
        assertTrue(start.failed)
        assertEquals(listOf(ScriptTiming("Clone repo", "exit_failure", 2, range(11, 20)), ScriptTiming("Install tools", "ok", 0, range(12, 15))),
            start.scripts)
    }

    @Test fun `a timeline draws once the provisioner and an agent reported`() {
        val init = listOf(provisioner("init", "x", 0.0, 1.0))
        val connect = listOf(connection("a", "main", 1.0, 2.0))
        assertFalse(decodeBuildTimeline("{}").drawable)
        assertFalse(decodeBuildTimeline("""{"provisioner_timings":null}""").drawable)
        assertFalse(timeline(init).drawable)
        assertFalse(timeline(connections = connect).drawable)
        assertTrue(timeline(init, connections = connect).drawable)
        assertThrows(JSONException::class.java) { decodeBuildTimeline("""{"provisioner_timings":[{"stage":"init"}]}""") }
    }

    @Test fun `durations use the largest unit that fits`() {
        fun text(millis: Long) = timingText(millis, Locale.US)
        assertEquals(listOf("450ms", "1.5s", "12.35s", "2.5m", "2h", "3d", "2w", "1y"), listOf(450L, 1_500L, 12_345L, 150_000L,
            5_400_000L, 3 * 86_400_000L, 14 * 86_400_000L, 400 * 86_400_000L).map(::text))
        assertEquals("1,5s", timingText(1_500, Locale.GERMANY))
    }

    @Test fun `a bar stays on its track`() {
        val total = range(0, 20)
        assertEquals(BarPlace(0.25, 0.25), range(5, 10).within(total))
        assertEquals(BarPlace(0.0, 1.0), total.within(total))
        assertEquals(BarPlace(0.2, 0.0), TimeRange(base + 4_000, Instant.parse(zero).toEpochMilli()).within(total))
        assertEquals(BarPlace(0.75, 0.25), range(15, 60).within(total))
        assertEquals(0.0, range(-5, 2).within(total).offset, 0.0)
        assertEquals(BarPlace(0.0, 0.0), range(0, 0).within(range(0, 0)))
        assertNull(emptyList<TimeRange>().merged())
    }
}
