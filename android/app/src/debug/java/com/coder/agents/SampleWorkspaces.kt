package com.coder.agents

import com.coder.agents.auth.Account
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import com.coder.agents.demo.DemoParameters
import com.coder.agents.ui.WorkspaceSelection
import com.coder.agents.workspaces.BuildRequests
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.SharingAccess
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceAgent
import com.coder.agents.workspaces.WorkspaceBuild
import com.coder.agents.workspaces.WorkspaceBuilds
import com.coder.agents.workspaces.WorkspaceController
import com.coder.agents.workspaces.WorkspaceDetailFeed
import com.coder.agents.workspaces.WorkspaceFeed
import com.coder.agents.workspaces.WorkspaceFilterChoices
import com.coder.agents.workspaces.WorkspaceFilterTemplate
import com.coder.agents.workspaces.WorkspaceHealth
import com.coder.agents.workspaces.WorkspacePage
import com.coder.agents.workspaces.WorkspaceQuery
import java.io.IOException
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.flowOf
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okhttp3.WebSocket
import okio.Buffer
import okio.ByteString
import org.json.JSONArray
import org.json.JSONObject

internal fun sampleDetailFeed(workspaces: WorkspaceController, screen: String): WorkspaceDetailFeed {
    val origin = "https://coder.example.com/".toHttpUrl()
    // The web's port forward button needs a wildcard host and the agent's
    // port forwarding display app (DECISIONS P24).
    val ports = screen.startsWith("27-")
    val shares = mutableListOf(JSONObject("""{"agent_name":"main","port":8080,"share_level":"authenticated","protocol":"http"}"""))
    fun response(request: Request, body: String) = Response.Builder().request(request).protocol(Protocol.HTTP_1_1)
        .code(200).message("OK").body(body.toResponseBody()).build()
    fun workspace(id: String): String {
        val row = workspaces.feed.page?.rows.orEmpty().first { it.id == id }
        val running = row.build.status == BuildStatus.Running
        val apps = """"display_apps":["web_terminal"${if (ports) ",\"port_forwarding_helper\"" else ""}],"apps":[
            {"id":"htop","slug":"htop","display_name":"htop","command":"htop","health":"disabled"},
            {"id":"code","slug":"code-server","display_name":"code-server","health":"healthy"},
            {"id":"jupyter","slug":"jupyter","display_name":"Jupyter Notebook","health":"disabled"},
            {"id":"ide","slug":"ide","display_name":"Desktop IDE","external":true,"url":"vscode://open","health":"disabled"}],
            "log_sources":[{"id":"startup","display_name":"Startup Script"},{"id":"agent","display_name":"Agent"}],
            "scripts":[{"log_source_id":"startup","run_on_start":true,"exit_code":0,"status":"ok"},
            {"log_source_id":"agent","run_on_start":false,"exit_code":1,"status":"exit"}]"""
        // An unhealthy workspace reports its failing agent so the notice cards
        // and the agent rows agree.
        val agent = when {
            !running -> ""
            !row.health.healthy -> """{"id":"agent","name":"main","status":"connected","lifecycle_state":"ready",
            "health":{"healthy":false},"troubleshooting_url":"https://coder.example.com/troubleshooting",
            $apps}"""
            else -> """{"id":"agent","name":"main","status":"connected","lifecycle_state":"ready",
            "health":{"healthy":true},$apps}"""
        }
        val build = row.build
        val updated = build.updated ?: build.created ?: Instant.now()
        val max = updated.plusSeconds(24L * 3600)
        val deadline = build.deadline ?: if (running) updated.plusSeconds(4L * 3600) else null
        val failing = row.health.failingAgents.joinToString(",", "[", "]") { "\"$it\"" }
        return """{"id":"$id","name":"${row.name}","owner_id":"${row.ownerId}","owner_name":"${row.ownerName}","organization_id":"${row.organizationId}",
            "template_id":"${row.templateId}","template_name":"${row.template}","last_used_at":"${row.lastUsed ?: Instant.now()}",
            "outdated":${row.outdated},"template_active_version_id":${row.activeVersion?.let { "\"$it\"" }},
            "template_require_active_version":${row.requiresUpdate},"automatic_updates":null,
            "autostart_schedule":"${row.autostartSchedule ?: ""}","dormant_at":${row.dormantAt?.let { "\"$it\"" }},
            "deleting_at":${row.deletingAt?.let { "\"$it\"" }},
            "health":{"healthy":${row.health.healthy},"failing_agents":$failing},
            "latest_build":{"id":"${build.id}","workspace_id":"$id",
            "status":"${build.status.wire}","transition":"start","template_version_name":"brave_lamport4",
            "template_version_id":"${build.version}","deadline":"$deadline","max_deadline":"$max","updated_at":"$updated",
            "created_at":${build.created?.let { "\"$it\"" }},
            "job":{"status":"${build.jobStatus?.wire}","queue_position":${build.queuePosition},"queue_size":${build.queueSize}},
            "resources":[{"agents":[$agent]}]}}"""
    }
    val client = OkHttpClient.Builder().addInterceptor { chain ->
        val request = chain.request()
        val path = request.url.pathSegments
        val id = path.last()
        when {
            path.last() == "ssh" -> response(request, """{"hostname_suffix":"coder"}""")
            path.last() == "listening-ports" -> response(request,
                """{"ports":[{"process_name":"storefront","network":"tcp","port":8080},
                {"process_name":"webdev","network":"tcp","port":3000},{"process_name":"","network":"udp","port":9090}]}""")
            path.last() == "port-share" -> {
                if (request.method != "GET") {
                    val change = JSONObject(Buffer().also { request.body!!.writeTo(it) }.readUtf8())
                    if (change.getInt("port") == 9999) throw HttpFailure(500, "Port 9999 cannot be shared.")
                    shares.removeAll { it.getInt("port") == change.getInt("port") }
                    if (request.method == "POST") shares.add(change)
                }
                response(request, JSONObject().put("shares", JSONArray(shares)).toString())
            }
            path[path.lastIndex - 1] == "workspaces" -> response(request, workspace(path.last()))
            path[path.lastIndex - 1] == "templates" -> response(request,
                if (id == "legacy") """{"id":"legacy","deprecated":true,
                "deprecation_message":"Use **docker-v2** instead. It ships Node 22, keeps your home directory and starts faster. Update the workspace's parameters first, then ask your template admin to move any saved snapshots before this template is removed."}"""
                else """{"id":"$id","deprecated":false,"max_port_share_level":${
                    if (screen == "27-workspace-ports-share") "\"authenticated\"" else "\"public\""
                }}"""")
            path[path.lastIndex - 1] == "templateversions" -> response(request,
                """{"id":"$id","template_id":"template","message":"Adds **Node 22** and new sandbox sizes."}""")
            path.last() == "resolve-autostart" -> response(request,
                """{"parameter_mismatch":${path[path.lastIndex - 1] == "api-gateway"}}""")
            // The shared ports' controls need the workspace update permission,
            // which the sheet checks through authcheck (BuildRequests.updateCheck).
            path.last() == "authcheck" -> response(request,
                if (screen == "27-workspace-ports-viewer") "{}" else """{"update":true}""")
            path.last() == "entitlements" -> {
                val entitlements = JSONObject(
                    """{"has_license":true,"features":{"advanced_template_scheduling":{"entitlement":"entitled","enabled":true}}}""")
                if (ports) entitlements.getJSONObject("features").put("control_shared_ports",
                    JSONObject("""{"entitlement":"entitled","enabled":true}"""))
                response(request, entitlements.toString())
            }
            else -> throw IOException()
        }
    }.build()
    val account = Account(origin, "client", origin, origin, "sample", "demo", Tokens("sample", "sample"))
    val sockets = WebSocket.Factory { request, listener ->
        val socket = object : WebSocket {
            override fun request() = request
            override fun queueSize() = 0L
            override fun send(text: String) = false
            override fun send(bytes: ByteString) = false
            override fun close(code: Int, reason: String?) = true
            override fun cancel() = Unit
        }
        listener.onOpen(socket, response(request, ""))
        if (request.url.pathSegments.getOrNull(2) == "workspaceagents" && request.url.pathSegments.last() == "logs") {
            // The startup logs socket stays open and answers the after cursor,
            // so a reconnect after the last line sees no duplicates.
            val after = request.url.queryParameter("after")?.toLongOrNull() ?: 0
            val stamp = Instant.now().toString()
            val startup = listOf(
                """{"id":1,"created_at":"$stamp","level":"info","source_id":"startup","output":"+ set -e"}""",
                """{"id":2,"created_at":"$stamp","level":"info","source_id":"startup","output":"+ git -C /home/coder pull --ff-only"}""",
                """{"id":3,"created_at":"$stamp","level":"info","source_id":"startup","output":"Already up to date."}""")
            val agent = listOf(
                """{"id":4,"created_at":"$stamp","level":"info","source_id":"agent","output":"Starting agent process"}""",
                """{"id":5,"created_at":"$stamp","level":"error","source_id":"agent","output":"\u001B[31magent exited with code 1\u001B[0m"}""")
            val lines = (startup + agent).filter { JSONObject(it).getLong("id") > after }
            listener.onMessage(socket, lines.joinToString(",", "[", "]"))
        } else if (request.url.encodedPath.endsWith("watch-metadata-ws")) {
            fun item(key: String, label: String, value: String) = """{"description":{"key":"$key","display_name":"$label","interval":10,
                "timeout":1},"result":{"value":"$value","age":1,"error":"","collected_at":"${Instant.now()}"}}"""
            listener.onMessage(socket, """{"type":"data","data":[${item("cpu", "CPU usage", "34%")},
                ${item("ram", "Memory usage", "5.1 / 16 GB")},${item("disk", "Home disk", "61%")},${item("up", "Uptime", "3 days")}]}""")
        }
        socket
    }
    // A deployment without a wildcard host shows no port rows, so the ports
    // samples pass the wildcard the ports poll and URLs need (DECISIONS P24).
    return WorkspaceDetailFeed(Session(account, OAuth(client)) {}, BuildRequests(origin), sockets,
        regions = flowOf(sampleRegion.takeIf { ports }))
}

private fun Workspace.matches(query: WorkspaceQuery) = (query.status == null || build.status == query.status) &&
    (query.template == null || template == query.template) &&
    (!query.outdated || outdated) && (!query.dormant || dormant) &&
    name.contains(query.search.trim(), ignoreCase = true)

internal fun sampleWorkspaces(scope: CoroutineScope, screen: String,
    fixture: (String) -> String): WorkspaceController {
    val parameters = DemoParameters(fixture)
    val nodeV12 = "cc86e8c5-ecc0-5243-8824-4e975a9456ce"
    val now = Instant.now()
    fun row(name: String, template: String, status: BuildStatus, seconds: Long, chat: String? = null): Workspace {
        val build = WorkspaceBuild(name, status, if (status == BuildStatus.Stopped) "stop" else "start", "version",
            if (status == BuildStatus.Starting) BuildStatus.Running else BuildStatus.Succeeded, initiator = "sample", created = now.minusSeconds(seconds),
            error = "Build failed 5h ago".takeIf { status == BuildStatus.Failed })
        return Workspace(name, name, "sample", "demo", "template", template, build, lastUsed = now.minusSeconds(seconds),
            outdated = name == "gpu-sandbox", activeVersion = "next", allowsCancel = true, chatId = chat,
            created = now.minusSeconds(2_592_000), organizationId = "org")
    }
    val rows = listOf(
        row("coder-dev-demo", "Coder dev", BuildStatus.Running, 0, "2").let {
            it.copy(build = it.build.copy(deadline = now.plusSeconds(4L * 3600), updated = now), ttl = 28_800_000,
                autostartSchedule = "CRON_TZ=Europe/Berlin 30 09 * * 1-5", agents = listOf(
                WorkspaceAgent("sample-agent", "main", "connected", when (screen) {
                    "26-workspace-terminal-starting" -> "starting"
                    "26-workspace-terminal-error" -> "start_error"
                    else -> "ready"
                }, displayApps = listOf("web_terminal"))).takeIf { screen.startsWith("26-") }.orEmpty())
        },
        row("quota-api", "Coder dev", BuildStatus.Running, 3_600, "3").let {
            val updated = it.build.created
            it.copy(build = it.build.copy(deadline = updated?.plusSeconds(24L * 3600), updated = updated))
        },
        row("docs-preview", "Docs", BuildStatus.Starting, 40),
        row("gpu-sandbox", "ML GPU", BuildStatus.Stopped, 259_200),
        row("legacy-auth", "Coder dev", BuildStatus.Failed, 18_000),
        row("scratch", "Ubuntu", BuildStatus.Stopped, 604_800),
    ) + (if (screen.startsWith("29-")) listOf(
        row("docs-archive", "Docs", BuildStatus.Stopped, 30L * 86_400)
            .copy(dormant = true, dormantAt = now.minusSeconds(30L * 86_400)),
    ) else emptyList()) + if (screen == "24-workspace-notices") listOf(
        // One workspace per notice: agents needing attention, dormant under a
        // deprecated template, a queued build and an autostart the required
        // update blocks.
        row("edge-runner", "Coder dev", BuildStatus.Running, 3_600)
            .copy(health = WorkspaceHealth(false, listOf("agent"))),
        row("docs-archive", "Docs", BuildStatus.Stopped, 30L * 86_400)
            .copy(templateId = "legacy", lastUsed = now.minusSeconds(60L * 86_400),
                dormantAt = now.minusSeconds(30L * 86_400)),
        row("sandbox-pool", "ML GPU", BuildStatus.Pending, 30)
            .copy(build = WorkspaceBuild("sandbox-pool", BuildStatus.Pending, "start", "version", BuildStatus.Pending,
                initiator = "sample", queuePosition = 2, queueSize = 3, created = now.minusSeconds(30))),
        row("api-gateway", "Coder dev", BuildStatus.Running, 7_200)
            .copy(outdated = true, requiresUpdate = true, autostartSchedule = "CRON_TZ=UTC 30 9 * * 1-5"),
    ) else emptyList()
    val sharing = SampleSharing()
    val builds = WorkspaceBuilds("https://coder.example.com".toHttpUrl()) { request ->
        when (request.url.pathSegments.last()) {
            "authcheck" -> if (screen == "25-workspace-parameters-viewer" || screen == "27-workspace-ports-viewer") "{}"
                else if (screen == "30-workspace-sharing-viewer") """{"read":true}"""
                else """{"share":${screen == "30-workspace-sharing"},"start":true,"stop":true,"update":true,"deleteFailedWorkspace":true}"""
            "logs" -> "[]"
            "next" -> """{"id":"next","template_id":"template","message":""}"""
            "extend", "autostart", "ttl" -> ""
            "template" -> """{"allow_user_autostart":true,"allow_user_autostop":${!screen.endsWith("-limited")},"default_ttl_ms":28800000,
                "activity_bump_ms":3600000,"autostart_requirement":{"days_of_week":["monday","tuesday","wednesday","thursday","friday"]}}"""
            "parameters" -> parameters.values("mobile-app").toString()
            "evaluate" -> {
                val inputs = JSONObject(Buffer().also { request.body!!.writeTo(it) }.readUtf8()).getJSONObject("inputs")
                JSONObject().put("parameters", parameters.evaluate(nodeV12, inputs)).toString()
            }
            else -> sharing.respond(request.url.pathSegments.last(),
                request.body?.let { body -> JSONObject(Buffer().also { body.writeTo(it) }.readUtf8()) }) ?: throw IOException()
        }
    }
    val names = listOf("Coder dev" to "Acme", "Docs" to "Acme", "ML GPU" to "Research", "Ubuntu" to "Research")
    val all = names.map { (name, organization) -> WorkspaceFilterTemplate(name, name, organization.lowercase(), organization) }
    val limited = screen == "29-workspace-filter-limited"
    val choices = WorkspaceFilterChoices(if (limited) all.take(1) else all, dormant = !limited, everyone = !limited)
    return WorkspaceController("sample", builds, scope, terminalFor = { title, target ->
        sampleTerminalHost(title, target, scope, screen)
    }, choicesFor = { choices }) { query ->
        val matches = rows.filter { it.matches(query) }
        WorkspaceFeed { WorkspacePage(matches, matches.size) }
    }.also {
        if (screen.startsWith("25-")) it.openParameters(rows.first())
        if (screen.startsWith("26-")) it.openTerminal(rows.first(), rows.first().agents.first(), "Terminal")
    }
}

// What each design screen has open.
internal fun sampleWorkspaceSelection(screen: String) = when (screen) {
    "10-workspace-actions" -> WorkspaceSelection(actions = "quota-api")
    "10-workspace-delete" -> WorkspaceSelection(actions = "legacy-auth", deleting = true)
    "22-workspace-schedule", "25-workspace-parameters", "25-workspace-parameters-viewer", "27-workspace-ports" ->
        WorkspaceSelection(page = "coder-dev-demo")
    "22-workspace-schedule-form", "22-workspace-schedule-form-limited" -> WorkspaceSelection(page = "coder-dev-demo", schedule = true)
    "22-workspace-schedule-limit" -> WorkspaceSelection(page = "quota-api")
    "23-agent-logs" -> WorkspaceSelection(page = "coder-dev-demo", logs = "agent")
    "24-workspace-notices" -> WorkspaceSelection(page = "edge-runner")
    "30-workspace-sharing" -> WorkspaceSelection(page = "coder-dev-demo", sharing = SharingAccess.Manage)
    "30-workspace-sharing-viewer" -> WorkspaceSelection(page = "coder-dev-demo", sharing = SharingAccess.View)
    "27-workspace-ports-share", "27-workspace-ports-viewer" -> WorkspaceSelection(page = "coder-dev-demo", ports = "agent")
    else -> WorkspaceSelection(filtering = screen.startsWith("29-"))
}
