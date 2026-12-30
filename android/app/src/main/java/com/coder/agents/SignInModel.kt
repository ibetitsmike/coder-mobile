package com.coder.agents

import android.app.Application
import android.content.Intent
import android.content.SharedPreferences
import android.widget.Toast
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.core.content.edit
import androidx.core.net.toUri
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.coder.agents.alerts.AgentAlerts
import com.coder.agents.automations.AutomationActs
import com.coder.agents.automations.AutomationFeed
import com.coder.agents.automations.AutomationForms
import com.coder.agents.automations.canCreate as automationCanCreate
import com.coder.agents.auth.Account
import com.coder.agents.auth.CredentialStore
import com.coder.agents.auth.DeploymentDiscovery
import com.coder.agents.auth.Deployments
import com.coder.agents.auth.deploymentOrigin
import com.coder.agents.auth.Endpoints
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.RecentDeployments
import com.coder.agents.auth.SavedCopies
import com.coder.agents.auth.SavedSessions
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.auth.StartGuard
import com.coder.agents.auth.coderHttp
import com.coder.agents.auth.cleanupOldAccountFiles
import com.coder.agents.auth.appLockKey
import com.coder.agents.auth.callbackUri
import com.coder.agents.auth.draftsKey
import com.coder.agents.auth.deploymentUnreachable
import com.coder.agents.auth.keepChatsKey
import com.coder.agents.auth.registrationKey
import com.coder.agents.auth.optionalRequest
import com.coder.agents.auth.preferences
import com.coder.agents.auth.send
import com.coder.agents.auth.sessionToken
import com.coder.agents.auth.themeKey
import com.coder.agents.chats.ChatQuery
import com.coder.agents.chats.decodeChatPage
import com.coder.agents.chats.ownRootChats
import com.coder.agents.chats.DeploymentChats
import com.coder.agents.chats.ProjectPins
import com.coder.agents.chats.ProjectScopeStore
import com.coder.agents.chats.SavedChats
import com.coder.agents.conversation.ChatDraftStore
import com.coder.agents.conversation.ModelCatalog
import com.coder.agents.conversation.Composer
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.FavoriteModels
import com.coder.agents.conversation.PreviewSupport
import com.coder.agents.conversation.previewModel
import com.coder.agents.conversation.previewProfileName
import com.coder.agents.conversation.watchPreview
import com.coder.agents.conversation.UsageFeed
import com.coder.agents.conversation.owned
import com.coder.agents.conversation.WorkspaceToolLogs
import com.coder.agents.conversation.NewChat
import com.coder.agents.conversation.NewChatRequests
import com.coder.agents.conversation.models
import com.coder.agents.conversation.ProviderKeyWrites
import com.coder.agents.conversation.RecentModels
import com.coder.agents.conversation.RunningUploads
import com.coder.agents.conversation.SettingsRows
import com.coder.agents.conversation.SkillDirectory
import com.coder.agents.demo.DemoServer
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
import com.coder.agents.ui.PreviewProfiles
import com.coder.agents.wire.Organization
import com.coder.agents.wire.decodeOrganizations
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
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.HttpUrl
import org.json.JSONArray
import org.json.JSONObject
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.mapNotNull
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import net.openid.appauth.AuthorizationRequest
import net.openid.appauth.AuthorizationResponse
import net.openid.appauth.AuthorizationServiceConfiguration
import net.openid.appauth.ResponseTypeValues

private const val keptFeeds = 4

internal enum class Appearance { System, Light, Dark }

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

internal fun automationsOffered(experiments: Set<Any>?, hasFeed: Boolean): Boolean =
    experiments?.contains("chat-automations") == true && hasFeed

internal suspend fun automationOrganizations(session: Session): List<Organization> =
    decodeOrganizations(session.get(NewChatRequests(session.account.origin).organizations))

