package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.auth.readSocket
import okhttp3.WebSocket
import com.coder.agents.conversation.partTime
import java.io.IOException
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

// The display name coderd gives startup scripts' log source (AgentRow.tsx).
internal const val startupScriptName = "Startup Script"

internal data class AgentLogSource(val id: String, val displayName: String)

internal data class AgentScript(
    val logSourceId: String,
    val runOnStart: Boolean = false,
    val exitCode: Int? = null,
    val status: String? = null,
)

internal fun decodeAgentLogSources(row: JSONObject): List<AgentLogSource> = buildList {
    val sources = row.optJSONArray("log_sources") ?: return@buildList
    for (index in 0 until sources.length()) {
        val source = sources.optJSONObject(index) ?: continue
        try {
            add(AgentLogSource(source.id("id"), source.getString("display_name")))
        } catch (_: JSONException) {
            // Skip the malformed source.
        }
    }
}

internal fun decodeAgentScripts(row: JSONObject): List<AgentScript> = buildList {
    val scripts = row.optJSONArray("scripts") ?: return@buildList
    for (index in 0 until scripts.length()) {
        val script = scripts.optJSONObject(index) ?: continue
        try {
            add(AgentScript(
                logSourceId = script.id("log_source_id"),
                runOnStart = script.optBoolean("run_on_start"),
                exitCode = (script.opt("exit_code") as? Number)?.toInt(),
                status = script.string("status"),
            ))
        } catch (_: JSONException) {
            // Skip the malformed script.
        }
    }
}

// isScriptFailed (AgentRow.tsx:133-138): a non-zero exit or a status other
// than ok. A missing status is a script still running.
internal fun isScriptFailed(script: AgentScript?) = script != null &&
    ((script.exitCode ?: 0) != 0 || script.status?.let { it != "ok" } == true)

// The scripts still running while the agent starts (AgentRow.tsx:163-165).
internal fun runningStartupScripts(agent: WorkspaceAgent) =
    agent.scripts.count { it.runOnStart && it.status == null }

// The badge on an agent's Startup logs row (AgentRow.tsx:165-166 and
// DECISIONS P21): scripts still running while the agent starts, or a warning
// when it failed or timed out starting or a script failed.
internal enum class AgentLogsBadge { None, Running, Warning }

internal fun agentLogsBadge(agent: WorkspaceAgent): AgentLogsBadge = when {
    agent.lifecycle == "start_error" || agent.lifecycle == "start_timeout" ||
        agent.scripts.any(::isScriptFailed) -> AgentLogsBadge.Warning
    agent.lifecycle == "starting" && runningStartupScripts(agent) > 0 -> AgentLogsBadge.Running
    else -> AgentLogsBadge.None
}

// One log entry as drawn: the output after its last carriage return, which
// progress bars redraw from (AgentLogLine.tsx:16-26), and the same text
// without ANSI codes for search, Copy and Share.
internal data class AgentLogEntry(
    val id: Long,
    val sourceId: String,
    val level: String,
    val output: String,
    val plain: String,
    val created: Instant?,
)

private val ansiCode = Regex("\u001B\\[[0-9;]*m")

internal fun plainLog(output: String) = output.replace(ansiCode, "")

internal fun AgentLogEntry.sortKey() = (created?.toEpochMilli() ?: Long.MAX_VALUE) to id

// Tab identifiers: "all" then one per source with output
// (AgentRow.tsx:224-294). Failed sources sort first, then the startup
// script, then by name.
internal data class AgentLogTab(
    val id: String,
    val title: String,
    val failed: Boolean = false,
    val startup: Boolean = false,
) {
    companion object {
        val All = AgentLogTab("all", "")
    }
}

internal fun agentLogTabs(agent: WorkspaceAgent, entries: List<AgentLogEntry>, allTitle: String): List<AgentLogTab> {
    val withOutput = entries.filter { it.output.isNotEmpty() }.mapTo(HashSet()) { it.sourceId }
    val sources = agent.logSources
        .filter { it.id in withOutput }
        .map { source ->
            val failed = agent.scripts.firstOrNull { it.logSourceId == source.id }
            AgentLogTab(source.id, source.displayName, isScriptFailed(failed), source.displayName == startupScriptName)
        }
        // localeCompare's order: case does not separate the names.
        .sortedWith(
            compareByDescending<AgentLogTab> { it.failed }
                .thenByDescending { it.startup }
                .thenBy { it.title.lowercase() },
        )
    return listOf(AgentLogTab.All.copy(title = allTitle)) + sources
}

// The reader's tab while it exists, else the first failed source with
// output, else All logs (AgentRow.tsx:224-235).
internal fun selectedAgentLogTab(tabs: List<AgentLogTab>, chosen: String?): AgentLogTab {
    chosen?.let { id -> tabs.firstOrNull { it.id == id }?.let { return it } }
    return tabs.firstOrNull { it.failed } ?: AgentLogTab.All
}

