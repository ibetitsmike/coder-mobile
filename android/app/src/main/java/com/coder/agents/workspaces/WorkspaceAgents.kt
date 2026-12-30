package com.coder.agents.workspaces

import com.coder.agents.R
import com.coder.agents.wire.partTime
import java.time.Instant
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal data class WorkspaceHealth(val healthy: Boolean = true, val failingAgents: List<String> = emptyList())

internal data class AgentHealth(val healthy: Boolean = true, val reason: String? = null)

internal data class AgentApp(
    val id: String,
    val slug: String,
    val name: String? = null,
    val url: String? = null,
    val external: Boolean = false,
    val command: String? = null,
    val icon: String? = null,
    val subdomain: Boolean = false,
    val subdomainName: String? = null,
    val health: String = "",
    val hidden: Boolean = false,
)

internal data class WorkspaceAgent(
    val id: String,
    val name: String,
    val status: String,
    val lifecycle: String,
    val health: AgentHealth = AgentHealth(),
    val apps: List<AgentApp> = emptyList(),
    val displayApps: List<String> = emptyList(),
    val troubleshooting: String? = null,
    val parentId: String? = null,
    val logSources: List<AgentLogSource> = emptyList(),
    val scripts: List<AgentScript> = emptyList(),
    val logsOverflowed: Boolean = false,
    val connectedBefore: Boolean = false,
    val operatingSystem: String? = null,
)

// One reported metadata entry. The status follows the web's AgentMetadata
// component: loading until a real collected time arrives, stale once the
// sample outlives its refresh schedule, and failed when the script reported
// an error.
internal data class AgentMetadata(
    val key: String,
    val label: String,
    val value: String,
    val loading: Boolean = false,
    val stale: Boolean = false,
    val failed: Boolean = false,
)

// WorkspacesTable.tsx:754 offers apps that are not hidden and report healthy
// or disabled health. An unknown health value stays out.
internal val AgentApp.offered get() = !hidden && health in setOf("healthy", "disabled")

// isWorkspaceAppEmbeddable (site/src/modules/apps/apps.ts:306-308).
internal val AgentApp.embeddable get() = !hidden && !(external && url != null) && command == null

// A workspace agent's display state (docs/08 section 4.5), with a tone for
// the color of the row's status text.
internal enum class AgentState(val label: Int, val tone: AgentTone) {
    Connecting(R.string.agent_state_connecting, AgentTone.Live),
    Disconnected(R.string.agent_state_disconnected, AgentTone.Off),
    Timeout(R.string.agent_state_timeout, AgentTone.Warning),
    Ready(R.string.agent_state_ready, AgentTone.Ready),
    Starting(R.string.agent_state_starting, AgentTone.Live),
    Stopping(R.string.agent_state_stopping, AgentTone.Live),
    ShutdownTimeout(R.string.agent_state_shutdown_timeout, AgentTone.Warning),
    ShutdownError(R.string.agent_state_shutdown_error, AgentTone.Warning),
    Stopped(R.string.agent_state_stopped, AgentTone.Off),
}

internal enum class AgentTone { Ready, Live, Off, Warning }

internal fun WorkspaceAgent.state(): AgentState = when (status) {
    "connecting" -> AgentState.Connecting
    "timeout" -> AgentState.Timeout
    "connected" -> when (lifecycle) {
        "created", "starting" -> AgentState.Starting
        "shutting_down" -> AgentState.Stopping
        "shutdown_timeout" -> AgentState.ShutdownTimeout
        "shutdown_error" -> AgentState.ShutdownError
        "off" -> AgentState.Stopped
        else -> AgentState.Ready
    }
    else -> AgentState.Disconnected
}

// workspaceAgents (site/src/utils/workspace.tsx:268-274): every agent of the
// latest build's resources. A malformed agent is skipped so the workspace
// itself still renders.
internal fun decodeWorkspaceAgents(build: JSONObject): List<WorkspaceAgent> = buildList {
    val resources = build.optJSONArray("resources") ?: return@buildList
    for (index in 0 until resources.length()) {
        val agents = resources.optJSONObject(index)?.optJSONArray("agents") ?: continue
        for (position in 0 until agents.length()) {
            val row = agents.optJSONObject(position) ?: continue
            try {
                add(decodeWorkspaceAgent(row))
            } catch (_: JSONException) {
                // Skip the malformed agent.
            }
        }
    }
}

