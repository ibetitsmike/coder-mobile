package com.coder.agents.ui

import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.Home
import com.coder.agents.JumpResult
import com.coder.agents.R
import com.coder.agents.SignedIn
import com.coder.agents.WindowTarget
import com.coder.agents.auth.deploymentUnreachable
import com.coder.agents.chats.*
import com.coder.agents.auth.HttpFailure
import com.coder.agents.automations.AutomationRef
import com.coder.agents.chats.ChatStatus
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.NewChat
import com.coder.agents.openWindow
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.windowKey
import com.coder.agents.wire.Organization
import com.coder.agents.wire.validResourceId
import com.coder.agents.workspaces.WorkspaceCreator
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch

@Composable
internal fun AgentsHome(signedIn: SignedIn, home: Home, savedCount: Int, selection: ChatSelection,
    onSwitch: () -> Unit, onSignOut: () -> Unit, feedbackAddress: String) {
    val context = LocalContext.current
    val session = signedIn.session
    val account = session.account
    val demo = session.demo != null
    val host = if (demo) stringResource(R.string.demo_deployment) else account.host
    val origin = account.origin.takeUnless { demo }
    val compact = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.width.toDp() < railThreshold }
    var accountPanelOpen by remember { mutableStateOf(false) }
    var signOutConfirm by remember { mutableStateOf(false) }
    LaunchedEffect(compact) {
        if (!compact) accountPanelOpen = false
    }
    val openAccount = {
        if (compact) accountPanelOpen = true else onSwitch()
    }
    val conversation = selection.chatId?.let(signedIn::conversation)
    LaunchedEffect(signedIn.automationForms) {
        val forms = signedIn.automationForms ?: return@LaunchedEffect
        val saved = selection.automationForm
        if (saved != null && forms.open == null) {
            forms.restore(saved)
            if (forms.open == null) selection.automationForm = null
        }
        forms.savedText.collect { value ->
            selection.automationForm = value
        }
    }
    DisposableEffect(conversation) {
        conversation?.let { it.windows++ }
        onDispose { conversation?.let { it.windows-- } }
    }
    val visible = selection.visible(conversation)
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(visible, lifecycle) {
        if (visible != null) lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { signedIn.alerts?.follow(visible) }
    }
    if (visible != null) LaunchedEffect(visible, signedIn.lockEnabled) { signedIn.suggestShares(visible) }
    // Settings and Workspaces open complete when these are here before them.
    LaunchedEffect(signedIn, lifecycle) {
        lifecycle.repeatOnStart {
            if (!signedIn.settingsRows.known) launch { signedIn.settingsRows.load() }
            if (!demo) launch { signedIn.loadExperiments() }
            if (signedIn.templates.all == null) launch { signedIn.templates.refresh() }
            if (!signedIn.proxies.state.value.loaded) signedIn.proxies.refetchIfStale()
        }
    }
    fun open(id: String) {
        if (!validResourceId(id)) return
        if (id != selection.chatId) conversation?.endVisit()
        selection.open(id)
    }
    if (selection.section == HomeSection.Workspaces) LaunchedEffect(signedIn, lifecycle) {
        lifecycle.repeatOnStart { signedIn.loadChatAccess() }
    }
    val create = { selection.section = HomeSection.Agents; selection.creating = true }
    var searching by rememberSaveable { mutableStateOf(false) }
    fun search(text: String = "") {
        home.search.reset()
        home.search.text = text
        searching = true
    }
    selection.requestedSearch?.let { text ->
        LaunchedEffect(text) {
            search(text)
            selection.requestedSearch = null
        }
    }
    KeyShortcuts {
        when (it) {
            KeyShortcut.Search, KeyShortcut.Find -> search()
            KeyShortcut.NewChat -> create()
            KeyShortcut.Agents -> if (compact) selection.show(HomeTab.Chats) else selection.section = HomeSection.Agents
            KeyShortcut.Workspaces -> if (compact) selection.show(HomeTab.Workspaces) else selection.section = HomeSection.Workspaces
            KeyShortcut.Settings, KeyShortcut.OpenSettings -> if (compact) selection.openSettingsFromPanel() else selection.showSettings()
            else -> return@KeyShortcuts false
        }
        true
    }
    CompositionLocalProvider(
        LocalWorkspaceLogs provides signedIn.workspaceLogs,
        LocalImageOrigin provides origin,
        LocalProjectIcons provides remember(account) { DeploymentIcons(origin) },
        LocalMarkdownEngine provides rememberMarkdownEngine(),
        LocalOpenWindow provides if (LocalConfiguration.current.smallestScreenWidthDp < railThreshold.value) null else { section, id ->
            context.openWindow(WindowTarget.of(account, section, id))
        },
        LocalPaneWidths provides remember(context, account) { PaneWidths(context.panePreferences(), account.windowKey) },
    ) {
        val inbox = rememberInboxButton(session, selection, signedIn.alerts)
        AgentsScreen(host, signedIn.chats, selection, signedIn = signedIn, pins = signedIn.pins,
            // Another window has its own project, which it does not keep.
            scopes = signedIn.projectScope.takeIf { home === signedIn.home },
            onSkillsChanged = signedIn.skills::invalidate,
            account = {
                if (session.demo != null) DemoAccountButton(host, session.demo.displayName, openAccount)
                else AccountButton(host, account.username.take(2).uppercase(), account.avatar?.url?.toString(), openAccount)
            },
            usage = { sideBySide, observe -> UsageRings(signedIn.usage, sideBySide, observe) },
            inbox = inbox.button,
            conversation = conversation, newChat = home.newChat, creator = home.chatWorkspace,
            onChat = ::open, onCreate = create, onSearch = ::search,
            workspaces = { list ->
                WorkspaceScreen(home.workspaces, home.workspaceDetail, list, host, onChat = ::open, openDashboard = {
                    context.openWebLink(it)
                }, creator = home.newWorkspace, signedIn = signedIn, requested = selection.workspaceId, onRequested = { selection.workspaceId = null },
                    onAttach = if (signedIn.createsChats != true) null else ({ row ->
                        selection.creatingProjectId = null
                        selection.debugBuild = null
                        home.newChat.enter(row)
                        create()
                    }),
                    onDebug = if (!signedIn.debugsBuilds) null else ({ build ->
                        signedIn.reportBuildDebug(build)
                        selection.creatingProjectId = null
                        selection.debugBuild = build
                        home.newChat.enter(build)
                        create()
                    }))
            },
            workspacesHideTabs = home.workspaces.terminal != null || home.workspaces.batch.selecting,
            settings = { SettingsScreen(signedIn, savedCount, it, selection, onSwitch, onSignOut, ::open, feedbackAddress, compact) })
        AccountPanel(
            open = compact && accountPanelOpen,
            signedIn = signedIn,
            unread = inbox.unread,
            selection = selection,
            feedbackAddress = feedbackAddress,
            onSwitch = onSwitch,
            onSignOutRequest = { signOutConfirm = true },
            onDismiss = { accountPanelOpen = false },
        )
        if (signOutConfirm) SignOutConfirmation(
            host = host,
            demo = demo,
            onSignOut = {
                signOutConfirm = false
                onSignOut()
            },
            onDismiss = { signOutConfirm = false },
        )
        if (searching) JumpSearchSheet(home.search, onOpen = { result ->
            searching = false
            when (result) {
                JumpResult.NewChat -> create()
                is JumpResult.Chat -> open(result.row.id)
                is JumpResult.Space -> {
                    // An open terminal covers the whole section.
                    home.workspaces.closeTerminal()
                    selection.workspaceId = result.row.id
                    selection.section = HomeSection.Workspaces
                }
            }
        }) { searching = false }
    }
}

