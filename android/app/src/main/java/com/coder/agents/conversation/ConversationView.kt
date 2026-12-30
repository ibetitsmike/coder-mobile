package com.coder.agents.conversation

import androidx.compose.runtime.Immutable
import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.workspaces.Region
import java.io.IOException
import java.time.Instant

internal data class DisplayPreferences(
    val thinking: String = Auto,
    val shell: String = Collapsed,
    val diff: String = Auto,
    val modifierEnter: Boolean = true,
    /** Null on a server that does not save it. */
    val overviewOrder: List<OverviewSection>? = null,
) {
    companion object {
        const val Auto = "auto"
        const val Preview = "preview"
        const val Expanded = "always_expanded"
        const val Collapsed = "always_collapsed"
    }
}

internal data class ChatRecord(
    val title: String,
    val status: ChatStatus,
    val archived: Boolean,
    val workspaceId: String?,
    val error: String?,
    val settings: ChatSettings? = null,
    val owned: Boolean = false,
    val titleUpdatedAt: Instant? = null,
    val agent: String? = null,
    val context: PinnedContext? = null,
    val summary: ChatSummary? = null,
    val linkedFiles: Set<String>? = null,
    val buildId: String? = null,
    val queuedForCapacity: Boolean = false,
    val server: ServerRow? = null,
)

internal enum class LoadFailure { Missing, Failed }
internal enum class StreamNotice { Reconnecting, Malformed }
internal enum class ContextRefresh { Idle, Refreshing, Done, Failed }
internal enum class Paging { Ready, Loading, Failed }

// A 400 with validations means the version needs parameters first.
internal class StartError(val message: String?, val parameters: Boolean = false) {
    companion object {
        fun of(error: IOException) = (error as? HttpFailure).let { StartError(it?.apiMessage, it?.status == 400 && it.validations > 0) }
    }
}

@Immutable
internal data class ConversationView(
    val history: ConversationState? = null,
    val record: ChatRecord? = null,
    val workspace: BoundWorkspace? = null,
    val preferences: DisplayPreferences = DisplayPreferences(),
    val failure: LoadFailure? = null,
    val paging: Paging = Paging.Ready,
    val notice: StreamNotice? = null,
    val composer: Composer = Composer(),
    val parentTitle: String? = null,
    val spawnModels: Map<Pair<String, String>, SpawnModel?> = emptyMap(),
    val plans: Map<String, String?> = emptyMap(),
    val skills: Skills? = null,
    val prompts: List<String> = emptyList(),
    val contextSettings: ContextSettings? = null,
    val contextRefresh: ContextRefresh = ContextRefresh.Idle,
    val workspaces: List<ChatWorkspace>? = null,
    val workspaceListFailed: Boolean = false,
    val workspaceFailed: Boolean = false,
    val region: Region? = null,
    val starting: Boolean = false,
    val startError: StartError? = null,
    val capacity: CapacityNotice? = null,
    /** When the server last confirmed what is on screen, while it may be old. Null once the chat was read again. */
    val copiedAt: Instant? = null,
) {
    fun actionSummary(row: ChatSummary?): ChatSummary? {
        val record = record ?: return null
        val snapshot = record.summary ?: return null
        return snapshot.copy(title = record.title, status = status ?: record.status, archived = record.archived,
            children = row?.children ?: snapshot.children)
    }

    val workspaceName get() = workspace?.name
    val workspaceConnected get() = workspace?.uploads(record?.agent) == true
    /** Null while no workspace is attached. */
    val uploadGate get() = record?.workspaceId?.let {
        workspace?.uploadGate(record.agent, starting) ?: if (workspaceFailed) UploadGate.Closed else UploadGate.Starting
    }
    /** The turn in the saved copy was not over. Whether it still runs is not known. */
    val wasWorking get() = copiedAt != null && history?.status == null && record?.status?.active == true
    val status get() = history?.status ?: record?.status?.takeUnless { wasWorking }
    val active get() = status?.active == true
    // The stream can end the turn before the record is read again.
    val queuedForCapacity get() = record?.queuedForCapacity == true && status == ChatStatus.Running
}

// Nothing goes up without a model or while another request is pending, so the files wait for that too.
internal fun ConversationView.withWaitingFiles(): ConversationView {
    val gate = uploadGate ?: UploadGate.Closed
    if (gate == UploadGate.Connected && !(editable && canAttach)) return this
    val draft = composer.draft.passed(gate) { DraftFile(it.source, it.info) }
    return if (draft == composer.draft) this else copy(composer = composer.copy(draft = draft))
}
