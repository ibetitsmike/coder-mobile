package com.coder.agents.workspaces

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.optionalRequest
import com.coder.agents.chats.ShareDirectory
import com.coder.agents.chats.ShareOption
import com.coder.agents.chats.loadShareDirectory
import com.coder.agents.wire.partTime
import java.io.IOException
import java.time.Instant
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

// The server refused a start because of its parameters.
internal class ParametersRequired(val version: String, val update: Boolean, val refusal: HttpFailure) : IOException()

// The action would reset one-time parameters, so the user decides first
// (EphemeralParametersDialog.tsx).
internal class EphemeralParameters(val action: WorkspaceAction, val parameters: List<FormParameter>) : IOException()

internal data class BuildLogLine(
    val id: Long,
    val stage: String,
    val level: String,
    val output: String,
    val created: Instant? = null,
)

internal fun JSONObject.logId() = (get("id") as? Number)?.toString()?.toLongOrNull()?.takeIf { it > 0 }
    ?: throw JSONException("Invalid log id")

internal fun JSONObject.buildLogLine(id: Long = logId()) =
    BuildLogLine(id, optString("stage"), optString("log_level"), getString("output"), partTime("created_at"))

internal data class HistoricalBuild(
    val build: WorkspaceBuild,
    val initiatorName: String?,
    val reason: String?,
    val url: HttpUrl,
    // The build's agents, for the startup scripts its timeline waits for.
    val agents: List<WorkspaceAgent> = emptyList(),
)

internal val List<WorkspaceAgent>.startupScripts get() = sumOf { agent -> agent.scripts.count { it.runOnStart } }

// One parameter value a build ran with. Null when it must not be shown.
internal data class BuildValue(val title: String, val value: String?)

