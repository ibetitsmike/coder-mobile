package com.coder.agents

import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import com.coder.agents.workspaces.Region
import com.coder.agents.workspaces.WorkspaceProxies
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.delay
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.json.JSONArray
import org.json.JSONObject

internal val sampleRegion = Region("e1", "primary", "Primary", "/emojis/1f3e1.png", healthy = true,
    "https://coder.example.com", "*.coder.example.com")

private val regions = listOf(
    sampleRegion,
    sampleRegion.copy(id = "e2", name = "sydney", label = "Sydney", icon = "/emojis/1f1e6-1f1fa.png"),
    sampleRegion.copy(id = "e3", name = "sao-paulo", label = "S\u00e3o Paulo", icon = "/emojis/1f1e7-1f1f7.png"),
    sampleRegion.copy(id = "e4", name = "frankfurt", label = "Frankfurt", icon = "/emojis/1f1e9-1f1ea.png", healthy = false),
    sampleRegion.copy(id = "e5", name = "tokyo", label = "Tokyo", icon = null),
)

private val latencies = mapOf("primary" to 210.0, "sydney" to 38.0, "sao-paulo" to 410.0)

// The iOS harness's regions. With `refreshing` the first check never ends.
internal fun sampleProxies(refreshing: Boolean): WorkspaceProxies {
    val body = JSONObject().put("regions", JSONArray(regions.map {
        JSONObject().put("id", it.id).put("name", it.name).put("display_name", it.label).put("icon_url", it.icon.orEmpty())
            .put("healthy", it.healthy).put("path_app_url", it.pathAppUrl).put("wildcard_hostname", it.wildcard)
    })).toString()
    val client = OkHttpClient.Builder().addInterceptor { chain ->
        Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(200).message("OK")
            .body(body.toResponseBody("application/json".toMediaType())).build()
    }.build()
    val origin = "https://coder.example.com/".toHttpUrl()
    val session = Session(Account(origin, "client", origin, origin, "sample", "demo", Tokens("sample", "sample")), OAuth(client)) {}
    return WorkspaceProxies(session) { region ->
        if (refreshing) awaitCancellation()
        delay(150)
        latencies[region.name]
    }
}