// determineScriptDisplayColor (AgentLogs.tsx:346-351): JavaScript's shift
// wraps at 32 bits but its addition keeps growing, over the UTF-16 units, so
// a source keeps the web's dot color.
internal fun agentLogColorIndex(displayName: String): Int {
    var hash = 0L
    for (unit in displayName) {
        hash = (hash.toInt() shl 5).toLong() + hash + unit.code
    }
    return kotlin.math.abs(hash % 10).toInt()
}

// The selected tab's lines matching the search, in any case and without ANSI
// codes (AgentLogsModel.swift lines(_:)).
internal fun agentLogMatches(entries: List<AgentLogEntry>, tab: AgentLogTab, search: String): List<AgentLogEntry> {
    val query = search.trim()
    return entries.filter { entry ->
        (tab.id == AgentLogTab.All.id || entry.sourceId == tab.id) &&
            (query.isEmpty() || entry.plain.contains(query, ignoreCase = true))
    }
}

// The source drawn on the first line of its run in All logs
// (AgentLogs.tsx:383-399), nil on the other lines and outside All logs.
internal fun agentLogMarkers(lines: List<AgentLogEntry>, all: Boolean,
    sources: List<AgentLogSource>): List<String?> {
    var previous: String? = null
    return lines.map { entry ->
        val startsRun = previous != entry.sourceId
        previous = entry.sourceId
        if (all && startsRun) sources.firstOrNull { it.id == entry.sourceId }?.displayName ?: "Logs" else null
    }
}

// The shown lines, plain text without ANSI codes.
internal fun agentLogsText(lines: List<AgentLogEntry>) = lines.joinToString("\n") { it.plain }

// DownloadSelectedAgentLogsButton's {agent}-{suffix}.txt.
internal fun agentLogsFileName(agentName: String, tab: AgentLogTab): String {
    if (tab.id == AgentLogTab.All.id) return "$agentName-all-logs.txt"
    val slug = tab.title.lowercase()
        .replace(Regex("[^a-z0-9]+"), "-")
        .trim('-')
    return "$agentName-${slug.ifEmpty { tab.id }}.txt"
}

// One frame of the agent logs socket (useAgentLogs.ts): malformed frames are
// ignored and malformed rows are skipped so one bad line never ends the watch.
internal fun decodeAgentLogEntries(frame: String): List<AgentLogEntry> = buildList {
    val logs = try {
        JSONArray(frame)
    } catch (_: JSONException) {
        return@buildList
    }
    for (index in 0 until logs.length()) {
        val log = logs.optJSONObject(index) ?: continue
        try {
            val output = log.getString("output").substringAfterLast('\r')
            add(AgentLogEntry(
                id = log.logId(),
                sourceId = log.optString("source_id"),
                level = log.optString("level"),
                output = output,
                plain = plainLog(output),
                created = log.partTime("created_at"),
            ))
        } catch (_: JSONException) {
            // Skip the malformed line.
        }
    }
}

// The watch keeps at most this many lines; older lines fall off the top
// instead of growing without bound while the agent keeps writing.
internal const val maxAgentLogEntries = 4000

// Streams one agent's startup logs (AgentLogsModel.swift): each frame merges
// into the sorted entries, and a reconnect or a retry resumes after the last
// line seen so nothing duplicates or goes missing.
internal class AgentLogsModel(
    val agentId: String,
    private val session: Session,
    private val requests: BuildRequests,
    private val sockets: WebSocket.Factory,
    private val expired: () -> Unit,
) {
    var entries by mutableStateOf<List<AgentLogEntry>>(emptyList())
        private set
    var loading by mutableStateOf(true)
        private set
    // The stream ended without the screen closing it.
    var failed by mutableStateOf(false)
        private set

    private var lastId = 0L

    suspend fun watch() {
        failed = false
        loading = entries.isEmpty()
        try {
            session.readSocket(requests.agentLogs(agentId, lastId), sockets) { frame ->
                merge(frame)
                // The server's first frame is empty when the agent has no logs.
                loading = false
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            expired()
            return
        } catch (_: IOException) {
            // A failed handshake shows the same failure notice as a closed socket.
        }
        loading = false
        failed = true
    }

    // Merges one frame; visible to tests. Returns whether the entries changed.
    internal suspend fun merge(frame: String): Boolean {
        val current = entries
        val (last, merged) = withContext(Dispatchers.Default) {
            val known = current.mapTo(HashSet()) { it.id }
            val unseen = decodeAgentLogEntries(frame).filter { known.add(it.id) }
            if (unseen.isEmpty()) null
            else unseen.maxOf { it.id } to (current + unseen)
                .sortedWith(compareBy({ it.sortKey().first }, { it.sortKey().second })).takeLast(maxAgentLogEntries)
        } ?: return false
        lastId = maxOf(lastId, last)
        entries = merged
        return true
    }
}