/** Opens a chat or a workspace in another window. Null in a narrow window. */
internal val LocalOpenWindow = compositionLocalOf<((HomeSection, String) -> Unit)?> { null }

// The project form's target when it creates one.
private const val FORM_CREATE = "create"

internal class ChatSelection {
    /** The page that the account panel opened Settings from, and whether it was Automations. */
    private var settingsFrom by mutableStateOf<Pair<HomeSection, Boolean>?>(null)
    val settingsFromPanel get() = settingsFrom != null
    private val sectionState = mutableStateOf(HomeSection.Agents)
    var section: HomeSection
        get() = sectionState.value
        set(value) {
            if (value != HomeSection.Settings) settingsFrom = null
            sectionState.value = value
        }
    var creating by mutableStateOf(false)
    /** A chat to open in voice mode once it shows. */
    var speakingChat by mutableStateOf<String?>(null)
    var chatId by mutableStateOf<String?>(null)
    private var from: HomeSection? = null
    var filters by mutableStateOf(ChatFilters.default)
    var projectId by mutableStateOf<String?>(null)

    // Manage projects (the list) and one project's page. A page opened from
    // the list keeps managingProjects, so its back returns to the list.
    var managingProjects by mutableStateOf(false)
    var projectPage by mutableStateOf<String?>(null)
    // The project a New Chat from a project page locks to.
    var creatingProjectId by mutableStateOf<String?>(null)
    /** The failed build New chat explains to an agent. */
    var debugBuild by mutableStateOf<String?>(null)
    // What an assistant asked for that is not one chat.
    var requestedSearch by mutableStateOf<String?>(null)
    // The workspace the chat overview opens.
    var workspaceId by mutableStateOf<String?>(null)
    var automations by mutableStateOf(false)
    var feedback by mutableStateOf(false)
    var inbox by mutableStateOf(false)
    var automation by mutableStateOf<AutomationRef?>(null)
    var automationChatId by mutableStateOf<String?>(null)
    var automationForm by mutableStateOf<String?>(null)
    val automationsList = LazyListState()
    val projectsList = LazyListState()

    /** The tab of the bar for what shows now. Settings has none. */
    val tab: HomeTab?
        get() = when (section) {
            HomeSection.Workspaces -> HomeTab.Workspaces
            HomeSection.Settings -> HomeTab.Automate.takeIf { automations }
            HomeSection.Agents -> if (managingProjects) HomeTab.Projects else HomeTab.Chats
        }

    fun show(tab: HomeTab) {
        if (tab == HomeTab.Projects) {
            section = HomeSection.Agents
            creating = false
            manageProjects()
            return
        }
        managingProjects = false
        projectPage = null
        when (tab) {
            HomeTab.Workspaces -> section = HomeSection.Workspaces
            HomeTab.Automate -> {
                settingsFrom = null
                automation = null
                automationChatId = null
                automations = true
                section = HomeSection.Settings
            }
            else -> section = HomeSection.Agents
        }
    }

    val backToChats: Boolean
        get() = when {
            section != HomeSection.Agents -> chatId == null && !creating && !managingProjects && projectPage == null &&
                settingsFrom.let { it == null || it.first == HomeSection.Agents }
            managingProjects -> projectPage == null && chatId == null && !creating
            projectPage != null -> false
            creating -> chatId == null
            else -> chatId != null && from == null
        }

    // A chat opened from a project page covers that page, which stays set for Back.
    val showsChat get() = section == HomeSection.Agents && !creating

    fun visible(feed: ConversationFeed?) = feed?.takeIf { showsChat }

    fun open(id: String) {
        from = section.takeIf { it == HomeSection.Workspaces || it == HomeSection.Settings }
        section = HomeSection.Agents
        creating = false
        creatingProjectId = null
        debugBuild = null
        chatId = id
    }

    fun openAutomation(ref: AutomationRef) {
        automationChatId = chatId
        automation = ref
        automations = true
        feedback = false
        section = HomeSection.Settings
    }

    fun backFromAutomation() {
        val returnChat = automationChatId
        automation = null
        automationChatId = null
        if (returnChat == null) {
            automations = true
        } else {
            automations = false
            chatId = returnChat
            section = HomeSection.Agents
        }
    }

    fun openSettingsFromPanel() {
        val page = section to (section == HomeSection.Settings && automations)
        if (page != HomeSection.Settings to false) settingsFrom = page
        automation = null
        automations = false
        automationChatId = null
        section = HomeSection.Settings
    }

