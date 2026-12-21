package com.coder.agents.chats

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.SessionExpired
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.channels.Channel

private typealias ChatPatch = (List<ChatSummary>) -> List<ChatSummary>

internal class ChatFeed(val query: ChatQuery, private val fetch: suspend (Int) -> ChatPage) {
    var rows by mutableStateOf<List<ChatSummary>?>(null)
        private set
    var nextOffset by mutableStateOf<Int?>(null)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    val failed get() = failure != null
    var refreshing by mutableStateOf(false)
        private set

    private val requests = Channel<Unit>(Channel.CONFLATED)
    private var activeChat: String? = null
    private var reload = false
    private var pageCount = 0
    private var inFlight: MutableList<ChatPatch>? = null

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

    suspend fun run() {
        refresh()
        for (request in requests) {
            val append = !reload
            reload = false
            load(append)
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
            pageCount = pages
            nextOffset = if (more) offset else null
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            throw e
        } catch (e: Exception) {
            failure = e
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
        apply { patch(it, event, active) }
        val invalidate = when (event.kind) {
            "created", "deleted", "project_change", "status_change" -> event.parentId == null || query.search.isNotBlank()
            "title_change", "action_required" -> query.search.isNotBlank()
            "diff_status_change" -> query.filter == ChatFilter.OpenPr || query.search.isNotBlank()
            else -> false
        }
        if (invalidate) refresh()
    }

    private fun patch(data: List<ChatSummary>, event: ChatWatch, active: String?): List<ChatSummary> {
        val updated = event.applyTo(data, allowInsert = query.search.isBlank() && query.matches(event.chat), activeChat = active)
        if (query.search.isNotBlank() && event.parentId != null) {
            val flat = event.copy(chat = event.chat.copy(parentId = null))
            return flat.applyTo(updated, allowInsert = false, activeChat = active)
        }
        return if (event.parentId == null) updated.filter { it.id != event.chat.id || query.matches(it) } else updated
    }
}

internal fun ChatQuery.matches(row: ChatSummary): Boolean = (projectId == null || row.projectId == projectId) && when (filter) {
    ChatFilter.All -> true
    ChatFilter.Unread -> row.unread
    ChatFilter.OpenPr -> row.openPr
    ChatFilter.Working -> row.status == "running" || row.status == "interrupting"
}

internal fun List<ChatSummary>.chat(id: String): ChatSummary? =
    find { it.id == id } ?: firstNotNullOfOrNull { root -> root.children.find { it.id == id } }

internal fun ChatQuery.preview(rows: List<ChatSummary>, id: String, edit: ChatEdit): List<ChatSummary> {
    if (edit is ChatEdit.Rename) return rows
    fun change(row: ChatSummary): ChatSummary = when (edit) {
        is ChatEdit.Pin -> row.copy(pinOrder = if (edit.pinned) 1 + (rows.maxOfOrNull { it.pinOrder ?: 0 } ?: 0) else 0)
        is ChatEdit.Read -> row.copy(unread = !edit.read)
        is ChatEdit.Move -> row.copy(projectId = edit.projectId, children = row.children.map { it.copy(projectId = edit.projectId) })
        is ChatEdit.Archive -> row.copy(archived = edit.archived, pinOrder = 0)
        is ChatEdit.Rename -> row
    }
    return rows.mapNotNull { row ->
        when {
            row.id == id -> change(row).takeIf { (search.isNotBlank() || !it.archived) && matches(it) }
            row.children.any { it.id == id } -> row.copy(children = row.children.map { if (it.id == id) change(it) else it })
            else -> row
        }
    }
}
