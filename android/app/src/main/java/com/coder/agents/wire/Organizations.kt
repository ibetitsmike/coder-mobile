package com.coder.agents.wire

import okhttp3.HttpUrl
import org.json.JSONArray

internal data class Organization(val id: String, val name: String, val default: Boolean, val slug: String = name,
    val icon: String? = null)

internal fun decodeOrganizations(body: String): List<Organization> {
    val rows = JSONArray(body)
    return List(rows.length()) { index ->
        val row = rows.getJSONObject(index)
        Organization(row.getString("id"), row.optional("display_name")?.takeIf { it.isNotBlank() } ?: row.getString("name"),
            row.optBoolean("is_default"), row.getString("name"),
            row.optional("icon")?.takeIf { it.isNotBlank() })
    }.filter { validResourceId(it.id) }
}

internal fun HttpUrl.organization(id: String): HttpUrl.Builder {
    require(validResourceId(id))
    return resolve("/api/v2/organizations")!!.newBuilder().addPathSegment(id)
}
