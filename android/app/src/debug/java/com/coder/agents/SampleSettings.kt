package com.coder.agents

import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import com.coder.agents.conversation.UsageFeed
import java.io.IOException
import java.time.Instant
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject

internal fun sampleUsage(spend: Long, organizations: Boolean, rings: Int = 2): UsageFeed {
    val period = """"period_start":"${Instant.now().minusSeconds(10L * 86400)}","period_end":"${Instant.now().plusSeconds(20L * 86400)}""""
    fun amount(spend: Long) = """"effective_budget":{"spend_limit_micros":50000000,"limit_source":"group"},"current_spend_micros":$spend"""
    fun organization(name: String, spend: Long) =
        """{"organization":{"id":"$name","name":"$name","display_name":"$name"},${amount(spend)}}"""
    val rows = listOfNotNull(organization("Coder", spend), organization("Platform team", 52_100_000).takeIf { organizations })
    val client = OkHttpClient.Builder().addInterceptor { chain ->
        val path = chain.request().url.encodedPath
        val data = when {
            path.endsWith("/entitlements") -> """{"has_license":${rings > 0},"features":{"aibridge":{"entitlement":"entitled","enabled":true}}}"""
            path.endsWith("/ai/spend") -> "{$period,${amount(spend)}}"
            path.endsWith("/ai/spend/organizations") -> """{$period,"organization_id":"Coder","organizations":[${rows.joinToString()}]}"""
            path.endsWith("/workspace-quota") -> if (rings >= 2) """{"credits_consumed":24,"budget":120}""" else """{"credits_consumed":0,"budget":120}"""
            path.endsWith("/organizations") -> """[{"id":"Coder","name":"Coder","is_default":true}]"""
            else -> """{"count":3}"""
        }
        Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(200).message("OK")
            .body(data.toResponseBody("application/json".toMediaType())).build()
    }.build()
    val origin = "https://coder.example.com/".toHttpUrl()
    return UsageFeed(Session(Account(origin, "client", origin, origin, "sample", "demo", Tokens("sample", "sample")), OAuth(client)) {})
}

internal fun sampleSecretsRows(empty: Boolean = false): String {
    if (empty) return "[]"
    fun provider(id: String, name: String, display: String) = JSONObject()
        .put("id", id).put("type", "openai-compat").put("name", name).put("display_name", display)
        .put("icon", "").put("enabled", true).put("deleted", false)
    fun row(provider: JSONObject, user: Boolean, shared: Boolean, byok: Boolean) =
        JSONObject().put("provider", provider).put("has_user_api_key", user)
            .put("has_provider_api_key", shared).put("byok_enabled", byok)
    val rows = JSONArray()
        .put(row(provider("78339770-90c6-58a2-b446-89d338182bd7", "demo", "Demo models"), false, true, false))
        .put(row(provider("1e6b8385-494f-4bd4-8d2d-c9d32c1b1b1a", "personal", "Personal key"), true, false, true))
        .put(row(provider("d0a7ff1a-6a2f-4a7c-9f62-cbc98e6d3aa2", "shared", "Shared key"), false, true, true))
        .put(row(provider("f4a0b0c6-c8e7-45d8-9d1a-2f6a1b0d8bb3", "empty", "No key"), false, false, true))
    return rows.toString()
}

private val secretsModels = """{"providers":[
    {"id":"78339770-90c6-58a2-b446-89d338182bd7","type":"openai-compat","display_name":"Demo models","enabled":true,"available":true},
    {"id":"1e6b8385-494f-4bd4-8d2d-c9d32c1b1b1a","type":"openai-compat","display_name":"Personal key","enabled":true,"available":true}],
    "models":[
    {"id":"m1","organization_id":"org","ai_provider_id":"78339770-90c6-58a2-b446-89d338182bd7","model":"demo-fast","display_name":"Demo Fast","enabled":true},
    {"id":"m2","organization_id":"org","ai_provider_id":"78339770-90c6-58a2-b446-89d338182bd7","model":"demo-deep","display_name":"Demo Deep","enabled":true},
    {"id":"m3","organization_id":"org","ai_provider_id":"1e6b8385-494f-4bd4-8d2d-c9d32c1b1b1a","model":"sonnet","display_name":"Sonnet","enabled":true}]}"""

private fun secretsResponse(request: Request, body: String) = Response.Builder().request(request)
    .protocol(Protocol.HTTP_1_1).code(if (body.isEmpty()) 204 else 200).message("OK")
    .body(body.toResponseBody()).build()

// The secrets harness serves one organization's provider keys and models so
// the page, its writes and the empty state render offline.
internal fun sampleSecretsSession(empty: Boolean): Session {
    val keys = sampleSecretsRows(empty)
    val rows = List(JSONArray(keys).length()) { JSONArray(keys).getJSONObject(it) }.toMutableList()
    val origin = "https://coder.example.com/".toHttpUrl()
    val client = OkHttpClient.Builder().addInterceptor { chain ->
        val request = chain.request()
        val path = request.url.encodedPath
        val result = when {
            path == "/api/v2/users/me/ai-provider-keys" -> JSONArray(rows).toString()
            path.startsWith("/api/v2/users/me/ai-provider-keys/") -> {
                val row = rows.first { it.getJSONObject("provider").getString("id") == path.substringAfterLast('/') }
                val apiKey = request.body?.let { body ->
                    val buffer = Buffer()
                    body.writeTo(buffer)
                    JSONObject(buffer.readUtf8()).optString("api_key").trim()
                }.orEmpty()
                if (apiKey.isEmpty()) {
                    row.put("has_user_api_key", request.method == "DELETE" && row.optBoolean("has_user_api_key"))
                    ""
                } else {
                    row.put("has_user_api_key", true)
                    row.toString()
                }
            }
            path == "/api/v2/users/me" -> """{"id":"sample","username":"sample","organization_ids":["org"]}"""
            path == "/api/v2/organizations" -> """[{"id":"org","name":"Sample org","is_default":true}]"""
            path == "/api/v2/organizations/org/chats/models" -> secretsModels
            else -> throw IOException()
        }
        secretsResponse(request, result)
    }.build()
    val account = Account(origin, "client", origin, origin, "sample", "demo", Tokens("sample", "sample"))
    return Session(account, OAuth(client)) {}
}
