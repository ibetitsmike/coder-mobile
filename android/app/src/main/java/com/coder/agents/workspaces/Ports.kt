package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.conversation.authCheck
import com.coder.agents.conversation.jsonBody
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONException
import org.json.JSONObject

// The port range coderd accepts for shares and forwards
// (PortForwardButton.tsx:127-129).
internal const val minPort = 9
internal const val maxPort = 65535

// parsePort (PortForwardButton.tsx:131-139): Number() then an integer, so
// trailing text such as "8080abc" fails and a decimal rounds out.
internal fun parsePort(text: String): Int? {
    val value = text.trim().toDoubleOrNull() ?: return null
    val rounded = value.toInt()
    return if (rounded.toDouble() == value && rounded in minPort..maxPort) rounded else null
}

// portForwardURL (site/src/utils/portForward.ts:25-55): the wildcard host
// carries "<port>[s]--agent--workspace--owner" in place of its "*", on the
// deployment's scheme. Without a host the web leaves a do-nothing link.
internal fun portForwardUrl(
    origin: HttpUrl,
    host: String?,
    port: Int,
    agentName: String,
    workspaceName: String,
    ownerName: String,
    protocol: String,
): HttpUrl? {
    if (host.isNullOrBlank()) return null
    val suffix = if (protocol == "https") "s" else ""
    val subdomain = "$port$suffix--$agentName--$workspaceName--$ownerName"
    return "${origin.scheme}://${host.replace("*", subdomain)}/".toHttpUrlOrNull()
}

internal data class ListeningPort(val processName: String, val network: String, val port: Int)

// WorkspaceAgentListeningPortsResponse (codersdk/workspaceagents.go:441-453).
internal fun decodeListeningPorts(body: String): List<ListeningPort> {
    val ports = JSONObject(body).optJSONArray("ports") ?: throw JSONException("Missing ports")
    return buildList {
        for (index in 0 until ports.length()) {
            val row = ports.optJSONObject(index) ?: continue
            val port = row.opt("port") as? Number ?: continue
            if (port.toInt() in 1..maxPort) add(
                ListeningPort(row.optString("process_name"), row.optString("network"), port.toInt())
            )
        }
    }
}

internal data class PortShare(val workspaceId: String, val agentName: String, val port: Int, val level: String, val protocol: String)

// WorkspaceAgentPortShares (codersdk/workspaceagentportshare.go). A malformed
// share is skipped so the rest still renders, and unknown levels and
// protocols decode as their raw value.
internal fun decodePortShares(body: String): List<PortShare> {
    val shares = JSONObject(body).optJSONArray("shares") ?: throw JSONException("Missing shares")
    return buildList {
        for (index in 0 until shares.length()) {
            val row = shares.optJSONObject(index) ?: continue
            val port = row.opt("port") as? Number ?: continue
            val workspace = row.optString("workspace_id")
            if (workspace.isBlank() || port.toInt() !in 1..maxPort) continue
            add(PortShare(workspace, row.optString("agent_name"), port.toInt(),
                row.optString("share_level"), row.optString("protocol")))
        }
    }
}

// A template that does not report its widest level shares as an unrestricted
// one (Template.max_port_share_level, codersdk/templates.go).
internal fun decodeTemplateMaxLevel(body: String): String? = JSONObject(body).string("max_port_share_level")

// The entitlement gates the shared port controls
// (PortForwardButton.tsx:112-114).
internal fun decodeControlSharedPorts(body: String) = featureEnabled(body, "control_shared_ports")

internal fun featureEnabled(body: String, name: String) =
    JSONObject(body).optJSONObject("features")?.optJSONObject(name)?.optBoolean("enabled") == true

// The server routes template ids that are not UUIDs too, and a workspace id
// keeps the workspace list's own validation.
internal class PortsRequests(private val origin: HttpUrl) {
    val entitlements = origin.resolve("/api/v2/entitlements")!!