    fun backFromSettings() {
        settingsFrom?.let { (page, onAutomations) ->
            section = page
            automations = onAutomations
            settingsFrom = null
            return
        }
        if (section == HomeSection.Settings && automationChatId != null) backFromAutomation()
        else section = HomeSection.Agents
    }

    fun showSettings() {
        section = HomeSection.Settings
        if (automationChatId != null) {
            automation = null
            automations = false
            automationChatId = null
        }
    }

    // The list can stay beside an open chat, which would cover Projects.
    fun manageProjects() {
        chatId = null
        from = null
        projectPage = null
        managingProjects = true
    }

    fun close() {
        chatId = null
        from?.let { section = it }
        from = null
    }

    companion object {
        val saver = listSaver<ChatSelection, String>(
            save = { listOf(
                it.filters.saved(), it.projectId.orEmpty(), it.chatId.orEmpty(), it.creating.toString(),
                it.section.name, it.from?.name.orEmpty(), it.managingProjects.toString(),
                it.projectPage.orEmpty(), it.creatingProjectId.orEmpty(), it.workspaceId.orEmpty(),
                it.debugBuild.orEmpty(), it.automations.toString(), it.automation?.organization.orEmpty(),
                it.automation?.id.orEmpty(), it.feedback.toString(), it.automationForm.orEmpty(),
                it.automationChatId.orEmpty(), it.inbox.toString(),
                it.settingsFrom?.first?.name.orEmpty(), it.settingsFrom?.second?.toString().orEmpty(),
            ) },
            restore = { saved -> ChatSelection().apply {
                filters = ChatFilters.restore(saved[0])
                projectId = saved[1].ifEmpty { null }
                chatId = saved.getOrNull(2)?.takeIf(::validResourceId)
                creating = saved.getOrNull(3).toBoolean()
                from = HomeSection.entries.firstOrNull { it.name == saved.getOrNull(5) }
                managingProjects = saved.getOrNull(6).toBoolean()
                projectPage = saved.getOrNull(7)?.takeIf(::validResourceId)
                creatingProjectId = saved.getOrNull(8)?.takeIf(::validResourceId)
                workspaceId = saved.getOrNull(9)?.takeIf(::validResourceId)
                debugBuild = saved.getOrNull(10)?.takeIf(::validResourceId)
                val organization = saved.getOrNull(12)?.takeIf(::validResourceId)
                val id = saved.getOrNull(13)?.takeIf(::validResourceId)
                automation = if (organization != null && id != null) AutomationRef(organization, id) else null
                automations = saved.getOrNull(11).toBoolean() || automation != null
                feedback = saved.getOrNull(14).toBoolean()
                automationForm = saved.getOrNull(15)?.ifEmpty { null }
                automationChatId = saved.getOrNull(16)?.takeIf(::validResourceId)
                inbox = saved.getOrNull(17).toBoolean()
                section = HomeSection.entries.firstOrNull { it.name == saved.getOrNull(4) } ?: HomeSection.Agents
                settingsFrom = HomeSection.entries.firstOrNull { it.name == saved.getOrNull(18) }?.let { page ->
                    saved.getOrNull(19)?.toBooleanStrictOrNull()?.let { page to it }
                }
            } },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AgentsScreen(
    host: String,
    source: ChatSource,
    selection: ChatSelection,
    pins: ProjectPins? = null,
    scopes: ProjectScopeStore? = null,
    // Invalidates the shared skill directory after a project skills change.
    onSkillsChanged: suspend () -> Unit = {},
    account: @Composable () -> Unit,
    usage: @Composable (Boolean, Boolean) -> Unit = { _, _ -> },
    onChat: (String) -> Unit,
    onCreate: () -> Unit,
    onSearch: (() -> Unit)? = null,
    conversation: ConversationFeed? = null,
    newChat: NewChat? = null,
    creator: WorkspaceCreator? = null,
    inbox: @Composable () -> Unit = {},
    actions: ChatActionState = rememberChatActions(source),
    workspaces: (@Composable (LazyListState) -> Unit)? = null,
    // An open terminal takes the whole phone screen, and selected workspaces have their own bar.
    workspacesHideTabs: Boolean = false,
    settings: (@Composable (ScrollState) -> Unit)? = null,
    detail: (@Composable (Dp, @Composable (Boolean) -> Unit) -> Unit)? = null,
    signedIn: SignedIn? = null,
) {
    var input by retain(source) { mutableStateOf("") }
    var searching by retain(source) { mutableStateOf(input.isNotEmpty()) }
    var search by retain(source) { mutableStateOf(input) }
    LaunchedEffect(input) {
        if (input.isNotBlank()) delay(500)
        search = input
    }
    // Search covers the open project unless the user widens it.
    val resources = LocalResources.current
    var everywhere by retain(source) { mutableStateOf(false) }
    val query = ChatQuery(selection.filters, search, selection.projectId.takeUnless { everywhere && search.isNotBlank() })
    val feed = retain(query, source) { ChatFeed(query, { source.saved(query) }) { offset -> source.page(query, offset) } }
    val online by source.online.collectAsState()
    LaunchedEffect(feed, online) { if (!online) feed.refresh() }
    LaunchedEffect(feed, signedIn) {
        signedIn?.copiesReopened?.drop(1)?.collect { feed.refresh() }
    }
    val expansion = retain(source) { SubagentExpansion() }
    val tree = feed.rows.takeIf { query.search.isBlank() }
    LaunchedEffect(expansion, selection.chatId, tree) { expansion.select(selection.chatId, tree) }
    val currentFeed by rememberUpdatedState(feed)
    val visible = selection.visible(conversation)
    val active by rememberUpdatedState(visible)
    // The unread mark stays until the server has answered.
    val readId by produceState<String?>(null, visible) {
        value = null
        visible?.view?.first { it.record != null && it.copiedAt == null }
        value = visible?.id
    }
    LaunchedEffect(feed, readId) { feed.viewing(readId) }
    var loadedProjects by retain(source) { mutableStateOf<List<ChatProject>?>(null) }
    val projects = loadedProjects.orEmpty()
    var projectError by remember { mutableStateOf(false) }
    var revision by remember { mutableIntStateOf(0) }
    var now by remember { mutableStateOf(Instant.now()) }
    // New project stays hidden until the organizations load (ChatsSidebar.tsx:108-121).
    var projectOrgs by retain(source) { mutableStateOf<List<Organization>?>(null) }
    // The open project form: FORM_CREATE, or the edited project's id.
    var projectForm by rememberSaveable { mutableStateOf<String?>(null) }
    // The project whose delete confirmation shows.
    var projectDelete by rememberSaveable { mutableStateOf<String?>(null) }
    var deletingProject by remember { mutableStateOf(false) }
    val deleteScope = rememberCoroutineScope()
    val canCreateProject = projectOrgs != null
    fun refreshProjects() {
        revision++
        feed.refresh()
        pins?.invalidate()
    }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    // The project page's own chat feed. It sends only `archived:false` with its
    // project_id, like the web's project chats list (queries/chats.ts:1398-1423):
    // no source term, so it shows other members' chats too.
    // Hoisted so watch events and opens reach it while the page shows.
    val pageFeed = selection.projectPage?.let { id ->
        val pageQuery = remember(id) { ChatQuery(ChatFilters(sources = emptyList()), projectId = id) }
        retain(pageQuery, source) { ChatFeed(pageQuery) { offset -> source.page(pageQuery, offset) } }
    }
    val currentPageFeed by rememberUpdatedState(pageFeed)
    LaunchedEffect(lifecycle, source) {
        lifecycle.repeatOnStart {
            launch {
                while (true) {
                    now = Instant.now()
                    delay(60_000)
                }
            }
            source.watch(onOpen = {
                currentFeed.refresh()
                currentPageFeed?.refresh()
                pins?.invalidate()
                active?.refresh()
            }, onUpdate = { event ->
                currentFeed.update(event)
                currentPageFeed?.update(event)
                if (event.changesProjectSummaries) pins?.invalidate()
                active?.update(event)
            })
        }
    }
    LaunchedEffect(lifecycle, feed) { lifecycle.repeatOnStart { feed.run() } }
    LaunchedEffect(lifecycle, currentPageFeed) {
        val page = currentPageFeed ?: return@LaunchedEffect
        lifecycle.repeatOnStart { page.run() }
    }
    val showsProjects = selection.managingProjects || selection.projectPage != null
    // The title menu marks the projects too, at a calmer pace.
    LaunchedEffect(lifecycle, pins, showsProjects, projects.isEmpty()) {
        if (showsProjects || projects.isNotEmpty()) lifecycle.repeatOnStart { pins?.run(if (showsProjects) 1_000 else 5_000) }
    }
    val scope = remember(projects, selection.projectId, scopes?.recent, pins?.summaries, feed.rows) {
        ProjectScope(projects, selection.projectId, scopes?.name, scopes?.recent.orEmpty(), pins?.summaries, feed.rows.orEmpty(), source.userId)
    }
    LaunchedEffect(scopes, selection.projectId, scope.active?.name) { scopes?.choose(selection.projectId, scope.active?.name) }
    LaunchedEffect(currentPageFeed, readId) { currentPageFeed?.viewing(readId) }
    // Opening and leaving a chat reads it, which no watch event reports.
    LaunchedEffect(selection.chatId) { pins?.invalidate() }
    LaunchedEffect(lifecycle, source, revision) {
        lifecycle.repeatOnStart {
            try {
                val loaded = source.projects()
                loadedProjects = loaded
                projectError = false
                val chosen = selection.projectId
                if (chosen != null && loaded.none { it.id == chosen }) {
                    val gone = projects.firstOrNull { it.id == chosen }?.name ?: scopes?.name
                    selection.projectId = null
                    if (gone != null) launch { actions.snackbar.showSnackbar(resources.getString(R.string.scope_gone, gone)) }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                projectError = true
            }
        }
    }
    LaunchedEffect(online) { if (online && projectError) revision++ }
    LaunchedEffect(lifecycle, source, online) {
        lifecycle.repeatOnStart {
            try {
                projectOrgs = source.organizations()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Without the organizations the create form stays closed.
            }
        }
    }
    // Close a form or confirmation whose project is gone. After a restore the
    // projects load first.
    LaunchedEffect(loadedProjects, projectForm, projectDelete) {
        val ids = loadedProjects?.map { it.id } ?: return@LaunchedEffect
        if (projectForm != FORM_CREATE && projectForm !in ids) projectForm = null
        if (projectDelete !in ids) projectDelete = null
    }
    fun openWorkspace(id: String) {
        selection.workspaceId = id
        selection.section = HomeSection.Workspaces
    }
    ChatActionHost(actions, feed, pageFeed, pins, expansion, conversation, loadedProjects, projectError, { revision++ },
        onOpenWorkspace = ::openWorkspace, onLeave = {
            if (visible != null) {
                visible.endVisit()
                selection.close()
            }
        })
    val listState = key(query) { rememberLazyListState() }
    val compactList = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.width.toDp() < railThreshold }
    val windowHeight = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.height.toDp() }
    val workspaceList = rememberLazyListState()
    val settingsScroll = rememberScrollState()
    val form = newChat?.takeIf { selection.creating }
    // Another chat can take the form's place without Back.
    LaunchedEffect(newChat, selection.creating) { if (!selection.creating) newChat?.leave() }
    fun back() {
        when {
            form != null -> {
                if (form.state.submitting) return
                form.clear()
                selection.creating = false
                selection.creatingProjectId = null
                selection.debugBuild = null
            }
            conversation != null -> {
                conversation.endVisit()
                selection.close()
                feed.refresh()
            }
            selection.projectPage != null -> selection.projectPage = null
            selection.managingProjects -> selection.managingProjects = false
        }
    }
    @Composable
    fun chats(pane: Boolean, preview: Boolean) {
        ChatList(host, selection, input, { input = it }, account, inbox, onChat, query, feed, online, expansion, actions,
            scope, everywhere, { everywhere = it }, projectError, now, listState, pane, onCreate, preview, refreshProjects = { revision++ },
            onManageProjects = {
                if (!preview) {
                    conversation?.endVisit()
                    selection.manageProjects()
                }
            },
            canCreateProject, { if (!preview) projectForm = FORM_CREATE }, signedIn = signedIn,
            searching = searching, onSearching = { searching = it }, usage = usage,
            onProjectSettings = { projectId ->
                if (!preview) {
                    conversation?.endVisit()
                    selection.close()
                    selection.managingProjects = false
                    selection.projectPage = projectId
                }
            })
    }
    @Composable
    fun emptySelection(width: Dp, preview: Boolean) {
        AgentPanes(width, false, list = { chats(it, preview) }, chat = {
            Box(Modifier.fillMaxSize().padding(16.dp), contentAlignment = Alignment.Center) {
                Text(stringResource(R.string.conversation_empty), color = CoderTheme.colors.contentSecondary,
                    style = CoderTheme.type.body)
            }
        })
    }
    KeyShortcuts {
        val next = it == KeyShortcut.NextChat
        if (!next && it != KeyShortcut.PreviousChat || selection.section != HomeSection.Agents || showsProjects) return@KeyShortcuts false
        val groups = grouped(query.shown(feed.rows.orEmpty(), actions.pending), now.atZone(ZoneId.systemDefault()).toLocalDate(),
            query.filters.groupBy, source.userId)
        val roots = groups.values.flatten()
        fun open(row: ChatSummary) = query.search.isBlank() && expansion.isExpanded(row.id)
        // A subagent in a closed row counts as that row.
        val root = roots.firstOrNull { row -> row.id == selection.chatId || row.children.any { child -> child.id == selection.chatId } }
        val current = if (root == null || open(root)) selection.chatId else root.id
        val chat = roots.flatMap { row -> listOf(row.id) + if (open(row)) row.children.map { child -> child.id } else emptyList() }
            .neighbor(current, next)
        if (chat != null) {
            val item = roots.first { row -> row.id == chat || row.children.any { child -> child.id == chat } }.id
            // Each section starts with its heading; compact lists also have their sticky header and maybe a title.
            val titleRow = compactList && hasChatTitleRow(windowHeight, searching, pane = false)
            val index = chatListItemIndex(groups.values.toList(), item, compactList, titleRow)
            if (listState.layoutInfo.visibleItemsInfo.none { row -> row.key == item }) listState.requestScrollToItem(index)
            onChat(chat)
        }
        true
    }
    HomeSections(selection, listState, workspaceList, settingsScroll, workspaces, settings,
        onCreate = onCreate, onSearch = onSearch,
        onDetailBack = if (form != null || conversation != null || selection.projectPage != null || selection.managingProjects) ::back else null,
        hidesTabs = workspacesHideTabs,
        previewChats = { emptySelection(it, preview = true) },
        account = account, usage = { usage(false, true) },
        offersAutomations = signedIn?.showsAutomations == true) { width ->
        val list: @Composable (Boolean) -> Unit = { pane -> chats(pane, preview = false) }
        Box(Modifier.fillMaxSize()) {
            when {
                form != null -> NewChatScreen(form, projects, creator = creator,
                    entry = selection.creatingProjectId?.let { id -> loadedProjects.orEmpty().firstOrNull { it.id == id } },
                    build = selection.debugBuild,
                    onCreated = { id, speaking ->
                        feed.refresh()
                        onChat(id)
                        if (speaking) selection.speakingChat = id
                    }, onBack = ::back)
                conversation != null -> {
                    val unread = remember(feed.rows) { feed.rows.orEmpty().count { it.unread } }
                    key(conversation.id) {
                        ConversationRoute(conversation, ::back, actions, width, list, unread, onChat,
                            onOpenWorkspace = ::openWorkspace, speaking = selection.speakingChat == conversation.id,
                            onSpeaking = { selection.speakingChat = null }, onOpenAutomation = selection::openAutomation)
                    }
                }
                selection.projectPage != null -> key(selection.projectPage) {
                    ProjectPage(host, source, actions, pins, loadedProjects, projectError, { revision++ }, pageFeed,
                        onChat = onChat, onNewChat = { project ->
                            selection.creatingProjectId = project.id
                            selection.creating = true
                        }, onEdit = { project -> projectForm = project.id },
                        onDelete = { project -> projectDelete = project.id },
                        onSkillsChanged = onSkillsChanged,
                        onBack = ::back)
                }
                selection.managingProjects -> ProjectsScreen(source, pins, loadedProjects, projectError,
                    feed, selection.projectsList, { revision++ }, onOpen = { selection.projectPage = it.id },
                    canCreate = canCreateProject, onCreate = { projectForm = FORM_CREATE },
                    onEdit = { project -> projectForm = project.id },
                    onDelete = { project -> projectDelete = project.id },
                    onBack = ::back)
                detail != null -> detail(width, list)
                else -> emptySelection(width, preview = false)
            }
            SnackbarHost(actions.snackbar, Modifier.align(Alignment.BottomCenter).safeDrawingPadding()) {
                Snackbar(it, actionOnNewLine = it.visuals.actionLabel != null)
            }
        }
        val editing = loadedProjects?.firstOrNull { it.id == projectForm }
        val organizations = projectOrgs
        projectForm?.takeIf { editing != null || it == FORM_CREATE && organizations != null }?.let { target ->
            val orgs = organizations.orEmpty()
            val model = rememberSaveable(source, target, saver = ProjectForm.saver(source, editing, orgs)) {
                ProjectForm(source, editing, orgs)
            }
            ProjectFormSheet(model, onSaved = { saved ->
                refreshProjects()
                if (model.isCreate) {
                    if (selection.managingProjects) selection.projectPage = saved.id
                    else selection.projectId = saved.id
                }
            }, onDismiss = { projectForm = null })
        }
        loadedProjects?.firstOrNull { it.id == projectDelete }?.let { project ->
            val deleted = stringResource(R.string.projects_deleted)
            val failed = stringResource(R.string.projects_delete_failed)
            var error by remember(project.id) { mutableStateOf<String?>(null) }
            DeleteProjectDialog(project, deletingProject, error, dismiss = { projectDelete = null }) {
                deletingProject = true
                deleteScope.launch {
                    try {
                        source.deleteProject(project)
                        projectDelete = null
                        // Its chats move back to their owners' lists.
                        if (selection.projectId == project.id) selection.projectId = null
                        if (selection.projectPage == project.id) selection.projectPage = null
                        launch { actions.snackbar.showSnackbar(deleted) }
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        error = (e as? HttpFailure)?.apiMessage ?: failed
                    } finally {
                        deletingProject = false
                        refreshProjects()
                    }
                }
            }
        }
    }
}

internal fun hasChatTitleRow(height: Dp, searching: Boolean, pane: Boolean): Boolean =
    !pane && height >= 480.dp && !searching

internal fun chatListItemIndex(
    sections: List<List<ChatSummary>>,
    item: String,
    compact: Boolean,
    titleRow: Boolean,
): Int {
    val index = sections.flatMap { rows -> listOf<String?>(null) + rows.map { it.id } }.indexOf(item)
    if (index < 0) return -1
    val leading = when {
        !compact -> 0
        titleRow -> 2
        else -> 1
    }
    return index + leading
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
private fun ChatList(
    host: String,
    selection: ChatSelection,
    input: String,
    onInput: (String) -> Unit,
    account: @Composable () -> Unit,
    inbox: @Composable () -> Unit,
    onChat: (String) -> Unit,
    query: ChatQuery,
    feed: ChatFeed,
    online: Boolean,
    expansion: SubagentExpansion,
    actions: ChatActionState,
    scope: ProjectScope,
    everywhere: Boolean,
    onEverywhere: (Boolean) -> Unit,
    projectError: Boolean,
    now: Instant,
    listState: LazyListState,
    pane: Boolean,
    onCreate: () -> Unit,
    preview: Boolean,
    refreshProjects: () -> Unit,
    onManageProjects: () -> Unit,
    canCreateProject: Boolean,
    onNewProject: () -> Unit,
    signedIn: SignedIn? = null,
    searching: Boolean = false,
    onSearching: (Boolean) -> Unit = {},
    usage: @Composable (Boolean, Boolean) -> Unit = { _, _ -> },
    onProjectSettings: (String) -> Unit = {},
) {
    val scroll = if (preview) listState.previewCopy() else listState
    LaunchedEffect(scroll.isScrollInProgress) { if (scroll.isScrollInProgress) actions.swiped = null }
    val pending = actions.pending.toMap()
    val chats = remember(feed.rows, pending) {
        feed.rows?.let { rows -> query.shown(rows, pending) }
    }
    val groups = remember(chats, now, query.filters.groupBy) {
        grouped(chats.orEmpty(), now.atZone(ZoneId.systemDefault()).toLocalDate(), query.filters.groupBy, actions.source.userId)
    }
    val counts = remember(chats, query, feed.nextOffset, feed.kept) {
        if (feed.kept == null && feed.nextOffset == null && query == ChatQuery()) chats?.groupingBy { it.projectId }?.eachCount() else null
    }
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val windowHeight = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.height.toDp() }
    val titleRow = hasChatTitleRow(windowHeight, searching, pane)
    val titleGone by remember(scroll, titleRow) {
        derivedStateOf { !titleRow || scroll.firstVisibleItemIndex > 0 }
    }
    val inlineTitle = !pane && !searching && (!titleRow || titleGone)
    val demo = signedIn?.session?.demo != null
    val usageVisible = !pane && !searching && !inlineTitle && !demo && online
    val offline = !online
    fun missing(row: ChatSummary) = offline && feed.kept?.let { row.id !in it } == true
    val filtersAndStatus: @Composable () -> Unit = {
        QuickFilters(ChatFilter.presetOf(selection.filters), feed.rows.orEmpty().any { it.unread }) {
            selection.filters = it.apply(selection.filters)
        }
        if (feed.failed || projectError || offline) {
            Row(Modifier.padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) {
                if (offline && feed.rows != null) OfflineLine(feed.confirmedAt, Modifier.weight(1f))
                else {
                    val message = when {
                        offline && !query.saved -> stringResource(R.string.offline_list)
                        offline || feed.failure?.deploymentUnreachable == true -> stringResource(R.string.unreachable, host)
                        feed.failed -> stringResource(R.string.chat_load_failed)
                        else -> stringResource(R.string.action_projects_failed)
                    }
                    Text(message, Modifier.weight(1f), style = type.bodySmall)
                }
                TextButton(onClick = {
                    if (feed.failed || offline) feed.refresh()
                    if (projectError) refreshProjects()
                }) { Text(stringResource(R.string.chat_retry)) }
            }
        }
        if (offline) signedIn?.let { LockedCopies(it, Modifier.padding(horizontal = 20.dp)) }
    }
    Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing.union(WindowInsets(top = 44.dp)))) {
        AgentToolbar(account, inbox, input, onInput, selection.filters, { selection.filters = it },
            scope, counts, { selection.projectId = it }, everywhere, onEverywhere,
            onManageProjects, canCreateProject, onNewProject, preview, pane,
            searching, onSearching, inlineTitle, usageVisible, usage, onProjectSettings)
        if (pane) filtersAndStatus()
        PullToRefreshBox(isRefreshing = feed.refreshing, onRefresh = {
            feed.refresh()
            refreshProjects()
        }, modifier = Modifier.fillMaxSize()) {
            val margin = if (pane) 8.dp else 16.dp
            val itemMargin = if (pane) 0.dp else margin
            LazyColumn(Modifier.fillMaxSize(), state = scroll,
                contentPadding = PaddingValues(start = if (pane) margin else 0.dp,
                    end = if (pane) margin else 0.dp, bottom = if (pane) 12.dp else 84.dp)) {
                if (!pane && titleRow) {
                    item(key = "scope-title") {
                        ScopeHeading(scope, counts, { selection.projectId = it }, onManageProjects,
                            canCreateProject, onNewProject, loadIcons = !preview, large = true,
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(top = 4.dp, bottom = 4.dp),
                            onProjectSettings = { scope.id?.let { id -> onProjectSettings(id) } })
                    }
                }
                if (!pane) {
                    stickyHeader(key = "chat-filters") {
                        Column(Modifier.fillMaxWidth().background(colors.surfacePrimary)) { filtersAndStatus() }
                    }
                }
                if (chats == null && !feed.failed) {
                    items(6) {
                        Box(Modifier.padding(horizontal = itemMargin, vertical = 4.dp).fillMaxWidth().height(56.dp)
                            .background(colors.surfaceSecondary, RoundedCornerShape(8.dp)))
                    }
                }
                fun section(heading: Int, rows: List<ChatSummary>) {
                    item(key = heading) {
                        Text(stringResource(heading).uppercase(), style = type.mono, color = colors.contentSecondary,
                            modifier = Modifier.padding(horizontal = itemMargin).padding(start = 12.dp, top = 18.dp, bottom = 8.dp)
                                .semantics { heading() })
                    }
                    itemsIndexed(rows, key = { _, row -> row.id }) { index, row ->
                        ChatCardRow(index, rows.size, pane,
                            modifier = Modifier.padding(horizontal = itemMargin).alpha(if (missing(row)) 0.6f else 1f)) {
                            val moves = if (heading == R.string.chat_pinned) {
                                actions.pinMoves(rows, row.id, query)
                            } else {
                                PinMoves.none
                            }
                            ChatItem(row, now, onChat, actions, expansion.takeIf { query.search.isBlank() },
                                pane, selection.chatId.takeUnless { preview }, moves,
                                stale = offline || feed.stale, kept = feed.kept.takeIf { offline })
                        }
                    }
                }
                groups[R.string.chat_pinned]?.let { section(R.string.chat_pinned, it) }
                if (chats != null && groups.isEmpty() && !feed.failed) {
                    item {
                        Column(Modifier.fillParentMaxWidth().padding(horizontal = itemMargin).padding(vertical = 48.dp),
                            horizontalAlignment = Alignment.CenterHorizontally) {
                            val filtered = query != ChatQuery()
                            Text(stringResource(if (filtered) R.string.chat_no_matches else R.string.chat_none), style = type.body)
                            if (filtered) TextButton(onClick = {
                                // The web's "Clear filters" keeps archive status and group-by
                                // (ChatsPanel.tsx:475-483) and resets Source to the default.
                                selection.filters = ChatFilter.All.apply(
                                    ChatFilters(archived = selection.filters.archived, groupBy = selection.filters.groupBy))
                                onInput("")
                                selection.projectId = null
                            }) { Text(stringResource(R.string.chat_clear)) }
                        }
                    }
                }
                for ((heading, rows) in groups) if (heading != R.string.chat_pinned) section(heading, rows)
                if (!preview && feed.nextOffset != null && !feed.failed && !feed.refreshing) {
                    item(key = "more") {
                        LaunchedEffect(feed, feed.nextOffset) { feed.more() }
                        Box(Modifier.fillMaxWidth().padding(horizontal = itemMargin).padding(16.dp),
                            contentAlignment = Alignment.Center) { CoderSpinner() }
                    }
                }
            }
            if (!pane) CreateButton(R.string.new_chat, Modifier.align(Alignment.BottomEnd).padding(16.dp), onCreate)
        }
    }
}

