package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.conversation.PortForwardHost
import com.coder.agents.conversation.optionalRequest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.Request
import org.json.JSONObject

// The port range coderd accepts for shares and forwards
// (PortForwardButton.tsx:127-129).
internal val portRange = 9..65535

internal fun parsePort(text: String): Int? = text.trim().toIntOrNull()?.takeIf { it in portRange }

internal data class ListeningPort(val processName: String, val port: Int)

// WorkspaceAgentListeningPortsResponse (codersdk/workspaceagents.go:441-453).
internal fun decodeListeningPorts(body: String): List<ListeningPort> {
    val ports = JSONObject(body).getJSONArray("ports")
    return List(ports.length()) { ports.optJSONObject(it) }.mapNotNull { row ->
        val port = (row?.opt("port") as? Number)?.toInt() ?: return@mapNotNull null
        ListeningPort(row.string("process_name").orEmpty(), port)
    }
}

internal data class PortShare(val agentName: String, val port: Int, val level: String, val protocol: String)

// WorkspaceAgentPortShares (codersdk/workspaceagentportshare.go).
internal fun decodePortShares(body: String): List<PortShare> {
    val shares = JSONObject(body).getJSONArray("shares")
    return List(shares.length()) { shares.optJSONObject(it) }.mapNotNull { row ->
        val port = (row?.opt("port") as? Number)?.toInt() ?: return@mapNotNull null
        PortShare(row.string("agent_name") ?: return@mapNotNull null, port,
            row.string("share_level").orEmpty(), row.string("protocol").orEmpty())
    }
}

// The levels of the web's ShareLevelOptions (PortForwardButton.tsx:171-205).
internal val shareLevels = listOf("organization", "authenticated", "public")
internal val portProtocols = listOf("http", "https")

// The listening ports' protocol, kept per workspace under the web's key
// (portForward.ts:125-140).
internal class PortProtocolPreference(
    private val read: (String) -> String?,
    private val write: (String, String) -> Unit,
) {
    private val values = mutableStateMapOf<String, String>()

    fun value(workspaceId: String): String =
        values[workspaceId] ?: if (read(key(workspaceId)) == "https") "https" else "http"

    fun set(value: String, workspaceId: String) {
        values[workspaceId] = value
        write(key(workspaceId), value)
    }

    private fun key(workspaceId: String) = "listening-ports-protocol-workspace-$workspaceId"
}

internal fun PortForwardHost.url(port: Int, protocol: String) = url(port, https = protocol == "https")

// canShowPortForwarding (usePortsData.ts:17-24). It gates the port rows on
// the workspace page and the Ports row alike (DECISIONS P24).
internal fun WorkspaceAgent.showsPorts(host: String?) =
    status == "connected" && !host.isNullOrBlank() && "port_forwarding_helper" in displayApps

