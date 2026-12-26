package com.coder.agents.demo

import com.coder.agents.auth.HttpFailure
import com.coder.agents.wire.optional
import java.time.Instant
import java.util.UUID
import okhttp3.HttpUrl
import org.json.JSONArray
import org.json.JSONObject

internal class DemoWorkspaces(fixture: (String) -> String, private val now: () -> Instant = Instant::now) {
    private val workspaces = JSONArray(fixture("workspaces")).rows()
        .associateByTo(LinkedHashMap()) { it.getString("id") }.apply { schedule(); noticeStates() }
    private val gone = mutableMapOf<String, Instant>()
    private val templates = JSONArray(fixture("templates")).rows().associateBy { it.getString("id") }
        .apply { deprecated() }
    private val versions = JSONObject(fixture("template-versions"))
    private val histories = JSONObject(fixture("workspace-builds"))
    private val buildLogs = JSONObject(fixture("build-logs"))
    private val buildTimings = JSONObject(fixture("build-timings"))
    // The fixture has no timings for most builds, so other starts repeat these.
    private val startTimings = buildTimings.keys().asSequence().map(buildTimings::getJSONObject)
        .first { it.getJSONArray("agent_script_timings").length() > 0 }
    private val agentLogs = JSONObject(fixture("agent-logs"))
    private val agents = JSONObject(fixture("stopped-agents"))
    private val parameters = DemoParameters(fixture)
    private var defaultSchedule = JSONObject().put("autostart_schedule", "")

    // The web's filter tokens (filterQuery.ts FILTER_TOKEN_RE), then bare terms.
    private val filterTerm = Regex("""([\w-]+):"([^"]+)"|([\w-]+):(\S+)|\S+""")

    // An unknown key fails like on the server.
    private fun matches(workspace: JSONObject, term: MatchResult): Boolean {
        val (quotedKey, quoted, bareKey, bare) = term.destructured
        val value = quoted + bare
        return when (quotedKey + bareKey) {
            "" -> workspace.getString("name").contains(term.value, ignoreCase = true)
            "owner", "user" -> value == "me" ||
                workspace.optString("owner_name").equals(value, ignoreCase = true)
            "status" -> workspace.getJSONObject("latest_build").getString("status").equals(value, ignoreCase = true)
            "template" -> workspace.optString("template_name").equals(value, ignoreCase = true)
            "organization" -> workspace.optString("organization_name").equals(value, ignoreCase = true)
            "outdated" -> value == "true" && workspace.optBoolean("outdated")
            "dormant" -> value == "true" && workspace.optional("dormant_at") != null
            else -> throw HttpFailure(400, "Invalid workspace search query.")
        }
    }

    private fun page(url: HttpUrl, rows: List<JSONObject>): JSONArray {
        val limit = url.queryParameter("limit")?.toIntOrNull() ?: 0
        val offset = url.queryParameter("offset")?.toIntOrNull() ?: 0
        return JSONArray(rows.drop(offset).take(if (limit > 0) limit else rows.size))
    }

    fun handle(method: String, url: HttpUrl, body: JSONObject): String? {
        val segments = url.pathSegments
        if (segments.size < 3) return null
        gone.filterValues { it <= now() }.keys.forEach { workspaces.remove(it); gone.remove(it) }
        val id = segments.getOrNull(3) ?: ""
        val row = workspaces[id]
        return when (segments[2]) {
            "users" -> if (segments.last() != "workspace-schedule") null else {
                if (method == "PUT") saveDefault(body)
                defaultSchedule.toString()
            }
            "templates" -> if (id.isEmpty()) {
                // The server omits deprecated templates from the list by
                // default (coderd/templates.go), unlike the single template.
                JSONArray(templates.values.filter { !it.optBoolean("deprecated") }).toString()
            } else templates[id]?.toString()
            "templateversions" -> if (segments.last() == "evaluate") {
                JSONObject().put("id", body.getInt("id")).put("parameters", parameters.evaluate(id, body.getJSONObject("inputs"))).toString()
            } else versions.optJSONObject(id)?.toString()
            "workspacebuilds" -> when (segments.last()) {
                "parameters" -> buildRow(id)?.let { parameters.values(it.getString("workspace_name")).toString() }
                "timings" -> buildRow(id)?.let { build ->
                    val sample = startTimings.takeIf { build.getString("transition") == "start" }
                    (buildTimings.optJSONObject(id) ?: sample ?: JSONObject()).toString()
                }
                "logs" -> {
                    val after = url.queryParameter("after")?.toLongOrNull() ?: 0
                    JSONArray(buildLogs.getJSONArray(id).rows().filter { it.getLong("id") > after }).toString()
                }
                "cancel" -> throw HttpFailure(400, "Job has already completed!")
                else -> buildRow(id)?.toString()
            }
            "workspaces" -> when {
                id.isEmpty() -> {
                    val terms = filterTerm.findAll(url.queryParameter("q").orEmpty()).toList()
                    val rows = workspaces.values.filter { workspace ->
                        terms.all { term -> matches(workspace, term) }
                    }.sortedByDescending { it.optBoolean("favorite") }
                    JSONObject().put("workspaces", page(url, rows)).put("count", rows.size).toString()
                }
                row == null -> null
                segments.last() == "resolve-autostart" ->
                    JSONObject().put("parameter_mismatch",
                        parameters.mismatch(row.getString("name"), row.getString("template_active_version_id"))).toString()
                segments.size == 4 -> row.toString()
                segments.last() == "favorite" -> { row.put("favorite", method == "PUT"); "" }
                segments.last() == "dormant" -> { row.remove("dormant_at"); "" }
                segments.last() == "extend" -> extend(row, body)
                segments.last() == "autostart" -> { row.put("autostart_schedule", body.getString("schedule")); "" }
                segments.last() == "ttl" -> autostop(row, body)
                segments.last() != "builds" -> null
                method == "GET" -> page(url, histories.getJSONArray(id).rows()).toString()
                method == "POST" -> build(id, row, body).toString()
                else -> null
            }
            else -> null
        }
    }

