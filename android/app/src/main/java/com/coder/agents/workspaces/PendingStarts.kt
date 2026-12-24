package com.coder.agents.workspaces

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * A restart, retry or update between its stop and its start. `after` is the number of the build before the stop,
 * and `stop` is the stop's build once the server has answered.
 */
internal data class PendingStart(val workspace: String, val action: WorkspaceAction, val version: String, val after: Long,
    val stop: String? = null)

/** An account's pending starts, saved so that they outlive the process. A start with parameter values is never here (P33). */
internal class PendingStarts(val userId: String = "", private val read: (String) -> String? = { null },
    private val save: (String, String?) -> Unit = { _, _ -> }) {
    private val rows = load().associateByTo(LinkedHashMap()) { it.workspace }

    fun all(): List<PendingStart> = rows.values.toList()

    fun put(start: PendingStart) {
        rows[start.workspace] = start
        write()
    }

    fun remove(workspace: String) {
        if (rows.remove(workspace) != null) write()
    }

    fun clear() {
        rows.clear()
        write()
    }

    private fun load(): List<PendingStart> = try {
        val saved = JSONArray(read(key) ?: return emptyList())
        List(saved.length()) { index ->
            val row = saved.getJSONObject(index)
            PendingStart(row.id("workspace"), WorkspaceAction.valueOf(row.getString("action")), row.id("version"), row.getLong("after"),
                row.string("stop"))
        }
    } catch (_: JSONException) {
        emptyList()
    } catch (_: IllegalArgumentException) {
        emptyList()
    }

    private fun write() = save(key, if (rows.isEmpty()) null else JSONArray(rows.values.map {
        JSONObject().put("workspace", it.workspace).put("action", it.action.name).put("version", it.version).put("after", it.after)
            .put("stop", it.stop)
    }).toString())

    private companion object {
        const val key = "workspaces.pending-starts"
    }
}
