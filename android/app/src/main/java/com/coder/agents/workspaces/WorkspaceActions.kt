package com.coder.agents.workspaces

import com.coder.agents.terminal.TerminalSize
import com.coder.agents.terminal.TerminalTarget
import com.coder.agents.wire.authCheck
import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.validResourceId
import java.time.Instant
import java.util.UUID
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject

internal const val buildPageSize = 25

internal enum class WorkspaceAction { Activate, Start, Stop, Restart, Update, Retry, Cancel }

internal data class WorkspaceAccess(val start: Boolean, val stop: Boolean, val update: Boolean, val siteOwner: Boolean,
    val orphan: Boolean = false, val read: Boolean = false, val share: Boolean = false)

internal fun Workspace.actions(access: WorkspaceAccess): List<WorkspaceAction> = buildList {
    if (!templateLoaded) return@buildList
    if (dormant) {
        if (access.update) add(WorkspaceAction.Activate)
        return@buildList
    }
    if (deleting || build.external) return@buildList
    val canStart = access.start && !requiresUpdate && build.version != null
    when (build.status) {
        BuildStatus.Running -> {
            if (access.stop) {
                add(WorkspaceAction.Stop)
                if (canStart) add(WorkspaceAction.Restart)
                if (outdated && access.start) add(WorkspaceAction.Update)
            }
        }
        BuildStatus.Stopped, BuildStatus.Canceled -> {
            if (canStart) add(WorkspaceAction.Start)
            if (build.status == BuildStatus.Canceled && access.stop) add(WorkspaceAction.Stop)
            if (outdated && access.start) add(WorkspaceAction.Update)
        }
        BuildStatus.Failed -> {
            if (build.transition !in setOf("start", "stop")) return@buildList
            if (access.stop && (build.transition == "stop" || canStart)) add(WorkspaceAction.Retry)
            if (outdated && access.start) add(WorkspaceAction.Update)
        }
        BuildStatus.Pending, BuildStatus.Starting, BuildStatus.Stopping, BuildStatus.Deleting -> {
            if (access.update && (build.jobStatus == BuildStatus.Pending ||
                    (build.jobStatus == BuildStatus.Running && (allowsCancel || access.siteOwner)))) add(WorkspaceAction.Cancel)
        }
        BuildStatus.Canceling, BuildStatus.Deleted, BuildStatus.Succeeded, is BuildStatus.Unknown -> Unit
    }
}

// canAcceptJobs (site/src/modules/workspaces/actions.ts:51-195). The web shows
// Delete without a permission check and lets the server refuse it.
internal val Workspace.canDelete get() = build.status == BuildStatus.Running || build.status.halted

// WorkspaceDeleteDialog.tsx:60-71. Orphaning skips the resource cleanup.
internal fun Workspace.canOrphan(access: WorkspaceAccess?) =
    access?.orphan == true && (build.status == BuildStatus.Failed || build.status == BuildStatus.Canceled)

internal class BuildRequests(private val origin: HttpUrl) {
    private fun dashboardRoot() = origin.newBuilder().encodedPath("/").query(null).fragment(null)

    private fun workspacePage(owner: String, name: String): HttpUrl.Builder {
        require(validResourceId(owner) && validResourceId(name))
        return dashboardRoot().addPathSegment("@$owner").addPathSegment(name)
    }

    fun dashboard(row: Workspace, version: String? = null): HttpUrl {
        val url = workspacePage(row.ownerName, row.name)
        if (version != null) url.addPathSegments("settings/parameters").addQueryParameter("templateVersionId", version)
        return url.build()
    }

    fun templates(): HttpUrl = dashboardRoot().addPathSegment("templates").build()

    fun dashboard(owner: String, name: String): HttpUrl = workspacePage(owner, name).build()

    fun buildPage(owner: String, name: String, number: Long): HttpUrl {
        require(number > 0)
        return workspacePage(owner, name).addPathSegment("builds").addPathSegment(number.toString()).build()
    }

    private fun api(resource: String, id: String): HttpUrl.Builder {
        require(validWorkspaceId(id))
        return origin.resolve("/api/v2/$resource")!!.newBuilder().addPathSegment(id)
    }

    fun workspace(row: Workspace) = workspace(row.id)
    fun workspace(id: String) = api("workspaces", id).build()
    fun workspace(owner: String, name: String) = api("users", owner).addPathSegment("workspace").addPathSegment(name).build()
    fun watch(id: String) = api("workspaces", id).addPathSegment("watch-ws").build()
    fun agentMetadata(id: String) = api("workspaceagents", id).addPathSegment("watch-metadata-ws").build()
    fun listeningPorts(agentId: String) = api("workspaceagents", agentId).addPathSegment("listening-ports").build()
    fun portShares(id: String) = api("workspaces", id).addPathSegment("port-share").build()

