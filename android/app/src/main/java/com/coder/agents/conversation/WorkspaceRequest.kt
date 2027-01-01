package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import com.coder.agents.chats.ChatStatus
import com.coder.agents.wire.jsonBody
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONObject

internal const val requestWorkspaceTool = "request_workspace"

/** A request_workspace call that waits for the user (ChatWorkspaceRequest, codersdk). */
internal data class WorkspaceRequest(
    val toolId: String,
    val owner: String,
    val name: String,
    val template: String,
    val status: String,
    val shared: Boolean,
) {
    companion object {
        /** Null for the empty answer of a chat that does not wait. */
        fun decode(body: String): WorkspaceRequest? {
            if (body.isBlank()) return null
            val request = JSONObject(body)
            val workspace = request.getJSONObject("workspace")
            return WorkspaceRequest(request.getString("tool_call_id"), workspace.getString("owner"), workspace.getString("name"),
                workspace.getString("template"), workspace.getString("status"), workspace.optBoolean("shared"))
        }
    }
}

internal data class WorkspaceAnswer(val toolId: String, val approve: Boolean) : Submission

/** The last call that asked the user for a workspace. The next message of the user retires it. */
internal fun ConversationState.askedForWorkspace(): String? =
    shownMessages.takeLastWhile { it.role != "user" }.asReversed().firstNotNullOfOrNull { message ->
        message.content.blocks.asReversed().firstNotNullOfOrNull { block ->
            (block as? MessageBlock.Tool)?.takeIf { it.name == requestWorkspaceTool }
                ?.let { completedTool(it.id, it.name) }
                ?.takeIf { (_, result) -> result.value.fields().string("outcome") == "waiting" }?.first?.id
        }
    }

// An answer during a history edit would be deleted with the messages after the edited one.
internal val ConversationView.canAnswerWorkspace get() = editable && composer.connected && composer.pending == null &&
    composer.editing?.kind != EditKind.History && status == ChatStatus.Waiting

internal fun ConversationView.accepts(answer: WorkspaceAnswer) = canAnswerWorkspace && workspaceRequest?.toolId == answer.toolId

internal fun ConversationRequests.workspaceRequest(): HttpUrl =
    chat.resolve("/api/v2/chats/fork")!!.newBuilder().addPathSegment(chatId).addPathSegment("workspace-request").build()

internal fun ConversationRequests.answer(answer: WorkspaceAnswer): Request = Request.Builder()
    .url(workspaceRequest().newBuilder().addPathSegment("answer").build())
    .post(JSONObject().put("tool_call_id", answer.toolId).put("approve", answer.approve).jsonBody()).build()

private data class WorkspaceAsk(val call: String?, val connected: Boolean, val failed: SubmissionError?)

/** Reads the request each time a turn ends with one, and again after an answer that the server refused. */
internal suspend fun MutableStateFlow<ConversationView>.watchWorkspaceRequest(session: Session, requests: ConversationRequests) {
    map { view ->
        val waits = view.owned && view.status == ChatStatus.Waiting && view.record?.summary?.parentId == null
        WorkspaceAsk(if (waits) view.history?.askedForWorkspace() else null, view.composer.connected,
            view.composer.error?.takeIf { it.action is WorkspaceAnswer })
    }.distinctUntilChanged().collectLatest { ask ->
        if (ask.call == null) update { it.copy(workspaceRequest = null) }
        if (ask.call == null || !ask.connected) return@collectLatest
        while (true) {
            val read = optionalRequest {
                val body = try {
                    session.get(requests.workspaceRequest())
                } catch (e: HttpFailure) {
                    // The server does not have these requests, or not for this user.
                    if (e.status != 403 && e.status != 404) throw e
                    ""
                }
                listOfNotNull(WorkspaceRequest.decode(body))
            }
            if (read != null) {
                update { it.copy(workspaceRequest = read.firstOrNull()) }
                break
            }
            delay(5000)
        }
    }
}