    fun listeningPorts(agentId: String): HttpUrl {
        require(validWorkspaceId(agentId))
        return origin.resolve("/api/v2/workspaceagents")!!.newBuilder().addPathSegment(agentId)
            .addPathSegment("listening-ports").build()
    }

    fun shares(workspaceId: String): HttpUrl {
        require(validWorkspaceId(workspaceId))
        return origin.resolve("/api/v2/workspaces")!!.newBuilder().addPathSegment(workspaceId)
            .addPathSegment("port-share").build()
    }

    // upsertWorkspacePortShare (site/src/api/queries/workspaceportsharing.ts).
    fun upsert(workspaceId: String, agentName: String, port: Int, level: String, protocol: String): Request {
        val body = JSONObject().put("agent_name", agentName).put("port", port)
            .put("share_level", level).put("protocol", protocol)
        return Request.Builder().url(shares(workspaceId)).post(body.jsonBody()).build()
    }

    fun remove(workspaceId: String, agentName: String, port: Int): Request {
        val body = JSONObject().put("agent_name", agentName).put("port", port)
        return Request.Builder().url(shares(workspaceId)).method("DELETE", body.jsonBody()).build()
    }

    fun template(templateId: String): HttpUrl {
        require(validWorkspaceId(templateId))
        return origin.resolve("/api/v2/templates")!!.newBuilder().addPathSegment(templateId).build()
    }

    // The server checks ActionUpdate on the workspace (dbauthz.go:2874).
    fun permissions(row: Workspace): Request {
        val resource = JSONObject().put("resource_type", "workspace").put("resource_id", row.id).put("owner_id", row.ownerId)
        return origin.authCheck(JSONObject().put("update", JSONObject().put("object", resource).put("action", "update")))
    }
}

// The listening ports' protocol, kept per workspace under the web's key
// (portForward.ts:125-140). It applies to every listening port of the
// workspace, in the Ports sheet and the inline rows.
internal class PortProtocolPreference(
    private val read: (String) -> String?,
    private val write: (String, String) -> Unit,
) {
    private val values = mutableStateMapOf<String, String>()

    fun value(workspaceId: String): String {
        values[workspaceId]?.let { return it }
        return if (read(key(workspaceId)) == "https") "https" else "http"
    }

    fun set(value: String, workspaceId: String) {
        values[workspaceId] = value
        write(key(workspaceId), value)
    }

    companion object {
        fun key(workspaceId: String) = "listening-ports-protocol-workspace-$workspaceId"
    }
}

// canShowPortForwarding (usePortsData.ts:17-24): a wildcard host and the
// agent's port_forwarding_helper display app. It gates the inline port rows
// and the Ports row alike (DECISIONS P24).
internal fun portsAvailable(agent: WorkspaceAgent, host: String?) =
    !host.isNullOrBlank() && "port_forwarding_helper" in agent.displayApps