    fun sharePort(id: String, share: PortShare): Request = Request.Builder().url(portShares(id)).post(JSONObject()
        .put("agent_name", share.agentName).put("port", share.port).put("share_level", share.level)
        .put("protocol", share.protocol).jsonBody()).build()

    fun removePortShare(id: String, agentName: String, port: Int): Request = Request.Builder().url(portShares(id))
        .delete(JSONObject().put("agent_name", agentName).put("port", port).jsonBody()).build()

    // The server checks ActionUpdate on the workspace to change a share
    // (dbauthz.go:2874).
    fun updateCheck(row: Workspace): Request {
        val resource = JSONObject().put("resource_type", "workspace").put("resource_id", row.id).put("owner_id", row.ownerId)
        return origin.authCheck(JSONObject().put("update", JSONObject().put("object", resource).put("action", "update")))
    }

    fun usage(id: String) = api("workspaces", id).addPathSegment("usage").build()

    // terminalWebsocketUrl (site/src/utils/terminal.ts:3-54).
    fun terminal(target: TerminalTarget, sessionId: String, size: TerminalSize): HttpUrl =
        api("workspaceagents", target.agentId).addPathSegment("pty")
            .addQueryParameter("reconnect", target.token)
            .addQueryParameter("client_session_id", sessionId)
            .addQueryParameter("height", size.rows.toString())
            .addQueryParameter("width", size.columns.toString())
            .apply {
                target.command?.let { addQueryParameter("command", it) }
                if (target.buffered) addQueryParameter("backend_type", "buffered")
            }
            .build()

    // issueReconnectingPTYSignedToken (api.ts:2808-2819). The server wants the
    // address of the socket.
    fun terminalToken(target: TerminalTarget, sessionId: String, url: HttpUrl) = Request.Builder()
        .url(origin.resolve("/api/v2/applications/reconnecting-pty-signed-token")!!)
        .header("baggage", "client_session_id=$sessionId")
        .post(JSONObject().put("url", url.toString().replaceFirst("http", "ws")).put("agentID", target.agentId).jsonBody())
        .build()

    val sshConfig = origin.resolve("/api/v2/deployment/ssh")!!
    fun template(row: Workspace) = api("templates", row.templateId).build()
    fun version(id: String) = api("templateversions", id).build()
    // getWorkspaceResolveAutostart (api.ts:2800-2806): whether autostart can
    // still apply the template's active version.
    fun resolveAutostart(id: String) = api("workspaces", id).addPathSegment("resolve-autostart").build()
    val entitlements = origin.resolve("/api/v2/entitlements")!!
    fun logs(id: String, after: Long = 0): HttpUrl {
        require(after >= 0)
        val url = api("workspacebuilds", id).addPathSegment("logs")
        if (after > 0) url.addQueryParameter("after", after.toString())
        return url.build()
    }

    fun buildById(id: String): HttpUrl = api("workspacebuilds", id).build()

    // reportWorkspaceBuildDebugClick (api.ts:1352-1360).
    fun debugEvent(id: String): Request = Request.Builder().url(api("workspacebuilds", id).addPathSegment("debug-events").build())
        .post(JSONObject().put("id", UUID.randomUUID().toString()).jsonBody()).build()

    fun timings(id: String): HttpUrl = api("workspacebuilds", id).addPathSegment("timings").build()

    fun buildParameters(id: String): HttpUrl = api("workspacebuilds", id).addPathSegment("parameters").build()

    fun followBuildLogs(id: String): HttpUrl = logs(id).newBuilder()
        .addQueryParameter("follow", "true").addQueryParameter("after", "-1").build()

    // The first watch reads from the start (useAgentLogs.ts); a reconnect
    // resumes after the last line.
    fun agentLogs(id: String, after: Long = 0): HttpUrl {
        require(after >= 0)
        return api("workspaceagents", id).addPathSegment("logs")
            .addQueryParameter("follow", "true").addQueryParameter("after", after.toString()).build()
    }

    fun followAgentLogs(id: String): HttpUrl = agentLogs(id)

    fun history(workspaceId: String, offset: Int?): HttpUrl {
        val url = api("workspaces", workspaceId).addPathSegment("builds")
        if (offset == null) return url.build()
        require(offset >= 0)
        return url.addQueryParameter("limit", buildPageSize.toString()).addQueryParameter("offset", offset.toString()).build()
    }