internal suspend fun automationCreateOrganizations(
    session: Session,
    feed: AutomationFeed,
    viewer: String,
): List<Organization> {
    val organizations = feed.organizations
    val available = if (organizations.isEmpty()) automationOrganizations(session) else organizations
    if (available.isEmpty()) return emptyList()
    val answer = JSONObject(session.request(
        automationCanCreate(session.account.origin, viewer, available.map { it.id }),
    ))
    return available.filter { answer.optBoolean("$viewer:${it.id}:create") }
}

internal class SignedIn(
    val session: Session,
    val prefs: SharedPreferences,
    private val scope: CoroutineScope,
    application: Application,
    val savedDrafts: ChatDraftStore,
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
    val projectScope = ProjectScopeStore(read, save)
    private val pages = WorkspaceRequests(session.account.origin)
    private val terminalFor: ((String, TerminalTarget) -> TerminalHost)? =
        if (session.demo != null) null else { title, target -> TerminalHost(title, target, session, scope, proxies = proxies) }
    val fileTransfers = FileTransfers(scope)
    private val filesFor: ((Workspace, WorkspaceAgent) -> FilesHost)? =
        if (session.demo != null) null else { workspace, agent ->
            val route = PtyRoute(session, newSessionId(), coderHttp, proxies)
            val files = workspaceFiles(session, workspace.id, agent.id, scope,
                read = { name -> application.assets.open(name).use { it.readBytes() } }, route = route)
            val changes = workspaceChanges(session, workspace.id, agent.id, scope,
                read = { name -> application.assets.open(name).use { it.readBytes() } }, route = route)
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
        onArchived = { shares.forget(session.account.windowKey, it) })
    val automationForms: AutomationForms? = automations?.let { feed ->
        val origin = session.account.origin
        val viewer = session.account.id
        AutomationForms(
            feed,
            send = session::request,
            scope = scope,
            viewer = viewer,
            canCreate = { automationCreateOrganizations(session, feed, viewer) },
            models = { organization ->
                ModelCatalog.decode(session.get(origin.models(organization)), organization,
                    includeUnavailable = false)
            },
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
        if (experiments == null) experiments = optionalRequest {
            val enabled = JSONArray(session.get(session.account.origin.resolve("/api/v2/experiments")!!))
            List(enabled.length(), enabled::get).toSet()
        }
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

    fun conversation(id: String): ConversationFeed = feeds[id] ?: ConversationFeed(session, id, drafts = drafts, preference = read,
        save = save, proxies = proxies, skillDirectory = skills, savedDrafts = savedDrafts, copies = copies, writes = writes,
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

internal enum class SelectionDecision { NothingToDo, Refused, Switch }

internal fun selectionDecision(
    busy: Boolean,
    openAccount: Account?,
    account: Account,
    choices: Deployments,
): SelectionDecision = when {
    !busy && openAccount === account -> SelectionDecision.NothingToDo
    busy || account !in choices.others -> SelectionDecision.Refused
    else -> SelectionDecision.Switch
}

internal class SignInModel(application: Application) : AndroidViewModel(application) {
    private val store = CredentialStore(application)
    private val oauth = OAuth()
    val discovery = DeploymentDiscovery()
    var signedIn by mutableStateOf<SignedIn?>(null)
        private set
    // The demo never occupies the saved deployment slot or participates in launcher sync.
    var demo by mutableStateOf<SignedIn?>(null)
        private set
    private val session get() = signedIn?.session
    private val saved = SavedSessions.get(application)
    private val previewProfiles = PreviewProfiles(application)
    val deployments get() = saved.deployments
    private var removing by mutableStateOf(emptyList<Account>())
    /** The saved deployments without those that are being removed, which can wait for a token refresh. */
    val choices get() = Deployments(deployments.active, deployments.others - removing)
    var adding by mutableStateOf(false)
        private set
    var loading by mutableStateOf(true)
        private set
    var busy by mutableStateOf(false)
        private set
    var error by mutableStateOf<Int?>(null)
    private val recentStore = RecentDeployments(application)
    private val startGuard = StartGuard(application)
    var recents by mutableStateOf(emptyList<Pair<String, Long>>())
        private set
    var reconnectHost: String? = null
        private set
    /** The deployment whose session ended while it was open, until the user chooses what to do. */
    var endedHost by mutableStateOf<String?>(null)
        private set
    var heldAccount by mutableStateOf<Account?>(null)
        private set
    var signInError by mutableStateOf<Int?>(null)
        private set
    var request by mutableStateOf<AuthorizationRequest?>(null)
        private set
    private var pending: Endpoints? = null
    private var launched: AuthorizationRequest? = null

    init {
        RunningUploads.onBegin = { scheduleUploadJob(application) }
        viewModelScope.launch {
            withContext(Dispatchers.IO) { discardOldShares(application) }
            try {
                val accounts = saved.load()
                val recentOrigins = withContext(Dispatchers.IO) {
                    recentStore.all.mapNotNull { (host) -> deploymentOrigin(host) }
                }
                cleanupOldAccountFiles(application, accounts, recentOrigins)
                SavedCopies.cleanup(application, accounts.accounts)
                previewProfiles.keepOnly(accounts.previewNames())
                accounts.active?.let { account ->
                    if (startGuard.holds()) heldAccount = account
                    else startAccount(account)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                error = R.string.sign_in_again
            } finally {
                loading = false
            }
            // A background check can end an account that is not open. The open one
            // clears its previews after they close, in forgetActive().
            launch {
                var known = emptySet<String>()
                snapshotFlow { deployments.previewNames() }.collect { names ->
                    val open = session?.account?.let { previewProfileName(it.origin, it.id) }
                    (known - names).filter { it != open }.forEach(previewProfiles::clear)
                    known = names
                }
            }
            launch {
                snapshotFlow { session?.takeUnless { busy || it.account === deployments.active } }
                    .collect { if (it != null) expired(it) }
            }
            launch {
                snapshotFlow { busy to signedIn?.takeUnless { it.lockEnabled }?.session?.account?.windowKey }.collect { (busy, account) ->
                    if (!busy) ShareTargets(application).keepOnly(account)
                }
            }
            launch {
                snapshotFlow { deployments.accounts.map { it.windowKey }.toSet() }.collectLatest { accounts ->
                    ShareTargets(application).enable(accounts)
                }
            }
            snapshotFlow { signedIn?.takeUnless { busy || it.lockEnabled } }.collectLatest { active ->
                Launcher.sync(application, active)
            }
        }
    }

    private fun Deployments.previewNames() = accounts.map { previewProfileName(it.origin, it.id) }.toSet()

    fun openHeld() {
        if (loading) return
        val account = heldAccount ?: return
        loading = true
        heldAccount = null
        startGuard.release()
        viewModelScope.launch {
            try {
                startAccount(account)
            } finally {
                loading = false
            }
        }
    }

    fun signOutHeld() {
        val account = heldAccount ?: return
        if (busy) return
        heldAccount = null
        startGuard.release()
        removeAccount(account)
    }

    private suspend fun attach(account: Account) {
        val prefs = getApplication<Application>().preferences(account)
        val current = saved.session(account)
        val draftKey = draftsKey(account)
        val drafts = ChatDraftStore({ store.read(draftKey) }, { store.write(draftKey, it) })
        signedIn = SignedIn(current, prefs, viewModelScope, getApplication(), drafts)
    }

    private suspend fun startAccount(account: Account) {
        try {
            startGuard.opening()
            attach(account)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            error = R.string.sign_in_again
        }
    }

    private fun closeActive() {
        signedIn?.savedDrafts?.let { drafts -> viewModelScope.launch { runCatching { drafts.clear() } } }
        signedIn?.close()
        signedIn = null
    }

    // Sign out and expiry end the account's preview sessions too. Switching to
    // another deployment keeps them (DECISIONS P29).
    private fun forgetActive() {
        val account = session?.account
        val app = getApplication<Application>()
        closeActive()
        if (account != null) {
            previewProfiles.clear(previewProfileName(account.origin, account.id))
            viewModelScope.launch {
                withContext(Dispatchers.IO) { discardActiveDraftFiles(app) }
            }
        }
    }

    fun loadRecents() {
        viewModelScope.launch {
            val stored = withContext(Dispatchers.IO) { recentStore.all }
            val hidden = (deployments.accounts + removing).map { it.host }
            recents = stored.filter { (host) -> host !in hidden }
        }
    }

    fun removeRecent(host: String) {
        recentStore.remove(host)
        val origin = deploymentOrigin(host)
        if (origin != null && deployments.accounts.none { it.origin == origin }) {
            viewModelScope.launch {
                try {
                    withContext(Dispatchers.IO) { store.write(registrationKey(origin), null) }
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    // A later sign-in can register the deployment again.
                }
            }
        }
        loadRecents()
    }

    fun addDeployment(value: Boolean, initialHost: String? = null) {
        if (busy) return
        resetSignInRecovery()
        reconnectHost = initialHost
        adding = value
    }

    fun select(account: Account, onFailure: () -> Unit = {}) {
        when (selectionDecision(busy, session?.account, account, choices)) {
            SelectionDecision.NothingToDo -> return
            SelectionDecision.Refused -> return onFailure()
            SelectionDecision.Switch -> Unit
        }
        busy = true
        viewModelScope.launch {
            try {
                activate(account, existing = true)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                onFailure()
                error = R.string.sign_in_failed
            } finally {
                busy = false
            }
        }
    }

    private suspend fun activate(account: Account, existing: Boolean) {
        session?.let { saved.detach(it) }
        closeActive()
        try {
            saved.select(account, existing)
        } catch (e: Exception) {
            deployments.active?.let { attach(it) }
            throw e
        }
        heldAccount = null
        startGuard.release()
        resetSignInRecovery()
        adding = false
        attach(account)
    }

    fun resetSignInRecovery() {
        reconnectHost = null
        endedHost = null
        signInError = null
    }

    /** Opens the address page with [host], or Welcome without one. */
    fun leaveEnded(host: String?) {
        reconnectHost = host
        endedHost = null
    }

    /** False when a sign-in cannot start now, or when [origin] is signed in already and opens instead. */
    private fun startsSignIn(origin: HttpUrl): Boolean {
        if (busy || session != null && !adding) return false
        if (session?.account?.origin == origin) {
            addDeployment(false)
            return false
        }
        choices.others.firstOrNull { it.origin == origin }?.let {
            select(it)
            return false
        }
        return true
    }

    /** Signs in with a pasted session token. [onFailure] gets the message for the token's field. */
    fun paste(origin: HttpUrl, text: String, onFailure: (Int) -> Unit) {
        val token = sessionToken(text) ?: return onFailure(R.string.token_invalid)
        if (!startsSignIn(origin)) return
        busy = true
        viewModelScope.launch {
            try {
                // Unlike a new OAuth grant, the token is not revoked on a failure: the user can try it again.
                activate(oauth.paste(origin, token), existing = false)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                onFailure(when {
                    e is HttpFailure && e.status == 401 -> R.string.token_rejected
                    e.deploymentUnreachable -> R.string.token_unreachable
                    else -> R.string.sign_in_failed
                })
            } finally {
                busy = false
            }
        }
    }

    fun begin(endpoints: Endpoints) {
        if (!startsSignIn(endpoints.origin)) return
        busy = true
        resetSignInRecovery()
        viewModelScope.launch {
            try {
                val key = registrationKey(endpoints.origin)
                val saved = store.read(key)
                val client = oauth.register(endpoints, saved)
                if (client !== saved) store.write(key, client)
                val configuration = AuthorizationServiceConfiguration(
                    endpoints.authorization.toString().toUri(), endpoints.token.toString().toUri(),
                )
                pending = endpoints
                request = AuthorizationRequest.Builder(configuration, client.getString("client_id"),
                    ResponseTypeValues.CODE, callbackUri.toUri())
                    .setScope("coder:all").setNonce(null).build()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                fail(R.string.sign_in_failed)
            }
        }
    }

    fun takeRequest(): AuthorizationRequest? {
        launched = request ?: return null
        request = null
        return launched
    }

    fun fail(message: Int) {
        request = null
        launched = null
        pending = null
        busy = false
        signInError = message
    }

    fun finish(data: Intent?) {
        val original = launched ?: run {
            if (!busy) signInError = R.string.sign_in_again
            return
        }
        val endpoints = pending ?: return
        launched = null
        pending = null
        val response = data?.let { runCatching { AuthorizationResponse.fromIntent(it) }.getOrNull() }
        val code = response?.authorizationCode
        val verifier = original.codeVerifier
        if (data?.data?.buildUpon()?.clearQuery()?.build() != callbackUri.toUri() ||
            !endpoints.acceptsIssuer(data?.data?.getQueryParameters("iss").orEmpty()) ||
            response?.state != original.state || code.isNullOrBlank() || verifier.isNullOrBlank()
        ) return fail(R.string.sign_in_cancelled)
        viewModelScope.launch {
            try {
                val account = oauth.exchange(endpoints, original.clientId, code, verifier)
                try {
                    activate(account, existing = false)
                } catch (e: Exception) {
                    runCatching { oauth.revoke(account.revokeUrl, account.clientId, account.tokens) }
                    throw e
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                signInError = R.string.sign_in_failed
            } finally {
                busy = false
            }
        }
    }

    fun tryDemo() {
        if (busy || loading || adding || signedIn != null || demo != null) return
        val app = getApplication<Application>()
        busy = true
        viewModelScope.launch {
            try {
                val server = withContext(Dispatchers.IO) {
                    DemoServer { name -> app.assets.open("demo/$name.json").bufferedReader().use { it.readText() } }
                }
                if (signedIn != null || adding) {
                    server.close()
                    return@launch
                }
                val current = server.session()
                demo = SignedIn(current, app.preferences(current.account), viewModelScope, app,
                    ChatDraftStore({ null }, {}))
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                error = R.string.demo_unavailable
            } finally {
                busy = false
            }
        }
    }

    fun exitDemo() {
        demo?.close()
        demo?.session?.demo?.close()
        demo = null
    }

    override fun onCleared() {
        exitDemo()
        signedIn?.close()
    }

    fun signOut() {
        val current = session ?: return
        if (busy) return
        busy = true
        signedIn?.alerts?.background?.disable()
        forgetActive()
        viewModelScope.launch {
            try {
                current.signOut()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                runCatching { saved.remove(current.account) }
                error = R.string.revoke_failed
            } finally {
                signedIn = null
                busy = false
            }
        }
    }

    /** Signs out of a deployment that is not open. The open one has Sign out. */
    fun remove(account: Account) {
        if (busy || account !in choices.others) return
        removeAccount(account)
    }

    private fun removeAccount(account: Account) {
        removing += account
        viewModelScope.launch {
            try {
                // This also ends its background checks, and its preview data goes with the saved account.
                saved.session(account).signOut()
            } catch (e: CancellationException) {
                throw e
            } catch (_: SessionExpired) {
                // A background check ended it first.
            } catch (_: Exception) {
                runCatching { saved.remove(account) }
                error = R.string.revoke_failed
            } finally {
                removing -= account
            }
            removeRecent(account.host)
        }
    }

    private fun expired(current: Session) {
        if (current === session && !busy) {
            forgetActive()
            adding = false
            resetSignInRecovery()
            endedHost = current.account.host
        }
    }
}