private fun decodeWorkspaceAgent(row: JSONObject): WorkspaceAgent {
    val id = row.id("id")
    return WorkspaceAgent(
        id = id,
        name = row.getString("name"),
        status = row.string("status").orEmpty(),
        lifecycle = row.string("lifecycle_state").orEmpty(),
        health = row.optJSONObject("health")?.let { AgentHealth(it.optBoolean("healthy"), it.string("reason")) }
            ?: AgentHealth(),
        apps = decodeAgentApps(row.optJSONArray("apps")),
        displayApps = row.optJSONArray("display_apps").strings(),
        troubleshooting = row.string("troubleshooting_url"),
        parentId = row.string("parent_id"),
        logSources = decodeAgentLogSources(row),
        scripts = decodeAgentScripts(row),
        logsOverflowed = row.optBoolean("logs_overflowed"),
        connectedBefore = row.string("first_connected_at") != null,
        operatingSystem = row.string("operating_system"),
    )
}

internal fun decodeAgentApps(apps: JSONArray?): List<AgentApp> = buildList {
    if (apps == null) return@buildList
    for (index in 0 until apps.length()) {
        val row = apps.optJSONObject(index) ?: continue
        try {
            add(decodeAgentApp(row))
        } catch (_: JSONException) {
            // Skip the malformed app.
        }
    }
}

private fun decodeAgentApp(row: JSONObject) = AgentApp(
    id = row.id("id"),
    slug = row.getString("slug"),
    name = row.string("display_name"),
    url = row.string("url"),
    external = row.optBoolean("external"),
    command = row.string("command"),
    icon = row.string("icon"),
    subdomain = row.optBoolean("subdomain"),
    subdomainName = row.string("subdomain_name"),
    health = row.string("health").orEmpty(),
    hidden = row.optBoolean("hidden"),
)

internal fun JSONArray?.strings(): List<String> = buildList {
    if (this@strings == null) return@buildList
    for (index in 0 until length()) (opt(index) as? String)?.takeIf { it.isNotBlank() }?.let { add(it) }
}

// /api/v2/deployment/ssh builds the host names the SSH command may use.
// Blank values mean the deployment does not advertise that form.
internal data class SshConfig(val prefix: String?, val suffix: String?)

internal fun decodeSshConfig(row: JSONObject) = SshConfig(
    prefix = row.string("hostname_prefix"),
    suffix = row.string("hostname_suffix"),
)

internal fun decodeWorkspaceHealth(row: JSONObject): WorkspaceHealth {
    val health = row.optJSONObject("health") ?: return WorkspaceHealth()
    val failing = health.optJSONArray("failing_agents").strings()
    return WorkspaceHealth(health.optBoolean("healthy"), failing)
}

internal fun decodeAgentMetadata(items: JSONArray): List<AgentMetadata> = buildList {
    for (index in 0 until items.length()) {
        val row = items.optJSONObject(index) ?: continue
        try {
            add(decodeAgentMetadata(row))
        } catch (_: JSONException) {
            // Skip the malformed entry.
        }
    }
}

private fun decodeAgentMetadata(row: JSONObject): AgentMetadata {
    val result = row.getJSONObject("result")
    val description = row.getJSONObject("description")
    val collected = result.partTime("collected_at")
    val interval = description.optInt("interval")
    val staleAfter = maxOf(interval + description.optInt("timeout") * 2, 5)
    val loading = collected == null || collected < epochStart
    val stale = !loading && result.optInt("age") > staleAfter && interval > 0
    return AgentMetadata(
        key = description.getString("key"),
        label = description.getString("display_name"),
        value = result.optString("value").trim(),
        loading = loading,
        stale = stale,
        failed = !loading && !stale && result.optString("error").isNotBlank(),
    )
}

// The web treats a collected time in or before 1970 as not collected yet
// (AgentMetadata.tsx:180-183).
private val epochStart = Instant.parse("1971-01-01T00:00:00Z")

// Lookaheads express the segment rules without nested repetition on bad input.
private val hyphenatedNamePattern = Regex("(?!.*--)(?!.*-$)[a-zA-Z0-9][a-zA-Z0-9-]*")
private val underscoredNamePattern = Regex("(?!.*__)(?!.*_$)[a-zA-Z0-9][a-zA-Z0-9_]*")
private val hostSuffixPattern = Regex("[a-zA-Z0-9][a-zA-Z0-9._-]*")