    private fun buildRow(id: String) = workspaces.keys.asSequence().flatMap { histories.getJSONArray(it).rows() }
        .firstOrNull { it.getString("id") == id }

    fun frames(url: HttpUrl): List<String>? {
        val id = url.pathSegments.getOrNull(3) ?: return null
        return when (url.pathSegments[2]) {
            "workspaces" -> listOf(JSONObject().put("type", "data").put("data", workspaces[id]).toString())
            "workspacebuilds" -> buildLogs.optJSONArray(id)?.rows()?.map { it.toString() }
            "workspaceagents" -> if (url.pathSegments.last() == "watch-metadata-ws") {
                listOf(JSONObject().put("type", "data").put("data", JSONArray()).toString())
            } else agentLogs.optJSONArray(id)?.rows()
                ?.filter { it.getLong("id") > (url.queryParameter("after")?.toLongOrNull() ?: 0) }
                ?.let { listOf(JSONArray(it).toString()) }
            else -> null
        }
    }

    private fun deadlineChange(reason: String, row: JSONObject) = JSONObject().put("reason", reason)
        .put("changed_at", Instant.now().toString()).put("changed_by", JSONObject().put("username", row.getString("owner_name")))

    // putUserDefaultWorkspaceSchedule: while the option is on, every save also
    // goes to the user's workspaces.
    private fun saveDefault(body: JSONObject) {
        defaultSchedule = body
        if (!body.optBoolean("apply_to_existing_workspaces")) return
        val excluded = body.optJSONArray("excluded_workspace_ids")?.let { ids -> List(ids.length(), ids::getString) }.orEmpty()
        for (row in workspaces.values) {
            if (row.getString("id") in excluded) continue
            row.put("autostart_schedule", body.getString("autostart_schedule")).put("ttl_ms", body.opt("ttl_ms"))
        }
    }

    // putWorkspaceTTL: a running build without autostop keeps only the
    // template's own deadline.
    private fun autostop(row: JSONObject, body: JSONObject): String {
        row.put("ttl_ms", body.opt("ttl_ms"))
        val build = row.getJSONObject("latest_build")
        if (body.isNull("ttl_ms") && build.getString("transition") == "start") {
            build.put("deadline", build.opt("max_deadline")).put("deadline_change", deadlineChange("autostop_disabled", row))
        }
        return ""
    }

    // putExtendWorkspace, as the server writes it: the new deadline lands on
    // the latest build, whose updated_at moves to now.
    private fun extend(row: JSONObject, body: JSONObject): String? {
        val deadline = body.optString("deadline").takeIf { it.isNotEmpty() } ?: return null
        row.getJSONObject("latest_build").put("deadline", deadline).put("updated_at", Instant.now().toString())
            .put("deadline_change", deadlineChange("user_changed", row))
        return JSONObject().put("message", "Deadline updated to $deadline.").toString()
    }

    // One built-in template is deprecated so the detail page shows the
    // deprecation card with its message.
    private fun Map<String, JSONObject>.deprecated() {
        values.first { it.getString("name") == "docker-go" }
            .put("deprecated", true)
            .put("deprecation_message", "Use **docker-go-v2** instead. Update the workspace's parameters first.")
    }

