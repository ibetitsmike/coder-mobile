package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.auth.coderHttp
import com.coder.agents.auth.optionalRequest
import com.coder.agents.auth.watch
import com.coder.agents.conversation.PortForwardHost
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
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
    private val regions: Flow<Region?> = flowOf(null),
    internal val protocol: PortProtocolPreference = PortProtocolPreference({ null }, { _, _ -> }),
    private val decoding: CoroutineDispatcher = Dispatchers.Default,
) {
    fun startupLogs(agentId: String) = AgentLogsModel(agentId, session, requests, sockets)

    suspend fun notices(row: Workspace, previous: WorkspaceNoticeData) = loadNotices(session, requests, row, previous)

    val origin get() = session.account.origin
    val online get() = session.online
    var workspace by mutableStateOf<Workspace?>(null)
        private set
    var loading by mutableStateOf(true)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    val metadata = mutableStateMapOf<String, List<AgentMetadata>>()
    val ports = mutableStateMapOf<String, List<ListeningPort>>()
    var ssh by mutableStateOf<SshConfig?>(null)
        private set
    private var watching by mutableStateOf(false)
    var region by mutableStateOf<Region?>(null)
        private set
    val appHost get() = region?.wildcard

    suspend fun followRegion(onKnown: () -> Unit = {}) = regions.collect {
        region = it
        onKnown()
    }

    fun forwardHost(row: Workspace, agent: WorkspaceAgent) =
        appHost?.let { PortForwardHost(it, agent.name, row.name, row.ownerName) }

    fun portUrl(row: Workspace, agent: WorkspaceAgent, port: Int) =
        forwardHost(row, agent)?.url(port, protocol.value(row.id))

    // The Ports sheets by agent. They live here so rotation keeps the form.
    private val portsModels = mutableMapOf<String, PortsModel>()

    fun openPorts(row: Workspace, agent: WorkspaceAgent, host: PortForwardHost): PortsModel {
        portsModels[agent.id]?.let { if (it.host == host) return it }
        return PortsModel(session, requests, row, agent, host, protocol) { ports[agent.id] }.also { portsModels[agent.id] = it }
    }

    // A change still being saved keeps its sheet, so opening it again shows
    // the result.
    fun closePorts(agentId: String) {
        if (portsModels[agentId]?.pendingPort == null) portsModels.remove(agentId)
    }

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

    suspend fun find(id: String): Workspace {
        val body = session.get(requests.workspace(id))
        return withContext(decoding) { decodeWorkspace(JSONObject(body)) }
    }

    // Polls a workspace the list does not hold, at the list's pace. Shows null
    // and ends once it is deleted.
    suspend fun follow(id: String, show: (Workspace?) -> Unit) {
        while (true) {
            var active = false
            try {
                val row = find(id)
                if (row.build.status == BuildStatus.Deleted) return show(null)
                active = row.build.active
                show(row)
            } catch (e: HttpFailure) {
                if (e.status == 404 || e.status == 410) return show(null)
            } catch (_: IOException) {
            } catch (_: JSONException) {
            }
            delay(if (active) 5_000 else 30_000)
        }
    }

    suspend fun run(id: String) = coroutineScope {
        if (workspace?.id != id) {
            workspace = null
            failure = null
            metadata.clear()
            ports.clear()
        }
        watching = false
        val connectedAgents = MutableStateFlow<List<String>>(emptyList())
        fun apply(row: Workspace) {
            if (row.id != id) throw JSONException("Mismatched workspace")
            workspace = row
            connectedAgents.value = row.agents
                .filter { it.status == "connected" }.map { it.id }
        }
        suspend fun fetch() {
            loading = true
            try {
                apply(find(id))
                failure = null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                failure = e
            } finally {
                loading = false
            }
        }
        launch { ssh = fetchSsh() }
        val regionKnown = CompletableDeferred<Unit>()
        launch { followRegion { regionKnown.complete(Unit) } }
        launch {
            fetch()
            session.watch({ requests.watch(id) }, sockets, onOpen = { fetch(); watching = failure == null },
                onDisconnect = { watching = false }) { frame ->
                try {
                    val row = withContext(decoding) {
                        JSONObject(frame).takeIf { it.optString("type") == "data" }?.let { decodeWorkspace(it.getJSONObject("data")) }
                    } ?: return@watch
                    // A frame is the whole workspace, so it makes up for a failed fetch.
                    apply(row)
                    failure = null
                    watching = true
                } catch (_: JSONException) {
                    // Skip a frame the decoder cannot read.
                }
            }
        }
        launch {
            connectedAgents.collectLatest { agents ->
                ports.keys.retainAll(agents.toSet())
                coroutineScope {
                    for (agentId in agents) {
                        launch { watchMetadata(agentId) }
                        launch {
                            regionKnown.await()
                            pollPorts(agentId)
                        }
                    }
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

    // usePortsData.ts:43-52. A failed poll keeps the last answer.
    private suspend fun pollPorts(agentId: String) {
        while (true) {
            if (workspace?.agents?.firstOrNull { it.id == agentId }?.showsPorts(appHost) == true) {
                optionalRequest { decodeListeningPorts(session.get(requests.listeningPorts(agentId))) }
                    ?.let { ports[agentId] = it }
            }
            delay(5_000)
        }
    }

    // The SSH host suffix is auxiliary: a failed fetch keeps null and the page
    // falls back to the plain coder ssh command, but an expired session still
    // reaches the caller.
    private suspend fun fetchSsh(): SshConfig? = try {
        decodeSshConfig(JSONObject(session.get(requests.sshConfig)))
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        null
    }
}
