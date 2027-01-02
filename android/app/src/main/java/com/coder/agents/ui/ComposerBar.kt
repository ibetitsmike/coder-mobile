package com.coder.agents.ui

import android.content.res.Configuration
import android.view.KeyEvent as PlatformKey
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.*
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.chats.ChatStatus
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.flow.drop

@Composable
internal fun ComposerBar(view: ConversationView, feed: ConversationFeed, pick: AttachmentPicker?, onFocus: (() -> Unit)?,
    openVoice: (() -> Unit)?, offline: Boolean) {
    val record = view.record ?: return
    val keyboard = LocalConfiguration.current.keyboard == Configuration.KEYBOARD_QWERTY
    LaunchedEffect(feed, keyboard) { feed.loadPromptsAhead(keyboard) }
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val state = view.composer
    val focus = remember { FocusRequester() }
    var showWorkspaces by remember { mutableStateOf(false) }
    val workspacePicker = if (view.canBindWorkspace) ({ showWorkspaces = true }) else null
    if (showWorkspaces && workspacePicker != null) WorkspacePicker(view, feed) { showWorkspaces = false }
    val dashboard = rememberComposerDashboard(feed::reloadCatalog)
    // Each visit loads the models, so only later writes matter.
    LaunchedEffect(feed) { snapshotFlow { feed.writes.version }.drop(1).collect { feed.reloadCatalog() } }
    val model = view.selectedModel
    val disabled = !view.owned || state.catalog != null && model == null
    val ready = !disabled && state.pending == null
    val sending = state.sendingDraft != null
    val draft = state.sendingDraft ?: state.draft
    val planning = record.settings?.planning == true
    val voice = rememberVoiceInput(draft, ready && model != null && !view.working && state.editing == null, feed::edit)
    val typing = ready && voice.preview == null
    val configure = typing && model != null && state.connected
    val voiceMode = openVoice?.takeIf { configure && state.editing == null }
    val usage = rememberComposerContext(view, feed) { dashboard(feed.mcpConnections) }
    val mcp = rememberMcpPicker(state.mcp, view.mcpIds, feed.mcpConnections, record.settings?.organization,
        if (configure) feed::toggleMcp else null, dashboard)
    val menu = remember(view.skills, record.context, view.skillScope) { view.skillMenu }
    val projectAction = remember(view.skillScope) { mutableStateOf<SkillOption?>(null) }
    val context = LocalContext.current
    val send: (Boolean) -> Unit = { after ->
        if (view.canSend) context.warnSkipped(state.draft.files)
        view.sendAction()?.let { feed.submit(it, after) }
    }
    LaunchedEffect(state.editing?.kind, state.editing?.id, typing, onFocus != null) {
        if (typing && (state.editing != null || onFocus != null)) {
            focus.requestFocus()
            onFocus?.invoke()
        }
    }
    AgentSetupNotice(agentSetupNotice(state.catalog, state.setup), dashboard)
    if (!view.owned) {
        val label = if (record.archived) stringResource(R.string.composer_archived)
        else stringResource(R.string.composer_readonly, record.settings?.ownerLabel ?: stringResource(R.string.composer_other))
        Text(label, Modifier.padding(horizontal = 16.dp), style = type.bodySmall, color = colors.contentSecondary)
    } else ComposerNotices(view, feed, offline)
    var showSecrets by remember { mutableStateOf(false) }
    ModelKeyHelp(state.catalog) { showSecrets = true }
    if (showSecrets) SecretsDialog(feed.session, feed.writes) { showSecrets = false }
    ComposerSurface(disabled, typing, feed::edit, content = {
        EditAndQueue(view, feed::cancelEdit) { feed.submit(it) }
        ComposerAttachments(draft, creating = false, enabled = typing, edit = feed::edit, gate = view.uploadGate,
            startAction = view.workspace?.startAction(), startError = view.startError, start = feed::startWorkspace)
        draft.comments.forEachIndexed { index, comment ->
            PendingComment(comment, typing) {
                feed.edit { draft ->
                    if (draft.comments.getOrNull(index) != comment) draft
                    else draft.copy(comments = draft.comments.filterIndexed { i, _ -> i != index })
                }
            }
        }
        SkillEditor(voice.preview ?: draft, menu, state.editing == null, typing, focus, view.preferences.modifierEnter, view.working,
            projectAction = projectAction, edit = feed::edit, reload = feed::reloadSkills,
            prompts = view.promptHistory, loadPrompts = if (keyboard) null else feed::earlierPrompts,
            sending = sending, muted = sending || voice.partial,
            onEscape = {
                when {
                    state.editing != null -> { feed.cancelEdit(state.editing); true }
                    view.canInterrupt -> { feed.submit(Submission.Interrupt); true }
                    else -> false
                }
            }, onSend = send)
    }) {
        val toggle = { feed.submit(Submission.Plan) }
        ComposerToolbar(draft, voice, usage, planning, toggle.takeIf { configure },
            canSend = view.sendAction() != null && !draft.empty, sending = sending, onSend = send,
            working = !disabled && view.working, editing = state.editing?.kind,
            interrupting = view.interrupting,
            onStop = if (view.canInterrupt) ({ feed.submit(Submission.Interrupt) }) else null, mcp = mcp, voiceMode = voiceMode,
            menu = {
                ComposerMenu(configure, pick.takeIf { configure },
                    view.workspaceName ?: record.workspaceId, workspacePicker, mcp, planning, toggle, voiceMode) { dismiss ->
                    if (typing && !menu?.projectActions.isNullOrEmpty()) ProjectSkillActions(menu.projectActions) {
                        dismiss()
                        projectAction.value = it
                    }
                }
            }, model = {
                if (model == null) ModelPlaceholder(state.catalog, offline)
                else ModelPicker(state.catalog!!.options, feed.recentModels.ids, feed.favoriteModels, model, view.effort, typing,
                    onModel = { id ->
                        if (id != model.id) feed.edit { it.copy(model = id, effort = state.catalog.model(id)?.effort(null)) }
                    },
                    onEffort = { value -> feed.edit { it.copy(effort = value) } })
            })
    }
}