    // Notice states that need no build action (DECISIONS P26): docs-site is
    // dormant with an autostart schedule a required update blocks, and
    // mobile-app runs with agents that need attention.
    private fun Map<String, JSONObject>.noticeStates() {
        val docs = values.first { it.getString("name") == "docs-site" }
        docs.put("template_require_active_version", true)
            .put("autostart_schedule", "CRON_TZ=UTC 30 9 * * 1-5")
            .put("last_used_at", Instant.now().minusSeconds(60L * 86_400).toString())
            .put("dormant_at", Instant.now().minusSeconds(30L * 86_400).toString())
        val mobile = values.first { it.getString("name") == "mobile-app" }
        val agent = mobile.getJSONObject("latest_build").getJSONArray("resources").getJSONObject(0)
            .getJSONArray("agents").getJSONObject(0)
        mobile.put("health", JSONObject().put("healthy", false)
            .put("failing_agents", JSONArray().put(agent.getString("id"))))
    }

    // Two running workspaces carry schedule fields: one deadline hours away
    // and one already at the 24 hour cap, so the plus button is off.
    private fun Map<String, JSONObject>.schedule() {
        val running = values.filter { it.getJSONObject("latest_build").getString("status") == "running" }
        for ((index, row) in running.withIndex()) {
            val build = row.getJSONObject("latest_build")
            val updated = Instant.parse(build.getString("updated_at"))
            val max = updated.plusSeconds(24L * 3600)
            val deadline = if (index == running.lastIndex) max else updated.plusSeconds(6L * 3600)
            build.put("deadline", deadline.toString()).put("max_deadline", max.toString())
            row.put("ttl_ms", 8L * 3_600_000)
            if (index == 0) build.put("deadline_change", JSONObject().put("reason", "activity")
                .put("changed_at", Instant.now().minusSeconds(12 * 60).toString())
                .put("sources", JSONArray().put(JSONObject().put("type", "chat_heartbeat").put("display_name", "Coder Agents"))))
        }
    }

    // Complete a demo build locally. A delete runs for a few seconds, then the
    // workspace leaves the list. Keep previous records intact so the history and
    // log screens still describe the build that was selected before the action.
    private fun build(id: String, workspace: JSONObject, input: JSONObject): JSONObject {
        val transition = input.getString("transition")
        val status = when (transition) {
            "start" -> "running"
            "stop" -> "stopped"
            "delete" -> "deleting"
            else -> throw HttpFailure(403)
        }
        val start = transition == "start"
        if (start) parameters.start(workspace.getString("name"), input.getString("template_version_id"),
            input.optJSONArray("rich_parameter_values") ?: JSONArray())
        val old = workspace.getJSONObject("latest_build")
        val history = histories.getJSONArray(id).rows()
        val buildId = UUID.randomUUID().toString()
        val stamp = Instant.now().toString()
        val build = JSONObject(old.toString()).put("id", buildId).put("transition", transition)
            .put("status", status).put("created_at", stamp).put("updated_at", stamp)
            .put("build_number", old.getInt("build_number") + 1)
        build.getJSONObject("job").put("id", UUID.randomUUID().toString()).put("status", "succeeded")
            .put("created_at", stamp).put("started_at", stamp).put("completed_at", stamp).remove("error")
        val resource = build.getJSONArray("resources").getJSONObject(0)
        if (start) {
            val version = input.getString("template_version_id")
            build.put("template_version_id", version)
            workspace.put("outdated", version != workspace.getString("template_active_version_id"))
            agents.optJSONArray(id)?.let { resource.put("agents", it) }
            workspace.put("health", JSONObject().put("healthy", true).put("failing_agents", JSONArray()))
            // The server counts the stop time from the start.
            val ttl = workspace.optLong("ttl_ms")
            build.remove("max_deadline")
            build.put("deadline_change", deadlineChange("build", workspace))
            if (ttl > 0) build.put("deadline", Instant.parse(stamp).plusMillis(ttl).toString()) else build.remove("deadline")
        } else {
            resource.optJSONArray("agents")?.takeIf { it.length() > 0 }?.let { agents.put(id, it) }
            resource.put("agents", JSONArray())
        }
        val previous = history.firstOrNull { it.getString("status") == if (transition == "delete") "stopped" else status }
        val logs = previous?.let { buildLogs.optJSONArray(it.getString("id")) } ?: JSONArray()
        buildLogs.put(buildId, logs)
        histories.put(id, JSONArray(listOf(build) + history))
        workspace.put("latest_build", build).put("updated_at", stamp)
        if (transition == "delete") {
            build.getJSONObject("job").put("status", "running").remove("completed_at")
            gone[id] = now().plusSeconds(4)
        }
        return build
    }
}
