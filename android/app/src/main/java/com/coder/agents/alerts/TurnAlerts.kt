package com.coder.agents.alerts

import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.eligibleForAttention
import com.coder.agents.chats.toChatSummary
import com.coder.agents.conversation.ChatSettings
import com.coder.agents.conversation.ConversationRequests
import com.coder.agents.conversation.ConversationState
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.MessageBlock
import com.coder.agents.conversation.PendingQuestion
import com.coder.agents.conversation.TurnInput
import com.coder.agents.conversation.interrupt
import com.coder.agents.conversation.openQuestions
import com.coder.agents.conversation.askedForWorkspace
import com.coder.agents.conversation.openPlan
import com.coder.agents.conversation.send
import com.coder.agents.conversation.withNestedCalls
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONObject

internal data class Turn(
    val id: String,
    val title: String,
    val status: ChatStatus,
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
                    ChatStatus.Running, ChatStatus.Interrupting -> NotificationKind.Working
                    ChatStatus.RequiresAction -> NotificationKind.NeedsYou
                    ChatStatus.Waiting, ChatStatus.Paused -> NotificationKind.Finishes.takeIf { old?.status == ChatStatus.Running }
                    ChatStatus.Error -> NotificationKind.Failures.takeIf { old != null || event == "status_change" }
                    is ChatStatus.Unknown -> null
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
    if (status != ChatStatus.Running || record?.owned != true || record.archived) return null
    val block = history?.shownLive?.blocks?.lastOrNull { it is MessageBlock.Text } as? MessageBlock.Text ?: return null
    if (!block.narration || block.reasoning) return null
    return block.value.lineSequence().firstOrNull { it.isNotBlank() }?.trim()?.take(160)
}

internal fun ConversationState.question(): PendingQuestion? =
    openQuestions()?.takeIf { asked -> asked.questions.none { it.question.isBlank() } }

internal data class Pending(val question: PendingQuestion?, val plan: Boolean, val workspace: Boolean = false)

internal val runningStatuses = setOf(ChatStatus.Running, ChatStatus.Interrupting)

internal enum class QuestionAlertAction { Keep, Remove, Replace }

internal suspend fun waitingQuestion(
    announced: (String) -> Boolean,
    retry: Boolean = true,
    read: suspend () -> Pending?,
): PendingQuestion? {
    var alreadyAnnounced = false
    suspend fun readOnce(): PendingQuestion? {
        val pending = try {
            read()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            return null
        }
        val question = pending?.question ?: return null
        if (pending.plan || !question.async) return null
        if (announced(question.id)) {
            alreadyAnnounced = true
            return null
        }
        return question
    }
    val first = readOnce()
    if (first != null || alreadyAnnounced || !retry) return first
    delay(5_000)
    return readOnce()
}

internal data class QuestionAlertDecision(
    val action: QuestionAlertAction,
    val pending: Pending? = null,
)

internal fun asyncQuestionAlertDecision(
    status: ChatStatus,
    question: PendingQuestion,
    read: Pending?,
    readFailed: Boolean,
    finishesEnabled: Boolean,
    alertShown: Boolean = true,
    announcedDuringTurn: Boolean = false,
): QuestionAlertDecision {
    val sameQuestion = read?.question?.id == question.id
    val newPending = read?.plan == true || read?.workspace == true || read?.question?.let { it.id != question.id } == true
    return when (status) {
        ChatStatus.Running, ChatStatus.Interrupting -> if (alertShown && (readFailed || sameQuestion)) {
            QuestionAlertDecision(QuestionAlertAction.Keep)
        } else QuestionAlertDecision(QuestionAlertAction.Replace)
        ChatStatus.Waiting, ChatStatus.Paused -> when {
            alertShown && readFailed -> QuestionAlertDecision(QuestionAlertAction.Keep)
            newPending -> QuestionAlertDecision(QuestionAlertAction.Replace, read)
            alertShown && announcedDuringTurn && sameQuestion -> QuestionAlertDecision(QuestionAlertAction.Keep)
            finishesEnabled -> QuestionAlertDecision(QuestionAlertAction.Replace)
            alertShown && sameQuestion -> QuestionAlertDecision(QuestionAlertAction.Keep)
            else -> QuestionAlertDecision(QuestionAlertAction.Remove)
        }
        else -> QuestionAlertDecision(QuestionAlertAction.Replace)
    }
}

internal fun ConversationState.pending(announced: (String) -> Boolean = { false }): Pending? {
    val question = question()?.takeIf { asked -> !asked.async || !announced(asked.id) }
    return when {
        question != null -> Pending(question, false)
        openPlan() -> Pending(null, true)
        askedForWorkspace() != null -> Pending(null, plan = false, workspace = true)
        else -> null
    }
}

internal sealed interface ChatAction {
    val chat: String
    data class Stop(override val chat: String) : ChatAction
    data class Answer(override val chat: String, val question: String, val text: String) : ChatAction
}

internal enum class ActionResult {
    Sent, Outdated, Failed,
}

internal suspend fun perform(
    action: ChatAction,
    user: String,
    origin: HttpUrl,
    get: suspend (HttpUrl) -> String,
    send: suspend (Request) -> Unit,
): ActionResult = try {
    withTimeoutOrNull(8_000) {
        val requests = ConversationRequests(origin, action.chat)
        val raw = JSONObject(get(requests.chat))
        val chat = raw.toChatSummary(includeChildren = false)
        if (!chat.eligibleForAttention(user) || chat.id != action.chat) {
            return@withTimeoutOrNull ActionResult.Outdated
        }
        when (action) {
            is ChatAction.Stop -> {
                if (chat.status != ChatStatus.Running) return@withTimeoutOrNull ActionResult.Outdated
                send(requests.interrupt())
                ActionResult.Sent
            }
            is ChatAction.Answer -> {
                if (action.text.isBlank()) return@withTimeoutOrNull ActionResult.Failed
                val question = ConversationState.seed(action.chat, requests.page(fetch = get))
                    .withNestedCalls(requests, get).question()
                if (question == null || question.id != action.question || question.questions.size != 1 || question.secret) {
                    return@withTimeoutOrNull ActionResult.Outdated
                }
                if (chat.status == ChatStatus.RequiresAction ||
                    (chat.status == ChatStatus.Running || chat.status == ChatStatus.Interrupting) && !question.async
                ) return@withTimeoutOrNull ActionResult.Outdated
                val settings = ChatSettings.decode(raw)
                send(requests.send(TurnInput(question.reply(action.text).text, settings.model, settings.effort),
                    settings.mcp.orEmpty()))
                ActionResult.Sent
            }
        }
    } ?: ActionResult.Failed
} catch (e: CancellationException) {
    throw e
} catch (_: Exception) {
    ActionResult.Failed
}
