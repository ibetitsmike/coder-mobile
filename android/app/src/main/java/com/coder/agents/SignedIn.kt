package com.coder.agents

import com.coder.agents.automations.automationOrganizations
import com.coder.agents.automations.automationCreateOrganizations
import com.coder.agents.automations.automationsOffered
import com.coder.agents.automations.automationsShown
import com.coder.agents.conversation.modelCatalog
import android.app.Application
import android.content.SharedPreferences
import android.widget.Toast
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import com.coder.agents.alerts.AgentAlerts
import com.coder.agents.automations.AutomationActs
import com.coder.agents.automations.AutomationFeed
import com.coder.agents.automations.AutomationForms
import com.coder.agents.automations.LinkedAutomations
import com.coder.agents.auth.SavedCopies
import com.coder.agents.auth.Session
import com.coder.agents.auth.coderHttp
import com.coder.agents.auth.appLockKey
import com.coder.agents.auth.keepChatsKey
import com.coder.agents.auth.optionalRequest
import com.coder.agents.auth.send
import com.coder.agents.auth.themeKey
import com.coder.agents.chats.ChatQuery
import com.coder.agents.chats.decodeChatPage
import com.coder.agents.chats.ownRootChats
import com.coder.agents.chats.DeploymentChats
import com.coder.agents.chats.ProjectPins
import com.coder.agents.chats.SavedChats
import com.coder.agents.conversation.ChatDraftStore
import com.coder.agents.conversation.CompactionModel
import com.coder.agents.conversation.Composer
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.FavoriteModels
import com.coder.agents.conversation.PersonalInstructions
import com.coder.agents.conversation.PreviewSupport
import com.coder.agents.conversation.previewModel
import com.coder.agents.conversation.watchPreview
import com.coder.agents.conversation.UsageFeed
import com.coder.agents.conversation.owned
import com.coder.agents.conversation.WorkspaceToolLogs
import com.coder.agents.conversation.NewChat
import com.coder.agents.conversation.NewChatRequests
import com.coder.agents.conversation.models
import com.coder.agents.conversation.ProviderKeyWrites
import com.coder.agents.conversation.RecentModels
import com.coder.agents.conversation.SettingsRows
import com.coder.agents.conversation.SkillDirectory
import com.coder.agents.files.FileTransfers
import com.coder.agents.files.FilesHost
import com.coder.agents.files.hasFiles
import com.coder.agents.files.transferBlock
import com.coder.agents.files.workspaceFiles
import com.coder.agents.files.workspaceChanges
import com.coder.agents.git.DiffStyle
import com.coder.agents.terminal.PtyRoute
import com.coder.agents.terminal.TerminalHost
import com.coder.agents.terminal.TerminalTarget
import com.coder.agents.terminal.newSessionId
import com.coder.agents.workspaces.DefaultScheduleModel
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceAgent
import com.coder.agents.workspaces.WorkspaceBuilds
import com.coder.agents.workspaces.WorkspaceController
import com.coder.agents.workspaces.WorkspaceCreator
import com.coder.agents.workspaces.WorkspaceCreation
import com.coder.agents.workspaces.WorkspaceTemplates
import com.coder.agents.workspaces.WorkspaceQuery
import com.coder.agents.workspaces.WorkspaceRequests
import com.coder.agents.workspaces.SavedWorkspaces
import com.coder.agents.workspaces.PendingStarts
import com.coder.agents.workspaces.PortProtocolPreference
import com.coder.agents.workspaces.WorkspaceDetailFeed
import com.coder.agents.workspaces.WorkspaceProxies
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONArray
import org.json.JSONObject
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.mapNotNull
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

private const val keptFeeds = 4
private const val automationsOfferedKey = "automations-offered"

/**
 * What one window shows and edits on its own. The windows of an account share the rest: a chat
 * open in two windows has one stream and one draft.
 */
internal class Home(
    val workspaces: WorkspaceController,
    val workspaceDetail: WorkspaceDetailFeed,
    val newChat: NewChat,
    val search: JumpSearch,
    val newWorkspace: WorkspaceCreator, val chatWorkspace: WorkspaceCreator,
) {
    var alerts: Job? = null
}

