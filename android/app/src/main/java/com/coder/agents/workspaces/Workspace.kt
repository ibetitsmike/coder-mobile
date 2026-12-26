package com.coder.agents.workspaces

import com.coder.agents.wire.nilUuid
import com.coder.agents.wire.validResourceId
import java.time.Instant
import java.time.format.DateTimeParseException
import org.json.JSONException
import org.json.JSONObject

internal data class WorkspaceBuild(
    val id: String,
    val status: BuildStatus,
    val transition: String,
    val version: String?,
    val jobStatus: BuildStatus?,
    val error: String? = null,
    val queuePosition: Int = 0,
    val queueSize: Int = 0,
    val external: Boolean = false,
    val initiator: String? = null,
    val created: Instant? = null,
    val logsOverflowed: Boolean = false,
    val versionName: String? = null,
    val deadline: Instant? = null,
    val maxDeadline: Instant? = null,
    val updated: Instant? = null,
    val number: Long = 0,
    val started: Instant? = null,
    val completed: Instant? = null,
    val reason: String? = null,
    /** How many provisioners can run the build. Null when the server does not say. */
    val provisioners: Int? = null,
    /** Null on older servers. */
    val deadlineChange: DeadlineChange? = null,
) {
    val active get() = status.changing

    // The transition as a title: the web capitalizes it with CSS.
    val action get() = transition.replaceFirstChar { it.uppercase() }

    fun logFile(workspace: String) = "$workspace-build-$number-logs.txt"
}

internal data class Workspace(
    val id: String,
    val name: String,
    val ownerId: String,
    val ownerName: String,
    val templateId: String,
    val template: String,
    val build: WorkspaceBuild,
    val lastUsed: Instant? = null,
    val outdated: Boolean = false,
    val activeVersion: String? = null,
    val requiresUpdate: Boolean = false,
    val requiresActiveVersion: Boolean = false,
    val allowsCancel: Boolean = false,
    val dormant: Boolean = false,
    val deleting: Boolean = false,
    val chatId: String? = null,
    val templateIcon: String? = null,
    val autostartSchedule: String? = null,
    val dormantAt: Instant? = null,
    val deletingAt: Instant? = null,
    val favorite: Boolean = false,
    val created: Instant? = null,
    val health: WorkspaceHealth = WorkspaceHealth(),
    val agents: List<WorkspaceAgent> = emptyList(),
    // Sorted, since the server returns them in no fixed order.
    val resources: List<WorkspaceResource> = emptyList(),
    val organizationId: String? = null,
    val ownerAvatarUrl: String? = null,
    // False when the viewer cannot read the template. Its settings are then
    // zero values, and the server refuses to open or change the workspace.
    val templateLoaded: Boolean = true,
    /** Milliseconds from a start to the automatic stop. Null when autostop is off. */
    val ttl: Long? = null,
    val prebuild: Boolean = false,
)

internal data class WorkspaceResource(val id: String, val type: String, val name: String)

internal data class WorkspacePage(val rows: List<Workspace>, val total: Int)

internal fun decodeWorkspacePage(body: String): WorkspacePage {
    val data = JSONObject(body)
    val rows = data.getJSONArray("workspaces")
    val total = data.getInt("count")
    if (total < 0) throw JSONException("Invalid workspace count")
    return WorkspacePage(List(rows.length()) { decodeWorkspace(rows.getJSONObject(it)) }, total)
}

