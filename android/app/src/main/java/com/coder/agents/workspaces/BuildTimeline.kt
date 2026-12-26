package com.coder.agents.workspaces

import java.math.RoundingMode
import java.text.NumberFormat
import java.time.Instant
import java.util.Locale
import kotlin.math.abs
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

// A bar's place on its track, as fractions of the track.
internal data class BarPlace(val offset: Double, val width: Double)

// Whole milliseconds, like the web's Date.
internal data class TimeRange(val start: Long, val end: Long) {
    val millis get() = end - start

    // An open range or an empty total never draws outside the track.
    fun within(total: TimeRange): BarPlace {
        if (total.millis <= 0) return BarPlace(0.0, 0.0)
        val offset = ((start - total.start).toDouble() / total.millis).coerceIn(0.0, 1.0)
        return BarPlace(offset, (millis.toDouble() / total.millis).coerceIn(0.0, 1 - offset))
    }
}

private val yearTwo = Instant.parse("0002-01-01T00:00:00Z").toEpochMilli()

// mergeTimeRanges (Chart/utils.ts:12-36): Go's zero time is no start, so a
// range with only zero starts is an instant at its end.
internal fun List<TimeRange>.merged(): TimeRange? {
    val end = maxOfOrNull { it.end } ?: return null
    return TimeRange(filter { it.start >= yearTwo }.minOfOrNull { it.start } ?: end, end)
}

// formatTime (Chart/utils.ts:86-122).
internal fun timingText(millis: Long, locale: Locale = Locale.getDefault()): String {
    val second = 1000.0
    val minute = 60 * second
    val hour = 60 * minute
    val day = 24 * hour
    val size = abs(millis)
    val (unit, name, digits) = when {
        size < second -> Triple(1.0, "ms", 2)
        size < minute -> Triple(second, "s", 2)
        size < hour -> Triple(minute, "m", 1)
        size < day -> Triple(hour, "h", 0)
        size < 7 * day -> Triple(day, "d", 0)
        size < 365 * day -> Triple(7 * day, "w", 0)
        else -> Triple(365 * day, "y", 0)
    }
    val format = NumberFormat.getNumberInstance(locale)
    format.maximumFractionDigits = digits
    format.roundingMode = RoundingMode.HALF_UP
    return format.format(millis / unit) + name
}

internal enum class TimingStage(val wire: String) {
    Init("init"), Plan("plan"), Apply("apply"), Graph("graph"), Connect("connect"), Start("start")
}

internal data class ResourceTiming(val name: String, val source: String, val action: String, val range: TimeRange) {
    // ResourcesChart.tsx:126-136.
    val boundary get() = name.startsWith("coder_stage_")
    val hidden get() = !boundary && (name.startsWith("data.coder") || name.startsWith("module.coder") || name.startsWith("coder_"))
}

internal data class ScriptTiming(val name: String, val status: String, val exitCode: Int, val range: TimeRange)

// One row of StagesChart. A provisioning stage has no agent.
internal data class TimelineStage(
    val stage: TimingStage,
    val agentId: String? = null,
    val agentName: String = "",
    // The union of the stage's timings, null when it has none.
    val range: TimeRange? = null,
    val resources: List<ResourceTiming> = emptyList(),
    val scripts: List<ScriptTiming> = emptyList(),
) {
    val failed get() = scripts.any { it.status == "exit_failure" }

    // StagesChart.tsx:167-188: a bar opens only with more than one row to show.
    val opens get() = resources.count { !it.boundary } > 1 || scripts.size > 1

    // Null reads "Invalid" (StagesChart.tsx:163-197).
    val duration get() = range?.millis?.takeIf { it > 0 }
}

internal data class BuildTimeline(
    // The provisioning stages, then connect and startup scripts per agent.
    val stages: List<TimelineStage>,
    val total: TimeRange?,
    // Both the provisioner and an agent reported (WorkspaceTimings.tsx:60-68).
    val drawable: Boolean,
    // Every connection and script timing the server sent, repeats and other stages included.
    val connections: Int,
    val reported: Int,
) {
    // The bars' scale: only the shown stages (StagesChart.tsx:79-81).
    val range = stages.mapNotNull { it.range }.merged()
}

private class Timed<out T>(val stage: String, val agentId: String, val range: TimeRange, val value: T)

internal fun decodeBuildTimeline(body: String): BuildTimeline {
    val data = JSONObject(body)
    val resources = data.timings("provisioner_timings") { row, range ->
        ResourceTiming(row.optString("resource"), row.optString("source"), row.optString("action"), range)
    }
    val connections = data.timings("agent_connection_timings") { row, _ -> row.optString("workspace_agent_name") }
    val reported = data.timings("agent_script_timings") { row, range ->
        ScriptTiming(row.optString("display_name"), row.optString("status"), row.optInt("exit_code"), range)
    }
    // Scripts also run at stop and on a schedule, which can be hours after the build.
    // The server can return one script more than once (coder/coder#15413): the
    // latest run of each stays, in start order.
    val scripts = reported.filter { it.stage == TimingStage.Start.wire }.sortedByDescending { it.range.start }.distinctBy { it.agentId to it.value.name }
        .sortedBy { it.range.start }
    val provisioning = listOf(TimingStage.Init, TimingStage.Plan, TimingStage.Apply, TimingStage.Graph).map { stage ->
        val rows = resources.filter { it.stage == stage.wire }
        TimelineStage(stage, range = rows.map { it.range }.merged(),
            resources = rows.map { it.value }.filter { !it.hidden })
    }
    val agents = connections.distinctBy { it.agentId }.flatMap { agent ->
        listOf(TimingStage.Connect, TimingStage.Start).map { stage ->
            val connects = connections.filter { it.stage == stage.wire && it.agentId == agent.agentId }
            val runs = if (stage == TimingStage.Start) scripts.filter { it.agentId == agent.agentId } else emptyList()
            TimelineStage(stage, agent.agentId, agent.value, (connects + runs).map { it.range }.merged(),
                scripts = runs.map { it.value })
        }
    }
    return BuildTimeline(provisioning + agents, (resources + connections + scripts).map { it.range }.merged(),
        drawable = resources.isNotEmpty() && connections.isNotEmpty(), connections = connections.size, reported = reported.size)
}

private fun <T> JSONObject.timings(key: String, value: (JSONObject, TimeRange) -> T): List<Timed<T>> {
    val rows = optJSONArray(key) ?: JSONArray()
    return List(rows.length()) { index ->
        val row = rows.getJSONObject(index)
        fun at(name: String) = row.time(name)?.toEpochMilli() ?: throw JSONException("Invalid $name")
        val range = TimeRange(at("started_at"), at("ended_at"))
        Timed(row.optString("stage"), row.optString("workspace_agent_id"), range, value(row, range))
    }
}
