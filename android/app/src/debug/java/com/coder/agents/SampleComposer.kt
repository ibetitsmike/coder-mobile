package com.coder.agents

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.coder.agents.chats.ChatProject
import com.coder.agents.conversation.*
import com.coder.agents.conversation.Composer
import com.coder.agents.git.addComment
import com.coder.agents.git.appendCommit
import com.coder.agents.ui.*
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.Organization
import okhttp3.HttpUrl.Companion.toHttpUrl

internal class SampleComposer(screen: String?) {
    companion object {
        const val line = "deadline := time.Now().Add(r.timeout)"
    }

    private val newChat = screen == "new-chat-organization"
    private val picker = screen == "08-composer-model-picker"
    private val models = listOf("Opus", "Sonnet", "Haiku").map {
        ChatModel(it, "$it 5.5", "anthropic", "Anthropic", listOf("low", "medium", "high", "xhigh"), "high")
    }

    private var queue by mutableStateOf(if (screen == "06-conversation" || screen == "07-panel-git") {
        val text = "Also add a changelog entry"
        val row = QueuedMessage(1, "queue", MessageContent(listOf(MessageBlock.Text(text, false, false))), false,
            draft = ComposerDraft(text))
        ConversationState("2", emptyList(), listOf(row), false, 1)
    } else null)
    private var editor by mutableStateOf(Composer(
        draft = ComposerDraft(
            model = if (picker) "Opus" else "Sonnet",
            effort = if (picker) "xhigh" else "high",
            comments = if (screen == "14-expanded-panel") listOf(LineComment(
                FileReference("provisionerd/runner.go", 215, 215, line), "Use the injected clock here, not time.Now()")) else emptyList(),
        ),
        catalog = ModelCatalog(models, "Sonnet", false), connected = true, permission = QueuePermission.Allowed,
    ))
    var draft: ComposerDraft
        get() = editor.draft
        private set(value) { editor = editor.copy(draft = value) }

    fun add(note: LineComment) { draft = draft.addComment(note) }
    fun commit(prompt: String) { draft = draft.appendCommit(prompt) }
    private fun edit(change: (ComposerDraft) -> ComposerDraft) { draft = change(draft) }

    @Composable
    fun Controls(current: ConversationView? = null) {
        val focus = remember { FocusRequester() }
        var planning by remember { mutableStateOf(false) }
        var running by remember { mutableStateOf(!picker && !newChat) }
        val view = if (queue == null) null else current?.copy(history = queue, composer = editor)
        fun change(action: QueueChange) {
            val next = view?.beginQueue(action) ?: return
            queue = next.history
            editor = next.composer
        }
        val editing = editor.editing != null
        val action = view?.sendAction()
        fun send() {
            if (action is QueueChange) change(action)
            else if (!editing && draft.sendable) {
                draft = draft.copy(text = "", comments = emptyList())
                running = true
            }
        }
        val voice = rememberVoiceInput(draft, !running && !editing, ::edit)
        val context = rememberComposerContext(current ?: ConversationView())
        val toggle = { planning = !planning }
        val servers = remember { sampleServers() }
        var ids by remember { mutableStateOf(listOf("GitHub", "Linear")) }
        val mcp = if (newChat) null else rememberMcpPicker(servers, ids, "https://example.invalid/".toHttpUrl(), null,
            toggle = { servers.toggle(it, ids)?.let { next -> ids = next } }, open = {})
        ComposerSurface(false, true, ::edit, scrollContent = current != null, content = {
            if (view != null) EditAndQueue(view, { change(QueueChange.Edit(it.id, false)) }, ::change)
            draft.comments.forEachIndexed { index, comment ->
                PendingComment(comment, true) { draft = draft.copy(comments = draft.comments.filterIndexed { i, _ -> i != index }) }
            }
            SkillEditor(voice.preview ?: draft, null, false, voice.preview == null, focus, false, running, ::edit,
                muted = voice.partial, reload = {}, onSend = { send() })
        }) {
            ComposerToolbar(draft, voice, context, planning, toggle, draft.sendable || action is QueueChange, sending = false,
                onSend = { send() }, working = running, editing = editor.editing?.kind, onStop = { running = false },
                mcp = mcp, menu = { ComposerMenu(true, null, null, null, mcp, planning, toggle) },
                model = {
                    ModelPicker(models, models.first { it.id == draft.model }, draft.effort, true,
                        onModel = { draft = draft.copy(model = it) }, onEffort = { draft = draft.copy(effort = it) },
                        initiallyOpen = picker)
                })
        }
    }

    @Composable
    fun NewChat(back: () -> Unit) {
        NewChatLayout(back, true, if (newChat) null else "coder-dev-demo · Platform API") {
            if (!newChat) {
                Text(stringResource(R.string.new_chat_workspace_hint), Modifier.padding(16.dp),
                    style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
                Controls()
                return@NewChatLayout
            }
            val organizations = remember { listOf(
                Organization("1", "Engineering", true, "eng"),
                Organization("2", "Mobile Platform", false, "android"),
                Organization("3", "Research and Development", false, "labs"),
            ) }
            var selected by remember { mutableStateOf(organizations.first()) }
            var project by remember(selected) { mutableStateOf<String?>(null) }
            val projects = listOf(ChatProject("api", "Platform API"), ChatProject("web", "Dashboard"))
            NewChatPickers(organizations, selected, projects, project, enabled = true, removesAttachments = false,
                onOrganization = { id -> selected = organizations.first { it.id == id } }, onProject = { project = it }) {
                when (it.id) {
                    "1" -> Icon(painterResource(R.drawable.ic_workspaces), null, Modifier.size(20.dp))
                    "2" -> Icon(painterResource(R.drawable.ic_bot), null, Modifier.size(20.dp))
                    else -> IconTile(it.name, null)
                }
            }
            Controls()
            val servers = remember { sampleServers() }
            var ids by remember(selected) { mutableStateOf(emptyList<String>()) }
            val mcp = rememberMcpPicker(servers, ids, "https://example.invalid/".toHttpUrl(), selected.id,
                toggle = { servers.toggle(it, ids)?.let { next -> ids = next } }, open = {})
            if (mcp != null) McpPill(mcp, enabled = true)
        }
    }
}

private fun sampleServers() = McpServers(listOf("GitHub", "Linear").map {
    McpServer(it, it, forced = false, defaultOn = false, oauth = false, connected = true, description = "")
})