@Composable
private fun WorkspacePicker(view: ConversationView, feed: ConversationFeed, dismiss: () -> Unit) {
    LaunchedEffect(feed) { feed.reloadWorkspaces() }
    val title = stringResource(R.string.new_chat_workspace)
    AgentSheet(onDismissRequest = dismiss, skipPartiallyExpanded = false,
        modifier = Modifier.semantics { paneTitle = title }) {
        if (view.workspaceListFailed) TextButton(onClick = feed::reloadWorkspaces) { Text(stringResource(R.string.chat_retry)) }
        if (view.workspaces == null && !view.workspaceListFailed) {
            LinearProgressIndicator(Modifier.fillMaxWidth().padding(16.dp))
            return@AgentSheet
        }
        val rows = view.workspaceChoices()
        val selected = view.record?.workspaceId
        val warning = stringResource(R.string.workspace_other_org)
        val disabled = rows.filter { it.id != selected && it.organization != view.record?.settings?.organization }
            .associate { it.id to warning }
        ChoiceList(rows.map { it.id to it.name }, selected, R.string.new_chat_workspace_search, R.string.new_chat_workspace_empty, disabled) { id ->
            dismiss()
            feed.submit(WorkspaceChange(selected, rows.first { it.id == id }.takeUnless { id == selected }))
        }
    }
}

@Composable
internal fun ComposerSurface(
    disabled: Boolean,
    canAttach: Boolean,
    edit: ((ComposerDraft) -> ComposerDraft) -> Unit,
    scrollContent: Boolean = true,
    content: @Composable () -> Unit,
    toolbar: @Composable () -> Unit,
) {
    val shape = RoundedCornerShape(16.dp)
    Column(Modifier.fillMaxWidth().padding(8.dp).alpha(if (disabled) 0.5f else 1f)
        .background(CoderTheme.colors.surfaceSecondary, shape)
        .composerDrop(canAttach, shape) { files -> edit { it.copy(files = it.files + files) } }
        .padding(4.dp)) {
        if (scrollContent) {
            Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())) { content() }
        } else content()
        toolbar()
    }
}