    val me = origin.resolve("/api/v2/users/me")!!

    fun access(row: Workspace): Request {
        val resource = JSONObject().put("resource_type", "workspace").put("resource_id", row.id).put("owner_id", row.ownerId)
        val checks = JSONObject()
        for (verb in listOf("start", "stop", "update", "read", "share")) {
            checks.put(verb, JSONObject().put("object", resource).put("action", verb))
        }
        // deleteFailedWorkspace (site/src/modules/workspaces/permissions.ts:36-43).
        val template = JSONObject().put("resource_type", "template").put("resource_id", row.templateId)
        checks.put("deleteFailedWorkspace", JSONObject().put("object", template).put("action", "update"))
        return origin.authCheck(checks)
    }

    // putWorkspaceExtension (site/src/api/api.ts:1897-1904): the deadline as ISO 8601.
    fun extend(workspaceId: String, deadline: Instant): Request {
        val url = api("workspaces", workspaceId).addPathSegment("extend").build()
        return Request.Builder().url(url).put(JSONObject().put("deadline", deadline.toString()).jsonBody()).build()
    }

    // putWorkspaceAutostart and putWorkspaceAutostop (api.ts:1597-1617).
    fun autostart(workspaceId: String, schedule: String): Request {
        val url = api("workspaces", workspaceId).addPathSegment("autostart").build()
        return Request.Builder().url(url).put(JSONObject().put("schedule", schedule).jsonBody()).build()
    }

    fun autostop(workspaceId: String, ttl: Long?): Request {
        val url = api("workspaces", workspaceId).addPathSegment("ttl").build()
        return Request.Builder().url(url).put(JSONObject().put("ttl_ms", ttl ?: JSONObject.NULL).jsonBody()).build()
    }

    fun favorite(row: Workspace, on: Boolean): Request {
        val url = api("workspaces", row.id).addPathSegment("favorite").build()
        return Request.Builder().url(url).method(if (on) "PUT" else "DELETE", ByteArray(0).toRequestBody()).build()
    }

    fun activate(row: Workspace): Request {
        val url = api("workspaces", row.id).addPathSegment("dormant").build()
        return Request.Builder().url(url).put(JSONObject().put("dormant", false).jsonBody()).build()
    }

    fun evaluate(row: Workspace, version: String, inputs: Map<String, String> = emptyMap()): Request {
        val url = api("templateversions", version).addPathSegments("dynamic-parameters/evaluate").build()
        val data = JSONObject().put("id", 1).put("owner_id", row.ownerId).put("inputs", JSONObject(inputs))
        return Request.Builder().url(url).post(data.jsonBody()).build()
    }

    private fun build(id: String) = Request.Builder().url(api("workspaces", id).addPathSegment("builds").build())

    fun stop(row: Workspace): Request = build(row.id).post(JSONObject().put("transition", "stop").jsonBody()).build()

    fun delete(row: Workspace, orphan: Boolean): Request =
        build(row.id).post(JSONObject().put("transition", "delete").put("orphan", orphan).jsonBody()).build()

    fun start(row: Workspace, version: String, update: Boolean) = start(row.id, version, update)

    fun start(row: Workspace, version: String, values: Map<String, String>) = start(row.id, version, values)

    // The panel's plain start and update-and-start (api.ts startWorkspace and
    // changeWorkspaceVersion).
    fun start(id: String, version: String, update: Boolean): Request {
        require(validWorkspaceId(version))
        val body = JSONObject().put("transition", "start").put("template_version_id", version)
        if (update) body.put("rich_parameter_values", JSONArray()) else body.put("reason", "dashboard")
        return build(id).post(body.jsonBody()).build()
    }

    // WorkspaceParametersPage.tsx:200-233.
    fun start(id: String, version: String, values: Map<String, String>): Request {
        require(validWorkspaceId(version))
        val rows = JSONArray()
        for ((name, value) in values) rows.put(JSONObject().put("name", name).put("value", value))
        return build(id).post(JSONObject().put("transition", "start").put("template_version_id", version)
            .put("rich_parameter_values", rows).put("reason", "dashboard").jsonBody()).build()
    }

    fun cancel(build: WorkspaceBuild): Request {
        require(build.jobStatus == BuildStatus.Pending || build.jobStatus == BuildStatus.Running)
        val url = api("workspacebuilds", build.id).addPathSegment("cancel")
            .addQueryParameter("expect_status", build.jobStatus.wire).build()
        return Request.Builder().url(url).patch(ByteArray(0).toRequestBody()).build()
    }
}
