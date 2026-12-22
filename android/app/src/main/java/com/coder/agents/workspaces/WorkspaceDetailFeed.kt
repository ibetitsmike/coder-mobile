package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.auth.coderHttp
import com.coder.agents.auth.watch
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import okhttp3.Request
import okhttp3.WebSocket
import org.json.JSONException
import org.json.JSONObject

// Keeps one workspace detail page live the web's way (docs/08 sections 4.2
// and 4.6): a fresh workspace fetch, the workspace watch socket, and one
// metadata socket per connected agent. Run it only while the page is in the
// STARTED state; leaving that state cancels every socket.
internal class WorkspaceDetailFeed(
    private val session: Session,
    private val requests: BuildRequests,
    private val sockets: WebSocket.Factory = coderHttp,
    private val wildcard: suspend () -> String? = { null },
    // The listening ports' protocol per workspace; the demo passes none.
    private val protocol: PortProtocolPreference = PortProtocolPreference({ null }, { _, _ -> }),
) {
    fun startupLogs(agentId: String, expired: () -> Unit) = AgentLogsModel(agentId, session, requests, sockets, expired)

    suspend fun notices(row: Workspace, previous: WorkspaceNoticeData) = loadNotices(session, requests, row, previous)

    val origin get() = session.account.origin
    var workspace by mutableStateOf<Workspace?>(null)
        private set
    var loading by mutableStateOf(true)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    val metadata = mutableStateMapOf<String, List<AgentMetadata>>()
    var ssh by mutableStateOf<SshConfig?>(null)
        private set
    private var watching by mutableStateOf(false)
    var appHost by mutableStateOf<String?>(null)
        private set
    private val portRequests = PortsRequests(session.account.origin)

    // One listening ports poll per connected agent (docs/08 section 4.8).
    val ports = mutableStateMapOf<String, List<ListeningPort>>()

    val portProtocol get() = protocol

    // A listening port's URL with the workspace's listening protocol.
    fun portUrl(row: Workspace, agent: WorkspaceAgent, port: Int) = portForwardUrl(
        origin, appHost, port, agent.name, row.name, row.ownerName, protocol.value(row.id))

    fun ports(row: Workspace, agent: WorkspaceAgent) = PortsModel(
        session, portRequests, row, agent, host = appHost, origin = origin, protocol = protocol,
        listeningPorts = { ports[agent.id].orEmpty() },
        listeningLoaded = { ports.containsKey(agent.id) })

    // The list keeps polling, so it wins while the watch is down and right
    // after an action starts a build. Only the list knows the chat.
    fun current(row: Workspace): Workspace {
        val live = workspace?.takeIf { watching && it.id == row.id } ?: return row
        val listed = row.build.created
        if (listed != null && live.build.created?.isBefore(listed) == true) return row
        return live.copy(chatId = row.chatId)
    }

    fun patch(id: String, update: (Workspace) -> Workspace) {
        workspace = workspace?.let { if (it.id == id) update(it) else it }
    }

    suspend fun run(id: String) = coroutineScope {
        if (workspace?.id != id) {
            workspace = null
            failure = null
            metadata.clear()
            ports.clear()
        }
        watching = false
        val connectedAgents = MutableStateFlow<List<WorkspaceAgent>>(emptyList())
        val url = requests.workspace(id)
        fun apply(row: JSONObject) {
            if (row.id("id") != id) throw JSONException("Mismatched workspace")
            workspace = decodeWorkspace(row)
            connectedAgents.value = workspace?.agents.orEmpty()
                .filter { it.status == "connected" }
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
        launch { ssh = fetchSsh() }
        launch { appHost = wildcard() }
        launch {
            fetch()
            session.watch({ requests.watch(id) }, sockets, onOpen = { fetch(); watching = failure == null },
                onDisconnect = { watching = false }) { frame ->
                try {
                    val event = JSONObject(frame)
                    if (event.optString("type") == "data") apply(event.getJSONObject("data"))
                } catch (_: JSONException) {
                    // Skip a frame the decoder cannot read.
                }
            }
        }
        launch {
            connectedAgents.collectLatest { agents ->
                coroutineScope {
                    for (agent in agents) launch { watchMetadata(agent.id) }
                    for (agent in agents) launch { pollPorts(agent) }
                }
            }
        }
    }

    private suspend fun watchMetadata(agentId: String) {
        val url = requests.agentMetadata(agentId)
        try {
            session.watch({ url }, sockets, onOpen = {}, onDisconnect = { metadata.remove(agentId) }) { frame ->
                try {
                    val event = JSONObject(frame)
                    if (event.optString("type") != "data") return@watch
                    metadata[agentId] = decodeAgentMetadata(event.getJSONArray("data"))
                } catch (_: JSONException) {
                    // Skip a frame the decoder cannot read.
                }
            }
        } finally {
            metadata.remove(agentId)
        }
    }

    // The listening ports reload every 5 seconds while the agent is
    // connected (docs/08 section 4.8). A failed poll keeps the last answer,
    // like the web, and an expired session still reaches the caller.
    private suspend fun pollPorts(agent: WorkspaceAgent) {
        try {
            while (true) {
                if (portsAvailable(agent, appHost)) {
                    try {
                        ports[agent.id] = decodeListeningPorts(
                            session.get(portRequests.listeningPorts(agent.id)))
                    } catch (e: SessionExpired) {
                        throw e
                    } catch (_: Exception) {
                        // Keep the previous answer and poll again.
                    }
                }
                delay(5000)
            }
        } finally {
            ports.remove(agent.id)
        }
    }

    // The SSH host suffix is auxiliary: a failed fetch keeps null and the page
    // falls back to the plain coder ssh command, but an expired session still
    // reaches the caller.
    private suspend fun fetchSsh(): SshConfig? = try {
        decodeSshConfig(JSONObject(session.get(requests.sshConfig)))
    } catch (e: CancellationException) {
        throw e
    } catch (e: SessionExpired) {
        throw e
    } catch (_: Exception) {
        null
    }
}