@Composable
internal fun CreateButton(label: Int, modifier: Modifier, onClick: () -> Unit) {
    ExtendedFloatingActionButton(
        onClick = onClick,
        modifier = modifier,
        containerColor = CoderTheme.colors.surfaceInvert, contentColor = CoderTheme.colors.contentInvert,
        shape = RoundedCornerShape(12.dp),
        icon = { Icon(painterResource(R.drawable.ic_plus), stringResource(label)) },
        text = { Text(stringResource(label), style = CoderTheme.type.button) },
    )
}

// One chat row of a grouped card: rounded ends at the card edges and a
// hairline rule between rows.
@Composable
internal fun ChatCardRow(index: Int, count: Int, pane: Boolean, modifier: Modifier = Modifier,
    content: @Composable () -> Unit) {
    val radius = if (pane) 14.dp else 22.dp
    val top = if (index == 0) radius else 0.dp
    val bottom = if (index == count - 1) radius else 0.dp
    Column(modifier.clip(RoundedCornerShape(top, top, bottom, bottom))
        .background(CoderTheme.colors.surfaceSecondary)) {
        if (index > 0) HorizontalDivider(
            Modifier.padding(start = if (pane) 48.dp else 54.dp, end = 16.dp),
            thickness = Dp.Hairline, color = CoderTheme.colors.borderDefault,
        )
        content()
    }
}

