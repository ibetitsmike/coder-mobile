package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.auth.coderHttp
import com.coder.agents.auth.watch
import com.coder.agents.chats.ChatCost
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.ChatWatch
import com.coder.agents.chats.toChatSummary
import com.coder.agents.chats.optional
import com.coder.agents.git.GitFeed
import com.coder.agents.git.GitPanel
import com.coder.agents.terminal.TerminalHost
import com.coder.agents.terminal.TerminalTarget
import com.coder.agents.workspaces.BuildRequests
import com.coder.agents.workspaces.decodeListeningPorts
import com.coder.agents.workspaces.ListeningPort
import com.coder.agents.workspaces.PortProtocolPreference
import com.coder.agents.workspaces.validWorkspaceId
import java.io.IOException
import java.io.OutputStream
import java.time.Instant
import java.time.format.DateTimeParseException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.WebSocket
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal data class DisplayPreferences(
    val thinking: String = Auto,
    val shell: String = Collapsed,
    val diff: String = Auto,
    // Null from servers that dropped the setting and always collapse steps.
    val collapseSteps: Boolean? = false,
    val modifierEnter: Boolean = true,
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
    val status: String,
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
)

internal enum class LoadFailure { Missing, Failed }
internal enum class StreamNotice { Reconnecting, Malformed }
internal enum class ContextRefresh { Idle, Refreshing, Done, Failed }
internal enum class Paging { Ready, Loading, Failed }

internal fun String?.isActiveTurn() = this == "running" || this == "requires_action" || this == "interrupting"

// Why the panel's start of a stopped workspace refused
// (ChatWorkspaceWatch.startError).
internal sealed interface StartError {
    // The active template version has parameters that must be set first.
    data object Parameters : StartError
    data class Api(val message: String?) : StartError
}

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
    val proxyWildcard: String? = null,
    val starting: Boolean = false,
    val startError: StartError? = null,
    val ports: List<ListeningPort>? = null,
) {
    fun actionSummary(row: ChatSummary?): ChatSummary? {
        val record = record ?: return null
        val snapshot = record.summary ?: return null
        return snapshot.copy(title = record.title, status = status ?: record.status, archived = record.archived,
            children = row?.children ?: snapshot.children)
    }

    val workspaceName get() = workspace?.name
    val workspaceConnected get() = workspace?.uploads(record?.agent) == true
    val status get() = history?.status ?: record?.status
    val active get() = status.isActiveTurn()
}

