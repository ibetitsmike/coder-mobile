package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.auth.watch
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import okhttp3.Request
import org.json.JSONException
import org.json.JSONObject

// Keeps one workspace detail page live the web's way (docs/08 sections 4.2
// and 4.6): a fresh workspace fetch, the workspace watch socket, and one
// metadata socket per connected agent. Run it only while the page is in the
// STARTED state; leaving that state cancels every socket.
internal class WorkspaceDetailFeed(
    private val session: Session,
    private val requests: BuildRequests,
) {
    var workspace by mutableStateOf<Workspace?>(null)
        private set
    var loading by mutableStateOf(true)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    val metadata = mutableStateMapOf<String, List<AgentMetadata>>()

    suspend fun run(id: String) = coroutineScope {
        val url = requests.workspace(id)
        val watch = url.newBuilder().addPathSegment("watch-ws").build()
        fun apply(row: JSONObject) {
            if (row.id("id") != id) throw JSONException("Mismatched workspace")
            workspace = decodeWorkspace(row)
        }
        suspend fun fetch() {
            loading = true
            try {
                apply(JSONObject(session.get(url)))
                failure = null
            } catch (e: CancellationException) {
                throw e
            } catch (e: SessionExpired) {
                throw e
            } catch (e: Exception) {
                failure = e
            } finally {
                loading = false
            }
        }
        launch {
            fetch()
            session.watch({ watch }, onOpen = { fetch() }) { frame ->
                try {
                    val event = JSONObject(frame)
                    if (event.optString("type") == "data") apply(event.getJSONObject("data"))
                } catch (_: JSONException) {
                    // Skip a frame the decoder cannot read.
                }
            }
        }
        launch {
            snapshotFlow {
                workspace?.agents.orEmpty().filter { it.status == "connected" }.map { it.id }
            }.distinctUntilChanged().collectLatest { agents ->
                coroutineScope {
                    for (agentId in agents) launch { watchMetadata(agentId) }
                }
            }
        }
    }

    private suspend fun watchMetadata(agentId: String) {
        val url = requests.agentMetadata(agentId)
        session.watch({ url }, onOpen = {}) { frame ->
            try {
                val event = JSONObject(frame)
                if (event.optString("type") != "data") return@watch
                metadata[agentId] = decodeAgentMetadata(event.getJSONArray("data"))
            } catch (_: JSONException) {
                // Skip a frame the decoder cannot read.
            }
        }
    }
}
