package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.ChatStatus
import com.coder.agents.wire.optional
import com.coder.agents.wire.validResourceId
import com.coder.agents.wire.withoutHidden
import java.io.IOException
import org.json.JSONObject

private const val planKey = "plan_mode"
private const val planEnabled = "plan"

internal fun JSONObject.putPlanMode(enabled: Boolean): JSONObject = put(planKey, if (enabled) planEnabled else "")

internal data class ChatSettings(
    val owner: String,
    val ownerLabel: String?,
    val organization: String,
    val model: String?,
    val effort: String?,
    val mcp: List<String>?,
    val planning: Boolean,
    val project: String? = null,
) {
    companion object {
        fun decode(chat: JSONObject): ChatSettings {
            val username = chat.optional("owner_username")?.trim()?.takeIf { it.isNotEmpty() }
            val name = chat.optional("owner_name")?.trim()?.takeIf { it.isNotEmpty() }
            return ChatSettings(chat.optional("owner_id").orEmpty(), name ?: username?.let { "@$it" },
                chat.optional("organization_id").orEmpty(), chat.optional("last_model_config_id"),
                chat.optional("last_reasoning_effort"), chat.optJSONArray("mcp_server_ids")?.strings(),
                chat.optional(planKey) == planEnabled, chat.optional("project_id")?.takeIf(::validResourceId))
        }
    }
}

internal data class ComposerDraft(
    val text: String = "",
    val model: String? = null,
    val effort: String? = null,
    val files: List<DraftFile> = emptyList(),
    val skills: List<SkillInvocation> = emptyList(),
    val parked: List<DraftFile> = emptyList(),
    val comments: List<LineComment> = emptyList(),
    val sharedTextRemoved: Boolean = false,
) {
    val empty get() = text.isBlank() && files.isEmpty() && comments.isEmpty()
    val sendable get() = skills.size <= maxSkills && files.none { it.uploading } &&
        (text.isNotBlank() || comments.isNotEmpty() || files.any { it.result != null || it.deferred })
    val uploaded get() = files.mapNotNull { it.result }

    fun adding(shared: String): ComposerDraft {
        val clean = withoutHidden(shared)
        val removed = clean.length != shared.length
        return when {
            clean.isBlank() -> if (removed) copy(sharedTextRemoved = true) else this
            text.isEmpty() -> copy(text = clean, sharedTextRemoved = sharedTextRemoved || removed)
            else -> copy(text = text + "\n" + clean, sharedTextRemoved = sharedTextRemoved || removed)
        }
    }
}

internal sealed interface Submission {
    data object Send : Submission
    data object Interrupt : Submission
    data object Plan : Submission
}

/** What voice mode heard. It leaves the draft alone. */
internal data class Spoken(val text: String) : Submission
/** A command from the context popup. Unlike a typed one, it leaves the draft alone. */
internal data class ContextAction(val command: ChatCommand) : Submission
internal data class SubmissionError(val action: Submission, val message: String?, val detail: String?, val afterTurn: Boolean,
    val missing: Boolean = false)

internal data class Composer(
    val draft: ComposerDraft = ComposerDraft(),
    val catalog: ModelCatalog? = null,
    val catalogFailed: Boolean = false,
    val setup: ModelSetup? = null,
    val mcpFailed: Boolean = false,
    val mcp: McpServers = McpServers(),
    val pickedMcp: List<String>? = null,
    val connected: Boolean = false,
    val pending: Submission? = null,
    val sendingDraft: ComposerDraft? = null,
    val stopRequested: Boolean = false,
    val error: SubmissionError? = null,
    val scroll: Int = 0,
    val permission: QueuePermission = QueuePermission.Checking,
    val editing: ComposerEdit? = null,
)

internal enum class ComposerAction { AcceptVoice, Sending, Stop, Send, Mic }

