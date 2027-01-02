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

// Without links of its own, the deployment's docs. The first link of each name, as in the web's menu (Navbar.tsx). An administrator writes them, so only web addresses stay.
internal fun decodeSupportLinks(body: String): List<SupportLink> {
    val appearance = JSONObject(body)
    val rows = appearance.optJSONArray("support_links")
    return List(rows?.length() ?: 0) { rows?.optJSONObject(it) }.mapNotNull { row ->
        val name = row?.optional("name")?.trim()?.ifEmpty { null } ?: return@mapNotNull null
        row.optional("target")?.webLink()?.let { SupportLink(name, it) }
    }.distinctBy { it.name }.ifEmpty {
        appearance.optional("docs_url")?.webLink()?.let { listOf(SupportLink(null, it)) } ?: SupportLink.fallback
    }
}
