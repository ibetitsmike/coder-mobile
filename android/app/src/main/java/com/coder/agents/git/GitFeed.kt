package com.coder.agents.git

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import com.coder.agents.auth.watch
import com.coder.agents.chats.DiffRef
import com.coder.agents.conversation.ConversationRequests
import com.coder.agents.wire.authCheck
import com.coder.agents.wire.optional
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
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
    /** The workspace these repositories belong to. */
    val workspace: String? = null,
    /** From before the agent went away, until the next snapshot replaces them. */
    val previousRoots: Set<String> = emptySet(),
) {
    /** Known while the agent or its socket is away, so their branches and counts may be old (coder/coder#33951). */
    val lastKnownRoots get() = if (received) emptySet() else repositories.keys.ifEmpty { previousRoots }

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
            return copy(repositories = next.toSortedMap(), everDirty = dirty, received = true, previousRoots = emptySet())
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

internal fun ConversationRequests.localFileUrl(root: String? = null, path: String? = null): HttpUrl =
    chat.newBuilder().addPathSegments("diff/local-file").apply {
        if (root != null && path != null) addQueryParameter("repo_root", root).addQueryParameter("path", path)
    }.build()

/** A diff the server cannot fetch until the chat's owner signs in to the Git provider again. */
internal data class GitSignIn(val provider: String, val url: HttpUrl?, val failed: Boolean = false)

internal data class RemoteDiff(val files: List<DiffFile>, val signIn: GitSignIn? = null)

internal fun HttpUrl.remoteDiff(body: String, chatId: String): RemoteDiff {
    val data = JSONObject(body)
    if (data.getString("chat_id") != chatId) throw IOException()
    val auth = data.optJSONObject("external_auth_required")
        ?: return RemoteDiff(parseUnifiedDiff(data.optional("diff").orEmpty()))
    // The server builds this route on its access URL. Never follow another origin or path that a diff supplies.
    val url = newBuilder().encodedPath("/external-auth").addPathSegment(auth.getString("provider_id")).build()
    return RemoteDiff(emptyList(), GitSignIn(auth.getString("display_name"),
        url.takeIf { it.pathSize == 2 && it == auth.optional("authenticate_url")?.toHttpUrlOrNull() }))
}

internal class GitFeed(
    private val session: Session,
    private val requests: ConversationRequests,
    private val sockets: WebSocket.Factory,
) {
    private val visit = Mutex()
    private val state = MutableStateFlow(WorkingTree())
    val panel = MutableStateFlow<GitPanel?>(null)
    val working = state.asStateFlow()
    @Volatile private var socket: WebSocket? = null

    fun refresh() = socket?.send("""{"type":"refresh"}""") == true

    // The answer for one workspace. A failed question is asked again.
    private var readable: Pair<String, Boolean>? = null

    /** Whether the user may read the workspace's files and the server has the route for it (LocalDiffPanel.tsx, DECISIONS P71). */
    suspend fun readsFiles(workspaceId: String): Boolean {
        readable?.let { (id, known) -> if (id == workspaceId) return known }
        val resource = JSONObject().put("resource_type", "workspace").put("resource_id", workspaceId)
        val check = session.account.origin.authCheck(JSONObject().put("canReadFiles",
            JSONObject().put("object", resource).put("action", "ssh")))
        val known = optionalRequest { JSONObject(session.request(check)).optBoolean("canReadFiles") && hasFileRoute() } ?: return false
        readable = workspaceId to known
        return known
    }

    // Without parameters the route answers 400. An older server has no such route.
    private suspend fun hasFileRoute() = try {
        session.get(requests.localFileUrl())
        true
    } catch (failure: HttpFailure) {
        when (failure.status) {
            400 -> true
            404 -> false
            else -> throw failure
        }
    }

    suspend fun workspaceText(root: String, path: String): WorkspaceText {
        val body = session.get(requests.localFileUrl(root, path))
        return withContext(Dispatchers.Default) { WorkspaceText(JSONObject(body).getString("contents")) }
    }

    suspend fun remote(ref: DiffRef): RemoteDiff {
        val body = session.get(requests.diffUrl(ref))
        return withContext(Dispatchers.Default) {
            session.account.origin.remoteDiff(body, requests.chat.pathSegments.last())
        }
    }

    suspend fun watch(workspaceId: String): Nothing = visit.withLock {
        if (workspaceId != state.value.workspace) state.value = WorkingTree(workspace = workspaceId)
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
            state.value = state.value.let {
                WorkingTree(everDirty = it.everDirty, workspace = it.workspace,
                    previousRoots = it.repositories.keys.ifEmpty { it.previousRoots }.toSet())
            }
        }
    }
}
