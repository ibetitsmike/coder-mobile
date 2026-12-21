package com.coder.agents.demo

import com.coder.agents.auth.HttpFailure
import java.time.Instant
import java.util.UUID
import okhttp3.HttpUrl
import org.json.JSONArray
import org.json.JSONObject

internal class DemoWorkspaces(fixture: (String) -> String) {
    private val workspaces = JSONArray(fixture("workspaces")).rows().associateBy { it.getString("id") }
    private val templates = JSONArray(fixture("templates")).rows().associateBy { it.getString("id") }
    private val versions = JSONObject(fixture("template-versions"))
    private val histories = JSONObject(fixture("workspace-builds"))
    private val buildLogs = JSONObject(fixture("build-logs"))
    private val agentLogs = JSONObject(fixture("agent-logs"))
    private val agents = JSONObject(fixture("stopped-agents"))

    private fun page(url: HttpUrl, rows: List<JSONObject>): JSONArray {
        val limit = url.queryParameter("limit")?.toIntOrNull() ?: 0
        val offset = url.queryParameter("offset")?.toIntOrNull() ?: 0
        return JSONArray(rows.drop(offset).take(if (limit > 0) limit else rows.size))
    }

    fun handle(method: String, url: HttpUrl, body: JSONObject): String? {
        val segments = url.pathSegments
        if (segments.size < 3) return null
        val id = segments.getOrNull(3) ?: ""
        val row = workspaces[id]
        return when (segments[2]) {
            "templates" -> templates[id]?.toString()
            "templateversions" -> if (segments.last() == "evaluate") {
                JSONObject().put("id", body.getInt("id")).put("parameters", JSONArray()).toString()
            } else versions.optJSONObject(id)?.toString()
            "workspacebuilds" -> when (segments.last()) {
                "logs" -> {
                    val after = url.queryParameter("after")?.toLongOrNull() ?: 0
                    JSONArray(buildLogs.getJSONArray(id).rows().filter { it.getLong("id") > after }).toString()
                }
                "cancel" -> throw HttpFailure(400, "Job has already completed!")
                else -> workspaces.keys.asSequence().flatMap { histories.getJSONArray(it).rows() }
                    .firstOrNull { it.getString("id") == id }?.toString()
            }
            "workspaces" -> when {
                id.isEmpty() -> {
                    val terms = url.queryParameter("q").orEmpty().split(' ')
                    val rows = workspaces.values.filter { workspace ->
                        terms.all { term -> when (term) {
                            "user:me", "owner:me" -> true
                            "outdated:true" -> workspace.optBoolean("outdated")
                            else -> workspace.getString("name").contains(term, ignoreCase = true)
                        } }
                    }.sortedByDescending { it.optBoolean("favorite") }
                    JSONObject().put("workspaces", page(url, rows)).put("count", rows.size).toString()
                }
                row == null -> null
                segments.size == 4 -> row.toString()
                segments.last() == "favorite" -> { row.put("favorite", method == "PUT"); "" }
                segments.last() == "dormant" -> { row.remove("dormant_at"); "" }
                segments.last() != "builds" -> null
                method == "GET" -> page(url, histories.getJSONArray(id).rows()).toString()
                method == "POST" -> build(id, row, body).toString()
                else -> null
            }
            else -> null
        }
    }

    fun frames(url: HttpUrl): List<String>? {
        val id = url.pathSegments.getOrNull(3) ?: return null
        return when (url.pathSegments[2]) {
            "workspaces" -> listOf(JSONObject().put("type", "data").put("data", workspaces[id]).toString())
            "workspacebuilds" -> buildLogs.optJSONArray(id)?.rows()?.map { it.toString() }
            "workspaceagents" -> if (url.pathSegments.last() == "watch-metadata-ws") {
                listOf(JSONObject().put("type", "data").put("data", JSONArray()).toString())
            } else agentLogs.optJSONArray(id)?.let { listOf(it.toString()) }
            else -> null
        }
    }

    // Complete a demo build locally. Keep previous records intact so the history and
    // log screens still describe the build that was selected before the action.
    private fun build(id: String, workspace: JSONObject, input: JSONObject): JSONObject {
        val transition = input.getString("transition")
        if (transition != "start" && transition != "stop") throw HttpFailure(403)
        val start = transition == "start"
        val old = workspace.getJSONObject("latest_build")
        val history = histories.getJSONArray(id).rows()
        val buildId = UUID.randomUUID().toString()
        val stamp = Instant.now().toString()
        val build = JSONObject(old.toString()).put("id", buildId).put("transition", transition)
            .put("status", if (start) "running" else "stopped").put("created_at", stamp).put("updated_at", stamp)
            .put("build_number", old.getInt("build_number") + 1)
        build.getJSONObject("job").put("id", UUID.randomUUID().toString()).put("status", "succeeded")
            .put("created_at", stamp).put("started_at", stamp).put("completed_at", stamp).remove("error")
        val resource = build.getJSONArray("resources").getJSONObject(0)
        if (start) {
            val version = input.getString("template_version_id")
            build.put("template_version_id", version)
            workspace.put("outdated", version != workspace.getString("template_active_version_id"))
            agents.optJSONArray(id)?.let { resource.put("agents", it) }
        } else {
            resource.optJSONArray("agents")?.takeIf { it.length() > 0 }?.let { agents.put(id, it) }
            resource.put("agents", JSONArray())
        }
        val previous = history.firstOrNull { it.getString("status") == build.getString("status") }
        val logs = previous?.let { buildLogs.optJSONArray(it.getString("id")) } ?: JSONArray()
        buildLogs.put(buildId, logs)
        histories.put(id, JSONArray(listOf(build) + history))
        workspace.put("latest_build", build).put("updated_at", stamp)
        return build
    }
}
