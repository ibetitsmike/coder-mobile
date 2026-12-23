package com.coder.agents.workspaces

import androidx.compose.runtime.mutableStateListOf
import com.coder.agents.wire.partTime
import org.json.JSONArray
import org.json.JSONException

internal data class LogStage(val name: String, val seconds: Long?, val lines: List<BuildLogLine>)

internal fun List<BuildLogLine>.logStages(): List<LogStage> = groupBy { it.stage }.map { (stage, lines) ->
    logStage(stage, lines, lines.any { it.output.isNotEmpty() })
}

private fun logStage(name: String, lines: List<BuildLogLine>, hasOutput: Boolean): LogStage {
    val first = lines.first().created
    val last = lines.last().created
    val seconds = if (lines.size < 2 || first == null || last == null) null
        else (last.toEpochMilli() - first.toEpochMilli()) / 1000
    return LogStage(name, seconds, if (hasOutput) lines else emptyList())
}

// The web's build-logs.txt (DownloadLogsDialog.tsx:74-83).
internal fun List<BuildLogLine>.logText() = joinToString("\n") { plainLog(it.output) }

internal class LiveBuildLog {
    private class Group(val index: Int) {
        val lines = mutableStateListOf<BuildLogLine>()
        var hasOutput = false
    }

    private val groups = mutableMapOf<String, Group>()
    private val ordered = mutableStateListOf<LogStage>()
    val stages get() = ordered.toList()

    fun append(line: BuildLogLine) {
        val group = groups.getOrPut(line.stage) { Group(ordered.size) }
        group.lines.add(line)
        if (line.output.isNotEmpty()) group.hasOutput = true
        // SnapshotStateList.toList returns an immutable snapshot without copying all prior lines.
        val stage = logStage(line.stage, group.lines.toList(), group.hasOutput)
        if (group.index == ordered.size) ordered.add(stage) else ordered[group.index] = stage
    }

    fun clear() {
        groups.clear()
        ordered.clear()
    }
}

private fun startupSortKey(line: BuildLogLine) = line.created?.toEpochMilli() ?: Long.MAX_VALUE

internal fun List<BuildLogLine>.appendStartupLogs(frame: String): List<BuildLogLine> {
    val parsed = try {
        val logs = JSONArray(frame)
        if (logs.length() == 0) return this
        List(logs.length()) { index ->
            val log = logs.getJSONObject(index)
            BuildLogLine(log.logId(), "", log.optString("level"), log.getString("output"), log.partTime("created_at"))
        }
    } catch (_: JSONException) {
        return this
    }
    val batch = parsed.sortedBy(::startupSortKey)
    // Each frame starts from the previous sorted result. Older rows win timestamp ties.
    if (isEmpty()) return batch
    if (startupSortKey(last()) <= startupSortKey(batch.first())) return this + batch
    val merged = ArrayList<BuildLogLine>(size + batch.size)
    var prior = 0
    var next = 0
    while (prior < size && next < batch.size) {
        if (startupSortKey(this[prior]) <= startupSortKey(batch[next])) merged.add(this[prior++])
        else merged.add(batch[next++])
    }
    merged.addAll(subList(prior, size))
    merged.addAll(batch.subList(next, batch.size))
    return merged
}
