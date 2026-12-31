package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import com.coder.agents.auth.watch
import com.coder.agents.chats.ChatStatus
import com.coder.agents.wire.jsDateOrNull
import com.coder.agents.wire.optional
import com.coder.agents.workspaces.AgentApp
import com.coder.agents.workspaces.BuildRequests
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.decodeAgentApps
import com.coder.agents.workspaces.strings
import com.coder.agents.workspaces.validWorkspaceId
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.ReceiveChannel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import okhttp3.WebSocket
import java.io.IOException
import java.time.Instant
import java.time.OffsetDateTime
import java.time.format.DateTimeParseException
import org.json.JSONException
import org.json.JSONObject

internal data class BoundAgent(
    val id: String,
    val name: String,
    val connected: Boolean,
    val logsOverflowed: Boolean,
    val status: String? = null,
    val lifecycle: String? = null,
    val apps: List<AgentApp> = emptyList(),
    val displayApps: List<String> = emptyList(),
)

internal data class BoundWorkspace(
    val name: String,
    val ownerId: String = "",
    val build: String? = null,
    val status: BuildStatus? = null,
    val agents: Map<String, BoundAgent> = emptyMap(),
    val connectedRoot: Boolean = false,
    val logsOverflowed: Boolean = false,
    val owner: String = "",
    val healthy: Boolean = true,
    val failingAgents: List<String> = emptyList(),
    val deadline: Instant? = null,
    val maxDeadline: Instant? = null,
    val queuePosition: Int? = null,
    val queueSize: Int? = null,
    val outdated: Boolean = false,
    val requiresActiveVersion: Boolean = false,
    val activeVersion: String? = null,
    val templateVersion: String? = null,
    val transition: String? = null,
) {
    fun uploads(agent: String?) = agents[agent]?.connected ?: connectedRoot
    fun unresolved(agent: String?) = status == BuildStatus.Running && agents.isNotEmpty() && agent !in agents

    companion object {
        fun decode(workspace: JSONObject): BoundWorkspace {
            val build = workspace.optJSONObject("latest_build")
            val agents = build.objects("resources").flatMap { it.objects("agents") }
            val health = workspace.optJSONObject("health")
            val failing = health?.optJSONArray("failing_agents")
            val job = build?.optJSONObject("job")
            return BoundWorkspace(
                name = workspace.string("name"),
                ownerId = workspace.optional("owner_id").orEmpty(),
                owner = workspace.string("owner_name"),
                build = build.string("id").takeIf(::validWorkspaceId),
                status = build?.optional("status")?.let(BuildStatus::of),
                agents = agents.associate { row ->
                    val id = row.getString("id")
                    id to BoundAgent(
                        id, row.string("name"), row.optional("status") == "connected", row.opt("logs_overflowed") == true,
                        row.optional("status"), row.optional("lifecycle_state"),
                        apps = decodeAgentApps(row.optJSONArray("apps")),
                        displayApps = row.optJSONArray("display_apps").strings(),
                    )
                },
                connectedRoot = agents.any { it.optional("parent_id").isNullOrEmpty() && it.optional("status") == "connected" },
                logsOverflowed = job?.opt("logs_overflowed") == true,
                healthy = health?.optBoolean("healthy", true) ?: true,
                failingAgents = if (failing == null) emptyList() else List(failing.length()) { failing.optString(it) },
                deadline = build?.timestamp("deadline"),
                maxDeadline = build?.timestamp("max_deadline"),
                queuePosition = job?.optNumber("queue_position"),
                queueSize = job?.optNumber("queue_size"),
                outdated = workspace.optBoolean("outdated"),
                requiresActiveVersion = workspace.optBoolean("template_require_active_version"),
                activeVersion = workspace.string("template_active_version_id").takeIf(::validWorkspaceId),
                templateVersion = build?.string("template_version_id")?.takeIf(::validWorkspaceId),
                transition = build?.optional("transition"),
            )
        }

        private fun JSONObject.optNumber(name: String): Int? = if (isNull(name)) null else optInt(name)

        private fun JSONObject.timestamp(name: String): Instant? = optional(name)?.let {
            try {
                OffsetDateTime.parse(it).toInstant().jsDateOrNull()
            } catch (_: DateTimeParseException) {
                null
            }
        }
    }
}

// getDesktopStartAction (DesktopWorkspaceState.tsx).
internal enum class StartAction { Start, Update }

internal fun BoundWorkspace.startAction(): StartAction? {
    if (status?.halted != true) return null
    if (outdated && requiresActiveVersion) return StartAction.Update
    if (status == BuildStatus.Failed && transition != "start") return null
    return StartAction.Start
}

// A 400 with validations means the version needs parameters first.
internal class StartError(val message: String?, val parameters: Boolean = false) {
    companion object {
        fun of(error: IOException) = (error as? HttpFailure).let { StartError(it?.apiMessage, it?.status == 400 && it.validations > 0) }
    }
}

/** Starts or updates a stopped workspace. Null once the server took it. */
internal suspend fun Session.startWorkspace(builds: BuildRequests, id: String, workspace: BoundWorkspace, action: StartAction): StartError? {
    val update = action == StartAction.Update
    val version = (if (update) workspace.activeVersion else workspace.templateVersion) ?: return StartError(null)
    return try {
        request(builds.start(id, version, update))
        null
    } catch (e: IOException) {
        StartError.of(e)
    }
}

internal val ConversationView.boundAgent get() = workspace?.agents?.get(record?.agent)

private val ConversationView.watchedWorkspace get() = record?.workspaceId.takeUnless { composer.pending is WorkspaceChange }

internal suspend fun MutableStateFlow<ConversationView>.watchWorkspace(
    session: Session,
    requests: ConversationRequests,
    sockets: WebSocket.Factory,
    retries: ReceiveChannel<Unit>,
    refresh: () -> Unit,
) = coroutineScope {
    launch {
        map { view ->
            val id = view.watchedWorkspace
            val agent = view.record?.agent
            if (id != null && view.workspace?.unresolved(agent) == true) Triple(id, view.workspace.build, agent) else null
        }.distinctUntilChanged().collectLatest { binding ->
            if (binding == null) return@collectLatest
            refresh()
            while (true) {
                delay(30_000)
                val record = value.record
                if (record?.status != ChatStatus.Running || record.archived) refresh()
            }
        }
    }
    map { it.watchedWorkspace }.distinctUntilChanged().collectLatest { id ->
        if (id == null) return@collectLatest
        val url = requests.workspace(id)
        val watch = url.newBuilder().addPathSegment("watch-ws").build()
        fun apply(row: JSONObject) {
            if (row.optional("id") != id) throw JSONException("Mismatched workspace")
            val workspace = BoundWorkspace.decode(row)
            update { if (it.watchedWorkspace != id) it else it.copy(workspace = workspace, workspaceFailed = false) }
        }
        suspend fun fetch() = optionalRequest { apply(JSONObject(session.get(url))) }.also { result ->
            if (result == null) update { if (it.watchedWorkspace == id) it.copy(workspaceFailed = true) else it }
        }
        coroutineScope {
            val initial = async { fetch() }
            launch {
                for (retry in retries) {
                    update { it.copy(workspaceFailed = false) }
                    fetch()
                }
            }
            session.watch({ watch }, sockets, onOpen = {
                if (initial.isCompleted || initial.await() == null) fetch()
            }) { frame ->
                try {
                    val event = JSONObject(frame)
                    if (event.optional("type") == "data") apply(event.getJSONObject("data"))
                } catch (_: JSONException) {
                    return@watch
                }
            }
        }
    }
}