internal class ConversationFeed(
    internal val session: Session,
    val id: String,
    private val sockets: WebSocket.Factory = coderHttp,
    private val drafts: MutableMap<String, Composer> = mutableMapOf(),
    private val preference: (String) -> String? = { null },
    private val save: (String, String?) -> Unit = { _, _ -> },
    private val proxy: WorkspaceProxy = WorkspaceProxy(session),
    private val skillDirectory: SkillDirectory = SkillDirectory(session),
    private val savedDrafts: ChatDraftStore? = null,
    internal val writes: ProviderKeyWrites = ProviderKeyWrites(),
    costVisible: suspend () -> Boolean = { false },
    chatCost: suspend (String) -> ChatCost? = { null },
    // Null where no terminal can be reached, as in the demo.
    private val terminalFor: ((title: String, TerminalTarget) -> TerminalHost)? = null,
    // The listening ports' http or https, shared with the workspace page
    // (SignInModel passes the workspaceDetail protocol).
    internal val portsPreference: PortProtocolPreference = PortProtocolPreference({ null }, { _, _ -> }),
) {
    val origin get() = session.account.origin
    val mcpConnections = session.account.origin.mcpConnections
    @Volatile private var visitMcp: List<String>? = null
    private val requests = ConversationRequests(session.account.origin, id)
    private val builds = BuildRequests(session.account.origin)
    val git = GitFeed(session, requests, sockets)
    val earlierAttachments = EarlierAttachments { before -> session.get(requests.attachments(before)) }
    val cost = OverviewCost(costVisible, chatCost)
    // The panel tab this chat showed last (iOS ChatPanelModel).
    var savedPanelTab: PanelTab
        get() = savedTab(preference("agents.last-active-tab.$id"))
        set(value) {
            // An archived chat writes nothing (ChatPanelModel.persist).
            if (state.value.record?.archived == true) return
            save("agents.last-active-tab.$id", when (value) {
                PanelTab.Git -> "git"
                PanelTab.Terminal -> terminals?.activeTabValue() ?: "terminal"
                PanelTab.Summary -> "summary"
            })
        }
    private val state = MutableStateFlow(ConversationView())
    val view = state.asStateFlow()
    // The panel's terminal tabs (iOS ChatPanelModel). Null where no terminal
    // can be reached, as in the demo.
    internal val terminals = terminalFor?.let {
        PanelTerminals(id, view, it, preference, save) { tab ->
            git.panel.update { panel -> (panel ?: GitPanel()).copy(tab = tab) }
        }
    }

    // The panel's start of a stopped workspace: a plain start, or an update
    // to the template's active version (ChatWorkspaceWatch.startWorkspace,
    // DesktopWorkspaceState.tsx useStartDesktopWorkspace).
    fun startWorkspace(update: Boolean, version: String, activeVersion: String?) {
        val scope = visitScope?.takeIf { it.isActive } ?: return
        val workspaceId = state.value.record?.workspaceId ?: return
        if (state.value.starting) return
        state.update { it.copy(starting = true, startError = null) }
        scope.launch {
            try {
                val request = if (update) {
                    val active = activeVersion ?: return@launch state.update { it.copy(starting = false) }
                    builds.start(workspaceId, active, update = true)
                } else {
                    builds.start(workspaceId, version, update = false)
                }
                session.request(request)
            } catch (e: HttpFailure) {
                val error = if (e.status == 400 && e.validations > 0) StartError.Parameters else StartError.Api(e.apiMessage)
                state.update { it.copy(startError = error) }
            } catch (e: SessionExpired) {
                throw e
            } catch (_: IOException) {
                state.update { it.copy(startError = StartError.Api(null)) }
            } finally {
                state.update { if (it.starting) it.copy(starting = false) else it }
            }
        }
    }

    // The panel polls the listening ports while its menu can show them
    // (ChatWorkspaceWatch.pollPorts, usePortsData.ts:43-52). A failed poll
    // keeps the last answer.
    suspend fun pollPorts() {
        while (true) {
            val agent = view.value.portsAgentID ?: return
            try {
                val ports = decodeListeningPorts(session.get(builds.listeningPorts(agent)))
                state.update { if (it.portsAgentID != agent) it else it.copy(ports = ports) }
            } catch (e: SessionExpired) {
                throw e
            } catch (_: IOException) {
                // The next poll retries.
            }
            delay(5_000)
        }
    }

    // Ends the terminal sockets when the feed leaves the cache or the session
    // ends (ChatPanelModel hosts).
    fun close() {
        terminals?.close()
    }
    private val visit = Mutex()
    private var cached: ConversationState? = null
    private var recentPrompts: CachedPrompts? = null
    private val refreshes = Channel<Unit>(Channel.CONFLATED)
    private val pages = Channel<Long>(Channel.CONFLATED)
    private val permissions = Channel<Unit>(Channel.CONFLATED)
    private val catalogs = Channel<Unit>(Channel.CONFLATED)
    private val workspaceMenus = Channel<Unit>(Channel.CONFLATED)
    private val skillMenus = Channel<Unit>(Channel.CONFLATED)
    @Volatile private var visitScope: CoroutineScope? = null

    tailrec fun refreshContext() {
        val scope = visitScope?.takeIf { it.isActive } ?: return
        val before = state.value
        val pinned = before.record?.context ?: return
        if (!before.owned || before.contextRefresh == ContextRefresh.Refreshing || !pinned.dirty && pinned.error == null) return
        if (!state.compareAndSet(before, before.copy(contextRefresh = ContextRefresh.Refreshing))) return refreshContext()
        scope.launch {
            val chat = optionalRequest { JSONObject(session.request(requests.refreshContext())) }
            val context = chat?.optJSONObject("context")?.let(PinnedContext::decode)
            state.update { view ->
                val record = view.record ?: return@update view
                if (chat?.optional("id") != id || record.workspaceId != before.record.workspaceId) {
                    view.copy(contextRefresh = ContextRefresh.Failed)
                } else view.copy(record = record.copy(context = context), contextRefresh = ContextRefresh.Done)
            }
        }
    }

    fun contextNotified() {
        state.update { if (it.contextRefresh == ContextRefresh.Refreshing) it else it.copy(contextRefresh = ContextRefresh.Idle) }
    }

    fun retryPermissions() { permissions.trySend(Unit) }

    suspend fun download(file: ChatAttachment): ByteArray = file.bytes { session.download(requests.file(it), chatFileLimit) }

    suspend fun recording(id: String, target: OutputStream) =
        session.downloadTo(requests.file(id), 100L * 1024 * 1024, target)

    tailrec fun loadSpawnModel(organization: String, model: String) {
        val scope = visitScope ?: return
        val key = organization to model
        val before = state.value
        if (before.record?.settings?.organization != organization || key in before.spawnModels ||
            !validResourceId(organization) || !validResourceId(model)) return
        val marked = before.copy(spawnModels = before.spawnModels + (key to null))
        if (!state.compareAndSet(before, marked)) return loadSpawnModel(organization, model)
        scope.launch {
            val url = session.account.origin.spawnModel(organization, model)
            val value = optionalRequest { SpawnModel.decode(session.get(url), model) }
            if (value == null) {
                state.update { it.copy(spawnModels = it.spawnModels - key) }
                return@launch
            }
            state.update { it.copy(spawnModels = it.spawnModels + (key to value)) }
        }
    }

    fun loadPlan(file: String) {
        if (!validResourceId(file)) return
        visitScope?.launch {
            val text = optionalRequest { session.get(requests.file(file)) }
            state.update { it.copy(plans = it.plans + (file to text)) }
        }
    }

    suspend fun upload(file: DraftFile) {
        val snapshot = state.value
        val organization = snapshot.record?.settings?.organization ?: return
        if (!snapshot.canAttach) return
        val provider = snapshot.selectedModel?.providerType
        val workspace = snapshot.record.workspaceId.takeIf { snapshot.editable && snapshot.workspaceConnected }
        fun update(replacement: DraftFile) {
            state.update { view ->
                val changed = view.composer.draft.replace(file, replacement)
                val draft = if (view.composer.editing == null) changed.forWorkspace(view.record?.workspaceId) else changed
                view.copy(composer = view.composer.copy(draft = draft))
            }
        }
        update(session.upload(file, organization, provider, workspace, requests, ::update))
    }

    fun endVisit() {
        visitMcp = null
        git.panel.value = null
    }

    tailrec fun toggleMcp(id: String) {
        val before = state.value
        if (!before.editable || before.composer.pending != null) return
        val organization = before.record?.settings?.organization ?: return
        val ids = before.composer.mcp.toggle(id, before.mcpIds) ?: return
        val updated = before.copy(composer = before.composer.copy(pickedMcp = ids))
        if (!state.compareAndSet(before, updated)) return toggleMcp(id)
        visitMcp = ids
        save(mcpKey(organization), JSONArray(ids).toString())
    }

    fun reloadWorkspaces() { workspaceMenus.trySend(Unit) }

    fun reloadSkills() { skillMenus.trySend(Unit) }

    fun reloadCatalog() { catalogs.trySend(Unit) }

    fun editHistory(id: Long) { state.update { it.beginHistory(id) } }

    fun cancelEdit(edit: ComposerEdit) {
        if (edit.kind == EditKind.Queue) submit(QueueChange.Edit(edit.id, false))
        else state.update { if (it.composer.editing?.historyId == edit.id) it.cancelHistory() else it }
    }

    fun edit(change: (ComposerDraft) -> ComposerDraft) {
        state.update { view ->
            if (!view.canDraft) return@update view
            val composer = view.composer
            val draft = change(composer.draft)
            val edit = composer.editing?.let {
                it.copy(changedModel = it.changedModel || draft.model != composer.draft.model,
                    changedEffort = it.changedEffort || draft.effort != composer.draft.effort)
            }
            view.copy(composer = composer.copy(draft = draft, editing = edit))
        }
    }

    tailrec fun submit(action: Submission, afterTurn: Boolean = false) {
        val scope = visitScope?.takeIf { it.isActive } ?: return
        val view = state.value
        val resolved = if (action == Submission.Send) view.sendAction() ?: return else action
        val allowed = when (resolved) {
            is ChatCommand, is EditMessage -> view.sendAction() == resolved
            is QueueChange -> view.accepts(resolved)
            is WorkspaceChange -> view.accepts(resolved)
            is ToolReply -> view.accepts(resolved)
            Submission.Send -> view.canSend
            Submission.Interrupt -> view.canInterrupt
            Submission.Plan -> view.editable && view.composer.pending == null && view.composer.connected
        }
        if (!allowed) return
        val submission = SubmissionRequest(resolved, view, afterTurn)
        if (!state.compareAndSet(view, submission.begin())) return submit(action, afterTurn)
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            // A screen transition cancels the socket, not a write already accepted by the user.
            withContext(NonCancellable) {
                try {
                    session.request(submission.request(requests))
                    state.update { submission.finish(it) }
                } catch (e: SessionExpired) {
                    throw e
                } catch (e: IOException) {
                    state.update { submission.finish(it, e) }
                }
                if (resolved != Submission.Interrupt && resolved !is QueueChange.Promote) refresh()
            }
        }
    }

    fun update(event: ChatWatch) {
        if (event.chat.id != id) return
        val current = state.value.record
        if (current?.summary != null && (event.kind == "diff_status_change" || event.kind == "summary_change") &&
            event.buildId == current.buildId && event.agentId == current.agent &&
            event.chat.workspaceId == current.workspaceId && event.model == current.settings?.model) {
            state.update { view ->
                val record = view.record ?: return@update view
                val summary = record.summary ?: return@update view
                view.copy(record = record.copy(summary = event.merge(summary, id)))
            }
            return
        }
        if (current == null || event.kind !in setOf("title_change", "deleted", "created")) {
            refresh()
            return
        }
        state.update { view ->
            val record = view.record ?: return@update view
            val timestamp = event.chat.titleUpdatedAt
            when {
                event.kind == "deleted" -> view.copy(record = record.copy(archived = true))
                event.kind == "created" -> view.copy(record = record.copy(archived = false))
                timestamp != null && record.titleUpdatedAt != null && timestamp <= record.titleUpdatedAt -> view
                else -> view.copy(record = record.copy(title = event.chat.title, titleUpdatedAt = timestamp))
            }
        }
    }

    fun refresh() { refreshes.trySend(Unit) }

    fun older() {
        val current = state.value
        if (current.paging == Paging.Loading) return
        current.history?.messages?.firstOrNull()?.let { pages.trySend(it.id) }
    }

    suspend fun run() = visit.withLock {
        try {
            withContext(Dispatchers.Default) { observe() }
        } catch (error: HttpFailure) {
            if (error.status != 404) throw error
            state.update { it.copy(failure = LoadFailure.Missing) }
        } finally {
            visitScope = null
            if (state.value.failure == LoadFailure.Missing) {
                cached = null
                recentPrompts = null
            }
            state.value.history?.let {
                if (state.value.failure == null) cached = it.nextVisit()
                val composer = state.value.composer
                if (state.value.owned && savedDrafts != null) withContext(NonCancellable + Dispatchers.Default) {
                    savedDrafts.save(id, composer.editing?.previous ?: composer.draft)
                }
                if (composer.draft == ComposerDraft() && composer.error == null && composer.editing == null) drafts.remove(id)
                else drafts[id] = Composer(draft = composer.draft.interruptedUploads(), error = composer.error, editing = composer.editing)
            }
            state.value = ConversationView(failure = state.value.failure)
        }
    }

    private suspend fun observe() = coroutineScope {
        state.value = ConversationView()
        refreshes.tryReceive()
        try {
            val initial = load().followQueue()
            visitScope = this
            state.value = initial
        } catch (e: SessionExpired) {
            throw e
        } catch (e: IOException) {
            state.value = ConversationView(failure = if (e is HttpFailure && e.status == 404) LoadFailure.Missing else LoadFailure.Failed)
            return@coroutineScope
        } catch (_: JSONException) {
            state.value = ConversationView(failure = LoadFailure.Failed)
            return@coroutineScope
        }
        if (savedDrafts != null) launch {
            state.map { view ->
                val editor = view.composer
                if (view.owned && editor.pending == null) editor.editing?.previous ?: editor.draft else null
            }.distinctUntilChanged().collect { draft ->
                if (draft != null) {
                    savedDrafts.save(id, draft)
                    // StateFlow conflates intermediate keystrokes. Leaving the chat flushes the final value.
                    if (!draft.empty) delay(250)
                }
            }
        }
        launch { loadParent() }
        launch { loadCatalog() }
        launch { loadContextSettings() }
        launch { loadSkills() }
        launch { loadPrompts() }
        launch {
            for (menu in workspaceMenus) {
                state.update { it.copy(workspaceListFailed = false) }
                val rows = optionalRequest { decodeWorkspaces(session.get(NewChatRequests(session.account.origin).workspaces)) }
                state.update { it.copy(workspaces = rows, workspaceListFailed = rows == null) }
            }
        }
        launch { queuePermissions() }
        launch { fetchPages() }
        launch { refreshRecord() }
        launch { state.watchWorkspace(session, requests, sockets, ::refresh) }
        launch {
            state.first { it.portForwardAgent != null }
            val wildcard = proxy.wildcard() ?: return@launch
            state.update { it.copy(proxyWildcard = wildcard) }
        }
        launch {
            view.map { it.portsAgentID }.distinctUntilChanged().collectLatest { agent ->
                if (agent == null) state.update { if (it.ports == null) it else it.copy(ports = null) }
            }
        }
        session.watch(
            requestUrl = { requests.stream(state.value.history!!.version) },
            sockets = sockets,
            onOpen = {
                state.update { it.copy(history = it.history!!.reopened(), notice = null, composer = it.composer.copy(connected = true)) }
            },
            onDisconnect = {
                state.update { current ->
                    val view = current.copy(composer = current.composer.copy(connected = false))
                    val history = view.history!!
                    if (view.notice != null || history.error != null || view.status == "error") view
                    else if (view.active || history.retry != null || history.live.blocks.isNotEmpty()) {
                        view.copy(notice = StreamNotice.Reconnecting)
                    } else view
                }
            },
        ) { frame ->
            try {
                val before = state.value
                state.update { view ->
                    val current = view.history!!
                    val updated = current.frame(frame)
                    val next = view.copy(history = updated).afterStop()
                    if (updated.queue !== current.queue || updated.pending != current.pending || updated.resetVersion != current.resetVersion)
                        next.followQueue() else next
                }
                val after = state.value
                val previous = before.history!!.live.workspaceChanges
                val changes = after.history!!.live.workspaceChanges
                var refreshChat = before.status != after.status
                if (changes !== previous && changes.isNotEmpty()) {
                    if (changes.any { (id, name) -> name == "create_workspace" && id !in previous }) refreshChat = true
                    if (after.workspaces != null) reloadWorkspaces()
                }
                if (refreshChat) refresh()
            } catch (_: JSONException) {
                state.update { it.copy(notice = StreamNotice.Malformed) }
                throw IOException()
            }
        }
    }

    private suspend fun load() = coroutineScope {
        val record = async { record() }
        val prefs = async {
            optionalRequest {
                parsePreferences(JSONObject(session.get(requests.preferences)), defaultShell = DisplayPreferences().shell)
            } ?: DisplayPreferences()
        }
        val history = cached
            ?: ConversationState.seed(id, requests.page(fetch = session::get))
        if (history.version <= 0) throw IOException()
        val current = record.await()
        val restored = if (current.owned) drafts[id] ?: savedDrafts?.load(id)?.let { Composer(draft = it) } else null
        ConversationView(history, preferences = prefs.await(), composer = (restored ?: Composer()).copy(pickedMcp = visitMcp))
            .withWorkspace(current, null)
    }

    private suspend fun record(): ChatRecord {
        val chat = JSONObject(session.get(requests.chat))
        if (chat.getString("id") != id) throw IOException()
        val settings = ChatSettings.decode(chat)
        val summary = try {
            chat.toChatSummary()
        } catch (_: JSONException) {
            null
        } catch (_: DateTimeParseException) {
            null
        }
        val titleUpdatedAt = if (summary != null) summary.titleUpdatedAt else try {
            chat.optional("title_updated_at")?.let(Instant::parse)
        } catch (_: DateTimeParseException) {
            null
        }
        return ChatRecord(chat.getString("title"), chat.getString("status"), chat.optBoolean("archived"),
            chat.optional("workspace_id")?.takeIf(::validResourceId), chat.optJSONObject("last_error")?.optional("message"),
            settings, settings.owner == session.account.id, titleUpdatedAt, chat.optional("agent_id"),
            chat.optJSONObject("context")?.let(PinnedContext::decode), summary, chat.linkedChatFiles(),
            chat.string("build_id").takeIf(::validWorkspaceId))
    }

    private suspend fun loadParent() {
        state.map { it.record?.summary?.parentId }.distinctUntilChanged().collectLatest { parent ->
            state.update { it.copy(parentTitle = null) }
            if (parent == null || parent == id || !validResourceId(parent)) return@collectLatest
            val url = ConversationRequests(session.account.origin, parent).chat
            val chat = optionalRequest { JSONObject(session.get(url)) } ?: return@collectLatest
            if (chat.string("id") != parent) return@collectLatest
            val title = chat.string("title").takeIf { it.isNotBlank() } ?: return@collectLatest
            state.update { if (it.record?.summary?.parentId == parent) it.copy(parentTitle = title) else it }
        }
    }

    private suspend fun queuePermissions() {
        state.map { view ->
            if (view.owned && !view.history?.shownQueue.isNullOrEmpty()) view.record?.settings?.let { it.owner to it.organization }
            else null
        }.distinctUntilChanged().collectLatest { identity ->
            permissions.tryReceive()
            state.update { it.copy(composer = it.composer.copy(permission = QueuePermission.Checking)) }
            if (identity == null) return@collectLatest
            while (true) {
                val allowed = optionalRequest {
                    val result = session.request(requests.queuePermissions(identity.first, identity.second))
                    JSONObject(result).getBoolean("canUpdateChat")
                }
                val permission = when (allowed) {
                    true -> QueuePermission.Allowed
                    false -> QueuePermission.Denied
                    null -> QueuePermission.Failed
                }
                state.update { it.copy(composer = it.composer.copy(permission = permission)) }
                if (allowed != null) break
                permissions.receive()
                state.update { it.copy(composer = it.composer.copy(permission = QueuePermission.Checking)) }
            }
        }
    }

    private suspend fun loadPrompts() {
        fun revision(view: ConversationView) = if (view.owned) view.history?.promptRevision else null
        state.map(::revision).distinctUntilChanged().collectLatest { current ->
            val cached = recentPrompts
            recentPrompts = when {
                current == null -> null
                cached?.fresh(current, System.nanoTime()) == true -> cached
                else -> optionalRequest {
                    val texts = parsePrompts(session.get(requests.prompts()))
                    CachedPrompts(current, System.nanoTime(), texts)
                }
            }
            state.update { view ->
                if (revision(view) != current) view else view.copy(prompts = recentPrompts?.texts.orEmpty())
            }
        }
    }

    private suspend fun loadSkills() {
        state.map { view -> view.skillScope?.takeIf { view.owned } }.distinctUntilChanged().collectLatest { scope ->
            skillMenus.tryReceive()
            if (scope == null) return@collectLatest
            var refreshProject = true
            while (true) {
                val skills = skillDirectory.load(scope, refreshProject)
                state.update { if (it.skillScope == scope) it.copy(skills = skills) else it }
                skillMenus.receive()
                refreshProject = false
            }
        }
    }

    private suspend fun loadContextSettings() = coroutineScope {
        val organization = state.value.record?.settings?.organization?.takeIf(::validResourceId) ?: return@coroutineScope
        val origin = session.account.origin
        val thresholds = async { optionalRequest { JSONObject(session.get(origin.compactionThresholds)) } }
        val overrides = optionalRequest { JSONObject(session.get(origin.contextOverrides(organization))) }
        val settings = ContextSettings.decode(thresholds.await(), overrides)
        state.update { it.copy(contextSettings = settings) }
    }

    private suspend fun loadCatalog() = coroutineScope {
        catalogs.tryReceive()
        while (true) {
            val record = state.value.record ?: return@coroutineScope
            val org = record.settings?.organization?.takeIf(::validResourceId) ?: return@coroutineScope
            val models = async { optionalRequest { ModelCatalog.decode(session.get(session.account.origin.models(org)), org) } }
            val mcp = optionalRequest {
                McpServers.decode(session.get(session.account.origin.mcpServers(org)), preference(mcpKey(org)))
            }
            val catalog = models.await()
            state.update { view ->
                view.copy(composer = view.composer.copy(catalog = catalog, setup = null, catalogFailed = catalog == null,
                    mcp = mcp ?: view.composer.mcp, mcpFailed = mcp == null))
            }
            val setupJob = launch {
                val setup = session.modelSetup(catalog ?: return@launch, org)
                state.update { it.copy(composer = it.composer.copy(setup = setup)) }
            }
            catalogs.receive()
            setupJob.cancelAndJoin()
            state.update { it.copy(composer = it.composer.copy(catalogFailed = false, mcpFailed = false)) }
        }
    }

    private fun ConversationView.afterStop(): ConversationView =
        if (composer.stopRequested && !working) copy(composer = composer.copy(stopRequested = false)) else this

    private suspend fun refreshRecord() {
        while (true) {
            val record = state.value.record!!
            if (record.status == "running" && !record.archived) withTimeoutOrNull(5000) { refreshes.receive() }
            else refreshes.receive()
            if (state.value.composer.pending is WorkspaceChange) continue
            val before = state.value.record
            val updated = optionalRequest(allowMissing = false) { record() } ?: continue
            state.update { view ->
                if (view.record !== before || view.composer.pending is WorkspaceChange) view
                else view.withWorkspace(updated, view.workspace.takeIf { before?.workspaceId == updated.workspaceId }).afterStop()
            }
        }
    }

    private suspend fun fetchPages() {
        for (before in pages) {
            val history = state.value.history!!
            if (!history.hasMore || history.messages.firstOrNull()?.id != before) continue
            state.update { it.copy(paging = Paging.Loading) }
            val page = optionalRequest { requests.page(before, session::get) }
            try {
                state.update {
                    when {
                        history.resetVersion != it.history!!.resetVersion -> it.copy(paging = Paging.Ready)
                        page == null -> it.copy(paging = Paging.Failed)
                        else -> it.copy(history = it.history.older(page, history.resetVersion), paging = Paging.Ready)
                    }
                }
            } catch (_: JSONException) {
                state.update { it.copy(paging = Paging.Failed) }
            }
        }
    }
}

internal suspend fun <T> optionalRequest(allowMissing: Boolean = true, request: suspend () -> T): T? = try {
    request()
} catch (e: SessionExpired) {
    throw e
} catch (error: IOException) {
    if (!allowMissing && error is HttpFailure && error.status == 404) throw error
    null
} catch (_: JSONException) {
    null
}
