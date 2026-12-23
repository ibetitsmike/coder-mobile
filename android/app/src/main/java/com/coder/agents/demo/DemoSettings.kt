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
    // One provider per status: the fixture's disabled one, then saved, shared
    // and none. The writes below flip has_user_api_key in place.
    private val keys = JSONArray(fixture("provider-keys")).rows().toMutableList() + listOf(
        JSONObject().put("provider", JSONObject().put("id", "1e6b8385-494f-4bd4-8d2d-c9d32c1b1b1a")
            .put("type", "openai-compat").put("name", "personal").put("display_name", "Personal key")
            .put("icon", "").put("enabled", true).put("deleted", false))
            .put("has_user_api_key", true).put("has_provider_api_key", false).put("byok_enabled", true),
        JSONObject().put("provider", JSONObject().put("id", "d0a7ff1a-6a2f-4a7c-9f62-cbc98e6d3aa2")
            .put("type", "openai-compat").put("name", "shared").put("display_name", "Shared key")
            .put("icon", "").put("enabled", true).put("deleted", false))
            .put("has_user_api_key", false).put("has_provider_api_key", true).put("byok_enabled", true),
        JSONObject().put("provider", JSONObject().put("id", "f4a0b0c6-c8e7-45d8-9d1a-2f6a1b0d8bb3")
            .put("type", "openai-compat").put("name", "empty").put("display_name", "No key")
            .put("icon", "").put("enabled", true).put("deleted", false))
            .put("has_user_api_key", false).put("has_provider_api_key", false).put("byok_enabled", true),
    )
    private val providerKeysPath = "/api/v2/users/me/ai-provider-keys"
    private val models = JSONObject(fixture("chat-models")).getJSONArray("models").rows().associateBy { it.getString("id") }
    // Personal model overrides; the PUT routes below mutate them in place.
    private val personalOverrides = JSONObject(fixture("personal-model-overrides"))
    private val personalOverridesPath = "/api/v2/organizations/$org/members/me/chats/model-overrides"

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
            providerKeysPath -> JSONArray(keys).toString()
            "/api/v2/organizations/$org/chats/models" -> fixture("chat-models")
            "/api/v2/organizations/$org/chats/models/$last" -> models[last]?.toString()
            "/api/v2/organizations/$org/chats/model-overrides" -> fixture("model-overrides")
            "/api/v2/organizations/$org/paginated-members" -> fixture("members")
            "/api/v2/organizations/$org/groups" -> fixture("groups")
            "/api/v2/organizations/$org/settings/workspace-sharing" -> """{"sharing_disabled":true}"""
            personalOverridesPath -> personalOverrides.toString()
            "/api/v2/organizations/$org/mcp-servers", "/api/experimental/organizations/$org/skills" -> "[]"
            "/api/experimental/organizations/$org/members/me/skill-preferences" -> skillPreferences.toString()
            "/api/v2/users/me/preferences" -> preferences.toString()
            "/api/v2/chats/config/user-prompt" -> prompt.toString()
            "/api/v2/notifications/inbox" -> unread().put("notifications", JSONArray(inbox)).toString()
            limits -> JSONObject().put("thresholds", JSONArray(thresholds.values)).toString()
            personal -> JSONArray(skills.values).toString()
            "$personal/$last" -> skills[last]?.toString()
            else -> null
        }
        return when {
            path == "/api/v2/authcheck" -> {
                val checks = body.getJSONObject("checks")
                val response = JSONObject()
                for (key in checks.keys()) {
                    val check = checks.getJSONObject(key)
                    val target = check.getJSONObject("object")
                    // The demo has no workspace sharing (DECISIONS P23).
                    val shares = target.optString("resource_type") == "workspace" && check.optString("action") == "share"
                    response.put(key, !shares && (target.optString("resource_type") == "template" ||
                        target.optString("owner_id") in setOf("me", user)))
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
            path.startsWith("$personalOverridesPath/") && method == "PUT" -> putPersonalOverride(last, body)
            path == personal || path == "$personal/$last" -> editSkill(method, last, body)
            path.startsWith(providerKeysPath) && last != "ai-provider-keys" -> editProviderKey(method, last, body)
            else -> null
        }
    }

    private fun editProviderKey(method: String, providerId: String, body: JSONObject): String {
        val row = keys.firstOrNull { it.getJSONObject("provider").getString("id") == providerId } ?: throw HttpFailure(404)
        if (!row.getBoolean("byok_enabled")) throw HttpFailure(403)
        if (method == "DELETE") {
            row.put("has_user_api_key", false)
            return ""
        }
        val apiKey = body.optString("api_key").trim()
        if (apiKey.isEmpty()) throw HttpFailure(400)
        row.put("has_user_api_key", true)
        return row.toString()
    }

    // putUserChatPersonalModelOverride (coderd/exp_chats.go): the same
    // validations and a 204, so the screen's failures are reachable too.
    private fun putPersonalOverride(context: String, body: JSONObject): String {
        if (context !in setOf("root", "general", "explore")) throw HttpFailure(404)
        val mode = body.optString("mode")
        val modelConfigID = body.optString("model_config_id").trim()
        val reasoningEffort = body.optString("reasoning_effort").trim().ifEmpty { null }
        val model = mode == "model"
        if (!model && modelConfigID.isNotEmpty()) throw HttpFailure(400, "model_config_id must be empty unless mode is model.")
        if (!model && reasoningEffort != null) throw HttpFailure(400, "reasoning_effort requires mode model.")
        if (mode == "deployment_default" && context == "root") {
            throw HttpFailure(400, "deployment_default is not supported for root personal model overrides.")
        }
        if (model) {
            val config = models[modelConfigID] ?: throw HttpFailure(400, "Invalid model_config_id.")
            val efforts = config.optJSONArray("reasoning_efforts")?.strings().orEmpty()
            if (reasoningEffort != null && reasoningEffort !in efforts) {
                throw HttpFailure(400, "reasoning_effort is not available for this model.")
            }
        } else if (mode !in setOf("chat_default", "deployment_default")) {
            throw HttpFailure(400, "Invalid personal model override mode.")
        }
        val row = personalOverrides.optJSONObject(context) ?: JSONObject().put("context", context)
        row.put("mode", mode).put("model_config_id", if (model) modelConfigID else "")
        if (model) row.put("reasoning_effort", reasoningEffort ?: JSONObject.NULL) else row.remove("reasoning_effort")
        personalOverrides.put(context, row.put("is_set", true))
        return ""
    }

    private fun JSONArray.strings() = List(length()) { getString(it) }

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