@Composable
internal fun ComposerAttachments(draft: ComposerDraft, creating: Boolean, enabled: Boolean,
    edit: ((ComposerDraft) -> ComposerDraft) -> Unit, gate: UploadGate?, startAction: StartAction?, startError: StartError?,
    start: () -> Unit) {
    val files = draft.files
    AnimatedVisibility(files.isNotEmpty(), enter = expandVertically(tween(200)), exit = shrinkVertically(tween(200))) {
        Column {
            val waits = gate != null && gate != UploadGate.Closed && draft.waitsFor(gate)
            Attachments(files, creating, enabled, waits, edit)
            if (waits) UploadNotice(gate == UploadGate.Starting, startAction, startError, start)
        }
    }
}

// Why the files wait, and the way out. The web only says that the workspace must run.
@Composable
private fun UploadNotice(starting: Boolean, action: StartAction?, error: StartError?, start: () -> Unit) {
    val colors = CoderTheme.colors
    Row(Modifier.fillMaxWidth().padding(start = 12.dp, end = 4.dp, top = 4.dp).heightIn(min = 48.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        if (starting) CoderSpinner(16.dp)
        val failed = error != null && !starting
        Text(when {
            starting -> stringResource(R.string.attach_workspace_starting)
            error == null -> stringResource(R.string.attach_workspace_stopped)
            error.parameters -> stringResource(R.string.terminal_start_parameters)
            else -> error.message ?: stringResource(R.string.terminal_start_failed)
        }, Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite }, style = CoderTheme.type.bodySmall,
            color = if (failed) colors.contentDestructive else colors.contentSecondary)
        if (!starting && action != null) TextButton(start) {
            Text(stringResource(if (action == StartAction.Update) R.string.terminal_update else R.string.terminal_start))
        }
    }
}

@Composable
internal fun PendingComment(comment: LineComment, enabled: Boolean, remove: () -> Unit) {
    val ref = comment.reference
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        ComposerBadge(stringResource(R.string.git_line_number, ref.first), ref.title)
        Text(comment.note.ifBlank { ref.title }, Modifier.weight(1f), style = CoderTheme.type.bodySmall,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
        IconButton(onClick = remove, enabled = enabled) {
            Icon(painterResource(R.drawable.ic_queue_remove), stringResource(R.string.git_remove_comment),
                Modifier.size(20.dp), tint = CoderTheme.colors.contentSecondary)
        }
    }
    HorizontalDivider(color = CoderTheme.colors.borderDefault)
}

internal val editorHeight = 52.dp

