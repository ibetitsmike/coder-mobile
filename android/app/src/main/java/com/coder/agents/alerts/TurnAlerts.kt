package com.coder.agents.alerts

import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.eligibleForAttention
import com.coder.agents.chats.toChatSummary
import com.coder.agents.conversation.ChatSettings
import com.coder.agents.conversation.ConversationRequests
import com.coder.agents.conversation.ConversationState
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.MessageBlock
import com.coder.agents.conversation.QuestionHistory
import com.coder.agents.conversation.ToolQuestion
import com.coder.agents.conversation.TurnInput
import com.coder.agents.conversation.completedTool
import com.coder.agents.conversation.fields
import com.coder.agents.conversation.interrupt
import com.coder.agents.conversation.send
import com.coder.agents.conversation.toolQuestions
import com.coder.agents.ui.NotificationKind
import java.time.Instant
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONObject

internal data class Turn(
    val id: String,
    val title: String,
    val status: String,
    val updated: Instant,
    val summary: String?,
    val kind: NotificationKind?,
    val body: String? = null,
)

internal class TurnAlerts(private val user: String) {
    private val seen = object : LinkedHashMap<String, Turn>(128, 0.75f, true) {
        override fun removeEldestEntry(eldest: Map.Entry<String, Turn>) = size > 1_000
    }

    operator fun get(id: String) = seen[id]

    fun update(chat: ChatSummary, event: String? = null): Turn? {
        val old = seen[chat.id]
        if (old != null && chat.updatedAt < old.updated && event != "deleted") return null
        val summary = chat.lastTurn?.trim()?.ifBlank { null }
        val next = when {
            !chat.eligibleForAttention(user) || event == "deleted" -> {
                if (old == null) return null
                seen.remove(chat.id)
                return old.copy(kind = null)
            }
            event == "title_change" -> old?.copy(title = chat.title)
            event == "summary_change" -> old?.copy(summary = summary,
                body = if (old.kind == NotificationKind.Finishes) summary else old.body)
            event != null && event != "created" && event != "status_change" && event != "action_required" -> null
            old?.status == chat.status -> old.copy(title = chat.title, updated = chat.updatedAt)
            else -> {
                val kind = when (chat.status) {
                    "running", "interrupting" -> NotificationKind.Working
                    "requires_action" -> NotificationKind.NeedsYou
                    "waiting", "paused" -> NotificationKind.Finishes.takeIf { old?.status == "running" }
                    "error" -> NotificationKind.Failures.takeIf { old != null || event == "status_change" }
                    else -> null
                }
                val body = when (kind) {
                    NotificationKind.Failures -> chat.error?.trim()?.ifBlank { null }
                    NotificationKind.Finishes -> summary?.takeUnless { it == old?.summary }
                    else -> null
                }
                Turn(chat.id, chat.title, chat.status, chat.updatedAt, summary, kind, body)
            }
        } ?: return null
        if (next == old) return null
        seen[chat.id] = next
        return next
    }
}

internal fun ConversationView.workingStep(): String? {
    if (status != "running" || record?.owned != true || record.archived) return null
    val block = history?.shownLive?.blocks?.lastOrNull { it is MessageBlock.Text } as? MessageBlock.Text ?: return null
    if (!block.narration || block.reasoning) return null
    return block.value.lineSequence().firstOrNull { it.isNotBlank() }?.trim()?.take(160)
}

internal data class PendingQuestion(val id: String, val questions: List<ToolQuestion>) {
    val choices = questions.singleOrNull()?.options.orEmpty().map { it.label }.filter { it.isNotBlank() }.distinct()
}

internal fun ConversationState.question(): PendingQuestion? {
    val id = QuestionHistory(shownMessages).latest ?: return null
    val (call, result) = completedTool(id, "ask_user_question") ?: return null
    val questions = toolQuestions(call.args.fields(), result.value.fields())
    if (questions.isEmpty() || questions.any { it.question.isBlank() }) return null
    return PendingQuestion(id, questions)
}

internal sealed interface TurnAction {
    data object Stop : TurnAction
    data class Answer(val question: PendingQuestion, val text: String) : TurnAction
}

internal suspend fun Turn.request(
    action: TurnAction,
    user: String,
    origin: HttpUrl,
    get: suspend (HttpUrl) -> String,
): Request? {
    val requests = ConversationRequests(origin, id)
    val raw = JSONObject(get(requests.chat))
    val chat = raw.toChatSummary(includeChildren = false)
    if (!chat.eligibleForAttention(user) || chat.id != id || chat.status != status || chat.updatedAt != updated) return null
    return when (action) {
        TurnAction.Stop -> if (status == "running") requests.interrupt() else null
        is TurnAction.Answer -> {
            if (kind != NotificationKind.Finishes || action.text.isBlank() || action.question.questions.size != 1) return null
            if (ConversationState.seed(id, requests.page(fetch = get)).question() != action.question) return null
            val settings = ChatSettings.decode(raw)
            requests.send(TurnInput(action.text, settings.model, settings.effort), settings.mcp.orEmpty())
        }
    }
}
