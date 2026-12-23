package com.coder.agents

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.chats.ChatSummary
import com.coder.agents.workspaces.Workspace
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private const val recentChats = 6

internal sealed interface JumpResult {
    val key: String

    data object NewChat : JumpResult {
        override val key = "new"
    }

    data class Chat(val row: ChatSummary) : JumpResult {
        override val key = "chat:${row.id}"
    }

    data class Space(val row: Workspace) : JumpResult {
        override val key = "workspace:${row.id}"
    }
}

/** One kind of row: the ones an empty search shows, and the server's answer to the last search. */
private class JumpRows<T>(private val fetch: suspend (String) -> List<T>, private val id: (T) -> String) {
    private class Found<T>(val query: String, val rows: List<T>?)

    var recent by mutableStateOf(emptyList<T>())
        private set
    private var found by mutableStateOf<Found<T>?>(null)

    fun clear() { found = null }
    fun loading(query: String) = found?.query != query
    fun failed(query: String) = found?.let { it.query == query && it.rows == null } == true

    suspend fun load(query: String) {
        val rows = try {
            fetch(query)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            null
        }
        if (query.isEmpty() && rows != null) recent = rows
        found = Found(query, rows)
    }

    /** Rows here that match, then the ones only the server knows to match, such as by a message's text. */
    fun search(query: String, matches: (T) -> Boolean): List<T> {
        val answer = found?.rows.orEmpty()
        val here = (recent + answer).filter(matches)
        return (if (loading(query)) here else here + answer).distinctBy(id)
    }
}

/** One search across chats and workspaces (iOS JumpSearchView.swift). */
internal class JumpSearch(
    chats: suspend (String) -> List<ChatSummary>,
    workspaces: suspend (String) -> List<Workspace>,
) {
    private val chats = JumpRows({ query ->
        chats(query).let { rows -> if (query.isEmpty()) rows.sortedByDescending { it.updatedAt } else rows }
    }) { it.id }
    private val workspaces = JumpRows(workspaces) { it.id }
    var text by mutableStateOf("")
    val query get() = text.trim()
    val loading get() = chats.loading(query) || workspaces.loading(query)
    val chatsFailed get() = chats.failed(query)
    val workspacesFailed get() = workspaces.failed(query)

    fun reset() {
        text = ""
        chats.clear()
        workspaces.clear()
    }

    suspend fun load(query: String) = coroutineScope {
        if (query.isNotEmpty()) delay(300)
        launch { chats.load(query) }
        launch { workspaces.load(query) }
    }

    /** Matches by name come first. [newChat] is the name of that action. */
    fun results(newChat: String): List<JumpResult> {
        val query = query
        fun String?.matches() = this != null && contains(query, ignoreCase = true)
        if (query.isEmpty()) {
            return listOf(JumpResult.NewChat) + chats.recent.take(recentChats).map(JumpResult::Chat) + workspaces.recent.map(JumpResult::Space)
        }
        val (named, other) = chats.search(query) { it.title.matches() || it.summary.matches() }.partition { it.title.matches() }
        val (spaces, otherSpaces) = workspaces.search(query) { "${it.ownerName}/${it.name} ${it.template}".matches() }
            .partition { it.name.matches() }
        return listOfNotNull(JumpResult.NewChat.takeIf { newChat.startsWith(query, ignoreCase = true) }) +
            named.map(JumpResult::Chat) + spaces.map(JumpResult::Space) +
            other.map(JumpResult::Chat) + otherSpaces.map(JumpResult::Space)
    }
}
