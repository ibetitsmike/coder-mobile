package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.chats.ChatProject
import com.coder.agents.conversation.BuildDebug
import com.coder.agents.conversation.NewChat
import com.coder.agents.conversation.startAction
import com.coder.agents.conversation.waitsFor
import com.coder.agents.conversation.SkillOption
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.WorkspaceCreator
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun NewChatLayout(
    onBack: () -> Unit,
    backEnabled: Boolean,
    workspace: String?,
    content: @Composable () -> Unit,
) {
    Column(Modifier.fillMaxSize().screenInsets()) {
        TopAppBar(windowInsets = WindowInsets(0), navigationIcon = {
            Row {
                LocalShowList.current?.let { ShowListButton(it) }
                BackButton(onBack, enabled = backEnabled)
            }
        }, title = {
            Column {
                Text(stringResource(R.string.new_chat), style = CoderTheme.type.barTitle)
                if (workspace != null) Text(workspace, style = CoderTheme.type.listSupporting,
                    color = CoderTheme.colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        })
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState(), reverseScrolling = true),
            verticalArrangement = Arrangement.Bottom) { content() }
    }
}

internal val newChatEditorHeight = 120.dp

@Composable
internal fun NewChatScreen(
    form: NewChat,
    projects: List<ChatProject>,
    onCreated: (id: String, speaking: Boolean) -> Unit,
    onBack: () -> Unit,
    entry: ChatProject? = null,
    build: String? = null,
    creator: WorkspaceCreator? = null,
) {
    val state = form.state
    val online by form.session.online.collectAsState()
    val type = CoderTheme.type
    val colors = CoderTheme.colors
    val focus = remember { FocusRequester() }
    var firstFocus by remember { mutableStateOf(true) }
    var showWorkspaces by remember { mutableStateOf(false) }
    var revision by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()
    BackHandler(enabled = state.submitting) {}
    LaunchedEffect(form, revision, entry?.id, build, form.writes.version) {
        entry?.let(form::enter)
        build?.let(form::enter)
        form.loadBuild()
        if (form.state.loading || form.stale || revision > 0) form.load()
        form.loadSetup()
    }
    LaunchedEffect(online) { if (online && form.state.failed && form.state.options == null) revision++ }
    LaunchedEffect(form) { form.saveDrafts() }
    LaunchedEffect(state.enabled) {
        if (firstFocus && state.enabled) {
            focus.requestFocus()
            firstFocus = false
        }
    }
    LaunchedEffect(state.created) {
        state.created?.let {
            val speaking = form.speaking
            form.clear()
            onCreated(it, speaking)
        }
    }
    val waits = state.uploadGate?.let(state.draft::waitsFor) == true
    val context = LocalContext.current
    val pick = rememberFilePicker(state.canDraft, state.draft.files, form::edit, form::upload)
    val send: () -> Unit = {
        if (state.canSend) context.warnSkipped(state.draft.files)
        scope.launch {
            form.submit(projects)
        }
    }
    val menu = remember(state.skills, state.skillScope) { state.skills?.takeIf { it.scope == state.skillScope }?.menu(null) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle, form, waits, state.workspace) {
        if (waits) lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                form.refreshWorkspace()
                delay(3_000)
            }
        }
    }
    var skillsRevision by remember(form, state.skillScope) { mutableIntStateOf(0) }
    LaunchedEffect(lifecycle, form, state.skillScope, state.loading, skillsRevision) {
        var slash = skillsRevision > 0
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            // A slash can reuse the cache. The next foreground visit needs fresh project actions.
            val refreshProject = !slash
            slash = false
            if (!form.state.canDraft || (refreshProject && form.state.project == null)) return@repeatOnLifecycle
            form.reloadSkills(refreshProject)
        }
    }
    val workspacePicker = if (state.canDraft) ({ showWorkspaces = true }) else null
    val workspace = state.availableWorkspaces.find { it.id == state.workspace }
    val available = state.projects(projects)
    val org = state.organizations.find { it.id == state.organization }
    if (creator != null) LaunchedEffect(creator, online, state.organization) {
        if (online && state.organization != null) creator.templates.refresh()
    }
    if (creator?.shown == true) {
        CreateWorkspacePage(creator, openLink = { context.openWebLink(it.toHttpUrlOrNull()) }, onCreated = { row ->
            creator.close()
            scope.launch { form.attach(row) }
        })
        return
    }
    NewChatLayout(onBack, !state.submitting, workspace?.name) {
        when (val debug = form.debug) {
            BuildDebug.Loading -> {
                Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
                    CoderSpinner(label = stringResource(R.string.new_chat_debug_loading))
                }
                return@NewChatLayout
            }
            is BuildDebug.Unavailable -> DebugNotice(R.string.new_chat_debug_failed,
                debug.message ?: stringResource(R.string.new_chat_debug_failed_detail), colors.contentDestructive)
            is BuildDebug.NotFailed -> DebugNotice(R.string.new_chat_debug_none,
                stringResource(R.string.new_chat_debug_none_detail, debug.number, debug.workspace, debug.status), colors.borderDefault)
            BuildDebug.Ready, null -> {}
        }
        if (form.linked) LinkNotice(if (state.submitting) null else ({ scope.launch { form.discardLink() } }))
        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            when {
                state.loading -> CoderSpinner()
                state.denied -> {
                    Text(stringResource(R.string.new_chat_permission), style = type.heading)
                    Text(stringResource(R.string.new_chat_denied), style = type.body)
                    TextButton(onClick = { revision++ }) { Text(stringResource(R.string.new_chat_refresh)) }
                }
                state.failed -> {
                    Text(
                        if (online) state.error ?: stringResource(R.string.composer_error)
                        else stringResource(R.string.offline_action),
                        color = if (online) colors.contentDestructive else colors.contentSecondary,
                        style = type.bodySmall)
                    TextButton(onClick = { if (state.canSend) send() else revision++ }) { Text(stringResource(R.string.chat_retry)) }
                }
                workspace != null -> Text(stringResource(R.string.new_chat_workspace_hint), style = type.bodySmall, color = colors.contentSecondary)
            }
        }
        if (state.denied) return@NewChatLayout
        val dashboard = rememberComposerDashboard { revision++ }
        val catalog = state.options?.catalog.takeUnless { state.loading }
        AgentSetupNotice(agentSetupNotice(catalog, state.setup), dashboard)
        var showSecrets by remember { mutableStateOf(false) }
        ModelKeyHelp(catalog) { showSecrets = true }
        if (showSecrets) SecretsDialog(form.session, form.writes) { showSecrets = false }
        val mcp = rememberMcpPicker(state.options?.mcp, state.mcpIds, form.mcpConnections, state.organization,
            if (state.enabled) form::toggleMcp else null, dashboard, showEmpty = true)
        val voice = rememberVoiceInput(state.draft, state.enabled, form::edit)
        val typing = state.enabled && voice.preview == null
        val writing = state.canWrite && voice.preview == null
        if (form.dictates && voice.start != null) LaunchedEffect(form) {
            form.dictationStarted()
            voice.start()
        }
        val projectAction = remember(state.skillScope) { mutableStateOf<SkillOption?>(null) }
        if (org != null) NewChatPickers(state.organizations, org, available, state.project,
            enabled = !state.submitting && !state.loading, removesAttachments = state.draft.files.any { !it.staged },
            onOrganization = if (entry == null) ({ id -> form.chooseOrganization(id); revision++ }) else null,
            onProject = if (typing) form::chooseProject else null)
        ComposerSurface(state.model == null && !state.canWrite, typing, form::edit, scrollContent = false, content = {
            ComposerAttachments(state.draft, creating = true, enabled = typing, edit = form::edit, gate = state.uploadGate,
                startAction = state.selectedWorkspace?.bound?.startAction(), startError = state.startError,
                start = { scope.launch { form.startWorkspace() } })
            SkillEditor(voice.preview ?: state.draft, menu, false, writing, focus, state.modifierEnter,
                projectAction = projectAction, muted = state.submitting || voice.partial,
                edit = form::edit, reload = { skillsRevision++ }, minHeight = newChatEditorHeight, onSend = { send() })
        }) {
            ComposerToolbar(state.draft, voice, context = null, state.planning, if (typing) form::plan else null,
                state.canSend, state.submitting, onSend = { send() }, mcp = mcp, menu = {
                    ComposerMenu(typing, pick.takeIf { typing }, workspace?.name, workspacePicker, mcp,
                        state.planning, form::plan) { dismiss ->
                        if (typing && !menu?.projectActions.isNullOrEmpty()) ProjectSkillActions(menu.projectActions) {
                            dismiss()
                            projectAction.value = it
                        }
                    }
                }, model = {
                    val model = state.model
                    if (catalog != null && model != null) ModelPicker(catalog.options, form.recentModels.ids, form.favoriteModels, model, state.effort, typing,
                        form::chooseModel, form::chooseEffort)
                    else ModelPlaceholder(catalog, offline = !online)
                })
        }
    }
    if (showWorkspaces) {
        val title = stringResource(R.string.new_chat_workspace)
        AgentSheet(onDismissRequest = { showWorkspaces = false }, skipPartiallyExpanded = false,
            modifier = Modifier.semantics { paneTitle = title }) {
            if (online && creator?.templates?.offers(state.organization) == true) {
                Row(Modifier.fillMaxWidth().clickable(role = Role.Button) {
                    showWorkspaces = false
                    creator.show(state.organization)
                }.heightIn(min = 48.dp).padding(horizontal = 16.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Icon(painterResource(R.drawable.ic_plus), null, Modifier.size(20.dp), tint = colors.contentSecondary)
                    Text(stringResource(R.string.create_title), style = type.listTitle)
                }
            }
            ChoiceList(state.availableWorkspaces.map { it.id to it.name }, state.workspace,
                R.string.new_chat_workspace_search, R.string.new_chat_workspace_empty) {
                showWorkspaces = false
                form.chooseWorkspace(it.takeUnless { id -> id == state.workspace })
            }
        }
    }
}

