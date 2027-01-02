package com.coder.agents.ui

import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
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
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.Home
import com.coder.agents.JumpResult
import com.coder.agents.Launcher
import com.coder.agents.R
import com.coder.agents.SignedIn
import com.coder.agents.WindowTarget
import com.coder.agents.auth.deploymentUnreachable
import com.coder.agents.chats.*
import com.coder.agents.auth.HttpFailure
import com.coder.agents.automations.AutomationRef
import com.coder.agents.automations.LinkedAutomations
import com.coder.agents.chats.ChatStatus
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.LoadFailure
import com.coder.agents.conversation.NewChat
import com.coder.agents.openWindow
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.windowKey
import com.coder.agents.wire.Organization
import com.coder.agents.wire.validResourceId
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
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
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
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
    val compact = compactWindow()
    var accountPanelOpen by remember { mutableStateOf(false) }
    var signOutConfirm by remember { mutableStateOf(false) }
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
    // The page of its project covers a chat without ending the visit, so that its panel comes back with it.
    for (id in selection.chatsBelow) key(id) {
        val covered = signedIn.conversation(id)
        DisposableEffect(covered) {
            // Its terminals stay too, which a chat without a window can lose.
            covered.windows++
            onDispose {
                if (id != selection.chatId && id !in selection.chatsBelow) covered.endVisit()
                covered.windows--
            }
        }
    }
    val returned = conversation?.takeIf { it.id == selection.returned }
    if (returned != null) LaunchedEffect(returned) {
        returned.view.first { it.failure == LoadFailure.Missing }
        selection.leaveReturned()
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
            if (!demo) launch { signedIn.loadSupportLinks() }
            if (signedIn.templates.all == null) launch { signedIn.templates.refresh() }
            if (!signedIn.proxies.state.value.loaded) signedIn.proxies.refetchIfStale()
        }
    }
    fun open(id: String, ofProject: Boolean) {
        if (!validResourceId(id)) return
        if (id != selection.chatId) conversation?.endVisit()
        selection.open(id, ofProject)
    }
    fun open(id: String) = open(id, ofProject = false)
    if (selection.section == HomeSection.Workspaces) LaunchedEffect(signedIn, lifecycle) {
        lifecycle.repeatOnStart { signedIn.loadChatAccess() }
    }
    val create = selection::create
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
    val workspace = rememberSaveable(signedIn, saver = WorkspaceSelection.saver) { WorkspaceSelection() }
    fun createWorkspace() {
        selection.openForm(HomeSection.Workspaces)
        home.newWorkspace.show()
    }
    val linkedWorkspace = retain(signedIn) { mutableStateOf<Workspace?>(null) }
    val widths = remember(context, account) { PaneWidths(context.panePreferences(), account.windowKey) }
    // A rotation makes the screen again without a new chat, and keeps full size.
    val opensBefore = remember(selection) { selection.opens }
    LaunchedEffect(selection.opens) { if (selection.opens != opensBefore) widths.fullPreview?.place?.full = false }
    val focus = LocalFocusManager.current
    val forms = signedIn.automationForms
    val backToChat = if (compact || !selection.workspaceOverChat || workspace.page == null || home.newWorkspace.shown ||
        home.workspaces.terminal != null || home.workspaces.files != null ||
        conversation?.view?.collectAsState()?.value?.failure == LoadFailure.Missing) null else ({
        // As system Back, which ends the selection in the list first.
        val batch = home.workspaces.batch
        if (selection.place == HomeTab.Workspaces && batch.selecting) batch.end() else workspace.page = null
    })
    fun rightPage() = when (selection.section) {
        HomeSection.Agents -> false
        HomeSection.Workspaces -> home.newWorkspace.shown || !selection.formOpen &&
            (workspace.page != null || home.workspaces.terminal != null || home.workspaces.files != null)
        // After a restart the saved form opens a moment later than the page below it.
        HomeSection.Settings -> forms != null && (forms.open != null || selection.automationForm != null) && !selection.formHidden
    }
    fun show(tab: HomeTab) {
        val chat = selection.chatId
        if (compact) {
            selection.show(tab)
            if (tab == HomeTab.Workspaces) workspace.page = null
        } else {
            focus.clearFocus()
            selection.switchTo(tab)
            selection.settle(rightPage())
            // The place has to show its list, which the panel or the user took away.
            if (!widths.keepsList) conversation?.git?.panel?.value = null
            if (widths.listHidden) widths.toggleList()
        }
        if (selection.chatId != chat) conversation?.endVisit()
    }
    fun take(tab: HomeTab) {
        if (compact) return
        conversation?.endVisit()
        workspace.page = null
        selection.take(tab)
    }
    fun openRow(id: String) {
        if (!validResourceId(id)) return
        if (!compact && (id != selection.chatId || !selection.showsChat)) take(HomeTab.Chats)
        open(id)
    }
    fun openProjectRow(id: String) {
        // A chat of the project's page keeps its way back to that page.
        if (!validResourceId(id) || id == selection.chatId && selection.showsChat) return
        take(HomeTab.Projects)
        open(id)
    }
    if (!selection.isSettled(rightPage())) SideEffect { selection.settle(rightPage()) }
    if (!compact && workspace.page != null && selection.section == HomeSection.Agents && !selection.returnsToWorkspaces) {
        SideEffect { workspace.page = null }
    }
    val keys = LocalShortcutHandlers.current
    SideEffect { keys.automations = signedIn.showsAutomations }
    KeyShortcuts {
        when (it) {
            KeyShortcut.Search, KeyShortcut.Find -> search()
            KeyShortcut.NewChat -> create()
            KeyShortcut.Agents -> show(HomeTab.Chats)
            KeyShortcut.Projects -> show(HomeTab.Projects)
            KeyShortcut.Automations -> show(HomeTab.Automate)
            KeyShortcut.Workspaces -> show(HomeTab.Workspaces)
            KeyShortcut.Settings -> selection.openSettingsFromPanel()
            // The page that shows takes its steps first. A device can turn an unused Escape into Back, which would leave a chat.
            KeyShortcut.Escape -> if (compact) return@KeyShortcuts false else if (keys.typing()) focus.clearFocus()
            else -> return@KeyShortcuts false
        }
        true
    }
    CompositionLocalProvider(
        LocalWorkspaceLogs provides signedIn.workspaceLogs,
        LocalImageOrigin provides origin,
        LocalExitDemo provides onSignOut.takeIf { demo },
        LocalProjectIcons provides remember(account) { DeploymentIcons(origin) },
        LocalMarkdownEngine provides rememberMarkdownEngine(),
        LocalOpenWindow provides if (LocalConfiguration.current.smallestScreenWidthDp < railThreshold.value) null else { section, id ->
            context.openWindow(WindowTarget.of(account, section, id))
        },
        LocalPaneWidths provides widths,
    ) {
        val unread = rememberInbox(session, selection, signedIn.alerts)
        AgentsScreen(host, signedIn.chats, selection, signedIn = signedIn, pins = signedIn.pins,
            onShow = ::show,
            projectAutomations = signedIn::linkedAutomations.takeIf { signedIn.offersAutomations },
            onSkillsChanged = signedIn.skills::invalidate,
            account = {
                PageAccountButton(
                    host = host,
                    initials = account.username.take(2).uppercase(),
                    avatar = account.avatar?.url?.toString(),
                    demo = demo,
                    usage = signedIn.usage,
                    onAccount = { accountPanelOpen = true },
                )
            },
            conversation = conversation, newChat = home.newChat, creator = home.chatWorkspace,
            onBackToChat = backToChat, onChat = ::open, onRow = ::openRow, onProjectRow = ::openProjectRow, onTake = ::take, onProjectChat = { open(it, ofProject = true) }, onCreate = create, onSearch = ::search,
            onCreateAutomation = signedIn.automations?.let { feed ->
                forms?.takeIf { automationCreateAllowed(it.createOrganizations) }?.let { { createAutomation(feed, it, selection) } }
            },
            onCreateWorkspace = if (home.newWorkspace.templates.creates != true) null else ::createWorkspace,
            workspaces = { list, width ->
                WorkspaceScreen(home.workspaces, home.workspaceDetail, list, host, width, onChat = ::open, openDashboard = {
                    context.openWebLink(it)
                }, creator = home.newWorkspace, onCreate = ::createWorkspace, selection = workspace, linkedRow = linkedWorkspace, signedIn = signedIn, requested = selection.workspaceId, onRequested = { selection.workspaceId = null },
                    covers = !compact && selection.covers, columnBack = backToChat != null, onMade = selection::formMade, onTake = { row ->
                        take(HomeTab.Workspaces)
                        if (!compact) {
                            // What is open of this workspace shows again. Anything else gives way to its page.
                            fun ofRow(agent: String?) = row.agents.any { it.id == agent }
                            if (!ofRow(home.workspaces.terminal?.agentId)) home.workspaces.closeTerminal()
                            if (!ofRow(home.workspaces.files?.agentId)) home.workspaces.closeFiles()
                            home.newWorkspace.close()
                        }
                    },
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
            settings = { scroll, width ->
                SettingsScreen(signedIn, savedCount, scroll, selection, onSwitch, onSignOut, ::open, feedbackAddress, ::show, width, onTake = ::take)
            })
        AccountPanel(
            open = accountPanelOpen,
            beside = !compact,
            signedIn = signedIn,
            unread = unread,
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
    /** The page that the account panel opened Settings from, and whether Settings was Automations then, also below that page. */
    private var settingsFrom by mutableStateOf<Pair<HomeSection, Boolean>?>(null)
    val settingsFromPanel get() = settingsFrom != null
    private val sectionState = mutableStateOf(HomeSection.Agents)
    var section: HomeSection
        get() = sectionState.value
        set(value) {
            if (value != HomeSection.Settings) settingsFrom = null
            if (value == HomeSection.Agents && !creating) coveredByForms = emptyList()
            sectionState.value = value
        }
    var creating by mutableStateOf(false)
    /** A chat to open in voice mode once it shows. */
    var speakingChat by mutableStateOf<String?>(null)
    var chatId by mutableStateOf<String?>(null)
    private var from: HomeSection? = null
    /** A section whose page a form of another one covers. The form is [open] until it made the page that shows in its place. */
    private data class Covered(val section: HomeSection, val open: Boolean = true) {
        val saved get() = section.name + if (open) "!" else ""

        companion object {
            fun restore(saved: String) = HomeSection.entries.firstOrNull { it.name == saved.removeSuffix("!") }?.let { Covered(it, '!' in saved) }
        }
    }
    /** What the open forms cover, the last one directly. */
    private var coveredByForms by mutableStateOf(emptyList<Covered>())
    /** Whether a form covers another section, so that a page of its own section is not what it returns to. */
    val formOpen get() = coveredByForms.lastOrNull()?.open == true
    var filters by mutableStateOf(ChatFilters.default)

    // Manage projects (the list) and one project's page. A page opened from
    // the list keeps managingProjects, so its back returns to the list.
    var managingProjects by mutableStateOf(false)
    var projectPage by mutableStateOf<String?>(null)
    /** A chat that led to the page of its project, with where it was opened from itself. */
    private data class ChatBelow(val chat: String, val from: HomeSection?, val managing: Boolean, val page: String?, val below: ChatBelow? = null) {
        val all: List<ChatBelow> get() = generateSequence(this) { it.below }.toList()

        /** A chat that is opened again is not below itself. */
        fun without(id: String): ChatBelow? = if (chat == id) below?.without(id) else copy(below = below?.without(id))

        fun withoutPage(id: String): ChatBelow = copy(page = page.takeIf { it != id }, below = below?.withoutPage(id))

        /** The first chat came from a list, which is [list] now. */
        fun beside(list: HomeTab): ChatBelow = when {
            below != null -> copy(below = below.beside(list))
            from != null || page != null -> this
            else -> copy(managing = list == HomeTab.Projects, from = when (list) {
                HomeTab.Workspaces -> HomeSection.Workspaces
                HomeTab.Automate -> HomeSection.Settings
                else -> null
            })
        }
    }
    private var below by mutableStateOf<ChatBelow?>(null)
    /** The chats that Back from the project's page leads to, the next one first. */
    val chatsBelow get() = below?.all.orEmpty().map { it.chat }
    /** The chat that Back led to. It can be gone by now. */
    var returned by mutableStateOf<String?>(null)
        private set
    /** Whether a list stands beside the right side, which the rest of this class describes. */
    var wide = false
        private set
    // The place whose list shows in a wide window, whatever the right side shows.
    private var listed by mutableStateOf<HomeTab?>(null)
    /** Whether the list of a place stands beside a page that took the whole room. */
    var listBeside by mutableStateOf(false)
        private set
    private val wholePages = mutableStateMapOf<HomeSection, Any>()
    // After a restore the pages are new objects, but the user has not opened them.
    private var restoredBeside = false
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
    /** An unfinished form that a row of a list replaced. */
    var formHidden by mutableStateOf(false)
    val automationsList = LazyListState()
    val projectsList = LazyListState()
    // Here, because the list of projects leaves the screen with its place.
    var projectSearch by mutableStateOf("")
    var searchesProjects by mutableStateOf(false)

    /** The tab of the bar for what shows now. Settings has none. */
    val tab: HomeTab?
        get() = when (section) {
            HomeSection.Workspaces -> HomeTab.Workspaces
            HomeSection.Settings -> HomeTab.Automate.takeIf { automations }
            HomeSection.Agents -> if (managingProjects) HomeTab.Projects else HomeTab.Chats
        }

    /** The place of the list. Settings has none. */
    val place: HomeTab?
        get() = if (section == HomeSection.Settings && !automations) null else listed ?: tab

    /** Whether no list shows, and with it no button that opens the closed rail. Settings has no list. */
    val withoutList get() = place == null || !listBeside && section in wholePages

    /** A [page] that opens in [section] takes the whole room. One that only shows again leaves the list beside it. */
    fun takeRoom(section: HomeSection, page: Any?) {
        if (page == null) {
            wholePages -= section
            return
        }
        val before = wholePages.put(section, page)
        if (before !== page && !(before == null && restoredBeside)) listBeside = false
        restoredBeside = false
    }

    /** A place shows its list and leaves the right side alone. */
    fun switchTo(tab: HomeTab) {
        if (section == HomeSection.Settings && !automations) backFromSettings()
        listed = tab
        listBeside = true
    }

    /** A row of a list replaces what the right side shows, and Back does not return to that. */
    fun take(tab: HomeTab) {
        if (!wide) return
        show(tab)
        automation = null
        formHidden = true
    }

    /** Whether the right side is empty or only covers a page. [page] is a page or form that Workspaces or Automations has open. */
    fun isSettled(page: Boolean): Boolean {
        // A phone only notes that a form closed, for the window that unfolds later.
        if (!wide) return page || !formOpen || section == HomeSection.Agents || section == HomeSection.Settings && !automations
        val open = when (section) {
            HomeSection.Agents -> agentsOpen
            HomeSection.Workspaces -> page || workspaceId != null
            HomeSection.Settings -> !automations || feedback || automation != null && !formOpen || page
        }
        return open || !covers && (listed ?: tab) == tab
    }

    /** A chat, its form or a project's page, also while another section covers it. */
    private val agentsOpen get() = creating || chatId != null || projectPage != null

    /** Whether Back from what the right side shows leads to something else that is open. */
    val covers get() = section != HomeSection.Agents && agentsOpen || coveredByForms.isNotEmpty() || from != null || projectPage != null && (chatId != null || below != null)

    /** Whether the page of a workspace lies over the open chat, which Back leads to. */
    val workspaceOverChat get() = section == HomeSection.Workspaces && chatId != null && !creating && !formOpen &&
        (coveredByForms.lastOrNull()?.section ?: HomeSection.Agents) == HomeSection.Agents

    /** After a page of the right side closed, the one below it shows, or else the start page of the list's place. */
    fun settle(page: Boolean) {
        if (isSettled(page)) return
        when {
            !wide -> formMade()
            coveredByForms.isNotEmpty() -> closeForm()
            section != HomeSection.Agents && agentsOpen -> section = HomeSection.Agents
            from != null && from != section -> returnToOrigin()
            else -> {
                // What is still open in the place shows beside the list that the user asked for.
                val beside = listBeside
                show(listed ?: tab ?: HomeTab.Chats)
                listBeside = beside
            }
        }
    }

    private fun returnToOrigin() {
        from?.let {
            section = it
            if (it == HomeSection.Settings) automations = true
        }
        from = null
    }

    /** Settings from the account panel gives way, so that Back leads to the page below it. */
    private fun leavePanelSettings() {
        if (wide && settingsFrom != null) backFromSettings()
    }

    private fun closeForm() {
        val page = coveredByForms.last()
        coveredByForms = coveredByForms.dropLast(1)
        section = page.section
    }

    /** A form of Workspaces or Automations that Back leaves for what the right side shows now. */
    fun openForm(section: HomeSection) {
        leavePanelSettings()
        if (this.section != section && (this.section != HomeSection.Agents || agentsOpen)) coveredByForms = coveredByForms + Covered(this.section)
        automationChatId = null
        formHidden = false
        this.section = section
        if (section == HomeSection.Settings) automations = true
        listBeside = false
    }

    /** The form closed or made a page, which shows now. Back still leads to what the form covered. */
    fun formMade() {
        coveredByForms = coveredByForms.dropLast(1) + listOfNotNull(coveredByForms.lastOrNull()?.copy(open = false))
    }

    fun create() {
        leavePanelSettings()
        if (section != HomeSection.Agents) {
            // A form that covers New chat is below it then.
            if (creating) coveredByForms.lastOrNull { it.section == HomeSection.Agents }?.let { entry ->
                coveredByForms = coveredByForms.filter { it !== entry }
            }
            if (wide) coveredByForms = coveredByForms + Covered(section)
        }
        creating = true
        section = HomeSection.Agents
    }

    fun stopCreating() {
        creating = false
        creatingProjectId = null
        debugBuild = null
        if (coveredByForms.isNotEmpty()) closeForm()
    }

    /** Keeps what is open when the window gets or loses the place for a list. */
    fun fit(wide: Boolean) {
        this.wide = wide
        if (wide) {
            if (listed == null) listed = when (from) {
                HomeSection.Workspaces -> HomeTab.Workspaces
                HomeSection.Settings -> HomeTab.Automate
                else -> tab
            }
            return
        }
        val list = listed ?: return
        listed = null
        listBeside = false
        formHidden = false
        below = below?.beside(list)
        // Back from a chat leads to the list that was beside it.
        if (section != HomeSection.Agents || chatId == null || from != null || projectPage != null) return
        managingProjects = list == HomeTab.Projects
        if (list == HomeTab.Workspaces) from = HomeSection.Workspaces
        if (list == HomeTab.Automate) {
            from = HomeSection.Settings
            automations = true
        }
    }

    /** Whether Back from the chat or form leads to the page of a workspace. */
    val returnsToWorkspaces
        get() = (listOf(from) + below?.all.orEmpty().map { it.from } + coveredByForms.map { it.section }).contains(HomeSection.Workspaces)

    private fun closeAgents() {
        chatId = null
        from = null
        coveredByForms = emptyList()
        creating = false
        creatingProjectId = null
        debugBuild = null
        projectPage = null
        below = null
        returned = null
    }

    fun show(tab: HomeTab) {
        // A tab opens its page. A chat or form that is still open below another section must not come back with it.
        closeAgents()
        listed = tab.takeIf { wide }
        listBeside = false
        automationChatId = null
        managingProjects = tab == HomeTab.Projects
        when (tab) {
            HomeTab.Workspaces -> section = HomeSection.Workspaces
            HomeTab.Automate -> {
                settingsFrom = null
                automation = null
                automations = true
                section = HomeSection.Settings
            }
            else -> section = HomeSection.Agents
        }
    }

    val backToChats: Boolean
        get() = when {
            listed != null && listed != tab && listed != HomeTab.Chats -> false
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

    /** Counts the chats opened, also the one on the screen. */
    var opens by mutableIntStateOf(0)
        private set

    /** A chat [ofProject] was opened on the page of a project, and Back leads to that page. */
    fun open(id: String, ofProject: Boolean = false) {
        opens++
        returned = null
        leavePanelSettings()
        // An automation of the project, which Back leads to first, keeps it.
        if (wide && !ofProject && !automationOfProject) {
            projectPage = null
            below = null
            managingProjects = false
        }
        from = section.takeIf { it == HomeSection.Workspaces || it == HomeSection.Settings }
        creating = false
        section = HomeSection.Agents
        creatingProjectId = null
        debugBuild = null
        chatId = id
    }

    /** Whether the page of an automation covers the page of its project. */
    private val automationOfProject
        get() = section == HomeSection.Settings && automation != null && projectPage != null && coveredByForms.isEmpty()

    fun openAutomation(ref: AutomationRef) {
        automationChatId = chatId
        automation = ref
        automations = true
        feedback = false
        section = HomeSection.Settings
    }

    fun backFromAutomation() {
        val returnChat = automationChatId
        val returnsToProject = automationOfProject
        automation = null
        automationChatId = null
        if (returnChat == null && returnsToProject) {
            automations = false
            section = HomeSection.Agents
        } else if (returnChat == null) {
            automations = true
        } else {
            // The chat can come from an automation itself.
            automations = from == HomeSection.Settings
            chatId = returnChat
            section = HomeSection.Agents
        }
    }

    fun openSettingsFromPanel() {
        if (section != HomeSection.Settings || automations) settingsFrom = section to automations
        automations = false
        section = HomeSection.Settings
    }

    fun backFromSettings() {
        settingsFrom?.let { (page, onAutomations) ->
            section = page
            automations = onAutomations
            settingsFrom = null
            return
        }
        if (section == HomeSection.Settings && automationChatId != null || automationOfProject) backFromAutomation()
        else if (wide) show(HomeTab.Chats)
        else section = HomeSection.Agents
    }

    /** A row of the list, also while a chat of that project covers its page. */
    fun openProject(id: String) {
        chatId = null
        from = null
        below = null
        projectPage = id
    }

    /** The open chat leads to the page of its project, and Back leads to the chat again. */
    fun openProjectOfChat(id: String) {
        val chat = chatId ?: return
        below = ChatBelow(chat, from, managingProjects, projectPage, below?.without(chat))
        chatId = null
        from = null
        returned = null
        managingProjects = true
        projectPage = id
    }

    fun closeProject() {
        projectPage = null
        val chat = below ?: return
        below = chat.below
        chatId = chat.chat
        from = chat.from
        if (chat.from == HomeSection.Settings) automations = true
        managingProjects = chat.managing
        projectPage = chat.page
        returned = chat.chat
    }

    fun projectDeleted(id: String) {
        below = below?.withoutPage(id)
        if (projectPage == id) closeProject()
    }

    /** The chat that Back led to does not exist any more, so Back goes on. */
    fun leaveReturned() {
        if (returned != null && returned == chatId) close()
        returned = null
    }

    fun close() {
        returned = null
        chatId = null
        from?.let { section = it }
        from = null
    }

    companion object {
        val saver = listSaver<ChatSelection, String>(
            save = { listOf(
                it.filters.saved(), it.coveredByForms.joinToString(",") { page -> page.saved }, it.chatId.orEmpty(), it.creating.toString(),
                it.section.name, it.from?.name.orEmpty(), it.managingProjects.toString(),
                it.projectPage.orEmpty(), it.creatingProjectId.orEmpty(), it.workspaceId.orEmpty(),
                it.debugBuild.orEmpty(), it.automations.toString(), it.automation?.organization.orEmpty(),
                it.automation?.id.orEmpty(), it.feedback.toString(), it.automationForm.orEmpty(),
                it.automationChatId.orEmpty(), it.inbox.toString(),
                it.settingsFrom?.first?.name.orEmpty(), it.settingsFrom?.second?.toString().orEmpty(),
                it.listed?.name.orEmpty(), it.formHidden.toString(), it.listBeside.toString(),
                it.projectSearch, it.searchesProjects.toString(),
            ) + it.below?.all.orEmpty().flatMap { chat ->
                listOf(chat.chat, chat.from?.name.orEmpty(), chat.managing.toString(), chat.page.orEmpty())
            } },
            restore = { saved -> ChatSelection().apply {
                filters = ChatFilters.restore(saved[0])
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
                automations = saved.getOrNull(11).toBoolean()
                feedback = saved.getOrNull(14).toBoolean()
                automationForm = saved.getOrNull(15)?.ifEmpty { null }
                automationChatId = saved.getOrNull(16)?.takeIf(::validResourceId)
                inbox = saved.getOrNull(17).toBoolean()
                section = HomeSection.entries.firstOrNull { it.name == saved.getOrNull(4) } ?: HomeSection.Agents
                coveredByForms = saved[1].split(',').mapNotNull(Covered::restore)
                settingsFrom = HomeSection.entries.firstOrNull { it.name == saved.getOrNull(18) }?.let { page ->
                    saved.getOrNull(19)?.toBooleanStrictOrNull()?.let { page to it }
                }
                listed = HomeTab.entries.firstOrNull { it.name == saved.getOrNull(20) }
                formHidden = saved.getOrNull(21).toBoolean()
                listBeside = saved.getOrNull(22).toBoolean()
                restoredBeside = listBeside
                projectSearch = saved.getOrNull(23).orEmpty()
                searchesProjects = saved.getOrNull(24).toBoolean()
                below = saved.drop(25).chunked(4).filter { it.size == 4 && validResourceId(it[0]) }.foldRight(null as ChatBelow?) { chat, next ->
                    ChatBelow(chat[0], HomeSection.entries.firstOrNull { it.name == chat[1] }, chat[2].toBoolean(),
                        chat[3].takeIf(::validResourceId), next)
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
    // Invalidates the shared skill directory after a project skills change.
    onSkillsChanged: suspend () -> Unit = {},
    account: @Composable () -> Unit,
    onChat: (String) -> Unit,
    onProjectChat: (String) -> Unit = onChat,
    /** A row of the list was chosen. */
    onRow: (String) -> Unit = onChat,
    /** A chat below a project of the list was chosen. */
    onProjectRow: (String) -> Unit = onRow,
    onTake: (HomeTab) -> Unit = {},
    /** Leaves the workspace that lies over its chat in a wide window. */
    onBackToChat: (() -> Unit)? = null,
    onCreate: () -> Unit,
    onCreateAutomation: (() -> Unit)? = null,
    onCreateWorkspace: (() -> Unit)? = null,
    onSearch: ((String) -> Unit)? = null,
    conversation: ConversationFeed? = null,
    newChat: NewChat? = null,
    creator: WorkspaceCreator? = null,
    actions: ChatActionState = rememberChatActions(source),
    workspaces: (@Composable (LazyListState, Dp) -> Unit)? = null,
    // An open terminal takes the whole phone screen, and selected workspaces have their own bar.
    workspacesHideTabs: Boolean = false,
    settings: (@Composable (ScrollState, Dp) -> Unit)? = null,
    detail: (@Composable (Dp, @Composable (Boolean) -> Unit) -> Unit)? = null,
    signedIn: SignedIn? = null,
    onShow: (HomeTab) -> Unit = selection::show,
    /** Null where the deployment has no automations. */
    projectAutomations: (() -> LinkedAutomations)? = null,
) {
    val snapshot by Launcher.updates.collectAsState()
    val attentionSnapshot = signedIn?.let { signed ->
        snapshot?.takeIf { it.account == signed.session.account.preferenceKey }
    }
    var input by retain(source) { mutableStateOf("") }
    var searching by retain(source) { mutableStateOf(input.isNotEmpty()) }
    var search by retain(source) { mutableStateOf(input) }
    LaunchedEffect(input) {
        if (input.isNotBlank()) delay(500)
        search = input
    }
    val compactList = compactWindow()
    val query = ChatQuery(selection.filters, search)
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
    DisposableEffect(readId, source) {
        val open = readId
        onDispose { if (open != null) source.writes.marked(open, read = true) }
    }
    val needsYou by remember(attentionSnapshot, feed, source) {
        derivedStateOf { chatsThatNeedUser(attentionSnapshot, feed.rows.orEmpty(), source.userId, source.writes.readMarks, readId) }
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
    // The search of the project page is here, because a result that opens covers the page.
    var pageSearch by rememberSaveable(selection.projectPage) { mutableStateOf("") }
    var searchesPage by rememberSaveable(selection.projectPage) { mutableStateOf(false) }
    var pageSearched by remember(selection.projectPage) { mutableStateOf(pageSearch) }
    LaunchedEffect(selection.projectPage, pageSearch) {
        if (pageSearch.isNotBlank()) delay(500)
        pageSearched = pageSearch
    }
    val instructionsDrafts = retain(source) { ProjectInstructionsDrafts() }
    val pageAutomations = projectAutomations?.let { create -> selection.projectPage?.let { retain(it, source) { create() } } }
    // The project page's own chat feed. It sends only `archived:false` with its
    // project_id, like the web's project chats list (queries/chats.ts:1398-1423):
    // no source term, so it shows other members' chats too.
    // Hoisted so watch events and opens reach it while the page shows.
    @Composable
    fun projectFeed(id: String, search: String = ""): ChatFeed {
        val pageQuery = ChatQuery(ChatFilters(sources = emptyList()), search, id)
        return retain(pageQuery, source) { ChatFeed(pageQuery) { offset -> source.page(pageQuery, offset) } }
    }
    val projectExpansion = retain(source) { ProjectExpansion() }
    // The list of a wide window shows the same chats below the project.
    val projectFeeds = (projectExpansion.known + setOfNotNull(selection.projectPage)).associateWith { key(it) { projectFeed(it) } }
    val pageFeed = selection.projectPage?.let { if (pageSearched.isBlank()) projectFeeds[it] else projectFeed(it, pageSearched) }
    val openFeeds = (projectFeeds.values + listOfNotNull(pageFeed)).distinct()
    val currentProjectFeeds by rememberUpdatedState(openFeeds)
    var showsProjectChats by remember { mutableStateOf(false) }
    // The list looks for the open chat again each time it comes back.
    if (compactList || selection.place != HomeTab.Projects) SideEffect { projectExpansion.found(null) }
    DisposableEffect(projectExpansion) {
        // A turn or an unfolded phone makes the screen again, with this list at its start.
        projectExpansion.found(null)
        onDispose {}
    }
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
                currentProjectFeeds.forEach { it.refresh() }
                pins?.invalidate()
                active?.refresh()
            }, onUpdate = { event ->
                currentFeed.update(event)
                currentProjectFeeds.forEach { it.update(event) }
                if (event.changesProjectSummaries) pins?.invalidate()
                active?.update(event)
            })
        }
    }
    LaunchedEffect(lifecycle, feed) { lifecycle.repeatOnStart { feed.run() } }
    for (open in openFeeds) key(open) {
        val id = open.query.projectId
        val shows = open === pageFeed || showsProjectChats && open.query.search.isBlank() &&
            projects.any { it.id == id && projectExpansion.isExpanded(it.id) }
        if (shows) LaunchedEffect(lifecycle) { lifecycle.repeatOnStart { open.run() } }
        LaunchedEffect(readId) { open.viewing(readId) }
    }
    val openSummary by remember(conversation) { conversation?.view?.map { it.record?.summary } ?: flowOf(null) }.collectAsState(null)
    val openProject = selection.chatId.let { chat ->
        if (chat == null) selection.projectPage
        else (openFeeds + feed).firstNotNullOfOrNull { it.rows?.chat(chat)?.projectId } ?: openSummary?.takeIf { it.id == chat }?.projectId
    }
    if (!compactList) LaunchedEffect(selection.projectPage, selection.chatId, openProject) {
        projectExpansion.follow(selection.projectPage, selection.chatId, openProject)
    }
    val showsProjects = selection.managingProjects || selection.projectPage != null || selection.place == HomeTab.Projects
    // The title menu marks the projects too, at a calmer pace.
    LaunchedEffect(lifecycle, pins, showsProjects, projects.isEmpty()) {
        if (showsProjects || projects.isNotEmpty()) lifecycle.repeatOnStart { pins?.run(if (showsProjects) 1_000 else 5_000) }
    }
    // Opening and leaving a chat reads it, which no watch event reports.
    LaunchedEffect(selection.chatId) { pins?.invalidate() }
    LaunchedEffect(lifecycle, source, revision) {
        lifecycle.repeatOnStart {
            try {
                loadedProjects = source.projects()
                projectError = false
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
    ChatActionHost(actions, feed, openFeeds, pins, expansion, conversation, loadedProjects, projectError, { revision++ },
        onOpenWorkspace = ::openWorkspace, onLeave = {
            if (visible != null) {
                visible.endVisit()
                selection.close()
            }
        })
    val listState = key(query) { rememberLazyListState() }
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
                selection.stopCreating()
            }
            conversation != null -> {
                conversation.endVisit()
                selection.close()
                feed.refresh()
            }
            selection.projectPage != null -> selection.closeProject()
            selection.managingProjects -> onShow(HomeTab.Chats)
        }
    }
    @Composable
    fun chats(pane: Boolean, preview: Boolean) {
        ChatList(host, selection, input, { input = it }, onRow, query, feed, online, expansion, actions,
            projectError, now, listState, pane, onCreate, preview, refreshProjects = { revision++ }, signedIn = signedIn,
            searching = searching, onSearching = { searching = it })
    }
    @Composable
    fun emptySelection(width: Dp, preview: Boolean) {
        AgentPanes(width, false, list = { chats(it, preview) }, chat = {
            ChatStartPage(if (online) query.shown(feed.rows.orEmpty(), actions.pending) else emptyList(), now, actions, onChat, onCreate)
        })
    }
    fun openProject(id: String) {
        conversation?.endVisit()
        onTake(HomeTab.Projects)
        selection.openProject(id)
        if (!compactList) projectExpansion.expand(id)
    }
    @Composable
    fun projectsList() {
        if (!compactList) DisposableEffect(Unit) {
            showsProjectChats = true
            onDispose { showsProjectChats = false }
        }
        ProjectsScreen(source, pins, loadedProjects, projectError,
            feed, selection.projectsList, { revision++ }, onOpen = { openProject(it.id) },
            canCreate = canCreateProject, onCreate = { projectForm = FORM_CREATE },
            onEdit = { project -> projectForm = project.id },
            onDelete = { project -> projectDelete = project.id },
            onBack = ::back,
            search = PageSearch(selection.projectSearch, { selection.projectSearch = it }, R.string.projects_search,
                selection.searchesProjects, { selection.searchesProjects = it }),
            selected = (openProject ?: selection.projectPage).takeUnless { selection.creating },
            beside = selection.projectPage != null || selection.chatId != null,
            chats = if (compactList) null else ProjectChats(host, projectExpansion, projectFeeds, openProject,
                selection.chatId.takeUnless { selection.creating }, actions, onProjectRow))
    }
    @Composable
    fun BoxScope.snackbarHost() {
        SnackbarHost(actions.snackbar, Modifier.align(Alignment.BottomCenter).safeDrawingPadding()) {
            Snackbar(it, actionOnNewLine = it.visuals.actionLabel != null)
        }
    }
    KeyShortcuts {
        val next = it == KeyShortcut.NextChat
        if (!next && it != KeyShortcut.PreviousChat || selection.place != HomeTab.Chats || !selection.wide && showsProjects) return@KeyShortcuts false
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
            // Each section starts with its heading; compact lists also have their sticky header.
            val index = chatListItemIndex(groups.values.toList(), item, compactList)
            if (listState.layoutInfo.visibleItemsInfo.none { row -> row.key == item }) listState.requestScrollToItem(index)
            onRow(chat)
        }
        true
    }
    val panelOpen = visible != null && visible.git.panel.collectAsState().value != null && visible.view.collectAsState().value.record != null
    val projectName = remember(loadedProjects) { loadedProjects.orEmpty().associate { it.id to it.name }::get }
    CompositionLocalProvider(LocalProjectName provides projectName) {
    HomeSections(selection, listState, workspaceList, settingsScroll, workspaces, settings,
        onSearch = onSearch,
        onDetailBack = if (form != null || conversation != null || selection.projectPage != null || selection.managingProjects) ::back else null,
        hidesTabs = workspacesHideTabs,
        previewChats = { emptySelection(it, preview = true) },
        account = account,
        needsYou = needsYou,
        offersAutomations = signedIn?.showsAutomations == true,
        onShow = onShow,
        panelOpen = panelOpen,
        agentsList = { place ->
            Box(Modifier.fillMaxSize()) {
                if (place == HomeTab.Projects) projectsList() else chats(pane = true, preview = false)
                if (selection.section != HomeSection.Agents) snackbarHost()
            }
        },
        column = {
            val widths = LocalPaneWidths.current
            val place = selection.place
            val view = visible?.view?.collectAsState()?.value
            val chat = view?.record?.summary
            val shares = chat != null && chat.id !in actions.pending && rememberShares(source, chat)
            SideColumn(place, account,
                onRail = widths::toggleRail.takeIf { !widths.railOpen && selection.withoutList },
                running = view?.workspace?.status == BuildStatus.Running,
                onWorkspace = view?.record?.workspaceId?.let { id -> { openWorkspace(id) } },
                onBackToChat = onBackToChat,
                onShare = if (shares) ({ actions.show(chat.id, ChatAction.Share) }) else null,
                onCreate = when (place) {
                    HomeTab.Chats -> onCreate
                    HomeTab.Projects -> ({ projectForm = FORM_CREATE }).takeIf { canCreateProject }
                    // A form on the screen closes by itself first, which asks about its changes.
                    HomeTab.Automate -> onCreateAutomation.takeIf {
                        online && (signedIn?.automationForms?.open == null || selection.formHidden || selection.section != HomeSection.Settings)
                    }
                    HomeTab.Workspaces -> onCreateWorkspace.takeIf { online }
                    null -> null
                },
                preview = widths.fullPreview)
        }) { width ->
        val list: @Composable (Boolean) -> Unit = { pane ->
            if (selection.managingProjects) projectsList() else chats(pane, preview = false)
        }
        Box(Modifier.fillMaxSize()) {
            when {
                form != null -> AgentPanes(width, true, list, chat = { NewChatScreen(form, projects, creator = creator,
                    entry = selection.creatingProjectId?.let { id -> loadedProjects.orEmpty().firstOrNull { it.id == id } },
                    build = selection.debugBuild,
                    onCreated = { id, speaking ->
                        feed.refresh()
                        if (selection.creatingProjectId != null) onProjectChat(id) else onChat(id)
                        if (speaking) selection.speakingChat = id
                    }, onBack = ::back) })
                conversation != null -> {
                    val unread = remember(feed.rows) { feed.rows.orEmpty().count { it.unread } }
                    key(conversation.id) {
                        CompositionLocalProvider(LocalChatProject provides ChatProjectLink(
                            name = { id -> loadedProjects.orEmpty().firstOrNull { it.id == id }?.name },
                            open = selection::openProjectOfChat)) {
                            ConversationRoute(conversation, ::back, actions, width, list, unread,
                                if (selection.projectPage != null) onProjectChat else onChat,
                                onOpenWorkspace = ::openWorkspace, speaking = selection.speakingChat == conversation.id,
                                onSpeaking = { selection.speakingChat = null }, onOpenAutomation = selection::openAutomation,
                                fromPage = selection.covers)
                        }
                    }
                }
                selection.managingProjects || selection.projectPage != null -> AgentPanes(width, selection.projectPage != null, list, chat = { split ->
                    if (selection.projectPage == null) EmptyPane(R.string.projects_choose)
                    else key(selection.projectPage) {
                        ProjectPage(host, source, actions, pins, loadedProjects, projectError, { revision++ }, pageFeed,
                            PageSearch(pageSearch, { pageSearch = it }, R.string.projects_page_search, searchesPage, { searchesPage = it }),
                            instructionsDrafts,
                            pageAutomations, selection::openAutomation,
                            onChat = onProjectChat, onNewChat = { project ->
                                selection.creatingProjectId = project.id
                                selection.creating = true
                            }, onEdit = { project -> projectForm = project.id },
                            onDelete = { project -> projectDelete = project.id },
                            onSkillsChanged = onSkillsChanged,
                            onBack = ::back, beside = split && !selection.covers, covers = !compactList && selection.covers)
                    }
                })
                detail != null -> detail(width, list)
                else -> emptySelection(width, preview = false)
            }
            snackbarHost()
        }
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
            if (model.isCreate && selection.place == HomeTab.Projects) openProject(saved.id)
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
                    selection.projectDeleted(project.id)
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

internal fun chatListItemIndex(
    sections: List<List<ChatSummary>>,
    item: String,
    compact: Boolean,
): Int {
    val index = sections.flatMap { rows -> listOf<String?>(null) + rows.map { it.id } }.indexOf(item)
    if (index < 0) return -1
    return index + if (compact) 1 else 0
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
private fun ChatList(
    host: String,
    selection: ChatSelection,
    input: String,
    onInput: (String) -> Unit,
    onChat: (String) -> Unit,
    query: ChatQuery,
    feed: ChatFeed,
    online: Boolean,
    expansion: SubagentExpansion,
    actions: ChatActionState,
    projectError: Boolean,
    now: Instant,
    listState: LazyListState,
    pane: Boolean,
    onCreate: () -> Unit,
    preview: Boolean,
    refreshProjects: () -> Unit,
    signedIn: SignedIn? = null,
    searching: Boolean = false,
    onSearching: (Boolean) -> Unit = {},
) {
    var filtering by remember { mutableStateOf(false) }
    val scroll = if (preview) listState.previewCopy() else listState
    LaunchedEffect(scroll.isScrollInProgress) { if (scroll.isScrollInProgress) actions.swiped = null }
    val pending = actions.pending.toMap()
    val chats = remember(feed.rows, pending) {
        feed.rows?.let { rows -> query.shown(rows, pending) }
    }
    val groups = remember(chats, now, query.filters.groupBy) {
        grouped(chats.orEmpty(), now.atZone(ZoneId.systemDefault()).toLocalDate(), query.filters.groupBy, actions.source.userId)
    }
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val offline = !online
    fun missing(row: ChatSummary) = offline && feed.kept?.let { row.id !in it } == true
    val filtersAndStatus: @Composable () -> Unit = {
        if (feed.failed || projectError || offline) {
            Row(Modifier.padding(horizontal = rowMargin() + rowInset), verticalAlignment = Alignment.CenterVertically) {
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
        if (offline) signedIn?.let { LockedCopies(it, Modifier.padding(horizontal = rowMargin() + rowInset)) }
    }
    Column(Modifier.fillMaxSize().pageInsets()) {
        PageHeader(
            R.string.home_agents,
            PageSearch(input, onInput, R.string.toolbar_search, searching, onSearching),
            PageFilter(R.string.page_filter_chats, selection.filters.modifiedCount > 0) { filtering = true },
            preview,
        )
        if (filtering) ChatFilterSheet(selection.filters, { selection.filters = it }) { filtering = false }
        if (pane) filtersAndStatus()
        PullToRefreshBox(isRefreshing = feed.refreshing, onRefresh = {
            feed.refresh()
            refreshProjects()
        }, modifier = Modifier.fillMaxSize()) {
            val margin = rowMargin()
            LazyColumn(Modifier.fillMaxSize(), state = scroll,
                contentPadding = PaddingValues(bottom = if (pane) 12.dp else 84.dp)) {
                if (!pane) {
                    stickyHeader(key = "chat-filters") {
                        Column(Modifier.fillMaxWidth().background(colors.surfacePrimary)) { filtersAndStatus() }
                    }
                }
                if (chats == null && !feed.failed) {
                    items(6) { RowPlaceholder(20.dp) }
                }
                fun section(heading: Int, rows: List<ChatSummary>) {
                    item(key = heading) { ListHeading(heading) }
                    items(rows, key = { it.id }) { row ->
                        Column(Modifier.padding(horizontal = margin).alpha(if (missing(row)) 0.6f else 1f)) {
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
                        Column(Modifier.fillParentMaxWidth().padding(horizontal = margin + rowInset).padding(vertical = 48.dp),
                            horizontalAlignment = Alignment.CenterHorizontally) {
                            val filtered = query != ChatQuery()
                            Text(stringResource(if (filtered) R.string.chat_no_matches else R.string.chat_none), style = type.body)
                            if (query.searchesText) Text(stringResource(R.string.chat_search_recent), Modifier.padding(top = 8.dp),
                                style = type.caption, color = colors.contentSecondary, textAlign = TextAlign.Center)
                            if (filtered) TextButton(onClick = {
                                // The web's "Clear filters" keeps archive status and group-by
                                // (ChatsPanel.tsx:475-483) and resets Source to the default.
                                selection.filters = ChatFilter.All.apply(
                                    ChatFilters(archived = selection.filters.archived, groupBy = selection.filters.groupBy))
                                onInput("")
                            }) { Text(stringResource(R.string.chat_clear)) }
                        }
                    }
                }
                for ((heading, rows) in groups) if (heading != R.string.chat_pinned) section(heading, rows)
                if (query.cut(feed.rows?.size ?: 0)) item(key = "first-results") {
                    Text(stringResource(R.string.chat_search_first), Modifier.fillMaxWidth().padding(16.dp),
                        style = type.caption, color = colors.contentSecondary, textAlign = TextAlign.Center)
                }
                if (!preview && feed.nextOffset != null && !feed.failed && !feed.refreshing) {
                    item(key = "more") {
                        LaunchedEffect(feed, feed.nextOffset) { feed.more() }
                        Box(Modifier.fillMaxWidth().padding(horizontal = margin + rowInset).padding(16.dp),
                            contentAlignment = Alignment.Center) { CoderSpinner() }
                    }
                }
                if (feed.complete) item(key = "archived") {
                    val archived = query.filters.archived
                    Box(Modifier.fillMaxWidth().padding(horizontal = margin + rowInset).padding(top = 8.dp), contentAlignment = Alignment.Center) {
                        TextButton(onClick = { selection.filters = selection.filters.selectArchived(active = archived) }) {
                            Text(stringResource(if (archived) R.string.chat_view_active else R.string.chat_view_archived))
                        }
                    }
                }
            }
            if (!pane) CreateButton(HomeTab.Chats, Modifier.align(Alignment.BottomEnd).padding(16.dp), onCreate)
        }
    }
}

@Composable
internal fun CreateButton(place: HomeTab, modifier: Modifier, onClick: () -> Unit) {
    // The column at the end of a wide window has it.
    if (LocalWideHeader.current != null) return
    val (icon, label) = place.createButton()
    FloatingActionButton(onClick, modifier, shape = CircleShape,
        containerColor = CoderTheme.colors.surfaceInvert, contentColor = CoderTheme.colors.contentInvert) {
        Icon(painterResource(icon), stringResource(label))
    }
}

/** A row of a group that has a line around all its rows. */
@Composable
internal fun Modifier.listCard(first: Boolean, last: Boolean, radius: Dp): Modifier {
    val color = CoderTheme.colors.borderDefault
    val top = if (first) radius else 0.dp
    val bottom = if (last) radius else 0.dp
    return clip(RoundedCornerShape(top, top, bottom, bottom)).drawWithContent {
        drawContent()
        val line = 1.dp.toPx()
        val corner = radius.toPx()
        // The ends that other rows continue are outside the clip.
        val from = if (first) line / 2 else -2 * corner
        val to = if (last) size.height - line / 2 else size.height + 2 * corner
        drawRoundRect(color, Offset(line / 2, from), Size(size.width - line, to - from),
            CornerRadius(corner - line / 2), Stroke(line))
    }
}

/** The name of a project for the rows of chats. */
internal val LocalProjectName = compositionLocalOf<(String) -> String?> { { null } }

@Composable
internal fun ChatItem(row: ChatSummary, now: Instant, onChat: (String) -> Unit, actions: ChatActionState,
    expansion: SubagentExpansion?, pane: Boolean, selectedId: String?, moves: PinMoves = PinMoves.none,
    cost: String? = null, costNote: String? = null, listRow: Boolean = true,
    stale: Boolean = false, kept: Set<String>? = null, showsProject: Boolean = true,
    /** How much further in the content starts. The fill stays as wide as that of other rows. */
    indent: Dp = 0.dp) {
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
        if (row.additions > 0 || row.deletions > 0) lineCountsText(row.additions, row.deletions, bright = true) else null,
        row.openPr, row.mergedPr, row.projectId?.takeIf { showsProject && row.parentId == null }?.let { LocalProjectName.current(it) }, cost = cost, costNote = costNote, shared = row.shared,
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
        Row(Modifier.flatRow(current), verticalAlignment = Alignment.CenterVertically) {
            LiveRow(content, Modifier.weight(1f).then(modifier).padding(start = indent)) { ChatRow(it, hasDisclosure = expanded != null) }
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
        row.children.forEach { child -> key(child.id) { ChatItem(child, now, onChat, actions, null, pane, selectedId, listRow = listRow,
            stale = stale, kept = kept, indent = indent) } }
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