// One agent's "Open ports" popover (PortForwardButton.tsx) as a sheet: the
// listening ports with the workspace's protocol, a port field that filters
// them and connects to any port, and the shared ports with their protocol,
// sharing level and Remove (DECISIONS P24).
internal class PortsModel(
    private val session: Session,
    private val requests: PortsRequests,
    val workspace: Workspace,
    val agent: WorkspaceAgent,
    val host: String?,
    val origin: HttpUrl,
    private val protocol: PortProtocolPreference,
    private val listeningPorts: () -> List<ListeningPort> = { emptyList() },
    private val listeningLoaded: () -> Boolean = { true },
) {
    var shares by mutableStateOf<List<PortShare>?>(null)
        private set
    var sharesFailed by mutableStateOf(false)
        private set
    var sharesError by mutableStateOf<Exception?>(null)
        private set
    var templateLoaded by mutableStateOf(false)
        private set
    var maxLevel by mutableStateOf<String?>(null)
        private set
    var canUpdate by mutableStateOf(false)
        private set
    var controlsSharedPorts by mutableStateOf(false)
        private set
    var loading by mutableStateOf(true)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set

    // The port field; it filters the listening ports by substring.
    var query by mutableStateOf("")
    var formPort by mutableStateOf("")
    var formProtocol by mutableStateOf("http")

    // Nil until the user picks a level; the form shows the default level.
    var formLevel by mutableStateOf<String?>(null)

    // The port whose change is saving, the form's included.
    var pendingPort by mutableStateOf<Int?>(null)
        private set
    var changeError by mutableStateOf<Exception?>(null)
        private set

    val listening get() = listeningPorts()

    val listeningReady: Boolean get() = listeningLoaded()

    fun retryShares() {
        sharesFailed = false
        reloadShares()
    }

    fun refresh() {
        changeError = null
        reloadShares()
    }

    suspend fun load(scope: CoroutineScope) {
        loading = true
        failure = null
        try {
            withContext(Dispatchers.Default) {
                maxLevel = decodeTemplateMaxLevel(session.get(requests.template(workspace.templateId)))
                canUpdate = JSONObject(session.request(requests.permissions(workspace)))
                    .optBoolean("update")
                controlsSharedPorts = decodeControlSharedPorts(session.get(requests.entitlements))
            }
            templateLoaded = true
            this.scope = scope
            reloadShares()
            sharesJob?.join()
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

    // A reload runs in the caller's scope, so leaving the sheet cancels it.
    private fun reloadShares() {
        if (!::scope.isInitialized || sharesJob?.isActive == true) return
        sharesJob = scope.launch { fetchShares() }
    }

    private lateinit var scope: CoroutineScope
    private var sharesJob: Job? = null

    private suspend fun fetchShares() {
        try {
            shares = withContext(Dispatchers.Default) {
                decodePortShares(session.get(requests.shares(workspace.id)))
            }.filter { it.agentName == agent.name }
            sharesFailed = false
            sharesError = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            throw e
        } catch (e: Exception) {
            sharesFailed = true
            sharesError = e
        }
    }

    // A change's refetch replaces a running reload, so the slower reload's
    // older answer cannot overwrite the refetch's result.
    private suspend fun loadShares() {
        sharesJob?.cancelAndJoin()
        fetchShares()
    }

    // The agent's shared ports (usePortsData.ts:54-59).
    val sharedPorts: List<PortShare> get() = shares.orEmpty()

    val listeningProtocol: String get() = protocol.value(workspace.id)

    fun setListeningProtocol(value: String) = protocol.set(value, workspace.id)

    val trimmedQuery: String get() = query.trim()

    val typedPort: Int? get() = parsePort(trimmedQuery)

    // Listening ports that are not shared (PortForwardButton.tsx:266-268).
    val unsharedPorts: List<ListeningPort>
        get() {
            val shared = sharedPorts.map { it.port }.toSet()
            return listening.filter { it.port !in shared }
        }

    val filteredPorts: List<ListeningPort>
        get() {
            val term = trimmedQuery
            return unsharedPorts.filter { term.isEmpty() || it.port.toString().contains(term) }
        }

    // emptyListMessage (PortForwardButton.tsx:293-301), once the listening
    // ports loaded.
    fun emptyMessage(): Boolean = listeningLoaded() && filteredPorts.isEmpty() && unsharedPorts.isNotEmpty()

    fun portsEmpty(): Boolean = listeningLoaded() && unsharedPorts.isEmpty()

    fun listeningUrl(port: Int) = portForwardUrl(origin, host, port, agent.name, workspace.name, workspace.ownerName, listeningProtocol)

    fun url(share: PortShare) = portForwardUrl(origin, host, share.port, agent.name, workspace.name, workspace.ownerName, share.protocol)

    val connectUrl get() = typedPort?.let { listeningUrl(it) }

    // Sharing rules (PortForwardButton.tsx:278-291). The template's limit
    // applies only while the deployment controls shared ports, and a template
    // that does not report its widest level shares as the widest one, since
    // the server only reports a level it enforces.
    private val maxShareLevel: String get() =
        if (controlsSharedPorts) maxLevel ?: "public" else "public"
    val canSharePorts: Boolean get() = !(controlsSharedPorts && maxShareLevel == "owner")
    val canSharePublic: Boolean get() = canSharePorts && maxShareLevel == "public"
    val canShareAuthenticated: Boolean get() = canSharePorts && (maxShareLevel == "authenticated" || canSharePublic)

    // The form starts at the level the web's quick share uses, so an
    // organization-only template does not open the form on a disabled level
    // (DECISIONS P24).
    val defaultShareLevel: String get() = if (maxShareLevel == "organization") "organization" else "authenticated"

    fun isAllowed(level: String) = when (level) {
        "organization" -> canSharePorts
        "authenticated" -> canShareAuthenticated
        "public" -> canSharePublic
        else -> false
    }

    // The disabled levels' tooltips (PortForwardButton.tsx:186-201) as a note
    // under the shared ports, since a menu item has no tooltip.
    val levelLimitNote: Boolean get() = canSharePorts && (!canShareAuthenticated || !canSharePublic)

    fun levelLimitOrganization() = !canShareAuthenticated

    val showsShareControls: Boolean get() = canUpdate && templateLoaded && canSharePorts

    val changePending: Boolean get() = pendingPort != null

    val formLevelValue: String get() = formLevel ?: defaultShareLevel

    val formPortValue: Int? get() = parsePort(formPort)

    fun formPortInvalid(): Boolean = formPort.isNotEmpty() && formPortValue == null

    val canSubmitForm: Boolean get() = showsShareControls && !changePending && formPortValue != null && isAllowed(formLevelValue)

    // The listening row's Share: the listening protocol and the default level.
    suspend fun share(port: ListeningPort) = upsert(port.port, defaultShareLevel, listeningProtocol)

    suspend fun setProtocol(value: String, share: PortShare) {
        if (value != share.protocol) upsert(share.port, share.level, value)
    }

    suspend fun setLevel(value: String, share: PortShare) {
        if (value != share.level && isAllowed(value)) upsert(share.port, value, share.protocol)
    }

    suspend fun remove(share: PortShare) = change(share.port) {
        withContext(Dispatchers.Default) { session.request(requests.remove(workspace.id, agent.name, share.port)) }
    }

    // "Share port". The form keeps its values when the change fails, so the
    // message shows over what was sent.
    suspend fun submitForm(): Boolean {
        val port = formPortValue ?: return false
        if (!upsert(port, formLevelValue, formProtocol)) return false
        formPort = ""
        formProtocol = "http"
        formLevel = null
        return true
    }

    private suspend fun upsert(port: Int, level: String, protocol: String): Boolean = change(port) {
        withContext(Dispatchers.Default) {
            session.request(requests.upsert(workspace.id, agent.name, port, level, protocol))
        }
    }

    // One change at a time. A success refetches the shares; a failure shows
    // the server's message above the lists.
    private suspend fun change(port: Int, send: suspend () -> String): Boolean {
        if (!showsShareControls || changePending) return false
        pendingPort = port
        changeError = null
        try {
            send()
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
        loadShares()
        return true
    }

    val changeFailed get() = changeError != null
}

// The levels the web's ShareLevelOptions lists in order (PortForwardButton.tsx:171-205).
internal val shareLevels = listOf("organization", "authenticated", "public")

// The listening and share protocols (WorkspaceAgentPortShareProtocol).
internal val portProtocols = listOf("http", "https")

internal fun levelLabel(level: String) = when (level) {
    "organization" -> "Organization"
    "authenticated" -> "Authenticated"
    "public" -> "Public"
    "owner" -> "Owner"
    else -> level.replaceFirstChar { it.uppercase() }
}

internal fun protocolLabel(value: String) = when (value) {
    "http" -> "HTTP"
    "https" -> "HTTPS"
    else -> value.uppercase()
}