@Composable
internal fun ChatEditor(
    field: TextFieldValue,
    draft: ComposerDraft,
    enabled: Boolean,
    focus: FocusRequester,
    modifierEnter: Boolean,
    busy: Boolean = false,
    muted: Boolean = false,
    minHeight: Dp = editorHeight,
    focusChanged: (Boolean) -> Unit,
    attach: (List<DraftFile>) -> Unit,
    insert: (String) -> Unit,
    menuKey: (KeyEvent) -> Boolean,
    onChange: (TextFieldValue) -> Unit,
    onEscape: () -> Boolean = { false },
    onSend: (Boolean) -> Unit,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val name = stringResource(R.string.composer_label)
    val maxHeight = with(LocalDensity.current) { (LocalWindowInfo.current.containerSize.height.toDp() * 0.4f).coerceAtLeast(editorHeight) }
    val style = type.prose.copy(lineHeight = 23.sp)
    val focusManager = LocalFocusManager.current
    @Suppress("DEPRECATION") BasicTextField(
        value = field, onValueChange = onChange, enabled = enabled,
        visualTransformation = skillStyles(draft, colors.surfaceQuaternary, colors.contentPrimary),
        textStyle = style.copy(color = if (muted) colors.contentSecondary else colors.contentPrimary),
        cursorBrush = SolidColor(colors.contentPrimary),
        modifier = Modifier.fillMaxWidth().heightIn(min = minHeight.coerceAtMost(maxHeight), max = maxHeight).focusRequester(focus)
            .onFocusChanged { focusChanged(it.isFocused) }.semantics { contentDescription = name }
            .composerPaste(enabled, attach, insert)
            .onPreviewKeyEvent { event ->
                val modified = event.isMetaPressed || event.isCtrlPressed
                when {
                    event.type != KeyEventType.KeyDown -> false
                    menuKey(event) -> true
                    event.key == Key.Tab && !modified && !event.isAltPressed -> {
                        focusManager.moveFocus(if (event.isShiftPressed) FocusDirection.Previous else FocusDirection.Next)
                        true
                    }
                    event.key == Key.Escape -> onEscape()
                    event.key != Key.Enter && event.key != Key.NumPadEnter -> false
                    event.nativeKeyEvent.isSoftwareKey() -> false
                    event.isShiftPressed || modifierEnter && !modified && !(event.isAltPressed && busy) -> {
                        onChange(field.insertAtSelection("\n"))
                        true
                    }
                    else -> {
                        val after = busy && if (modifierEnter) event.isAltPressed && !modified else modified
                        if (event.nativeKeyEvent.repeatCount == 0) onSend(after)
                        true
                    }
                }
            },
        decorationBox = { field ->
            Box(Modifier.padding(start = 12.dp, end = 12.dp, top = 10.dp, bottom = 6.dp)) {
                if (draft.text.isEmpty()) {
                    val prompt = if (draft.comments.isEmpty()) R.string.composer_prompt else R.string.git_comment_note
                    Text(stringResource(prompt), style = style, color = colors.contentSecondary)
                }
                field()
            }
        },
    )
}

internal fun TextFieldValue.insertAtSelection(value: String) = TextFieldValue(
    text.replaceRange(selection.min, selection.max, value), TextRange(selection.min + value.length),
)

private fun PlatformKey.isSoftwareKey() = device?.isVirtual != false || flags and PlatformKey.FLAG_SOFT_KEYBOARD != 0

// Start of the text in the message box.
private val noticeInset = 24.dp

