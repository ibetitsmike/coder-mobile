package com.coder.agents.alerts

import com.coder.agents.auth.Account
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.decodeChatPage
import com.coder.agents.chats.eligibleForAttention
import com.coder.agents.chats.ownedChats
import com.coder.agents.conversation.ConversationRequests
import com.coder.agents.conversation.ConversationState
import com.coder.agents.conversation.askedForWorkspace
import com.coder.agents.conversation.openPlan
import com.coder.agents.conversation.openQuestions
import com.coder.agents.conversation.withNestedCalls
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceQuery
import com.coder.agents.workspaces.WorkspaceRequests
import com.coder.agents.workspaces.decodeWorkspacePage
import okhttp3.HttpUrl
import org.json.JSONObject

// Unlike the foreground feeds, a check never follows pagination or fills a partial turn.
internal class AlertReads(private val account: Account, private val get: suspend (HttpUrl) -> String) {
    suspend fun chats(): List<ChatSummary> =
        decodeChatPage(get(account.origin.ownedChats(0, null).build())).rows.filter { it.eligibleForAttention(account.id) }

    suspend fun builds(): List<Workspace> =
        decodeWorkspacePage(get(WorkspaceRequests(account.origin).page(WorkspaceQuery().value, 0)))
            .rows.filter { it.ownerId == account.id }

    suspend fun messages(): List<InboxItem> {
        val api = InboxRequests(account.origin)
        return api.page(get(api.messages)).items
    }

    suspend fun pending(id: String, announced: (String) -> Boolean = { false }): Pending? =
        history(id).pending(announced)

    /** Whether the chat waits for an answer to a question, a plan or a workspace. */
    suspend fun waits(id: String): Boolean {
        val state = history(id)
        return state.openQuestions() != null || state.openPlan() || state.askedForWorkspace() != null
    }

    private suspend fun history(id: String): ConversationState {
        val requests = ConversationRequests(account.origin, id)
        val state = ConversationState.seed(id, JSONObject(get(requests.messages(null, null, 50))))
        return state.withNestedCalls(requests, get)
    }
}