@Composable
internal fun ChatItem(row: ChatSummary, now: Instant, onChat: (String) -> Unit, actions: ChatActionState,
    expansion: SubagentExpansion?, pane: Boolean, selectedId: String?, moves: PinMoves = PinMoves.none,
    cost: String? = null, costNote: String? = null, listRow: Boolean = true,
    stale: Boolean = false, kept: Set<String>? = null) {
    val current = row.id == selectedId
    val available = row.id !in actions.pending
    val online by actions.source.online.collectAsState()
    val expanded = if (row.children.isEmpty()) null else expansion?.isExpanded(row.id)
    val options = row.actions(actions.source.userId, current, expanded, listRow)
    val shortcuts = if (!available) emptyList() else buildList {
        options.filter { row.enabled(it, online) }.forEach { action ->
            add(CustomAccessibilityAction(action.label(row.children.size)) { actions.show(row.id, action, fromList = listRow); true })
        }
        // WCAG 2.5.7: Move up and Move down are the single-pointer alternative
        // to the web's drag (AgentsListView accessibilityActions).
        moves.up?.let {
            add(CustomAccessibilityAction(stringResource(R.string.action_move_up)) {
                actions.show(row.id, ChatAction.MoveUp, fromList = true); true
            })
        }
        moves.down?.let {
            add(CustomAccessibilityAction(stringResource(R.string.action_move_down)) {
                actions.show(row.id, ChatAction.MoveDown, fromList = true); true
            })
        }
    }
    // Opaque, so the swipe actions stay hidden behind it.
    val background = Modifier.background(CoderTheme.colors.surfaceSecondary)
        .then(if (current) Modifier.background(CoderTheme.colors.surfaceSelected) else Modifier)
    val wasWorking = stale && row.status.working
    val missing = kept != null && row.id !in kept
    val status = if (wasWorking) ChatStatus.Waiting else row.shownStatus
    val label = if (wasWorking) stringResource(R.string.conversation_was_working) else chatStatus(row.shownStatus) ?: row.shownStatus.wire
    val activity = when {
        missing -> stringResource(R.string.offline_missing)
        wasWorking -> null
        else -> row.summary?.takeIf { it.isNotBlank() }
    }
    val content = ChatRowData(row.title, status, label, activity, relativeTime(row.updatedAt, now), row.unread,
        if (!row.unread && (row.additions > 0 || row.deletions > 0)) lineCountsText(row.additions, row.deletions) else null,
        row.openPr, cost = cost, costNote = costNote, shared = row.shared,
        hasOpenQuestion = row.hasOpenQuestion && !wasWorking)
    val description = content.description()
    val modifier = Modifier.combinedClickable(
        onClick = { if (actions.swiped == null) onChat(row.id) else actions.swiped = null },
        onLongClickLabel = stringResource(R.string.action_sheet_title),
        onLongClick = if (available) ({ actions.show(row.id, fromList = listRow) }) else null,
    ).clearAndSetSemantics {
        contentDescription = description
        customActions = shortcuts
        if (pane) selected = current
    }
    val leading = if (listRow) options.filter { it == ChatAction.MarkRead || it == ChatAction.MarkUnread } else emptyList()
    val trailing = if (listRow) listOf(ChatAction.Archive, ChatAction.Pin, ChatAction.Unpin).filter { it in options } else emptyList()
    SwipeActions(actions.swiped == row.id, { actions.swiped = row.id.takeIf { _ -> it } }, leading, trailing,
        enabled = { available && row.enabled(it, online) }, onAction = { actions.show(row.id, it, fromList = true) }) {
        Row(background, verticalAlignment = Alignment.CenterVertically) {
            LiveRow(content, Modifier.weight(1f).then(modifier)) { ChatRow(it, pane, hasDisclosure = expanded != null) }
            if (expansion != null && expanded != null) {
                val action = if (expanded) ChatAction.HideSubagents else ChatAction.ShowSubagents
                IconButton(onClick = { expansion.toggle(row.id) }) {
                    Icon(painterResource(R.drawable.ic_conversation_chevron), action.label(row.children.size),
                        Modifier.size(20.dp).disclosure(expanded), tint = CoderTheme.colors.contentSecondary)
                }
            }
        }
    }
    if (expanded == true) Column(Modifier.padding(start = 26.dp)) {
        row.children.forEach { child -> key(child.id) { ChatItem(child, now, onChat, actions, null, pane, selectedId, stale = stale, kept = kept) } }
    }
}

