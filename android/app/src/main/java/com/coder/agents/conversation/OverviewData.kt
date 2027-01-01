package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.chats.ChatCost
import com.coder.agents.chats.ChatCosts
import com.coder.agents.wire.optional
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** A file of the chat, with the role and the author of its message. [messageId] is null until the message is stored. */
internal data class AddedFile(val file: ChatAttachment, val role: String, val createdBy: String?, val messageId: Long? = null)

// The files in the loaded messages, newest first (messageHelpers.ts getMessageAttachments).
internal fun loadedAttachments(messages: List<ChatMessage>): List<AddedFile> =
    messages.filter { it.role == "user" || it.role == "assistant" }
        .flatMap { message -> message.content.blocks.mapNotNull { block ->
            (block as? MessageBlock.Reference)?.attachment?.let { AddedFile(it, message.role, message.createdBy, message.durableId) }
        } }.asReversed()

// The files before the oldest loaded message, newest first (useChatAttachments.ts).
internal class EarlierAttachments(private val fetch: suspend (before: Long) -> String) {
    // Null until the list for the oldest loaded message arrives.
    var files by mutableStateOf<List<AddedFile>?>(null)
        private set
    var loading by mutableStateOf(false)
        private set
    // Stays set while a retry runs.
    var failed by mutableStateOf(false)
        private set
    private var before: Long? = null
    private val turn = Mutex()

    // Null when the whole chat is loaded.
    suspend fun load(oldest: Long?) = turn.withLock {
        if (oldest != before) {
            before = oldest
            files = null
            failed = false
        }
        if (oldest == null || files != null) return@withLock
        loading = true
        try {
            val body = fetch(oldest)
            files = withContext(Dispatchers.Default) { decode(body) }
            failed = false
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            failed = true
        } finally {
            loading = false
        }
    }

    private fun decode(body: String): List<AddedFile> {
        val rows = JSONObject(body).getJSONArray("attachments")
        return (0 until rows.length()).mapNotNull {
            val row = rows.getJSONObject(it)
            val role = row.getString("role")
            ChatAttachment.decode(row.getJSONObject("file"))?.let { AddedFile(it, role, row.optional("created_by"), row.optLong("message_id").takeIf { id -> id > 0 }) }
        }
    }
}

internal sealed interface OverviewCostState {
    // The deployment has no AI Bridge, so it prices nothing.
    data object Hidden : OverviewCostState
    data object Loading : OverviewCostState
    data object Unavailable : OverviewCostState
    data object None : OverviewCostState
    data class Value(val cost: ChatCost) : OverviewCostState
}

// The total cost of the chat's tree (iOS ChatSummaryModel).
internal class OverviewCost(
    private val entitled: suspend () -> Boolean,
    fetch: suspend (root: String) -> ChatCost?,
) {
    private val costs = ChatCosts(fetch)
    // Null until the entitlements answer. A failure asks again on the next load.
    private var visible by mutableStateOf<Boolean?>(null)

    suspend fun load(root: String, idleSince: Instant?) {
        if (visible == null) visible = try {
            entitled()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            null
        }
        if (visible == true) costs.entry(root).load(idleSince)
    }

    fun state(root: String): OverviewCostState {
        if (visible != true) return OverviewCostState.Hidden
        val entry = costs.entry(root)
        val cost = entry.cost
        return when {
            entry.failed -> OverviewCostState.Unavailable
            cost != null -> OverviewCostState.Value(cost)
            entry.loaded -> OverviewCostState.None
            else -> OverviewCostState.Loading
        }
    }
}
