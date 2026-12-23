package com.coder.agents.chats

// The sidebar filter state of the web's "Filter agents" menu
// (site/src/pages/AgentsPage/utils/agentSidebarFilters.ts at the pinned
// commit). The default request sends `archived:false source:created_by_me`.

internal enum class PrStatus(val term: String) {
    Draft("draft"), Open("open"), Merged("merged"), Closed("closed"), None("none")
}

// CHAT_STATUS_FILTER_ORDER (site/src/api/queries/chats.ts:61-67). Interrupting
// is not its own filter: Working matches it too.
internal enum class ChatStatusOption(val status: ChatStatus) {
    RequiresAction(ChatStatus.RequiresAction), Error(ChatStatus.Error), Running(ChatStatus.Running),
    Waiting(ChatStatus.Waiting), Paused(ChatStatus.Paused);

    val term get() = status.wire
}

internal enum class ChatSourceOption(val term: String) {
    CreatedByMe("created_by_me"), SharedWithMe("shared_with_me")
}

internal enum class ChatListGroupBy(val term: String) {
    Date("date"), ChatStatus("chat_status")
}

internal data class ChatFilters(
    val archived: Boolean = false,
    val prStatuses: List<PrStatus> = emptyList(),
    val unread: Boolean = false,
    // An empty list selects every chat status, as the web stores all selected.
    val statuses: List<ChatStatusOption> = emptyList(),
    val sources: List<ChatSourceOption> = listOf(ChatSourceOption.CreatedByMe),
    val groupBy: ChatListGroupBy = ChatListGroupBy.Date,
) {
    // getChatListQueryString (site/src/api/queries/chats.ts:1287-1321): the
    // terms in the web's order, `running` expanded to `running,interrupting`.
    val qTerms: List<String>
        get() = buildList {
            add("archived:$archived")
            if (prStatuses.isNotEmpty()) add("pr_status:${prStatuses.joinToString(",") { it.term }}")
            if (unread) add("has_unread:true")
            if (statuses.isNotEmpty() && statuses.size < ChatStatusOption.entries.size) {
                val expanded = statuses.flatMap { option ->
                    if (option == ChatStatusOption.Running) listOf(option.term, ChatStatus.Interrupting.wire) else listOf(option.term)
                }
                add("status:${expanded.joinToString(",")}")
            }
            if (sources.isNotEmpty()) add("source:${sources.joinToString(",") { it.term }}")
        }

    // The modified filters among PR status, Chat status, Source, Unread and
    // archive status (FilterPopover.tsx:179-197).
    val modifiedCount: Int
        get() = listOf(
            prStatuses.isNotEmpty(),
            statuses.isNotEmpty(),
            sources != default.sources,
            unread,
            archived,
        ).count { it }

    val allStatuses: List<ChatStatusOption>
        get() = statuses.ifEmpty { ChatStatusOption.entries }

    val hasStatusFilter: Boolean
        get() = statuses.isNotEmpty() && statuses.size < ChatStatusOption.entries.size

    fun includesStatus(status: ChatStatus): Boolean {
        if (!hasStatusFilter) return true
        val shown = if (status == ChatStatus.Interrupting) ChatStatus.Running else status
        return statuses.any { it.status == shown }
    }

    fun selectPR(status: PrStatus, selected: Boolean) = copy(
        prStatuses = PrStatus.entries.filter { if (it == status) selected else it in prStatuses })

    // Unchecking the last chat status re-selects all (FilterPopover.tsx:147-161).
    fun selectStatus(status: ChatStatusOption, selected: Boolean): ChatFilters {
        val next = ChatStatusOption.entries.filter { if (it == status) selected else it in allStatuses }
        return copy(statuses = next.takeUnless { it.size == ChatStatusOption.entries.size }.orEmpty())
    }

    // Unchecking the last source resets to the default (FilterPopover.tsx:163-177).
    fun selectSource(source: ChatSourceOption, selected: Boolean) = copy(
        sources = ChatSourceOption.entries.filter { if (it == source) selected else it in sources }
            .ifEmpty { default.sources })

    fun selectUnread(on: Boolean) = copy(unread = on)

    fun selectArchived(active: Boolean) = copy(archived = !active)

    // Reset filters keeps the group-by (FilterPopover.tsx:329-342).
    fun reset() = ChatFilters(groupBy = groupBy)

    companion object {
        val default = ChatFilters()

        fun restore(saved: String): ChatFilters {
            var filters = default
            for (part in saved.split(';')) {
                val key = part.substringBefore('=', "")
                val value = part.substringAfter('=', "")
                filters = when (key) {
                    "archived" -> filters.copy(archived = value == "true")
                    "unread" -> filters.copy(unread = value == "true")
                    "pr" -> filters.copy(prStatuses = PrStatus.entries.filter { it.term in value.split(',') })
                    "status" -> filters.copy(statuses = ChatStatusOption.entries.filter { it.term in value.split(',') })
                    "source" -> filters.copy(
                        sources = ChatSourceOption.entries.filter { it.term in value.split(',') }.ifEmpty { default.sources })
                    "group" -> filters.copy(groupBy = ChatListGroupBy.entries.firstOrNull { it.term == value } ?: ChatListGroupBy.Date)
                    else -> filters
                }
            }
            return filters
        }
    }
}

internal fun ChatFilters.saved(): String = listOfNotNull(
    "archived=$archived",
    "unread=$unread",
    prStatuses.takeIf { it.isNotEmpty() }?.let { "pr=${it.joinToString(",") { option -> option.term }}" },
    statuses.takeIf { it.isNotEmpty() }?.let { "status=${it.joinToString(",") { option -> option.term }}" },
    "source=${sources.joinToString(",") { option -> option.term }}",
    "group=${groupBy.term}",
).joinToString(";")