internal class SignedIn(
    val session: Session,
    val prefs: SharedPreferences,
    private val scope: CoroutineScope,
    application: Application,
    private val savedDrafts: ChatDraftStore,
) {
    val writes = ProviderKeyWrites()
    var appearance by mutableStateOf(Appearance.entries.firstOrNull { it.name == prefs.getString(themeKey, null) } ?: Appearance.System)
        private set

    var lockEnabled by mutableStateOf(prefs.getBoolean(appLockKey, false))
        private set

    var keepsChats by mutableStateOf(prefs.getBoolean(keepChatsKey, true))
        private set

    /** Windows on screen past the app lock. One opened from them needs no second unlock. */
    var unlockedWindows = 0
        private set

    fun windowUnlocked() {
        unlockedWindows++
        if (unlockedWindows == 1 && keepsChats) {
            copies?.open()
            retryCopies()
        }
    }

    fun retryCopies() {
        scope.launch { copies?.retry() }
    }

    fun windowLeft() {
        unlockedWindows--
        if (unlockedWindows == 0) closeCopies()
    }

    fun lock(value: Boolean) {
        if (lockEnabled == value) return
        lockEnabled = value
        prefs.edit { putBoolean(appLockKey, value) }
        if (!value) chats.attentionChanges.trySend(Unit)
    }

    fun keepChats(value: Boolean) {
        if (keepsChats == value) return
        keepsChats = value
        prefs.edit { putBoolean(keepChatsKey, value) }
        if (value) copies?.open() else scope.launch { copies?.deleteAll() }
    }

    fun choose(value: Appearance) {
        appearance = value
        if (session.demo == null) prefs.edit { putString(themeKey, value.name) }
    }

    private val demoChoices = session.demo?.let { ConcurrentHashMap<String, String>() }
    private val read: (String) -> String? = { if (demoChoices == null) prefs.getString(it, null) else demoChoices[it] }
    private val save: (String, String?) -> Unit = { key, value ->
        if (demoChoices == null) prefs.edit { putString(key, value) }
        else if (value == null) demoChoices.remove(key) else demoChoices[key] = value
    }
    val usage = UsageFeed(session)
    val proxies = WorkspaceProxies(session, read, save)
    val settingsRows = SettingsRows(session)
    /** Null until the deployment has answered. */
    var supportLinks by mutableStateOf<List<SupportLink>?>(null)
        private set
    val automations: AutomationFeed? = if (session.demo == null) AutomationFeed(
        session.account.origin,
        send = session::request,
        organizations = { automationOrganizations(session) },
    ) else null
    val automationActs: AutomationActs? = automations?.let {
        AutomationActs(it, send = session::request, scope = scope)
    }
    val defaultSchedule = DefaultScheduleModel(session, writes) { Toast.makeText(application, it, Toast.LENGTH_SHORT).show() }
    val skills = SkillDirectory(session)
    /** Here, so that text that is not saved stays when another page takes the place of Settings. */
    val instructions = PersonalInstructions(session)
    val compaction = CompactionModel(session)
    private val pages = WorkspaceRequests(session.account.origin)
    private val terminalFor: ((String, TerminalTarget) -> TerminalHost)? =
        if (session.demo != null) null else { title, target -> TerminalHost(title, target, session, scope, proxies = proxies) }
    val fileTransfers = FileTransfers(scope)
    private val readAsset: (String) -> ByteArray = { name -> application.assets.open(name).use { it.readBytes() } }
    private val filesFor: ((Workspace, WorkspaceAgent) -> FilesHost)? =
        if (session.demo != null) null else { workspace, agent ->
            val route = PtyRoute(session, newSessionId(), coderHttp, proxies)
            val files = workspaceFiles(session, workspace.id, agent.id, scope,
                read = readAsset, route = route)
            val changes = workspaceChanges(session, workspace.id, agent.id, scope,
                read = readAsset, route = route)
            FilesHost(workspace.id, agent.id,
                if (workspace.agents.size > 1) agent.name else workspace.name,
                agent.hasFiles, files, { host -> transferBlock(session, workspace, host) }, scope, fileTransfers,
                changes = changes,
                origin = session.account.origin,
                otherWorkspaceName = if (workspace.ownerId == session.account.id) null
                    else "${workspace.ownerName}/${workspace.name}")
        }
    private var experiments by mutableStateOf<Set<Any>?>(null)
    val experimentsKnown: Boolean
        get() = experiments != null
    val offersAutomations: Boolean
        get() = automationsOffered(experiments, automations != null)
    /** What the deployment said last time counts until it has answered, so the bar does not change at every start. */
    val showsAutomations: Boolean
        get() = automationsShown(session.demo != null || experimentsKnown, offersAutomations, read(automationsOfferedKey))
    private val previewSupport = if (session.demo != null) null else PreviewSupport(session.account.id,
        { experiments?.contains("open-preview") == true }, ::loadExperiments,
        watch = { target, refresh -> session.watchPreview(target, refresh) }) { target -> previewModel(session, scope, target) }
    var createsChats by mutableStateOf<Boolean?>(null)
        private set
    /** Whether a failed build offers an agent (canDebugWithAgents, WorkspaceBuildFailedAlert.tsx:22-23). */
    val debugsBuilds get() = createsChats == true && experiments?.contains("enable-ai-workspace-debug") == true
    val pendingStarts = PendingStarts(session.account.id, read, save)
    private val builds = WorkspaceBuilds(session.account.origin, starts = pendingStarts, send = session::request)
    private val creation = WorkspaceCreation(session.account.origin, session.account.id, send = session::request)
    val templates = WorkspaceTemplates(session.account.origin, session.account.id, read, save, send = session::request)
    private val portProtocol = PortProtocolPreference(read, save)
    private val diffStyle = DiffStyle(read, save)
    private val recentModels = RecentModels(session.account.id, read, save)
    private val favoriteModels = FavoriteModels(session, scope)
    private val homes = mutableListOf<Home>()
    private val copies = if (session.demo != null) null else SavedCopies.of(application, session.account)
    private val savedChats = copies?.let { SavedChats(it) }
    private val savedWorkspaces = copies?.let { SavedWorkspaces(it) }
    /** The main window's. */
    val home = newHome()
    val workspaceLogs = WorkspaceToolLogs(session, builds)
    val alerts = if (session.demo == null) AgentAlerts(application, session, prefs, scope, home.workspaces) else null
    private val shares = ShareTargets(application)
    val chats = DeploymentChats(session, { chat, kind -> alerts?.observe(chat, kind) },
        onWatch = { alerts?.watch(it) },
        waiting = { flags, live -> alerts?.waiting(flags, live) },
        savedChats = savedChats,
        onArchived = { shares.forget(session.account.windowKey, it) },
        knownWaiting = { id -> Launcher.updates.value?.waiting.orEmpty().any { it.id == id } })
    val automationForms: AutomationForms? = automations?.let { feed ->
        val origin = session.account.origin
        val viewer = session.account.id
        AutomationForms(
            feed,
            send = session::request,
            scope = scope,
            viewer = viewer,
            canCreate = { automationCreateOrganizations(session, feed, viewer) },
            models = { session.modelCatalog(it) },
            projects = chats::projects,
            chats = { _, offset, search ->
                val body = session.get(origin.ownRootChats(offset, search))
                decodeChatPage(body, search = search.isNotBlank(), archived = false)
            },
        )
    }
    val pins = ProjectPins(session)
    private val drafts = ConcurrentHashMap<String, Composer>()
    val copiesUnavailable: StateFlow<Boolean> = copies?.unavailable ?: MutableStateFlow(false)
    val copiesLocked: StateFlow<Boolean> = copies?.keyLocked ?: MutableStateFlow(false)
    val copiesReopened: StateFlow<Int> = copies?.reopened ?: MutableStateFlow(0)
    // The chats used last, which is the order of the map.
    private val feeds = LinkedHashMap<String, ConversationFeed>(16, 0.75f, true)

    init {
        home.workspaces.resume()
        scope.launch {
            copies?.attemptRefused?.collect { refused ->
                if (refused) retryCopies()
            }
        }
    }

    internal suspend fun loadExperiments() {
        if (experiments == null) {
            experiments = optionalRequest {
                val enabled = JSONArray(session.get(session.account.origin.resolve("/api/v2/experiments")!!))
                List(enabled.length(), enabled::get).toSet()
            }
            if (experiments != null) save(automationsOfferedKey, offersAutomations.toString())
        }
    }

    suspend fun loadSupportLinks() {
        if (supportLinks == null) supportLinks = optionalRequest { decodeSupportLinks(session.get(session.account.origin.appearance())) }
    }

    /** What the workspaces offer for chats. */
    suspend fun loadChatAccess() {
        if (createsChats == null) createsChats = optionalRequest {
            JSONObject(session.request(NewChatRequests(session.account.origin).permissions())).getBoolean("createChat")
        }
        if (session.demo == null) loadExperiments()
    }

    /** Offers the open chat in the share sheet while it is the user's own and not archived. */
    suspend fun suggestShares(feed: ConversationFeed) {
        if (session.demo != null || lockEnabled) return
        feed.view.mapNotNull { view -> view.record?.let { it.title to (view.owned && !it.archived) } }.distinctUntilChanged().collect { (title, offered) ->
            if (offered) shares.offer(session.account.windowKey, feed.id, title) else shares.forget(session.account.windowKey, feed.id)
        }
    }

    /** The deployment counts these. Nothing waits for it. */
    fun reportBuildDebug(build: String) {
        scope.launch { optionalRequest { session.request(builds.requests.debugEvent(build)) } }
    }

    fun linkedAutomations() = LinkedAutomations(session.account.origin, session::request, online = { session.online.value })

    fun conversation(id: String): ConversationFeed = feeds[id] ?: ConversationFeed(session, id, drafts = drafts, preference = read,
        save = save, proxies = proxies, skillDirectory = skills, savedDrafts = savedDrafts, copies = copies, writes = writes, compaction = compaction,
        onCopied = { savedChats?.opened(it) },
        costVisible = chats::showsCost, chatCost = chats::chatCost, automationOffers = { offersAutomations },
        terminalFor = terminalFor, portProtocol = portProtocol, diffStyle = diffStyle, recentModels = recentModels, favoriteModels = favoriteModels, previewSupport = previewSupport, uploadScope = scope).also {
        // A chat that a window shows stays, or that window and the next one to open it would each have their own.
        feeds.values.filter { feed -> feed.windows == 0 && !feed.uploading }.dropLast(keptFeeds - 1).forEach(::drop)
        feeds[id] = it
    }

    private fun drop(feed: ConversationFeed) {
        feeds.remove(feed.id)
        feed.cancelUploads()
        feed.terminals?.disconnect()
        feed.previews?.disconnect()
    }

    fun openHome() = newHome().also { it.alerts = alerts?.watch(it.workspaces) }

    private fun newHome(): Home {
        val workspaces = WorkspaceController(session.account.id, builds, scope, terminalFor,
            filesFor = filesFor, choicesFor = { pages.choices(session::request) }) { query ->
            pages.feed(query, savedWorkspaces, session::request)
        }
        return Home(workspaces,
            WorkspaceDetailFeed(session, builds.requests, regions = proxies.region, protocol = portProtocol),
            NewChat(session, read, skills, writes, savedDrafts, scope, recentModels, favoriteModels, save),
            JumpSearch(chats = { chats.page(ChatQuery(search = it), 0).rows },
                workspaces = { pages.load(WorkspaceQuery(search = it), 0, session::request).rows }),
            WorkspaceCreator(templates, creation, scope, workspaces::changed),
            WorkspaceCreator(templates, creation, scope, workspaces::changed)).also(homes::add)
    }

    fun closeHome(home: Home) {
        home.alerts?.cancel()
        home.newWorkspace.close()
        home.chatWorkspace.close()
        scope.launch {
            home.workspaces.finish()
            homes -= home
        }
    }

    private fun closeCopies() {
        val visits = feeds.values.toList()
        // The chats write their copies first, but the key never stays longer than this, also when closing the app cancels the scope.
        scope.launch {
            try { withTimeoutOrNull(2_000) { visits.forEach { it.visitEnded() } } } finally {
                if (unlockedWindows == 0) withContext(NonCancellable) { copies?.close() }
            }
        }
    }

    fun close() {
        fileTransfers.cancel()
        automationForms?.close()
        alerts?.close()
        homes.toList().forEach { it.newWorkspace.close(); it.chatWorkspace.close(); it.workspaces.cancel() }
        writes.cancel()
        closeCopies()
        feeds.values.toList().forEach(::drop)
    }
}
