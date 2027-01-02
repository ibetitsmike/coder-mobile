package com.coder.agents.chats

import com.coder.agents.wire.optional
import okhttp3.HttpUrl
import org.json.JSONArray
import org.json.JSONObject

internal const val pageLimit = 50
private const val searchLimit = 50

// A pull or merge request. The server compares the whole address, so what follows the number is left out.
private val pullRequestLink = Regex("""(https?://[^\s"]+?/(?:pull|pull-requests|merge_requests)/\d+)(?:[/?#]\S*)?""", RegexOption.IGNORE_CASE)

internal fun HttpUrl.chats(offset: Int, q: String): HttpUrl.Builder = resolve("/api/v2/chats")!!.newBuilder()
    .addQueryParameter("limit", pageLimit.toString())
    .addQueryParameter("offset", offset.coerceAtLeast(0).toString())
    .addQueryParameter("q", q)

internal fun HttpUrl.ownRootChats(offset: Int, search: String): HttpUrl {
    val terms = buildList {
        add("archived:false")
        add("source:created_by_me")
        if (search.isNotBlank()) {
            val text = search.replace("\"", "").trim().ifEmpty { " " }
            add("search:\"$text\"")
        }
    }
    return chats(offset, terms.joinToString(" ")).build()
}

internal fun HttpUrl.ownedChats(offset: Int, term: String?): HttpUrl.Builder {
    val terms = ChatFilters.default.qTerms
    val q = if (term == null) terms else listOf(terms.first(), term) + terms.drop(1)
    return chats(offset, q.joinToString(" "))
}

// The segmented control over the list (docs/12 D8). Each segment is a preset
// of the same filter state the filter sheet edits.
internal enum class ChatFilter(val term: String?) {
    All(null), Unread("has_unread:true"), OpenPr("pr_status:open"), Working("status:running,interrupting");

    fun apply(filters: ChatFilters): ChatFilters {
        val base = filters.copy(prStatuses = emptyList(), unread = false, statuses = emptyList())
        return when (this) {
            All -> base
            Unread -> base.copy(unread = true)
            OpenPr -> base.copy(prStatuses = listOf(PrStatus.Open))
            Working -> base.copy(statuses = listOf(ChatStatusOption.Running))
        }
    }

    companion object {
        fun presetOf(filters: ChatFilters): ChatFilter? = entries.firstOrNull { it.apply(filters) == filters }
    }
}

internal data class ChatQuery(
    val filters: ChatFilters = ChatFilters.default,
    val search: String = "",
    val projectId: String? = null,
) {
    // Whether the list can miss some of the owner's pins. The server ranks
    // pin_order per owner across all its chats (docs/06 section 5), so any
    // narrowed list, including a project folder's, counts positions wrong.
    // Result filters are the web's rule (ChatsPanel.tsx:233-242).
    val narrowsPins: Boolean
        get() = search.isNotBlank() || projectId != null || filters.prStatuses.isNotEmpty() ||
            filters.unread || filters.statuses.isNotEmpty() || filters.sources != ChatFilters.default.sources
    /** The one list the phone keeps. */
    val saved get() = !narrowsPins && !filters.archived

    private val pullRequest get() = pullRequestLink.matchEntire(search.trim())?.groupValues?.get(1)
    /** The server reads the text of new messages with a delay. */
    val searchesText get() = pullRequest == null && search.any(Char::isLetterOrDigit)

    /** A search has one page. */
    fun cut(rawCount: Int) = search.isNotBlank() && rawCount >= searchLimit

    fun hasMore(rawCount: Int): Boolean = search.isBlank() && rawCount >= pageLimit

    fun url(origin: HttpUrl, offset: Int): HttpUrl {
        val builder = if (search.isNotBlank()) {
            // The web uses one space for quote-only input to avoid an invalid empty search token.
            val text = search.replace("\"", "").trim().ifEmpty { " " }
            // The search of the chat list finds archived chats too, the one of a project only what its page lists.
            val dropped = if (projectId == null) ChatFilters.default.qTerms.toSet() else emptySet()
            val term = pullRequest?.let { "diff_url:\"$it\"" } ?: "search:\"$text\""
            origin.resolve("/api/v2/chats")!!.newBuilder()
                .addQueryParameter("limit", searchLimit.toString())
                .addQueryParameter("q", (filters.qTerms - dropped + term).joinToString(" "))
        } else origin.chats(offset, filters.qTerms.joinToString(" "))
        projectId?.let { builder.addQueryParameter("project_id", it) }
        return builder.build()
    }
}

/** The one chat a person means by [name], or null when none or several fit. */
internal fun List<ChatSummary>.named(name: String): ChatSummary? {
    val exact = filter { it.title.trim().equals(name.trim(), ignoreCase = true) }
    return if (exact.isEmpty()) filter { it.title.contains(name.trim(), ignoreCase = true) }.singleOrNull() else exact.singleOrNull()
}

internal fun projectsUrl(origin: HttpUrl): HttpUrl = origin.resolve("/api/experimental/chats/projects")!!

// Screen 15 and 16 data (docs/06 section 7.2). member, group and sharing
// counts are absent on servers older than the sharing release (the web's
// coder/coder#32025): they decode to 0 and false.
internal data class ChatProject(
    val id: String,
    val name: String,
    val organization: String? = null,
    val icon: String? = null,
    val owner: String? = null,
    val description: String = "",
    val memberCount: Int = 0,
    val groupCount: Int = 0,
    val sharedWithEveryone: Boolean = false,
    val update: Boolean = false,
    val delete: Boolean = false,
    val share: Boolean = false,
) {
    // isOwnerOnly (ProjectCard.tsx): the owner with no other members or groups.
    val ownerOnly: Boolean get() = memberCount == 1 && groupCount == 0
}

internal fun decodeProjects(body: String): List<ChatProject> {
    val rows = JSONArray(body)
    return List(rows.length()) { index -> decodeProject(rows.getJSONObject(index)) }
}

internal fun decodeProject(row: JSONObject): ChatProject {
    val permissions = row.optJSONObject("permissions")
    return ChatProject(
        row.getString("id"),
        row.getString("name"),
        row.optional("organization_id"),
        icon = (row.opt("icon") as? String)?.takeIf { it.isNotBlank() },
        owner = row.optional("owner_id"),
        description = row.optional("description").orEmpty(),
        memberCount = row.optInt("member_count"),
        groupCount = row.optInt("group_count"),
        sharedWithEveryone = row.optBoolean("shared_with_everyone"),
        update = permissions?.optBoolean("update") == true,
        delete = permissions?.optBoolean("delete") == true,
        share = permissions?.optBoolean("share") == true,
    )
}
