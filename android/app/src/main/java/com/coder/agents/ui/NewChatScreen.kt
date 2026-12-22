package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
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
import com.coder.agents.auth.SessionExpired
import com.coder.agents.chats.ChatProject
import com.coder.agents.conversation.NewChat
import com.coder.agents.conversation.SkillOption
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun NewChatLayout(
    onBack: () -> Unit,
    backEnabled: Boolean,
    workspace: String?,
    content: @Composable () -> Unit,
) {
    Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing.union(WindowInsets(top = 44.dp)))) {
        TopAppBar(windowInsets = WindowInsets(0), navigationIcon = {
            IconButton(onClick = onBack, enabled = backEnabled) {
                Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back))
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

@Composable
internal fun NewChatScreen(
    form: NewChat,
    projects: List<ChatProject>,
    onCreated: (String) -> Unit,
    onExpired: () -> Unit,
    onBack: () -> Unit,
    entry: ChatProject? = null,
) {
    val state = form.state
    val type = CoderTheme.type
    val colors = CoderTheme.colors
    val focus = remember { FocusRequester() }
    var firstFocus by remember { mutableStateOf(true) }
    var showWorkspaces by remember { mutableStateOf(false) }
    var revision by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()
    BackHandler(enabled = state.submitting) {}
    LaunchedEffect(form, revision) {
        try {
            if (form.state.loading || revision > 0) form.load()
            form.loadSetup()
        } catch (_: SessionExpired) {
            onExpired()
        }
    }
    LaunchedEffect(state.enabled) {
        if (firstFocus && state.enabled) {
            focus.requestFocus()
            firstFocus = false
        }
    }
    LaunchedEffect(state.created) {
        state.created?.let { form.clear(); onCreated(it) }
    }
    val context = LocalContext.current
    val pick = rememberFilePicker(state.canDraft, state.draft.files, form::edit, form::upload, onExpired)
    val send = {
        if (state.canSend) context.warnSkipped(state.draft.files)
        scope.launch {
            try {
                form.submit(projects)
            } catch (_: SessionExpired) {
                onExpired()
            }
        }
    }
    val menu = remember(state.skills, state.skillScope) { state.skills?.takeIf { it.scope == state.skillScope }?.menu(null) }
    // A New Chat entered from a project page locks the form to the project's
    // organization, then preselects the project once the form is ready. The
    // lock never writes the saved preferences and lasts until the form closes.
    var appliedEntry by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(entry, state.organizations) {
        val org = entry?.organization
        if (org != null && !appliedEntry && state.organizations.any { it.id == org } && state.organization != org) {
            form.lockOrganization(org)
        }
    }
    LaunchedEffect(entry, state.enabled) {
        if (entry != null && !appliedEntry && state.enabled) {
            form.chooseProject(entry.id)
            appliedEntry = true
        }
    }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var skillsRevision by remember(form, state.skillScope) { mutableIntStateOf(0) }
    LaunchedEffect(lifecycle, form, state.skillScope, state.loading, skillsRevision) {
        var slash = skillsRevision > 0
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            // A slash can reuse the cache. The next foreground visit needs fresh project actions.
            val refreshProject = !slash
            slash = false
            if (!form.state.canDraft || (refreshProject && form.state.project == null)) return@repeatOnLifecycle
            try {
                form.reloadSkills(refreshProject)
            } catch (_: SessionExpired) {
                onExpired()
            }
        }
    }
    val workspacePicker = if (state.canDraft) ({ showWorkspaces = true }) else null
    val workspace = state.availableWorkspaces.find { it.id == state.workspace }
    val available = state.projects(projects)
    val org = state.organizations.find { it.id == state.organization }
    NewChatLayout(onBack, !state.submitting, workspace?.name) {
        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            when {
                state.loading -> CoderSpinner()
                state.denied -> {
                    Text(stringResource(R.string.new_chat_permission), style = type.heading)
                    Text(stringResource(R.string.new_chat_denied), style = type.body)
                    TextButton(onClick = { revision++ }) { Text(stringResource(R.string.new_chat_refresh)) }
                }
                state.failed -> {
                    Text(state.error ?: stringResource(R.string.composer_error), color = colors.contentDestructive, style = type.bodySmall)
                    TextButton(onClick = { if (state.canSend) send() else revision++ }) { Text(stringResource(R.string.chat_retry)) }
                }
                workspace != null -> Text(stringResource(R.string.new_chat_workspace_hint), style = type.bodySmall, color = colors.contentSecondary)
            }
        }
        if (state.denied) return@NewChatLayout
        val dashboard = rememberComposerDashboard { revision++ }
        val catalog = state.options?.catalog.takeUnless { state.loading }
        AgentSetupNotice(agentSetupNotice(catalog, state.setup), dashboard)
        ModelKeyHelp(catalog, form.apiKeys, dashboard)
        val mcp = rememberMcpPicker(state.options?.mcp, state.mcpIds, form.mcpConnections, state.organization,
            if (state.enabled) form::toggleMcp else null, dashboard, showEmpty = true)
        val voice = rememberVoiceInput(state.draft, state.enabled, form::edit)
        val typing = state.enabled && voice.preview == null
        val usage = rememberComposerContext()
        val projectAction = remember(state.skillScope) { mutableStateOf<SkillOption?>(null) }
        if (org != null) NewChatPickers(state.organizations, org, available, state.project,
            enabled = !state.submitting && !state.loading, removesAttachments = state.draft.files.any { !it.staged },
            onOrganization = if (entry == null) ({ id -> form.chooseOrganization(id); revision++ }) else null,
            onProject = if (typing) form::chooseProject else null)
        ComposerSurface(state.model == null, typing, form::edit, scrollContent = false, content = {
            ComposerAttachments(state.draft.files, creating = true, enabled = typing, edit = form::edit)
            SkillEditor(voice.preview ?: state.draft, menu, false, typing, focus, state.modifierEnter,
                projectAction = projectAction, muted = state.submitting || voice.partial,
                edit = form::edit, reload = { skillsRevision++ }, onSend = { send() })
        }) {
            ComposerToolbar(state.draft, voice, usage, state.planning, if (typing) form::plan else null,
                state.canSend, state.submitting, onSend = { send() }, menu = {
                    ComposerMenu(typing, pick.takeIf { typing }, workspace?.name, workspacePicker, mcp,
                        state.planning, form::plan) { dismiss ->
                        if (typing && !menu?.projectActions.isNullOrEmpty()) ProjectSkillActions(menu.projectActions) {
                            dismiss()
                            projectAction.value = it
                        }
                    }
                }, model = {
                    val model = state.model
                    if (catalog != null && model != null) ModelPicker(catalog.options, model, state.effort, typing,
                        form::chooseModel, form::chooseEffort)
                    else ModelPlaceholder(catalog)
                })
        }
        if (mcp != null) McpPill(mcp, enabled = !state.submitting && !state.loading)
    }
    if (showWorkspaces) {
        val title = stringResource(R.string.new_chat_workspace)
        AgentSheet(onDismissRequest = { showWorkspaces = false }, skipPartiallyExpanded = false,
            modifier = Modifier.semantics { paneTitle = title }) {
            ChoiceList(state.availableWorkspaces.map { it.id to it.name }, state.workspace,
                R.string.new_chat_workspace_search, R.string.new_chat_workspace_empty) {
                showWorkspaces = false
                form.chooseWorkspace(it.takeUnless { id -> id == state.workspace })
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
