package com.coder.agents.conversation

import com.coder.agents.answer
import com.coder.agents.auth.SavedCopies
import com.coder.agents.testAccount
import com.coder.agents.testSession
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.channels.Channel
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import org.json.JSONObject

/** Answers what one chat's feed asks, and hands its sockets to the test. */
abstract class ConversationServer {
    /** The chat record, unless a test loads its own. */
    protected abstract val chat: String
    internal open val copies: SavedCopies? get() = null
    protected val workspaces = Channel<Socket>(Channel.UNLIMITED)
    protected val opened = Channel<Socket>(Channel.UNLIMITED)
    @Volatile protected var offline = false

    protected class Socket(private val request: Request, val listener: WebSocketListener) : WebSocket {
        val cancelled = CompletableDeferred<Unit>()
        override fun request() = request
        override fun cancel() { cancelled.complete(Unit) }
        override fun queueSize() = 0L
        val sent = mutableListOf<String>()
        override fun send(text: String) = sent.add(text)
        override fun send(bytes: ByteString) = error("read only")
        override fun close(code: Int, reason: String?) = true
    }

    internal fun feed(
        record: String = chat,
        loadRecord: () -> Pair<Int, String> = { 200 to record },
        write: (Request) -> Pair<Int, String> = { 405 to "" },
        mcp: () -> Pair<Int, String> = { 200 to "[]" },
        noModels: Boolean = false,
        preferences: () -> String = { """{"thinking_display_mode":"always_expanded","agent_chat_send_shortcut":"modifier_enter"}""" },
        prompts: () -> Pair<Int, String> = { 404 to "" },
        drafts: MutableMap<String, Composer> = mutableMapOf(),
        savedDrafts: ChatDraftStore? = null,
        copyStore: SavedCopies? = copies,
        onCopied: suspend (JSONObject) -> Unit = {},
        streamStatus: (Request) -> Int? = { null },
        onOfflineRequest: (Request) -> Unit = {},
        history: (HttpUrl) -> Pair<Int, String>,
    ): ConversationFeed {
        val session = testSession(testAccount(access = "auth")) { request ->
            if (offline) {
                val failure = IOException()
                onOfflineRequest(request)
                throw failure
            }
            val (code, value) = if (request.url.encodedPath == "/api/v2/authcheck") 200 to """{"editDeploymentConfig":false}"""
            else if (request.method != "GET") write(request) else when (request.url.encodedPath) {
                "/api/v2/users/me/preferences" -> 200 to preferences()
                "/api/v2/workspaces/work" -> 200 to """{"id":"work","name":"example"}"""
                "/api/v2/chats/c" -> loadRecord()
                "/api/v2/chats/c/prompts" -> prompts()
                "/api/v2/chats/config/user-compaction-thresholds" -> 200 to """{"thresholds":[{"model_config_id":"m","threshold_percent":75}]}"""
                "/api/v2/organizations/o/chats/model-overrides" -> 503 to ""
                "/api/v2/organizations/o/chats/models" -> if (noModels) 200 to """{"models":[],"providers":[]}""" else 200 to
                    """{"providers":[{"id":"p","type":"demo","available":true}],
                    "models":[{"id":"m","ai_provider_id":"p","model":"demo","enabled":true,"organization_id":"o"}]}"""
                "/api/v2/organizations/o/mcp-servers" -> mcp()
                else -> history(request.url)
            }
            answer(request, code, value)
        }
        return ConversationFeed(session, "c", object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                val socket = Socket(request, listener)
                if (offline) return socket.also { listener.onFailure(it, IOException(), null) }
                val rejected = if (request.url.encodedPath == "/api/v2/chats/c/stream") streamStatus(request) else null
                if (rejected != null) {
                    listener.onFailure(socket, IOException(), answer(request, rejected, ""))
                    return socket
                }
                listener.onOpen(socket, answer(request, 101, ""))
                if (request.url.encodedPath == "/api/v2/workspaces/work/watch-ws") workspaces.trySend(socket)
                else opened.trySend(socket)
                return socket
            }
        }, drafts = drafts, savedDrafts = savedDrafts, copies = copyStore, onCopied = onCopied)
    }
}
