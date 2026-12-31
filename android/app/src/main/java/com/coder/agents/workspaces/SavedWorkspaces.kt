package com.coder.agents.workspaces

import com.coder.agents.auth.SavedCopies
import com.coder.agents.auth.saveDue
import java.time.Instant
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal class SavedWorkspacePage(val page: WorkspacePage, val confirmedAt: Instant)

/** The user's own workspaces on the phone, with only the fields that the app shows. */
internal class SavedWorkspaces(
    private val copies: SavedCopies, private val clock: () -> Long = { System.currentTimeMillis() },
) {
    private val lock = Mutex()
    private var savedAt = 0L

    suspend fun save(body: String) = lock.withLock {
        if (!saveDue(savedAt, clock())) return@withLock
        val copy = try {
            copyPage(JSONObject(body))
        } catch (_: JSONException) {
            // What cannot be copied is not worth failing the list for.
            return@withLock
        }
        if (copies.write("workspaces", copy.toString().toByteArray(Charsets.UTF_8))) savedAt = clock()
    }

    suspend fun load(): SavedWorkspacePage? = lock.withLock {
        val copy = copies.read("workspaces") ?: return@withLock null
        try {
            val page = decodeWorkspacePage(copy.bytes.decodeToString())
            SavedWorkspacePage(page, Instant.ofEpochMilli(copy.confirmedAt))
        } catch (_: JSONException) {
            copies.delete("workspaces")
            null
        }
    }
}

private fun copyPage(page: JSONObject): JSONObject {
    val rows = page.getJSONArray("workspaces")
    val copied = JSONArray(List(rows.length()) { copyWorkspace(rows.getJSONObject(it)) })
    return page.only("count").put("workspaces", copied)
}

private fun copyWorkspace(row: JSONObject): JSONObject {
    val latest = row.getJSONObject("latest_build")
    val build = latest.only(
        "id", "workspace_id", "status", "transition", "template_version_id", "template_version_name",
        "has_external_agent", "initiator_id", "created_at", "updated_at", "deadline", "max_deadline",
        "build_number", "reason", "deadline_change",
    )
    latest.optJSONObject("job")?.let {
        build.put("job", it.only("status", "error", "started_at", "completed_at"))
    }
    latest.optJSONArray("resources")?.let { build.put("resources", copyResources(it)) }
    return row.only(
        "id", "name", "owner_id", "owner_name", "owner_avatar_url", "template_id", "template_name",
        "template_display_name", "template_icon", "template_active_version_id", "template_require_active_version",
        "template_allow_user_cancel_workspace_jobs", "automatic_updates", "last_used_at", "outdated", "favorite",
        "created_at", "autostart_schedule", "dormant_at", "deleting_at", "health", "organization_id",
        "template_loaded", "ttl_ms", "is_prebuild",
    ).put("latest_build", build)
}

private fun copyResources(rows: JSONArray): JSONArray = JSONArray(List(rows.length()) {
    val row = rows.getJSONObject(it)
    val resource = row.only("id", "type", "name")
    row.optJSONArray("agents")?.let { resource.put("agents", copyAgents(it)) }
    resource
})

private fun copyAgents(rows: JSONArray): JSONArray = JSONArray(List(rows.length()) {
    rows.getJSONObject(it).only(
        "id", "parent_id", "name", "status", "lifecycle_state", "health", "first_connected_at",
    )
})

private fun JSONObject.only(vararg keys: String): JSONObject {
    val result = JSONObject()
    for (key in keys) if (has(key) && !isNull(key)) result.put(key, opt(key))
    return result
}