internal fun decodeWorkspaceBuild(row: JSONObject, workspaceId: String): WorkspaceBuild {
    if (row.id("workspace_id") != workspaceId) throw JSONException("Mismatched workspace build")
    val job = row.optJSONObject("job")
    return WorkspaceBuild(
        id = row.id("id"),
        status = BuildStatus.of(row.string("status").orEmpty()),
        transition = row.string("transition").orEmpty(),
        version = row.string("template_version_id")?.takeIf(::validWorkspaceId),
        jobStatus = job?.string("status")?.let(BuildStatus::of),
        error = job?.string("error"),
        queuePosition = job?.optInt("queue_position") ?: 0,
        queueSize = job?.optInt("queue_size") ?: 0,
        external = row.optBoolean("has_external_agent"),
        initiator = row.string("initiator_id"),
        created = row.time("created_at"),
        logsOverflowed = job?.opt("logs_overflowed") == true,
        versionName = row.string("template_version_name"),
        deadline = row.time("deadline"),
        maxDeadline = row.time("max_deadline"),
        updated = row.time("updated_at"),
        number = row.optLong("build_number"),
        started = job?.time("started_at"),
        completed = job?.time("completed_at"),
        reason = row.string("reason"),
        provisioners = (row.optJSONObject("matched_provisioners")?.opt("count") as? Number)?.toInt(),
        deadlineChange = row.optJSONObject("deadline_change")?.let(::decodeDeadlineChange),
    )
}

internal fun decodeWorkspace(row: JSONObject): Workspace {
    val id = row.id("id")
    val latest = row.getJSONObject("latest_build")
    val build = decodeWorkspaceBuild(latest, id)
    val outdated = row.optBoolean("outdated")
    return Workspace(
        id = id,
        name = row.getString("name"),
        ownerId = row.id("owner_id"),
        ownerName = row.getString("owner_name"),
        ownerAvatarUrl = row.string("owner_avatar_url"),
        templateId = row.id("template_id"),
        template = row.string("template_display_name") ?: row.getString("template_name"),
        templateIcon = row.string("template_icon"),
        build = build,
        lastUsed = row.time("last_used_at"),
        outdated = outdated,
        activeVersion = row.string("template_active_version_id")?.takeIf(::validWorkspaceId),
        requiresActiveVersion = row.optBoolean("template_require_active_version"),
        requiresUpdate = outdated && (row.optBoolean("template_require_active_version") || row.string("automatic_updates") == "always"),
        allowsCancel = row.optBoolean("template_allow_user_cancel_workspace_jobs"),
        favorite = row.optBoolean("favorite"),
        created = row.time("created_at"),
        autostartSchedule = row.string("autostart_schedule"),
        dormantAt = row.time("dormant_at"),
        deletingAt = row.time("deleting_at"),
        dormant = !row.isNull("dormant_at"),
        deleting = !row.isNull("deleting_at"),
        health = decodeWorkspaceHealth(row),
        agents = decodeWorkspaceAgents(latest),
        resources = decodeWorkspaceResources(latest),
        organizationId = row.string("organization_id")?.takeIf(::validResourceId),
        templateLoaded = row.templateLoaded,
        ttl = row.optLong("ttl_ms").takeIf { it > 0 },
        prebuild = row.optBoolean("is_prebuild"),
    )
}

private fun decodeWorkspaceResources(build: JSONObject): List<WorkspaceResource> {
    val rows = build.optJSONArray("resources") ?: return emptyList()
    return List(rows.length()) { rows.optJSONObject(it) }.filterNotNull()
        .map { WorkspaceResource(it.optString("id"), it.optString("type"), it.optString("name")) }
        .sortedWith(compareBy({ it.type }, { it.name }, { it.id }))
}

// Older servers leave such workspaces out and do not send the field.
internal val JSONObject.templateLoaded get() = optBoolean("template_loaded", true)

internal fun JSONObject.string(key: String) = (opt(key) as? String)?.takeIf { it.isNotBlank() }

internal fun validWorkspaceId(value: String) = validResourceId(value) && value != nilUuid && ',' !in value

internal fun JSONObject.id(key: String) = string(key)?.takeIf(::validWorkspaceId) ?: throw JSONException("Invalid $key")

internal fun JSONObject.time(key: String): Instant? = try {
    string(key)?.let(Instant::parse)
} catch (_: DateTimeParseException) {
    null
}

// The old reason does not explain the new stop time.
internal fun Workspace.withDeadline(deadline: Instant?) = copy(build = build.copy(deadline = deadline, deadlineChange = null))
