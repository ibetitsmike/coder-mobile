package com.coder.agents.demo

import com.coder.agents.auth.HttpFailure
import java.time.Instant
import java.util.UUID
import okhttp3.HttpUrl
import org.json.JSONArray
import org.json.JSONObject

internal class DemoSettings(private val fixture: (String) -> String) {
    private val preferences = JSONObject(fixture("preferences"))
    private val prompt = JSONObject().put("custom_prompt", "")
    private val thresholds = mutableMapOf<String, JSONObject>()
    private val inbox = JSONObject(fixture("inbox")).getJSONArray("notifications").rows()
    private val skills = JSONArray(fixture("skills")).rows().associateBy { it.getString("name") }.toMutableMap()
    private val skillPreferences = JSONObject(fixture("skill-preferences"))
    private val org = JSONArray(fixture("organizations")).getJSONObject(0).getString("id")
    private val orgName = JSONArray(fixture("organizations")).getJSONObject(0).getString("name")
    private val user = JSONObject(fixture("user")).getString("id")
    private val username = JSONObject(fixture("user")).getString("username")
    private val models = JSONObject(fixture("chat-models")).getJSONArray("models").rows().associateBy { it.getString("id") }

    fun handle(method: String, url: HttpUrl, body: JSONObject): String? {
        val path = url.encodedPath
        val last = url.pathSegments.last()
        val limits = "/api/v2/chats/config/user-compaction-thresholds"
        val personal = "/api/experimental/users/me/skills"
        if (method == "GET") return when (path) {
            "/api/v2/users/me" -> fixture("user")
            "/api/v2/organizations" -> fixture("organizations")
            "/api/v2/users/me/ai/spend" -> fixture("ai-spend")
            "/api/v2/users/me/ai/spend/organizations" -> fixture("ai-spend-organizations")
            "/api/v2/organizations/$orgName/members/$username/workspace-quota" -> fixture("workspace-quota")
            "/api/v2/regions" -> fixture("regions")
            "/api/v2/deployment/ssh" -> fixture("deployment-ssh")
            "/api/v2/entitlements" -> fixture("entitlements")
            "/api/v2/experiments" -> fixture("experiments")
            "/api/v2/ai/providers" -> fixture("ai-providers")
            "/api/v2/organizations/$org/chats/models" -> fixture("chat-models")
            "/api/v2/organizations/$org/chats/models/$last" -> models[last]?.toString()
            "/api/v2/organizations/$org/chats/model-overrides" -> fixture("model-overrides")
            "/api/v2/organizations/$org/paginated-members" -> fixture("members")
            "/api/v2/organizations/$org/groups" -> fixture("groups")
            "/api/v2/organizations/$org/members/me/chats/model-overrides" -> fixture("personal-model-overrides")
            "/api/v2/organizations/$org/mcp-servers", "/api/experimental/organizations/$org/skills" -> "[]"
            "/api/experimental/organizations/$org/members/me/skill-preferences" -> skillPreferences.toString()
            "/api/v2/users/me/preferences" -> preferences.toString()
            "/api/v2/chats/config/user-prompt" -> prompt.toString()
            "/api/v2/notifications/inbox" -> unread().put("notifications", JSONArray(inbox)).toString()
            limits -> JSONObject().put("thresholds", JSONArray(thresholds.values)).toString()
            personal -> JSONArray(skills.values).toString()
            "$personal/$last" -> skills[last]?.toString()
            else -> if (path.startsWith("/api/experimental/organizations/$org/chats/projects/") && last == "skills") "[]" else null
        }
        return when {
            path == "/api/v2/authcheck" -> {
                val checks = body.getJSONObject("checks")
                val response = JSONObject()
                for (key in checks.keys()) {
                    val check = checks.getJSONObject(key)
                    val target = check.getJSONObject("object")
                    response.put(key, target.optString("resource_type") == "template" ||
                        target.optString("owner_id") in setOf("me", user))
                }
                response.toString()
            }
            path == "/api/v2/users/me/preferences" -> preferences.update(body)
            path == "/api/v2/chats/config/user-prompt" -> prompt.update(body)
            path == "/api/experimental/organizations/$org/members/me/skill-preferences" -> skillPreferences.update(body)
            path == "$limits/$last" && last in models -> {
                if (method == "DELETE") {
                    thresholds.remove(last)
                    ""
                } else {
                    thresholds[last] = body.put("model_config_id", last)
                    body.toString()
                }
            }
            path == "/api/v2/notifications/inbox/mark-all-as-read" -> {
                inbox.filter { it.isNull("read_at") }.forEach { it.put("read_at", Instant.now().toString()) }
                ""
            }
            path.startsWith("/api/v2/notifications/inbox/") && last == "read-status" -> {
                val id = url.pathSegments.dropLast(1).last()
                val row = inbox.firstOrNull { it.getString("id") == id } ?: throw HttpFailure(404)
                row.put("read_at", if (body.getBoolean("is_read")) Instant.now().toString() else JSONObject.NULL)
                unread().put("notification", row).toString()
            }
            path == personal || path == "$personal/$last" -> editSkill(method, last, body)
            else -> null
        }
    }

    private fun unread() = JSONObject().put("unread_count", inbox.count { it.isNull("read_at") })

    private fun JSONObject.update(fields: JSONObject): String {
        for (key in fields.keys()) put(key, fields.get(key))
        return toString()
    }

    private fun editSkill(method: String, key: String, body: JSONObject): String {
        if (method == "DELETE") {
            skills.remove(key)
            return ""
        }
        val content = body.optString("content")
        fun field(name: String) = content.lineSequence().firstOrNull { it.startsWith("$name:") }
            ?.substringAfter(':')?.trim()?.trim('"', '\'')
        val name = field("name") ?: if (method == "POST") throw HttpFailure(400) else key
        if (name.isBlank()) throw HttpFailure(400)
        if ((method == "POST" || name != key) && name in skills) throw HttpFailure(409)
        val skill = if (method == "POST") JSONObject().put("id", UUID.randomUUID()).put("enabled", true)
            else skills.remove(key) ?: throw HttpFailure(404)
        skill.put("name", name)
        field("description")?.let { skill.put("description", it) }
        skills[name] = skill
        return skill.update(body)
    }
}