internal class WorkspaceBuilds(
    private val origin: HttpUrl,
    private val decoding: CoroutineDispatcher = Dispatchers.Default,
    private val send: suspend (Request) -> String,
) {
    val requests = BuildRequests(origin)
    private val sharingRequests = WorkspaceSharingRequests(origin)

    private suspend fun get(url: HttpUrl) = send(Request.Builder().url(url).build())

    suspend fun logs(id: String, after: Long = 0): List<BuildLogLine> = withContext(decoding) {
        val logs = JSONArray(get(requests.logs(id, after)))
        buildList {
            for (index in 0 until logs.length()) {
                val line = logs.getJSONObject(index)
                val logId = line.logId()
                if (logId <= after || logId == lastOrNull()?.id) continue
                if (isNotEmpty() && logId < last().id) throw JSONException("Unordered build logs")
                add(line.buildLogLine(logId))
            }
        }
    }

    suspend fun logs(build: WorkspaceBuild, after: Long = 0): List<BuildLogLine> = logs(build.id, after)

    suspend fun buildById(id: String): WorkspaceBuild = withContext(decoding) {
        val row = JSONObject(get(requests.buildById(id)))
        if ((row.opt("id") as? String) != id) throw JSONException("Mismatched workspace build id")
        decodeWorkspaceBuild(row, row.getString("workspace_id"))
    }

    suspend fun alertedBuild(id: String, buildId: String, owner: String): Workspace? = withContext(decoding) {
        val row = decodeWorkspace(JSONObject(get(requests.workspace(id))))
        if (row.id != id || row.ownerId != owner) return@withContext null
        if (row.build.id == buildId) return@withContext row
        val build = decodeWorkspaceBuild(JSONObject(get(requests.buildById(buildId))), id)
        if (build.id == buildId) row.copy(build = build) else null
    }

    suspend fun history(workspaceId: String, offset: Int): List<HistoricalBuild> = withContext(decoding) {
        val rows = JSONArray(get(requests.history(workspaceId, offset)))
        List(rows.length()) { index ->
            val row = rows.getJSONObject(index)
            val number = (row.opt("build_number") as? Number)?.toString()?.toLongOrNull()
                ?: throw JSONException("Invalid build number")
            HistoricalBuild(
                build = decodeWorkspaceBuild(row, workspaceId),
                initiatorName = row.opt("initiator_name") as? String,
                reason = row.opt("reason") as? String,
                url = requests.buildPage(row.opt("workspace_owner_name") as? String ?: "",
                    row.opt("workspace_name") as? String ?: "", number),
                agents = decodeWorkspaceAgents(row),
            )
        }
    }

    suspend fun access(row: Workspace): WorkspaceAccess {
        val data = JSONObject(send(requests.access(row)))
        val update = data.optBoolean("update")
        val owner = update && row.build.jobStatus == BuildStatus.Running && !row.allowsCancel && siteOwner()
        return WorkspaceAccess(data.optBoolean("start"), data.optBoolean("stop"), update, owner,
            data.optBoolean("deleteFailedWorkspace"), data.optBoolean("read"), data.optBoolean("share"))
    }

    // Who can share manages sharing. Another reader sees the list only when the
    // organization's setting loads and allows sharing (DECISIONS P23).
    suspend fun sharing(row: Workspace, access: WorkspaceAccess): SharingAccess? {
        val organization = row.organizationId ?: return null
        return when {
            access.share -> SharingAccess.Manage
            access.read && optionalRequest { sharingAllowed(organization) } == true -> SharingAccess.View
            else -> null
        }
    }

    suspend fun sharingAllowed(organization: String): Boolean =
        !JSONObject(get(sharingRequests.settings(organization))).getBoolean("sharing_disabled")

    suspend fun shares(workspaceId: String): List<WorkspaceShare> =
        withContext(decoding) { decodeWorkspaceShares(get(sharingRequests.acl(workspaceId))) }

    suspend fun changeShare(workspaceId: String, target: ShareOption, role: String) {
        send(sharingRequests.change(workspaceId, target, role))
    }

    suspend fun shareDirectory(organization: String): ShareDirectory = loadShareDirectory(origin, organization, ::get)

    suspend fun setFavorite(row: Workspace, on: Boolean) {
        send(requests.favorite(row, on))
    }

    suspend fun delete(row: Workspace, orphan: Boolean): WorkspaceBuild = withContext(decoding) {
        val build = JSONObject(send(requests.delete(row, orphan)))
        check(build.getString("workspace_id") == row.id && build.getString("transition") == "delete")
        decodeWorkspaceBuild(build, row.id)
    }

    suspend fun extend(workspaceId: String, deadline: Instant) {
        send(requests.extend(workspaceId, deadline))
    }

    private suspend fun siteOwner(): Boolean {
        val roles = JSONObject(get(requests.me)).getJSONArray("roles")
        return (0 until roles.length()).any { index ->
            val role = roles.getJSONObject(index)
            role.optString("name") == "owner" && role.optString("organization_id").isEmpty()
        }
    }

    suspend fun releaseNotes(row: Workspace): String {
        val id = requireNotNull(row.activeVersion)
        val version = JSONObject(get(requests.version(id)))
        check(version.getString("id") == id && version.getString("template_id") == row.templateId)
        return version.optString("message")
    }

    suspend fun current(row: Workspace): Workspace = withContext(decoding) {
        val fresh = decodeWorkspace(JSONObject(get(requests.workspace(row))))
        check(fresh.id == row.id && fresh.ownerId == row.ownerId && fresh.name == row.name && fresh.templateId == row.templateId)
        fresh
    }

    suspend fun parameters(buildId: String): Map<String, String> =
        withContext(decoding) { decodeBuildParameters(get(requests.buildParameters(buildId))) }

    // Only the template version knows which values are secret, so a value it
    // does not describe stays hidden too.
    suspend fun values(row: Workspace, build: WorkspaceBuild): List<BuildValue> {
        val values = parameters(build.id)
        if (values.isEmpty()) return emptyList()
        val known = build.version?.let { version -> optionalRequest { evaluate(row, version, values) } }?.parameters.orEmpty()
        val order = known.withIndex().associate { (index, parameter) -> parameter.name to index }
        return values.entries.sortedBy { order[it.key] ?: known.size }.map { (name, value) ->
            val parameter = order[name]?.let(known::get)
            BuildValue(parameter?.title ?: name, parameter?.takeIf { !it.masked }?.display(value))
        }
    }

    suspend fun timings(buildId: String): BuildTimeline = withContext(decoding) { decodeBuildTimeline(get(requests.timings(buildId))) }

    suspend fun evaluate(row: Workspace, version: String, inputs: Map<String, String>): ParametersAnswer =
        withContext(decoding) { decodeParametersAnswer(JSONObject(send(requests.evaluate(row, version, inputs)))) }

    suspend fun versionName(id: String): String? = JSONObject(get(requests.version(id))).string("name")

    // The parameters form's build. A canceled stop ends the restart without a
    // start (WorkspaceParametersPage.tsx:218-221).
    suspend fun start(row: Workspace, version: String, values: Map<String, String>, restart: Boolean, stopped: () -> Unit) {
        if (restart) {
            awaitBuild(row, send(requests.stop(row)), "stop") ?: return
            stopped()
        }
        send(requests.start(row, version, values))
    }

    // `asked`: the user already chose to continue without the one-time parameters.
    suspend fun run(row: Workspace, action: WorkspaceAction, asked: Boolean = false, refresh: () -> Unit) {
        val fresh = current(row)
        check(fresh.build == row.build && action in fresh.actions(access(fresh)))
        if (action == WorkspaceAction.Activate) {
            send(requests.activate(fresh))
            return
        }
        if (action == WorkspaceAction.Cancel) {
            send(requests.cancel(fresh.build))
            return
        }
        if (action == WorkspaceAction.Stop || (action == WorkspaceAction.Retry && row.build.transition == "stop")) {
            send(requests.stop(fresh))
            return
        }
        val update = action == WorkspaceAction.Update
        val version = if (update) {
            val template = JSONObject(get(requests.template(fresh)))
            check(template.getString("id") == fresh.templateId)
            template.getString("active_version_id").also { check(it == row.activeVersion && it == fresh.activeVersion) }
        } else requireNotNull(fresh.build.version)
        // WorkspaceReadyPage.tsx:258-356 checks before every start but an update's.
        if (!update && !asked) {
            val ephemeral = optionalRequest { evaluate(fresh, version, emptyMap()) }?.parameters.orEmpty().filter { it.ephemeral }
            if (ephemeral.isNotEmpty()) throw EphemeralParameters(action, ephemeral)
        }
        if (action == WorkspaceAction.Restart || action == WorkspaceAction.Retry || fresh.build.status == BuildStatus.Running) {
            val stop = send(requests.stop(fresh))
            refresh()
            val stopped = awaitBuild(fresh, stop, "stop")
            if (stopped == null) {
                if (action == WorkspaceAction.Restart) return
                throw IOException()
            }
            check(stopped.build.status == BuildStatus.Stopped && !stopped.build.external && !stopped.dormant && !stopped.deleting)
            check(if (update) stopped.activeVersion == version else !stopped.requiresUpdate && stopped.build.version == version)
        }
        val start = try {
            send(requests.start(fresh, version, update))
        } catch (e: HttpFailure) {
            if (e.status == 400 && e.validations > 0) throw ParametersRequired(version, update, e)
            throw e
        }
        if (action == WorkspaceAction.Restart) {
            refresh()
            val started = awaitBuild(fresh, start, "start") ?: return
            check(started.build.status == BuildStatus.Running && started.build.version == version)
        }
    }

    private suspend fun awaitBuild(row: Workspace, response: String, transition: String): Workspace? {
        val build = JSONObject(response)
        check(build.getString("workspace_id") == row.id && build.getString("transition") == transition)
        val id = build.getString("id")
        val result = withTimeoutOrNull(300_000L) {
            var latest: Workspace
            while (true) {
                latest = current(row)
                check(latest.build.id == id && latest.build.transition == transition)
                when (latest.build.jobStatus) {
                    BuildStatus.Succeeded, BuildStatus.Canceled, BuildStatus.Canceling -> break
                    BuildStatus.Pending, BuildStatus.Running -> delay(1_000L)
                    else -> throw IOException()
                }
            }
            latest
        } ?: throw IOException()
        return result.takeIf { it.build.jobStatus == BuildStatus.Succeeded }
    }
}