@Composable
private fun DebugNotice(title: Int, detail: String, border: Color) {
    Box(Modifier.padding(horizontal = 16.dp)) {
        NoteCard(border) {
            Text(stringResource(title), style = CoderTheme.type.listTitle)
            Text(detail, style = CoderTheme.type.bodySmall)
        }
    }
}

@Composable
private fun LinkNotice(onDiscard: (() -> Unit)?) {
    Box(Modifier.padding(horizontal = 16.dp)) {
        NoteCard(CoderTheme.colors.contentWarning) {
            Text(stringResource(R.string.new_chat_link), style = CoderTheme.type.listTitle)
            Text(stringResource(R.string.new_chat_link_caution), style = CoderTheme.type.bodySmall)
            TextButton(onClick = { onDiscard?.invoke() }, Modifier.align(Alignment.End), enabled = onDiscard != null) {
                Text(stringResource(R.string.new_chat_link_discard))
            }
        }
    }
}

@Composable
internal fun ChoiceList(
    items: List<Pair<String, String>>,
    selected: String?,
    prompt: Int,
    empty: Int,
    disabled: Map<String, String> = emptyMap(),
    aliases: Map<String, String> = emptyMap(),
    leading: @Composable ((String) -> Unit)? = null,
    onPick: (String) -> Unit,
) {
    var query by remember { mutableStateOf("") }
    val term = query.trim()
    val filtered = items.filter { (id, name) ->
        name.contains(term, ignoreCase = true) || aliases[id]?.contains(term, ignoreCase = true) == true
    }
    OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth().padding(horizontal = 16.dp),
        singleLine = true, placeholder = { Text(stringResource(prompt)) })
    LazyColumn(Modifier.fillMaxWidth().selectableGroup(), contentPadding = PaddingValues(16.dp)) {
        if (filtered.isEmpty()) item { Text(stringResource(empty), style = CoderTheme.type.bodySmall) }
        items(filtered, key = { it.first }) { (id, name) ->
            val reason = disabled[id]
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
                .selectable(id == selected, enabled = reason == null, role = Role.RadioButton, onClick = { onPick(id) }),
                verticalAlignment = Alignment.CenterVertically) {
                if (leading != null) {
                    leading(id)
                    Spacer(Modifier.width(12.dp))
                }
                Column(Modifier.weight(1f)) {
                    Text(name, style = CoderTheme.type.listTitle,
                        color = if (reason == null) CoderTheme.colors.contentPrimary else CoderTheme.colors.contentSecondary)
                    if (reason != null) Text(reason, style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
                }
                if (id == selected) Icon(painterResource(R.drawable.ic_check), null)
            }
        }
    }
}
