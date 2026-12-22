package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.SessionExpired
import com.coder.agents.chats.ChatCost
import com.coder.agents.chats.decodeChatCost
import com.coder.agents.chats.optional
import kotlinx.coroutines.CancellationException
import org.json.JSONObject

// The chat panel's overview attachments and cost. iOS: ChatSummaryModel
// and the attachments of ChatOverviewCard (PanelFeature), which port the
// web's useChatAttachments.ts and the chat cost query.

// A downloadable file in a chat message, keyed by message and part
// (messageHelpers.ts MessageAttachment).
internal data class OverviewAttachmentRow(
    val messageId: Long,
    val partIndex: Int,
    val role: String,
    val file: ChatAttachment,
) {
    val key = "$messageId:$partIndex"
}

// The files in the loaded messages, newest first: user and assistant
// messages only (messageHelpers.ts getMessageAttachments).
internal fun loadedAttachments(messages: List<ChatMessage>): List<OverviewAttachmentRow> =
    messages.asSequence()
        .filter { it.role == "user" || it.role == "assistant" }
        .flatMap { message ->
            message.content.blocks.asSequence().mapIndexedNotNull { index, block ->
                val reference = block as? MessageBlock.Reference ?: return@mapIndexedNotNull null
                val file = reference.attachment ?: return@mapIndexedNotNull null
                OverviewAttachmentRow(message.id, index, message.role, file)
            }
        }
        .toList()
        .asReversed()

// The server's list of attachments before the loaded ones, newest first
// (useChatAttachments.ts earlierAttachmentsQuery).
internal class OverviewAttachments(
    private val fetch: suspend (beforeId: Long) -> String,
) {
    // Null until this boundary's list lands; a boundary change clears it.
    var rows by mutableStateOf<List<OverviewAttachmentRow>?>(null)
        private set
    var loading by mutableStateOf(false)
        private set
    var failed by mutableStateOf(false)
        private set
    // A retried failure stays visible until the retry settles
    // (useChatAttachments.ts retriedFailure).
    var retrying by mutableStateOf(false)
        private set
    private var boundary: Long? = null

    suspend fun load(oldest: Long?, hasMore: Boolean) {
        if (!hasMore) {
            boundary = null
            rows = null
            loading = false
            failed = false
            retrying = false
            return
        }
        val target = oldest ?: return
        if (boundary == target && (loading || retrying || rows != null)) return
        if (boundary == target && failed) return
        boundary = target
        rows = null
        failed = false
        retrying = false
        loading = true
        try {
            rows = decode(fetch(target))
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            throw e
        } catch (_: Exception) {
            failed = true
        }
        loading = false
    }

    suspend fun retry() {
        val target = boundary ?: return
        if (loading || retrying) return
        retrying = true
        try {
            rows = decode(fetch(target))
            failed = false
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            throw e
        } catch (_: Exception) {
        }
        retrying = false
    }

    private fun decode(body: String): List<OverviewAttachmentRow> {
        val list = JSONObject(body).getJSONArray("attachments")
        return (0 until list.length()).mapNotNull { index ->
            val row = list.getJSONObject(index)
            val file = ChatAttachment.decode(row.getJSONObject("file")) ?: return@mapNotNull null
            OverviewAttachmentRow(row.getLong("message_id"), row.optInt("part_index"), row.optional("role").orEmpty(), file)
        }
    }
}

// The chat's total cost, gated by the deployment's aibridge entitlement,
// fetched at most once per 30 seconds per chat tree root (chats.ts
// chatCost query, staleTime 30s). A failed refresh keeps the last cost.
internal class OverviewCost(
    private val visibleFetch: suspend () -> Boolean,
    private val fetch: suspend (root: String) -> ChatCost?,
    private val now: () -> Long = System::currentTimeMillis,
) {
    // Null until the entitlement settles; the cost stays hidden then.
    var visible by mutableStateOf<Boolean?>(null)
        private set
    var cost by mutableStateOf<ChatCost?>(null)
        private set
    var loading by mutableStateOf(false)
        private set
    var failed by mutableStateOf(false)
        private set
    private var root: String? = null
    private var fetchedAt: Long? = null

    suspend fun load(treeId: String?) {
        if (visible == null) {
            visible = try {
                visibleFetch()
            } catch (e: CancellationException) {
                throw e
            } catch (e: SessionExpired) {
                throw e
            } catch (_: Exception) {
                false
            }
        }
        if (visible != true) return
        val target = treeId ?: return
        val recent = fetchedAt?.let { now() - it < staleMillis } == true
        if (root == target && recent && !loading) return
        root = target
        loading = true
        try {
            cost = fetch(target)
            failed = false
            fetchedAt = now()
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            throw e
        } catch (_: Exception) {
            failed = true
        }
        loading = false
    }
}

private const val staleMillis = 30_000L
