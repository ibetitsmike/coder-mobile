package com.coder.agents.git

import com.coder.agents.auth.Session
import com.coder.agents.auth.watch
import com.coder.agents.chats.DiffRef
import com.coder.agents.chats.optional
import com.coder.agents.conversation.ConversationRequests
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.WebSocket
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal data class LocalRepository(val root: String, val branch: String, val origin: String?, val diff: String) {
    val files = parseUnifiedDiff(diff)
    val name get() = root.trimEnd('/').substringAfterLast('/').ifEmpty { root }
}

internal data class WorkingTree(
    val repositories: Map<String, LocalRepository> = emptyMap(),
    val everDirty: Set<String> = emptySet(),
    val received: Boolean = false,
    val connected: Boolean = false,
) {
    fun changed(text: String): WorkingTree {
        try {
            val event = JSONObject(text)
            if (event.optional("type") != "changes") return this
            val rows = if (event.isNull("repositories")) JSONArray() else event.getJSONArray("repositories")
            val next = if (received) repositories.toMutableMap() else mutableMapOf()
            val dirty = everDirty.toMutableSet()
            for (i in 0 until rows.length()) {
                val repo = rows.getJSONObject(i)
                val root = repo.getString("repo_root").takeIf { it.isNotBlank() } ?: return this
                if (repo.optBoolean("removed")) {
                    next.remove(root)
                    dirty.remove(root)
                } else {
                    val diff = repo.optional("unified_diff").orEmpty()
                    if (diff.isNotEmpty()) dirty.add(root)
                    if (root in dirty) next[root] = LocalRepository(root, repo.optional("branch")?.trim().orEmpty(),
                        repo.optional("remote_origin"), diff)
                }
            }
            return copy(repositories = next.toSortedMap(), everDirty = dirty, received = true)
        } catch (_: JSONException) {
            return this
        }
    }
}

internal fun ConversationRequests.diffUrl(ref: DiffRef): HttpUrl {
    val builder = chat.newBuilder().addPathSegment("diff")
    if (ref.origin.isNotEmpty() || ref.branch.isNotEmpty()) {
        builder.addQueryParameter("origin", ref.origin).addQueryParameter("branch", ref.branch)
    }
    return builder.build()
}

internal class GitFeed(
    private val session: Session,
    private val requests: ConversationRequests,
    private val sockets: WebSocket.Factory,
) {
    private val visit = Mutex()
    private var workspace: String? = null
    private val state = MutableStateFlow(WorkingTree())
    val panel = MutableStateFlow<GitPanel?>(null)
    val working = state.asStateFlow()
    @Volatile private var socket: WebSocket? = null

    fun refresh() = socket?.send("""{"type":"refresh"}""") == true

    suspend fun remote(ref: DiffRef): String {
        val body = session.get(requests.diffUrl(ref))
        return withContext(Dispatchers.Default) {
            val data = JSONObject(body)
            if (data.getString("chat_id") != requests.chat.pathSegments.last()) throw IOException()
            data.optional("diff").orEmpty()
        }
    }

    suspend fun watch(workspaceId: String): Nothing = visit.withLock {
        if (workspaceId != workspace) {
            workspace = workspaceId
            state.value = WorkingTree()
        }
        val url = requests.chat.newBuilder().addPathSegments("stream/git").build()
        try {
            session.watch({ url }, sockets, onOpen = {
                socket = it
                state.value = state.value.copy(connected = true, received = false)
            }, onDisconnect = {
                socket = null
                state.value = state.value.copy(connected = false, received = false)
            }, maxBackoff = 30_000L) { text ->
                state.value = withContext(Dispatchers.Default) { state.value.changed(text) }
            }
        } finally {
            socket = null
            state.value = WorkingTree(everDirty = state.value.everDirty)
        }
    }
}
