package com.coder.agents.chats

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.deploymentUnreachable
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull

private const val watchWait = 2_000L
private const val seekPages = 5

private typealias ChatPatch = (List<ChatSummary>) -> List<ChatSummary>

internal class ChatFeed(
    val query: ChatQuery,
    private val saved: suspend () -> SavedChatList? = { null },
    private val fetch: suspend (Int) -> ChatPage,
) {
    var rows by mutableStateOf<List<ChatSummary>?>(null)
        private set
    var nextOffset by mutableStateOf<Int?>(null)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    /** The chats that can open without a connection. Null once the server has answered. */
    var kept by mutableStateOf<Set<String>?>(null)
        private set
    /** The rows came from the phone and the server has not answered yet. */
    var stale by mutableStateOf(false)
        private set
    /** When the server last confirmed the rows. */
    var confirmedAt by mutableStateOf<Instant?>(null)
        private set
    val failed get() = failure != null
    /** The server has no more rows after these. */
    val complete get() = rows != null && nextOffset == null && !failed && !stale
    var refreshing by mutableStateOf(false)
        private set

    private val requests = Channel<Unit>(Channel.CONFLATED)
    private var activeChat: String? = null
    private var reload = false
    private var pageCount = 0
    private var inFlight: MutableList<ChatPatch>? = null
    private val sought = MutableStateFlow<String?>(null)
    private var seekLeft = 0
    /** The last search ended with a failed request, so the chat can still be there. */
    var seekFailed = false
        private set

    fun viewing(id: String?) {
        activeChat = id
        if (id != null) apply { read(it, id) }
    }

    private fun read(data: List<ChatSummary>, id: String?): List<ChatSummary> =
        if (id != null && data.chat(id)?.unread == true) query.preview(data, id, ChatEdit.Read(true)) else data

    fun refresh() {
        reload = true
        requests.trySend(Unit)
    }

    fun more() {
        if (nextOffset != null && inFlight == null && !failed) requests.trySend(Unit)
    }

    /** Loads further pages, at most [seekPages], until the chat is there. False when it is not, or after a failure. */
    suspend fun seek(id: String): Boolean {
        if (rows?.chat(id) != null) return true
        seekLeft = seekPages
        sought.value = id
        // A load that runs goes on with it. Without more pages the chat can only be a new one.
        if (inFlight == null) if (nextOffset == null) refresh() else requests.trySend(Unit)
        try {
            sought.first { it != id }
        } finally {
            sought.compareAndSet(id, null)
        }
        return rows?.chat(id) != null
    }

    private fun seeking(): Boolean {
        val id = sought.value ?: return false
        return seekLeft > 0 && nextOffset != null && !failed && rows?.chat(id) == null
    }

    private suspend fun showSaved() {
        val list = saved() ?: return
        // Older chats with a copy are not among the loaded pages.
        val current = rows
        if (current == null) stale = true
        rows = current?.let { it + list.rows.filter { row -> it.chat(row.id) == null } } ?: list.rows
        if (current == null) confirmedAt = list.confirmedAt
        kept = list.kept
    }

    suspend fun run() {
        if (rows == null) showSaved()
        // The watch asks for a load when it opens, because it missed what changed before. With rows
        // to show, that load is enough. Without a watch the list still loads.
        if (rows != null && !stale) withTimeoutOrNull(watchWait) { requests.receive() }
        refresh()
        for (request in requests) {
            val append = !reload
            reload = false
            if (!append || !seeking()) load(append)
            while (seeking()) {
                seekLeft--
                load(append = true)
            }
            // A load that follows at once clears the failure.
            if (sought.value != null) seekFailed = failed
            sought.value = null
        }
    }

    private suspend fun load(append: Boolean) {
        var offset = if (append) nextOffset ?: return else 0
        var pages = if (append) pageCount else 0
        val loaded = if (append) rows.orEmpty().toMutableList() else mutableListOf()
        val edits = mutableListOf<ChatPatch>()
        inFlight = edits
        refreshing = rows != null && !append
        failure = null
        try {
            var more: Boolean
            do {
                val page = fetch(offset)
                loaded.addAll(page.rows)
                pages++
                offset += page.rawCount
                more = query.hasMore(page.rawCount)
            } while (more && pages < pageCount)
            // A watch frame can arrive after the server took its snapshot but before the response.
            val updated = edits.fold(loaded.distinctBy { it.id }) { data, edit -> edit(data) }
            rows = read(updated, activeChat)
            kept = null
            stale = false
            confirmedAt = Instant.now()
            pageCount = pages
            nextOffset = if (more) offset else null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = e
            if (e.deploymentUnreachable) showSaved()
        } finally {
            inFlight = null
            refreshing = false
        }
    }

    private fun apply(patch: ChatPatch) {
        inFlight?.add(patch)
        rows = rows?.let(patch)
    }

    fun committed(id: String, edit: ChatEdit) {
        if (edit !is ChatEdit.Rename) apply { query.preview(it, id, edit) }
        refresh()
    }

    fun update(event: ChatWatch) {
        val active = activeChat
        // Several projects can be open at once, and a chat of another one is no reason to load this one again.
        val elsewhere = query.projectId != null && event.parentId == null && event.chat.projectId != query.projectId && rows?.chat(event.chat.id) == null
        apply { patch(it, event, active) }
        val invalidate = when (event.kind) {
            "created", "deleted", "project_change", "status_change" -> event.parentId == null || query.search.isNotBlank()
            "title_change", "action_required" -> query.search.isNotBlank()
            "diff_status_change" -> query.filters.prStatuses.isNotEmpty() || query.search.isNotBlank()
            else -> false
        }
        if (invalidate && !elsewhere) refresh()
    }

    private fun patch(data: List<ChatSummary>, event: ChatWatch, active: String?): List<ChatSummary> {
        if (event.kind == "fork_change") return event.applyTo(data)
        val updated = event.applyTo(data, allowInsert = query.search.isBlank() && query.accepts(event.chat), activeChat = active)
        if (query.search.isNotBlank() && event.parentId != null) {
            val flat = event.copy(chat = event.chat.copy(parentId = null))
            return flat.applyTo(updated, allowInsert = false, activeChat = active)
        }
        // A merged row stays in place even when it stops matching: the list
        // refetch that follows the event reloads every loaded page, the same
        // rule the web and iOS use. Search results still drop the row until
        // their own refetch lands.
        val drop = query.search.isNotBlank() && event.parentId == null
        return if (drop) updated.filter { it.id != event.chat.id || query.matches(it) } else updated
    }
}