internal fun validWorkspaceName(name: String) = name.length in 1..32 && hyphenatedNamePattern.matches(name)

internal fun validAgentName(name: String) = hyphenatedNamePattern.matches(name) || underscoredNamePattern.matches(name)

internal fun validHostSuffix(suffix: String) = suffix.length in 1..253 && hostSuffixPattern.matches(suffix)

// The connect command of the web's SSHButton (site/src/modules/resources/
// SSHButton/SSHButton.tsx:30-53). A shared workspace or a host that matches
// the legacy prefix needs the full hostname, because SSH has no workspace
// owner form for those.
internal fun sshCommand(
    workspace: Workspace,
    agent: WorkspaceAgent,
    userId: String,
    prefix: String?,
    suffix: String?,
): String? {
    if (!validWorkspaceName(workspace.name)) return null
    val single = workspace.agents.size == 1
    if (suffix.isNullOrEmpty()) {
        if (!validWorkspaceName(workspace.ownerName)) return null
        if (!single && !validAgentName(agent.name)) return null
        return if (single) "coder ssh ${workspace.ownerName}/${workspace.name}"
        else "coder ssh ${workspace.ownerName}/${workspace.name}.${agent.name}"
    }
    if (!validHostSuffix(suffix)) return null
    val short = "${workspace.name}.$suffix"
    val legacy = prefix != null && short.startsWith(prefix, ignoreCase = true)
    if (single && workspace.ownerId == userId && !legacy) return "ssh $short"
    if (!validAgentName(agent.name) || !validWorkspaceName(workspace.ownerName)) return null
    return "ssh ${agent.name}.${workspace.name}.${workspace.ownerName}.$suffix"
}

internal fun orphanCommand(workspace: Workspace): String? =
    if (validWorkspaceName(workspace.ownerName) && validWorkspaceName(workspace.name))
        "coder rm ${workspace.ownerName}/${workspace.name} --orphan" else null

// The web's terminal page opens the first top-level agent
// (WorkspacesTable.tsx:738-741).
internal val Workspace.terminalAgent get() = agents.firstOrNull { it.parentId == null } ?: agents.firstOrNull()

// "Open terminal" needs a running build and the agent's web_terminal display
// app (WorkspacesTable.tsx:799-815).
internal val Workspace.opensTerminal get() =
    build.status == BuildStatus.Running && terminalAgent?.displayApps?.contains("web_terminal") == true

// getAppHref (site/src/modules/apps/apps.ts:131-168). A command app opens in
// the terminal and an app with a custom scheme needs a desktop IDE, so neither
// has a link here.
internal fun agentAppUrl(app: AgentApp, workspace: Workspace, agent: WorkspaceAgent, origin: HttpUrl, region: Region?) =
    agentAppUrl(app, workspace.ownerName, workspace.name, agent.name, origin, region)

internal fun agentAppUrl(app: AgentApp, owner: String, workspace: String, agent: String, origin: HttpUrl, region: Region?): HttpUrl? {
    if (app.external) return app.url?.toHttpUrlOrNull()
    if (app.command != null) return null
    val host = region?.wildcard
    if (host != null && app.subdomain && app.subdomainName != null) {
        return "${origin.scheme}://${host.replace("*", app.subdomainName)}/".toHttpUrlOrNull()
    }
    // The backend redirects a path app without the trailing slash.
    return (region?.proxyUrl ?: origin).newBuilder().encodedPath("/").addPathSegment("@$owner")
        .addPathSegment("$workspace.$agent").addPathSegment("apps").addPathSegment(app.slug)
        .addPathSegment("").build()
}

private val percent = Regex("""(\d+(?:\.\d+)?)\s*%""")
private val ratio = Regex("""(\d+(?:\.\d+)?)\s*/\s*(\d+(?:\.\d+)?)\s*[A-Za-z]*""")

// A fill for values such as "34%" or "5.1 / 16 GB".
internal val AgentMetadata.meter: Float? get() {
    if (loading || stale || failed) return null
    percent.matchEntire(value)?.let { return (it.groupValues[1].toFloat() / 100).coerceIn(0f, 1f) }
    val (used, total) = ratio.matchEntire(value)?.destructured ?: return null
    return if (total.toFloat() > 0) (used.toFloat() / total.toFloat()).coerceIn(0f, 1f) else null
}
