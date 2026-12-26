package com.coder.agents.conversation

import com.coder.agents.auth.Session
import com.coder.agents.auth.coderHttp
import com.coder.agents.auth.optionalRequest
import com.coder.agents.auth.readSocket
import com.coder.agents.workspaces.BuildLogLine
import com.coder.agents.workspaces.WorkspaceBuilds
import com.coder.agents.workspaces.appendStartupLogs
import com.coder.agents.workspaces.buildLogLine
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONException
import org.json.JSONObject

internal class WorkspaceToolLogs(
    private val session: Session,
    private val builds: WorkspaceBuilds,
) {
    val requests = builds.requests
    val completed = CompletedLogs(builds)

    suspend fun id(workspace: CreatedWorkspace): String? = optionalRequest {
        JSONObject(session.get(requests.workspace(workspace.owner, workspace.name))).getString("id")
    }

    suspend fun overflow(id: String) = when (optionalRequest { builds.buildById(id).logsOverflowed }) {
        null -> Overflow.Unknown
        true -> Overflow.Truncated
        false -> Overflow.None
    }

    fun build(id: String) = flow {
        session.readSocket(requests.followBuildLogs(id), coderHttp) { frame ->
            val line = try {
                JSONObject(frame).buildLogLine()
            } catch (_: JSONException) {
                return@readSocket
            }
            emit(line)
        }
    }.flowOn(Dispatchers.Default)

    fun startup(id: String) = flow {
        var lines = emptyList<BuildLogLine>()
        session.readSocket(requests.followAgentLogs(id), coderHttp) { frame ->
            val next = lines.appendStartupLogs(frame)
            if (next !== lines) {
                lines = next
                emit(lines)
            }
        }
    }.flowOn(Dispatchers.Default)
}

internal class CompletedLogs(private val builds: WorkspaceBuilds, private val now: () -> Long = System::nanoTime) {
    private class Entry {
        val mutex = Mutex()
        var accessed = 0L
        var lines: List<BuildLogLine>? = null
    }

    private val entries = object : LinkedHashMap<String, Entry>(8, 0.75f, true) {
        override fun removeEldestEntry(eldest: Map.Entry<String, Entry>) = size > 4
    }

    suspend fun get(id: String): List<BuildLogLine> {
        val entry = synchronized(entries) { entries.getOrPut(id) { Entry() } }
        return entry.mutex.withLock {
            val cached = entry.lines?.takeIf { now() - entry.accessed in 0 until TimeUnit.MINUTES.toNanos(10) }
            val lines = cached ?: builds.logs(id)
            entry.lines = lines
            entry.accessed = now()
            lines
        }
    }
}
