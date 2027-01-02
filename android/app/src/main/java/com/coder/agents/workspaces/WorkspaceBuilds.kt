package com.coder.agents.workspaces

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.ResponseTooLarge
import com.coder.agents.auth.optionalRequest
import com.coder.agents.chats.ShareDirectory
import com.coder.agents.chats.ShareOption
import com.coder.agents.chats.loadShareDirectory
import com.coder.agents.wire.partTime
import java.io.IOException
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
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
    // The build's agents, for the timings its timeline waits for.
    val agents: List<WorkspaceAgent> = emptyList(),
)

// One parameter value a build ran with. Null when it must not be shown.
internal data class BuildValue(val title: String, val value: String?)

internal class WorkspaceBuilds(
    private val origin: HttpUrl,
    private val decoding: CoroutineDispatcher = Dispatchers.Default,
    private val starts: PendingStarts = PendingStarts(),
    private val send: suspend (Request) -> String,
) {
    val requests = BuildRequests(origin)
    private val sharingRequests = WorkspaceSharingRequests(origin)

    /** Held while a retry of [workspace] runs. A copy of a deployment has the same ids, so the origin counts too. */
    fun retryClaim(userId: String, workspace: String) = PendingStartClaim(origin, userId, workspace)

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

    suspend fun workspace(id: String): Workspace = withContext(decoding) {
        decodeWorkspace(JSONObject(get(requests.workspace(id)))).also { if (it.id != id) throw JSONException("Mismatched workspace") }
    }

    /** One page, or every build without an [offset]. */
    suspend fun history(workspaceId: String, offset: Int?): List<HistoricalBuild> = withContext(decoding) {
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
        val _ = send(sharingRequests.change(workspaceId, target, role))
    }

    suspend fun shareDirectory(organization: String): ShareDirectory = loadShareDirectory(origin, organization, ::get)

    suspend fun setFavorite(row: Workspace, on: Boolean) {
        val _ = send(requests.favorite(row, on))
    }

    suspend fun delete(row: Workspace, orphan: Boolean): WorkspaceBuild = withContext(decoding) {
        val build = JSONObject(send(requests.delete(row, orphan)))
        check(build.getString("workspace_id") == row.id && build.getString("transition") == "delete")
        decodeWorkspaceBuild(build, row.id)
    }

    suspend fun extend(workspaceId: String, deadline: Instant) {
        val _ = send(requests.extend(workspaceId, deadline))
    }

    suspend fun templateSchedule(row: Workspace): TemplateSchedule =
        withContext(decoding) { decodeTemplateSchedule(get(requests.template(row))) }

    suspend fun setAutostart(workspaceId: String, schedule: String) {
        val _ = send(requests.autostart(workspaceId, schedule))
    }

    suspend fun setAutostop(workspaceId: String, ttl: Long?) {
        val _ = send(requests.autostop(workspaceId, ttl))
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
            awaitBuild(row, buildId(row, send(requests.stop(row)), "stop"), "stop") ?: return
            stopped()
        }
        val _ = send(requests.start(row, version, values))
    }

    // `asked`: the user already chose to continue without the one-time parameters.
    suspend fun run(row: Workspace, action: WorkspaceAction, asked: Boolean = false, refresh: () -> Unit) {
        val fresh = current(row)
        check(fresh.build == row.build && action in fresh.actions(access(fresh)))
        if (action == WorkspaceAction.Activate) {
            val _ = send(requests.activate(fresh))
            return
        }
        if (action == WorkspaceAction.Cancel) {
            val _ = send(requests.cancel(fresh.build))
            return
        }
        if (action == WorkspaceAction.Stop || (action == WorkspaceAction.Retry && row.build.transition == "stop")) {
            val _ = send(requests.stop(fresh))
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
        if (action != WorkspaceAction.Restart && action != WorkspaceAction.Retry && fresh.build.status != BuildStatus.Running) {
            start(fresh, version, update)
            return
        }
        val pending = PendingStart(fresh.id, action, version, fresh.build.number)
        starts.put(pending)
        finishing(pending) {
            val stop = try {
                buildId(fresh, send(requests.stop(fresh)), "stop")
            } catch (e: IOException) {
                if (!e.lost) throw e
                pending.stopIn(reach { current(fresh) }) ?: throw e
            }
            startAfter(fresh, pending.copy(stop = stop), refresh)
        }
    }

    /** The starts that a closed app left behind. */
    fun interrupted() = starts.all()

    /** Goes on with an interrupted start. Drops it when the workspace was built or changed by someone else since. */
    suspend fun resume(pending: PendingStart, found: (Workspace) -> Unit, refresh: () -> Unit): Boolean = finishing(pending) {
        val row = reach { withContext(decoding) { decodeWorkspace(JSONObject(get(requests.workspace(pending.workspace)))) } }
        val stop = pending.stopIn(row) ?: return@finishing false
        found(row)
        startAfter(row, pending.copy(stop = stop), refresh)
        true
    }

    // A canceled job keeps its entry: the app is closing or leaves the account.
    private suspend fun <T> finishing(pending: PendingStart, work: suspend () -> T): T {
        try {
            val result = work()
            starts.remove(pending.workspace)
            return result
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            starts.remove(pending.workspace)
            throw e
        }
    }

    // Without the stop's answer, the latest build is ours if this user asked for a stop after the tap. An autostop has another reason.
    private fun PendingStart.stopIn(row: Workspace): String? = row.build.id.takeIf {
        if (stop != null) it == stop
        else row.build.transition == "stop" && row.build.number > after && row.build.initiator == starts.userId && row.build.reason == "initiator"
    }

    private suspend fun startAfter(row: Workspace, pending: PendingStart, refresh: () -> Unit) {
        val stop = requireNotNull(pending.stop)
        val update = pending.action == WorkspaceAction.Update
        starts.put(pending)
        refresh()
        val stopped = awaitBuild(row, stop, "stop")
        if (stopped == null) {
            if (pending.action == WorkspaceAction.Restart) return
            throw IOException()
        }
        check(stopped.build.status == BuildStatus.Stopped && !stopped.build.external && !stopped.dormant && !stopped.deleting)
        check(if (update) stopped.activeVersion == pending.version else !stopped.requiresUpdate && stopped.build.version == pending.version)
        val start = try {
            start(row, pending.version, update)
        } catch (e: IOException) {
            if (!e.lost) throw e
            delay(unreachableDelay)
            // Another build means that the start arrived after all, or that someone else built.
            if (reach { current(row) }.build.id == stop) startAfter(row, pending, refresh)
            return
        }
        if (pending.action == WorkspaceAction.Restart) {
            refresh()
            val started = awaitBuild(row, buildId(row, start, "start"), "start") ?: return
            check(started.build.status == BuildStatus.Running && started.build.version == pending.version)
        }
    }

    private suspend fun start(row: Workspace, version: String, update: Boolean): String = try {
        send(requests.start(row, version, update))
    } catch (e: HttpFailure) {
        if (e.status == 400 && e.validations > 0) throw ParametersRequired(version, update, e)
        throw e
    }

    private fun buildId(row: Workspace, response: String, transition: String): String {
        val build = JSONObject(response)
        check(build.getString("workspace_id") == row.id && build.getString("transition") == transition)
        return build.getString("id")
    }

    // Reads until the deployment answers. The system cuts the connections of an app in the background.
    private suspend fun <T> reach(read: suspend () -> T): T {
        while (true) {
            try {
                return read()
            } catch (e: IOException) {
                if (!e.lost) throw e
            }
            delay(unreachableDelay)
        }
    }

    // Waits as long as the build takes, like the web (api.ts waitForBuild).
    private suspend fun awaitBuild(row: Workspace, id: String, transition: String): Workspace? {
        while (true) {
            val latest = reach { current(row) }
            check(latest.build.id == id && latest.build.transition == transition)
            when (latest.build.jobStatus) {
                BuildStatus.Succeeded -> return latest
                BuildStatus.Canceled, BuildStatus.Canceling -> return null
                BuildStatus.Pending, BuildStatus.Running -> delay(1_000L)
                else -> throw IOException()
            }
        }
    }
}

private const val unreachableDelay = 3_000L

// Nobody knows whether the request arrived.
private val IOException.lost get() = when (this) {
    is HttpFailure -> status in 502..504
    is ParametersRequired, is ResponseTooLarge -> false
    else -> true
}