// One agent's "Open ports" popover (PortForwardButton.tsx) as a sheet
// (DECISIONS P24).
internal class PortsModel(
    private val session: Session,
    private val requests: BuildRequests,
    val workspace: Workspace,
    val agent: WorkspaceAgent,
    val host: PortForwardHost,
    private val protocol: PortProtocolPreference,
    private val listeningPorts: () -> List<ListeningPort>?,
) {
    var shares by mutableStateOf<List<PortShare>?>(null)
        private set
    private var maxLevel by mutableStateOf<String?>(null)
    private var controlsSharing by mutableStateOf(false)
    private var canUpdate by mutableStateOf(false)

    // Why the shared ports are missing or may be old. Loaded ones stay after a
    // failed reload.
    var failure by mutableStateOf<Exception?>(null)
        private set
    private var latest = 0

    // False until the newest request for the shares succeeds.
    private var current by mutableStateOf(false)

    var query by mutableStateOf("")
    var formPort by mutableStateOf("")
    var formProtocol by mutableStateOf("http")
    var chosenLevel by mutableStateOf<String?>(null)

    // The port whose change is saving, the form's included.
    var pendingPort by mutableStateOf<Int?>(null)
        private set
    var changeError by mutableStateOf<Exception?>(null)
        private set

    suspend fun load() = coroutineScope {
        failure = null
        launch {
            optionalRequest { JSONObject(session.request(requests.updateCheck(workspace))).optBoolean("update") }
                ?.let { canUpdate = it }
        }
        launch {
            optionalRequest {
                JSONObject(session.get(requests.entitlements)).optJSONObject("features")
                    ?.optJSONObject("control_shared_ports")?.optBoolean("enabled") == true
            }?.let { controlsSharing = it }
        }
        launch {
            attempt {
                // A template that does not report its widest level shares as an
                // unrestricted one.
                maxLevel = JSONObject(session.get(requests.template(workspace))).string("max_port_share_level") ?: "public"
            }
        }
        launch { loadShares() }
    }

    private suspend fun attempt(request: suspend () -> Unit) {
        try {
            request()
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            throw e
        } catch (e: Exception) {
            failure = e
        }
    }

    // A slower, older answer never replaces a newer one.
    private suspend fun loadShares() {
        val request = ++latest
        current = false
        attempt {
            val loaded = decodePortShares(session.get(requests.portShares(workspace.id))).filter { it.agentName == agent.name }
            if (request == latest) {
                shares = loaded
                current = true
            }
        }
    }

    // Null while they load.
    val unsharedPorts: List<ListeningPort>?
        get() {
            val shared = shares.orEmpty().map { it.port }
            return listeningPorts()?.filter { it.port !in shared }
        }
    val filteredPorts get() = unsharedPorts.orEmpty().filter { query.trim() in it.port.toString() }

    val listeningProtocol get() = protocol.value(workspace.id)

    fun setListeningProtocol(value: String) = protocol.set(value, workspace.id)

    val typedPort get() = parsePort(query)

    // The sharing rules of PortForwardButton.tsx:278-291.
    val sharesLoaded get() = maxLevel != null && shares != null
    val canShare get() = !(controlsSharing && maxLevel == "owner")

    fun allows(level: String) = canShare && when (level) {
        "organization" -> true
        "authenticated" -> maxLevel == "authenticated" || maxLevel == "public"
        "public" -> maxLevel == "public"
        else -> false
    }

    // The web's form always starts at Authenticated, which an organization
    // only template does not allow (DECISIONS P24).
    private val defaultLevel get() = if (maxLevel == "organization") "organization" else "authenticated"
    val formLevel get() = chosenLevel ?: defaultLevel
    val controls get() = canUpdate && maxLevel != null && canShare

    // A change replaces the whole share, so one made from a missing or old list
    // could undo a setting, such as making a port public again.
    val canChange get() = controls && pendingPort == null && current
    val canSubmitForm get() = canChange && parsePort(formPort) != null && allows(formLevel)

    suspend fun share(port: ListeningPort) = upsert(port.port, defaultLevel, listeningProtocol)

    suspend fun setProtocol(share: PortShare, value: String) = upsert(share.port, share.level, value)

    suspend fun setLevel(share: PortShare, value: String) = upsert(share.port, value, share.protocol)

    suspend fun remove(share: PortShare) = change(share.port, requests.removePortShare(workspace.id, agent.name, share.port), null)

    // The form keeps its values when the change fails.
    suspend fun submitForm(): Boolean {
        val port = parsePort(formPort) ?: return false
        if (!canSubmitForm || !upsert(port, formLevel, formProtocol)) return false
        formPort = ""
        formProtocol = "http"
        chosenLevel = null
        return true
    }

    private suspend fun upsert(port: Int, level: String, protocol: String): Boolean {
        val share = PortShare(agent.name, port, level, protocol)
        return change(port, requests.sharePort(workspace.id, share), share)
    }

    // One change at a time. Leaving the sheet does not stop one that was sent.
    private suspend fun change(port: Int, request: Request, result: PortShare?): Boolean {
        if (!canChange) return false
        pendingPort = port
        changeError = null
        try {
            withContext(NonCancellable) {
                session.request(request)
                latest++
                shares = shares.orEmpty().filter { it.port != port } + listOfNotNull(result)
                loadShares()
            }
            return true
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            throw e
        } catch (e: Exception) {
            changeError = e
            return false
        } finally {
            pendingPort = null
        }
    }
}