internal fun ComposerDraft.actionSlot(
    working: Boolean,
    editing: EditKind?,
    sending: Boolean,
    recording: Boolean,
    voiceAvailable: Boolean,
    interrupting: Boolean = false,
): ComposerAction = when {
    recording -> ComposerAction.AcceptVoice
    sending -> ComposerAction.Sending
    working && (interrupting || empty || editing == EditKind.History) -> ComposerAction.Stop
    !empty || editing != null || !voiceAvailable -> ComposerAction.Send
    else -> ComposerAction.Mic
}

internal val ConversationView.working get() = status?.working == true
internal val ConversationView.interrupting get() = status == ChatStatus.Interrupting || composer.pending == Submission.Interrupt ||
    working && composer.stopRequested

internal val ConversationView.selectedModel get() = composer.catalog?.selected(composer.draft.model, record?.settings?.model)
internal val ConversationView.effort get() = selectedModel?.effort(composer.draft.effort ?: record?.settings?.effort)
internal val ConversationView.owned get() = record?.let { it.owned && !it.archived } == true
internal val ConversationView.canDraft get() = owned &&
    composer.pending != Submission.Plan && composer.pending !is WorkspaceChange
internal val ConversationView.canAttach get() = canDraft && composer.catalog != null && composer.pending == null
internal val ConversationView.editable get() = canDraft && selectedModel != null
internal val ConversationView.busy get() = active || history?.live?.blocks?.isNotEmpty() == true
internal val ConversationView.canSpeak get() = editable && composer.connected && composer.pending == null && !interrupting
internal val ConversationView.canSend get() = canSpeak && composer.draft.sendable &&
    composer.draft.files.none { it.deferred || it.result is UploadedFile.Workspace && it.result.workspace != record?.workspaceId }
internal fun ConversationView.accepts(action: ContextAction) = owned && history != null && composer.connected &&
    composer.pending == null && !busy && (action.command == ChatCommand.Compact || history.shownQueue.isEmpty())
internal val ConversationView.canInterrupt get() = owned && busy && copiedAt == null && !interrupting && composer.pending == null