@Composable
private fun ComposerNotices(view: ConversationView, feed: ConversationFeed, offline: Boolean) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val state = view.composer
    val catalog = state.catalog
    val missing = catalog?.unavailable(view.record?.settings?.model) == true
    val message = when {
        offline -> R.string.offline_action
        state.catalogFailed -> R.string.composer_error
        catalog == null -> null
        missing && view.selectedModel != null -> R.string.composer_model_missing
        missing && catalog.needsKey -> R.string.composer_model_missing_key
        missing -> R.string.composer_model_disabled
        view.selectedModel == null && catalog.needsKey -> R.string.composer_model_key
        view.selectedModel == null -> R.string.composer_model_none
        else -> null
    }
    if (message != null) Text(stringResource(message), Modifier.padding(horizontal = noticeInset), style = type.bodySmall, color = colors.contentSecondary)
    if (!offline && state.mcpFailed) Text(stringResource(R.string.mcp_load_failed), Modifier.padding(horizontal = noticeInset), style = type.bodySmall, color = colors.contentSecondary)
    if (!offline && (state.catalogFailed || state.mcpFailed)) {
        TextButton(onClick = feed::reloadCatalog, Modifier.padding(horizontal = noticeInset - 12.dp)) { Text(stringResource(R.string.chat_retry)) }
    }
    state.error?.let { error ->
        val label = when {
            error.missing && error.action is QueueChange.Edit -> stringResource(R.string.composer_queue_gone)
            error.message != null -> error.message
            else -> stringResource(error.action.failureLabel())
        }
        val retry = when (error.action) {
            Submission.Send, is ChatCommand -> view.canSend && state.editing == null
            is EditMessage -> state.editing?.historyId == error.action.id && view.canSend
            is Spoken -> view.canSpeak
            is WorkspaceChange -> view.accepts(error.action)
            is ContextAction -> view.accepts(error.action)
            Submission.Plan -> view.editable && state.connected
            Submission.Interrupt -> view.canInterrupt
            is QueueChange, is ToolReply, is WorkspaceAnswer -> false
        }
        Snackbar(Modifier.padding(horizontal = 8.dp).semantics { liveRegion = LiveRegionMode.Polite },
            containerColor = colors.surfaceSecondary, contentColor = colors.contentDestructive,
            action = if (retry) ({
                TextButton(onClick = {
                    val action = if (error.action is ChatCommand || error.action is EditMessage) view.sendAction() else error.action
                    if (action != null) feed.submit(action, error.afterTurn)
                }) { Text(stringResource(R.string.chat_retry)) }
            }) else null) {
            Text(listOfNotNull(label, error.detail).joinToString("\n"), style = type.bodySmall)
        }
    }
    if (view.history?.pending?.lostSend == true) {
        Snackbar(Modifier.padding(horizontal = 8.dp).semantics { liveRegion = LiveRegionMode.Polite },
            containerColor = colors.surfaceSecondary, contentColor = colors.contentDestructive) {
            Text(stringResource(R.string.composer_send_unconfirmed), style = type.bodySmall)
        }
    }
    view.commandCandidate?.takeIf { !offline && view.canSend && view.sendAction() == null }?.let {
        Text(stringResource(R.string.command_checking, it.trigger), Modifier.padding(horizontal = noticeInset), style = type.bodySmall, color = colors.contentSecondary)
    }
    if (!offline && state.permission == QueuePermission.Failed) {
        TextButton(onClick = feed::retryPermissions, Modifier.padding(horizontal = noticeInset - 12.dp)) { Text(stringResource(R.string.composer_queue_retry)) }
    }
}

@Composable
internal fun EditAndQueue(view: ConversationView, onCancel: (ComposerEdit) -> Unit, onChange: (QueueChange) -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val state = view.composer
    AnimatedVisibility(state.editing != null, enter = expandVertically(tween(200)), exit = shrinkVertically(tween(200))) {
        val edit = state.editing ?: return@AnimatedVisibility
        Column {
            Row(Modifier.padding(start = 12.dp, end = 2.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                val history = edit.kind == EditKind.History
                Icon(painterResource(R.drawable.ic_queue_edit), null, Modifier.size(16.dp), tint = colors.contentWarning)
                Text(stringResource(if (history) R.string.composer_editing_history else R.string.composer_editing),
                    Modifier.weight(1f).padding(vertical = 6.dp), style = type.caption, color = colors.contentWarning)
                val cancel = stringResource(if (!history && view.status == ChatStatus.Paused) R.string.composer_cancel_paused else R.string.composer_cancel)
                IconButton(onClick = { onCancel(edit) }, enabled = if (history) state.pending == null else view.canChangeQueue) {
                    Icon(painterResource(R.drawable.ic_queue_remove), cancel, Modifier.size(18.dp), tint = colors.contentSecondary)
                }
            }
            HorizontalDivider(color = colors.borderDefault)
        }
    }
    QueuedMessages(view, onChange)
}

private fun Submission.failureLabel(): Int = when (this) {
    is ContextAction -> command.failureLabel()
    is WorkspaceChange -> R.string.workspace_binding_failed
    is WorkspaceAnswer -> R.string.workspace_request_failed
    Submission.Plan -> R.string.composer_plan_failed
    ChatCommand.Clear -> R.string.command_clear_failed
    ChatCommand.Compact -> R.string.command_compact_failed
    is QueueChange.Delete -> R.string.composer_queue_delete_failed
    is QueueChange.Edit -> when {
        editing -> R.string.composer_queue_edit_failed
        input == null -> R.string.composer_queue_cancel_failed
        else -> R.string.composer_queue_save_failed
    }
    else -> R.string.composer_error
}
