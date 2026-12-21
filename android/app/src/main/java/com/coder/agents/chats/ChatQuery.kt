package com.coder.agents.chats

import okhttp3.HttpUrl
import org.json.JSONArray

internal const val pageLimit = 50
private const val searchLimit = 50

internal fun HttpUrl.ownedChats(offset: Int, term: String?): HttpUrl.Builder = resolve("/api/v2/chats")!!.newBuilder()
    .addQueryParameter("limit", pageLimit.toString())
    .addQueryParameter("offset", offset.coerceAtLeast(0).toString())
    .addQueryParameter("q", listOfNotNull("archived:false", term, "source:created_by_me").joinToString(" "))

internal enum class ChatFilter(val term: String?) {
    All(null), Unread("has_unread:true"), OpenPr("pr_status:open"), Working("status:running,interrupting")
}

internal data class ChatQuery(
    val filter: ChatFilter = ChatFilter.All,
    val search: String = "",
    val projectId: String? = null,
) {
    fun hasMore(rawCount: Int): Boolean = search.isBlank() && rawCount >= pageLimit

    fun url(origin: HttpUrl, offset: Int): HttpUrl {
        val builder = if (search.isNotBlank()) {
            // The web uses one space for quote-only input to avoid an invalid empty search token.
            val text = search.replace("\"", "").trim().ifEmpty { " " }
            origin.resolve("/api/v2/chats")!!.newBuilder()
                .addQueryParameter("limit", searchLimit.toString())
                .addQueryParameter("q", listOfNotNull(filter.term, "search:\"$text\"").joinToString(" "))
        } else origin.ownedChats(offset, filter.term)
        projectId?.let { builder.addQueryParameter("project_id", it) }
        return builder.build()
    }
}

internal fun projectsUrl(origin: HttpUrl): HttpUrl = origin.resolve("/api/experimental/chats/projects")!!

internal data class ChatProject(
    val id: String,
    val name: String,
    val organization: String? = null,
    val icon: String? = null,
)

internal fun decodeProjects(body: String): List<ChatProject> {
    val rows = JSONArray(body)
    return List(rows.length()) { index ->
        val project = rows.getJSONObject(index)
        ChatProject(
            project.getString("id"),
            project.getString("name"),
            project.optional("organization_id"),
            icon = (project.opt("icon") as? String)?.takeIf { it.isNotBlank() },
        )
    }
}
