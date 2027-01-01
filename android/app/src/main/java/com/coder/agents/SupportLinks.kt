package com.coder.agents

import com.coder.agents.wire.optional
import com.coder.agents.wire.webLink
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject

private val coderDocs = "https://coder.com/docs".toHttpUrl()

/** A link of the deployment's own help. [name] is null for Coder's docs, which stand in where it has none. */
internal data class SupportLink(val name: String?, val url: HttpUrl) {
    companion object {
        val fallback = listOf(SupportLink(null, coderDocs))
    }
}

internal fun HttpUrl.appearance(): HttpUrl = resolve("/api/v2/appearance")!!

// The first link of each name, as in the web's menu (Navbar.tsx). An administrator writes them, so only web addresses stay.
internal fun decodeSupportLinks(body: String): List<SupportLink> {
    val rows = JSONObject(body).optJSONArray("support_links") ?: return SupportLink.fallback
    return List(rows.length()) { rows.optJSONObject(it) }.mapNotNull { row ->
        val name = row?.optional("name")?.trim()?.ifEmpty { null } ?: return@mapNotNull null
        row.optional("target")?.webLink()?.let { SupportLink(name, it) }
    }.distinctBy { it.name }.ifEmpty { SupportLink.fallback }
}