// Which newly created root chats a list accepts: the archive and chat status
// filters of the query key, like the web's prepend
// (site/src/api/queries/chats.ts:210-253), plus the client-side read filter
// and the project scope Android sends as project_id.
internal fun ChatQuery.accepts(row: ChatSummary): Boolean = (projectId == null || row.projectId == projectId) &&
    row.archived == filters.archived && (!filters.unread || row.unread) && filters.includesStatus(row.status)

// The preset term a search keeps client-side; a sheet state with no matching
// preset adds no filter pill to the search query.
internal fun ChatQuery.matches(row: ChatSummary): Boolean = (projectId == null || row.projectId == projectId) &&
    when (ChatFilter.presetOf(filters)) {
        ChatFilter.Unread -> row.unread
        ChatFilter.OpenPr -> row.openPr
        ChatFilter.Working -> row.status.working
        else -> true
    }

// Which edited rows a list keeps before its refetch. Like the web's select
// (site/src/api/queries/chats.ts:1326-1366), only the read filter applies,
// whatever it is combined with; chat and PR status wait for the server.
private fun ChatQuery.keeps(row: ChatSummary): Boolean = (projectId == null || row.projectId == projectId) &&
    row.archived == filters.archived && (!filters.unread || row.unread)

// reorderPinnedChat's onMutate (site/src/api/queries/chats.ts:2255-2288):
// the moved pin takes the 1-based position and the other pins renumber
// around it. Unknown or unpinned chats leave the rows alone.
internal fun reorderPins(rows: List<ChatSummary>, id: String, position: Int): List<ChatSummary> {
    val pins = rows.filter { (it.pinOrder ?: 0) > 0 }.sortedBy { it.pinOrder }.toMutableList()
    val index = pins.indexOfFirst { it.id == id }
    if (index < 0) return rows
    val moved = pins.removeAt(index)
    pins.add(minOf(maxOf(position - 1, 0), pins.size), moved)
    val orders = pins.withIndex().associate { (order, pin) -> pin.id to order + 1 }
    return rows.map { row -> orders[row.id]?.let { row.copy(pinOrder = it) } ?: row }
}

internal fun List<ChatSummary>.chat(id: String): ChatSummary? =
    find { it.id == id } ?: firstNotNullOfOrNull { root -> root.children.find { it.id == id } }

internal fun ChatQuery.preview(rows: List<ChatSummary>, id: String, edit: ChatEdit): List<ChatSummary> {
    if (edit is ChatEdit.Rename) return rows
    if (edit is ChatEdit.Reorder) return reorderPins(rows, id, edit.position)
    fun change(row: ChatSummary): ChatSummary = when (edit) {
        is ChatEdit.Pin -> row.copy(pinOrder = if (edit.pinned) 1 + (rows.maxOfOrNull { it.pinOrder ?: 0 } ?: 0) else 0)
        is ChatEdit.Reorder -> row
        is ChatEdit.Read -> row.copy(unread = !edit.read)
        is ChatEdit.Move -> row.copy(projectId = edit.projectId, children = row.children.map { it.copy(projectId = edit.projectId) })
        is ChatEdit.Archive -> row.copy(archived = edit.archived, pinOrder = 0)
        is ChatEdit.ArchiveAndDelete -> row.copy(archived = true, pinOrder = 0)
        is ChatEdit.Rename -> row
    }
    return rows.mapNotNull { row ->
        when {
            row.id == id -> change(row).takeIf { search.isNotBlank() || keeps(it) }
            row.children.any { it.id == id } -> row.copy(children = row.children.map { if (it.id == id) change(it) else it })
            else -> row
        }
    }
}