internal class SubmissionRequest(
    val action: Submission,
    val before: ConversationView,
    val afterTurn: Boolean,
) {
    private val sendsDraft = action == Submission.Send || action is ChatCommand || action is EditMessage ||
        action is QueueChange.Edit && action.input != null
    private val draft = before.composer.draft.let { if (sendsDraft) it.copy(sharedTextRemoved = false) else it }
    private val history = requireNotNull(before.history)
    private val settings = requireNotNull(before.record?.settings)
    private val input = TurnInput((action as? ToolReply)?.text ?: (action as? Spoken)?.text ?: draft.text, before.selectedModel?.id, before.effort,
        if (action == Submission.Send) draft.uploaded else emptyList(),
        if (action == Submission.Send) draft.skills else emptyList(),
        if (action == Submission.Send) draft.comments else emptyList())

    fun request(requests: ConversationRequests) = when (action) {
        Submission.Send, is Spoken, is ToolReply -> requests.send(input, before.mcpIds,
            afterTurn, clearPlan = action is ToolReply && action.implement, steer = action == Submission.Send && before.working)
        is EditMessage -> requests.editMessage(action.id, action.input, before.mcpIds)
        is ChatCommand -> requests.command(action)
        is ContextAction -> requests.command(action.command)
        Submission.Interrupt -> requests.interrupt()
        is WorkspaceChange -> requests.workspaceChange(action)
        is WorkspaceAnswer -> requests.answer(action)
        Submission.Plan -> requests.plan(!settings.planning)
        is QueueChange -> requests.queue(action)
    }

    fun begin(): ConversationView {
        // Keep the submitted content visible while the optimistic transcript advances independently.
        val sending = sendsDraft
        val composer = before.composer.copy(draft = draft, pending = action, error = null,
            sendingDraft = draft.takeIf { sending })
        return when (action) {
            Submission.Send, is Spoken, is ToolReply -> before.copy(
                history = history.copy(pending = history.pending.send(input, afterTurn, before.active, history.queue,
                    if (action == Submission.Send) draft.files else emptyList())),
                composer = composer.copy(draft = if (action != Submission.Send) draft else draft.copy(
                    text = "", files = emptyList(), skills = emptyList(), comments = emptyList()), scroll = composer.scroll + 1),
            )
            is EditMessage -> before.copy(
                history = history.copy(pending = history.pending.edit(action.id, action.input, draft.files)),
                composer = composer.copy(draft = requireNotNull(composer.editing).previous.copy(sharedTextRemoved = false), editing = null, scroll = composer.scroll + 1),
            )
            is ChatCommand -> before.copy(composer = composer.copy(draft = draft.copy(text = "", files = emptyList())))
            is QueueChange -> before.copy(composer = composer).beginQueue(action)
            Submission.Interrupt, is ContextAction, is WorkspaceAnswer -> before.copy(composer = composer)
            is WorkspaceChange -> before.copy(composer = composer).withWorkspace(
                requireNotNull(before.record).copy(workspaceId = action.target?.id, agent = null, buildId = null), action.target?.let { BoundWorkspace(it.name) })
            Submission.Plan -> before.copy(composer = composer).planning(!settings.planning)
        }
    }

    fun finish(view: ConversationView, failure: IOException? = null, reply: String = "", now: Long = monotonicMillis()): ConversationView {
        val composer = view.composer.copy(pending = null, sendingDraft = null)
        val error = failure as? HttpFailure
        val missing = error?.status == 404
        if (failure == null || (action is QueueChange.Delete && missing)) {
            val accepted = if (action == Submission.Send || action is Spoken || action is ToolReply) view.history?.let {
                val send = AcceptedSend(SendResult.decode(reply), it.version, now)
                it.copy(pending = it.pending.accepted(history.pending.nextId, send, it.messages))
            } else view.history
            val result = view.copy(history = accepted, composer = composer)
            return when {
                action == Submission.Interrupt && result.working -> result.copy(composer = composer.copy(stopRequested = true))
                action == Submission.Plan -> result.planning(!settings.planning)
                action is ToolReply && action.implement -> result.planning(false)
                action is WorkspaceAnswer -> result.copy(workspaceRequest = null)
                else -> result
            }
        }
        val result = view.copy(composer = composer.copy(error = SubmissionError(action, error?.apiMessage, error?.detail, afterTurn, missing)))
        return when (action) {
            is EditMessage -> {
                val current = requireNotNull(view.history)
                if (current.pending.editedId != action.id) return view.copy(composer = composer)
                result.copy(history = current.copy(pending = current.pending.failed(history.pending.nextId)),
                    composer = result.composer.copy(draft = draft, scroll = composer.scroll + 1,
                        editing = before.composer.editing?.copy(previous = composer.draft))).followQueue()
            }
            is QueueChange -> result.failQueue(action, before, missing)
            Submission.Interrupt, is ContextAction, is WorkspaceAnswer -> result
            is WorkspaceChange -> result.copy(
                record = requireNotNull(view.record).copy(workspaceId = action.from, agent = before.record?.agent,
                    buildId = before.record?.buildId),
                workspace = before.workspace, workspaceFailed = before.workspaceFailed,
                composer = result.composer.copy(draft = draft))
            Submission.Plan -> result.planning(settings.planning)
            is ChatCommand -> result.copy(composer = result.composer.copy(draft = draft.restoredWith(composer.draft)))
            Submission.Send, is Spoken, is ToolReply -> {
                val current = requireNotNull(view.history)
                val restored = if (action != Submission.Send) composer.draft else draft.restoredWith(composer.draft).forWorkspace(view.record?.workspaceId)
                result.copy(history = current.copy(pending = current.pending.failed(history.pending.nextId)),
                    composer = result.composer.copy(draft = restored, scroll = composer.scroll + 1))
            }
        }
    }

    private fun ConversationView.planning(enabled: Boolean): ConversationView {
        val current = record ?: return this
        return copy(record = current.copy(settings = current.settings?.copy(planning = enabled)))
    }
}