// CHAT_STATUS_GROUP_ORDER (site/src/api/queries/chats.ts:70-77).
private val statusHeadings = linkedMapOf(
    ChatStatus.RequiresAction to R.string.chat_row_requires_action,
    ChatStatus.Error to R.string.error,
    ChatStatus.Running to R.string.working,
    ChatStatus.Interrupting to R.string.conversation_interrupting,
    ChatStatus.Waiting to R.string.chat_row_idle,
    ChatStatus.Paused to R.string.chat_row_paused,
)

private fun ChatQuery.shown(rows: List<ChatSummary>, pending: Map<String, ChatWrite>) =
    pending.entries.fold(rows) { data, (id, change) -> preview(data, id, change.edit) }

/** The chat after or before [id], from the other end past the last one. */
internal fun List<String>.neighbor(id: String?, next: Boolean): String? = when (val index = indexOf(id)) {
    -1 -> if (next) firstOrNull() else lastOrNull()
    else -> this[(index + if (next) 1 else size - 1) % size]
}

// Pinned, Shared with you, then date or status sections in the web's order. A
// status this version does not know joins Idle.
internal fun grouped(chats: List<ChatSummary>, today: LocalDate, groupBy: ChatListGroupBy, userId: String): Map<Int, List<ChatSummary>> {
    val zone = ZoneId.systemDefault()
    fun heading(row: ChatSummary): Int {
        val date = row.updatedAt.atZone(zone).toLocalDate()
        return when {
            row.ownerId != null && row.ownerId != userId -> R.string.chat_shared
            (row.pinOrder ?: 0) > 0 -> R.string.chat_pinned
            groupBy == ChatListGroupBy.ChatStatus -> statusHeadings[row.status] ?: R.string.chat_row_idle
            date >= today -> R.string.chat_today
            date == today.minusDays(1) -> R.string.chat_yesterday
            date >= today.minusDays(7) -> R.string.chat_week
            else -> R.string.chat_older
        }
    }
    val groups = chats.groupBy(::heading)
    val order = listOf(R.string.chat_pinned, R.string.chat_shared) + statusHeadings.values +
        listOf(R.string.chat_today, R.string.chat_yesterday, R.string.chat_week, R.string.chat_older)
    return order.distinct().mapNotNull { id -> groups[id]?.let { id to it } }.toMap().mapValues { (id, rows) ->
        if (id == R.string.chat_pinned) rows.sortedBy { it.pinOrder } else rows
    }
}

@Composable
internal fun relativeTime(date: Instant, now: Instant): String {
    val minutes = Duration.between(date, now).toMinutes()
    return when {
        minutes < 1 -> stringResource(R.string.chat_now)
        minutes < 60 -> stringResource(R.string.chat_minutes, minutes)
        minutes < 1440 -> stringResource(R.string.chat_hours, minutes / 60)
        minutes < 10080 -> stringResource(R.string.chat_days, minutes / 1440)
        else -> date.atZone(ZoneId.systemDefault()).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.SHORT))
    }
}
