package com.coder.agents.conversation

import androidx.compose.runtime.snapshotFlow
import com.coder.agents.automations.LinkedAutomations
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SavedCopies
import com.coder.agents.auth.Session
import com.coder.agents.auth.coderHttp
import com.coder.agents.auth.optionalRequest
import com.coder.agents.auth.watch
import com.coder.agents.chats.ChatCost
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatWatch
import com.coder.agents.chats.toChatSummary
import com.coder.agents.git.DiffStyle
import com.coder.agents.git.GitFeed
import com.coder.agents.terminal.TerminalHost
import com.coder.agents.terminal.TerminalTarget
import com.coder.agents.wire.optional
import com.coder.agents.wire.validResourceId
import com.coder.agents.workspaces.BuildRequests
import com.coder.agents.workspaces.decodeListeningPorts
import com.coder.agents.workspaces.PortProtocolPreference
import com.coder.agents.workspaces.WorkspaceDetailFeed
import com.coder.agents.workspaces.WorkspaceProxies
import com.coder.agents.workspaces.validWorkspaceId
import java.io.IOException
import java.io.OutputStream
import java.time.Instant
import java.time.format.DateTimeParseException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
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

private const val chatCopyBytes = 2 * 1024 * 1024

internal class ConversationFeed(
    internal val session: Session,
    val id: String,
    private val sockets: WebSocket.Factory = coderHttp,
    private val drafts: MutableMap<String, Composer> = mutableMapOf(),
    private val preference: (String) -> String? = { null },
    private val save: (String, String?) -> Unit = { _, _ -> },
    private val proxies: WorkspaceProxies = WorkspaceProxies(session),
    private val skillDirectory: SkillDirectory = SkillDirectory(session),
    private val savedDrafts: ChatDraftStore? = null,
    private val copies: SavedCopies? = null,
    private val onCopied: suspend (JSONObject) -> Unit = {},
    internal val writes: ProviderKeyWrites = ProviderKeyWrites(),
    internal val compaction: CompactionModel = CompactionModel(session),
    costVisible: suspend () -> Boolean = { false },
    chatCost: suspend (String) -> ChatCost? = { null },
    private val automationOffers: () -> Boolean = { false },
    // Null in the demo, which has no workspace to connect to.
    terminalFor: ((title: String, TerminalTarget) -> TerminalHost)? = null,
    previewSupport: PreviewSupport? = null,
    val portProtocol: PortProtocolPreference = PortProtocolPreference({ null }, { _, _ -> }),
    val diffStyle: DiffStyle = DiffStyle(),
    val recentModels: RecentModels = RecentModels(),
    // Outlives the screen, so a big file keeps uploading through a rotation or a look at another chat.
    private val uploadScope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
    val favoriteModels: FavoriteModels = FavoriteModels(session, uploadScope),
) : ChatFiles {
    val origin get() = session.account.origin
    val userId get() = session.account.id
    val mcpConnections = session.account.origin.mcpConnections
    @Volatile private var visitMcp: List<String>? = null
    private val requests = ConversationRequests(session.account.origin, id)
    private val builds = BuildRequests(session.account.origin)
    private val copyName = "chat:$id"
    val git = GitFeed(session, requests, sockets)
    /** The stored message that the thread has to scroll to, on an older page too. */
    val wantedMessage = MutableStateFlow<Long?>(null)
    val earlierAttachments = EarlierAttachments { before -> session.get(requests.attachments(before)) }
    val cost = OverviewCost(costVisible, chatCost)
    val automationsOffered: Boolean get() = automationOffers()
    val linkedAutomations = LinkedAutomations(
        session.account.origin, send = session::request, offered = automationOffers,
        online = { session.online.value }, demo = session.demo != null,
    )
    val collapsedSections = CollapsedSections(id, preference, save)
    // The panel tab this chat showed last (iOS ChatPanelModel).
    var panelTab: PanelTab
        get() = savedTab(preference("agents.last-active-tab.$id"))
        set(value) {
            if (state.value.record?.archived == true) return
            save("agents.last-active-tab.$id", when (value) {
                PanelTab.Summary -> "summary"
                PanelTab.Git -> "git"
                PanelTab.Terminal -> terminals?.active?.id ?: PanelTerminalTab.builtInId
                PanelTab.Preview -> previews?.active?.id ?: "preview"
            })
        }
    private val state = MutableStateFlow(ConversationView())
    val view = state.asStateFlow()
    private val panelTabs = SavedPanelTabs(id, view, preference, save)
    val terminals = terminalFor?.let { PanelTerminals(id, view, git.panel, it, panelTabs, preference) }
    val previews = previewSupport?.let { PanelPreviews(id, view, git.panel, it, panelTabs, preference) }

    // ChatWorkspaceWatch.startWorkspace. The workspace watch reports the build.
    fun startWorkspace() {
        val scope = visitScope?.takeIf { it.isActive } ?: return
        val before = state.value
        val workspaceId = before.record?.workspaceId ?: return
        val action = before.workspace?.startAction() ?: return
        if (before.starting) return
        state.update { it.copy(starting = true, startError = null) }
        scope.launch {
            try {
                val error = session.startWorkspace(builds, workspaceId, before.workspace, action)
                state.update { it.copy(startError = error) }
            } finally {
                state.update { it.copy(starting = false) }
            }
        }
    }

    fun workspaceDetail() = WorkspaceDetailFeed(session, builds, sockets, proxies.region, portProtocol)

    suspend fun listeningPorts(agentId: String) = decodeListeningPorts(session.get(builds.listeningPorts(agentId)))

    private val visit = Mutex()
    private val prompts = RecentPrompts(state) { parsePrompts(session.get(requests.prompts())) }
    private val nestedCalls = NestedCallReader(state) { message -> requests.readNestedCalls(message, session::get) }
    private val inner = InnerCallReader({ state.value.history }) { message -> requests.readInnerCalls(message, session::get) }
    val innerCalls get() = inner.state

    /** The user opened the card of a `bash` call that has ended. */
    fun openInnerCalls(messageId: Long, bashId: String) {
        inner.open(visitScope?.takeIf { it.isActive } ?: return, messageId, bashId)
    }

    /** Runs while the card of a `bash` call is open and its command or one of its calls runs. */
    suspend fun followInnerCalls(messageId: Long): Nothing = inner.follow(messageId)

    fun retryInnerCalls(messageId: Long) = inner.retry(messageId)

    private suspend fun watchInnerCalls() = inner.observe { after, onLink, onEvent ->
        session.watch(
            requestUrl = { requests.watchNestedCalls(after()) },
            sockets = sockets,
            onOpen = { onLink(true) },
            onDisconnect = { onLink(false) },
            // A server without the watch says so with one of these. The others can pass.
            onRejected = { error -> if (error.status in 400..499 && error.status !in setOf(401, 408, 429)) throw error else false },
        ) { text -> requests.innerEvent(text)?.let { onEvent(it) } }
    }

    private val overviewOrder = OverviewOrder(state) { order ->
        parsePreferences(JSONObject(session.request(PersonalSettingsRequests(origin).overviewOrder(order)))).overviewOrder
    }
    private val refreshes = Channel<Unit>(Channel.CONFLATED)
    @Volatile private var lastWaits: Boolean? = null
    private val pages = Channel<Long>(Channel.CONFLATED)
    private val permissions = Channel<Unit>(Channel.CONFLATED)
    private val catalogs = Channel<Unit>(Channel.CONFLATED)
    private val workspaceMenus = Channel<Unit>(Channel.CONFLATED)
    private val workspaceRetries = Channel<Unit>(Channel.CONFLATED)
    private val skillMenus = Channel<Unit>(Channel.CONFLATED)
    @Volatile private var visitScope: CoroutineScope? = null
    // Loads the transcript asks for once. They stay here until they finish, so one that the end
    // of a visit cuts off runs again in the next.
    private val loads = MutableStateFlow(emptyList<suspend () -> Unit>())

    fun loadPromptsAhead(on: Boolean) = prompts.loadAhead(on)

    suspend fun earlierPrompts(): List<String>? = withContext(Dispatchers.Default) { prompts.earlier() }

    /** Shows and saves the order of the overview's sections. False when the server did not take it. */
    suspend fun saveOverviewOrder(order: List<OverviewSection>): Boolean = overviewOrder.save(order)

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

    private val compactionSaves = Mutex()
    private val lastCompactionSave = AtomicInteger()

    /**
     * Null returns the model to its default. The visit owns the request, so closing the sheet does not stop it.
     * One request at a time. Of the changes that wait, only the last is sent.
     */
    suspend fun saveCompaction(model: String, percent: Int?) {
        val scope = visitScope?.takeIf { it.isActive } ?: return
        val number = lastCompactionSave.incrementAndGet()
        scope.launch {
            compactionSaves.withLock {
                val view = state.value
                val current = view.composer.catalog?.let { view.contextSettings?.setting(it, model, null)?.percent }
                if (number != lastCompactionSave.get() || percent != null && percent == current) return@withLock
                state.update { it.copy(compactionSave = CompactionSave.Saving) }
                val saved = optionalRequest { session.request(session.account.origin.changeThreshold(model, percent)) } != null
                state.update {
                    if (saved) it.copy(contextSettings = it.contextSettings?.withPersonal(model, percent), compactionSave = CompactionSave.Idle)
                    else it.copy(compactionSave = if (percent == null) CompactionSave.ResetFailed else CompactionSave.SaveFailed)
                }
            }
        }.join()
    }

    fun forgetCompactionFailure() {
        state.update { if (it.compactionSave == CompactionSave.Saving) it else it.copy(compactionSave = CompactionSave.Idle) }
    }

    fun retryPermissions() { permissions.trySend(Unit) }

    override suspend fun download(file: ChatAttachment): ByteArray = file.bytes { session.download(requests.file(it), chatFileLimit) }

    override suspend fun recording(id: String, target: OutputStream) =
        session.downloadTo(requests.file(id), 100L * 1024 * 1024, target)

    tailrec fun loadSpawnModel(organization: String, model: String) {
        val key = organization to model
        val before = state.value
        if (before.record?.settings?.organization != organization || key in before.spawnModels ||
            !validResourceId(organization) || !validResourceId(model)) return
        val marked = before.copy(spawnModels = before.spawnModels + (key to null))
        if (!state.compareAndSet(before, marked)) return loadSpawnModel(organization, model)
        load {
            val url = session.account.origin.spawnModel(organization, model)
            val value = optionalRequest { SpawnModel.decode(session.get(url), model) }
            state.update { it.copy(spawnModels = if (value == null) it.spawnModels - key else it.spawnModels + (key to value)) }
        }
    }

    private fun load(block: suspend () -> Unit) = loads.update { it + block }

    fun loadPlan(file: String) {
        if (!validResourceId(file)) return
        load {
            val text = optionalRequest { session.get(requests.file(file)) }
            state.update { it.copy(plans = it.plans + (file to text)) }
        }
    }

    private val uploads = ConcurrentHashMap<LocalFile, Job>()
    val uploading get() = uploads.isNotEmpty()

    // Every window that shows the draft asks, and one upload answers them all.
    suspend fun upload(file: DraftFile) {
        val source = file.source ?: return
        val job = uploads.computeIfAbsent(source) {
            uploadScope.launch(start = CoroutineStart.LAZY) {
                try {
                    uploadWhileDrafted(file, source)
                    // Between visits nothing else saves the result.
                    if (visitScope == null) keepDraft()
                } finally {
                    uploads.remove(source)
                }
            }
        }
        job.start()
        job.join()
    }

    private suspend fun uploadWhileDrafted(file: DraftFile, source: LocalFile) = coroutineScope {
        fun ConversationView.waits() = composer.draft.files.any { it.source === source && it.uploading }
        if (!state.value.waits()) return@coroutineScope
        val sending = launch(start = CoroutineStart.LAZY) { send(file) }
        val removed = launch {
            state.first { !it.waits() }
            sending.cancel()
        }
        sending.start()
        sending.join()
        removed.cancel()
    }

    /** Whether the chat is still there, and the user's own to write in. */
    suspend fun takesShares(): Boolean = optionalRequest { record() }?.let { it.owned && !it.archived } == true

    /** Adds what another app shared to the draft once the chat is ready. Its files upload as picked ones do. */
    fun share(text: String, files: List<DraftFile>) {
        val added = files.map { it.copy(deferred = false) }
        uploadScope.launch {
            // A message that is being edited or sent is not the draft.
            state.first { it.canAttach && it.composer.editing == null }
            editDraft({ draft -> draft.adding(text).let { it.copy(files = it.files + added) } }, clearSharedWarning = false)
            added.forEach { launch { upload(it) } }
        }
    }

    fun cancelUploads() = uploads.values.forEach { it.cancel() }

    private suspend fun send(file: DraftFile) {
        // A request that began since the file was added holds it back. Removing the file ends the wait.
        val snapshot = state.first { it.canAttach }
        val organization = snapshot.record?.settings?.organization ?: return
        val provider = snapshot.selectedModel?.providerType
        val workspace = snapshot.record.workspaceId.takeIf { snapshot.editable && snapshot.workspaceConnected }
        fun update(replacement: DraftFile) {
            state.update { view ->
                val replaced = view.composer.draft.replace(file, replacement)
                val changed = view.uploadGate?.takeIf { it != UploadGate.Connected }?.let { gate -> replaced.passed(gate) { it } } ?: replaced
                val draft = if (view.composer.editing == null) changed.forWorkspace(view.record?.workspaceId) else changed
                view.copy(composer = view.composer.copy(draft = draft))
            }
        }
        update(session.upload(file, organization, provider, workspace, requests, ::update))
    }

    /** How many windows show this chat. They share its stream, which one of them runs at a time. */
    var windows = 0

    fun endVisit() {
        if (windows > 1) return
        visitMcp = null
        git.panel.value = null
    }

    /** Waits until a visit that is ending has saved what it leaves. */
    suspend fun visitEnded() = visit.withLock {}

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

    fun retryWorkspace() { workspaceRetries.trySend(Unit) }

    fun retryNestedCalls() = nestedCalls.retry()

    fun reloadSkills() { skillMenus.trySend(Unit) }

    fun reloadContextSettings() {
        visitScope?.launch {
            // A save goes on after its page has closed.
            snapshotFlow { compaction.saving }.first { !it }
            loadContextSettings()
        }
    }

    fun reloadCatalog() { catalogs.trySend(Unit) }

    fun editHistory(id: Long) { state.update { it.beginHistory(id) } }

    fun cancelEdit(edit: ComposerEdit) {
        if (edit.kind == EditKind.Queue) submit(QueueChange.Edit(edit.id, false))
        else state.update { if (it.composer.editing?.historyId == edit.id) it.cancelHistory() else it }
    }

    fun edit(change: (ComposerDraft) -> ComposerDraft) = editDraft(change)

    private fun editDraft(change: (ComposerDraft) -> ComposerDraft, clearSharedWarning: Boolean = true) {
        state.update { view ->
            if (!view.canDraft) return@update view
            val composer = view.composer
            val changed = change(composer.draft)
            val draft = if (clearSharedWarning && changed.text != composer.draft.text)
                changed.copy(sharedTextRemoved = false) else changed
            val edit = composer.editing?.let {
                it.copy(changedModel = it.changedModel || draft.model != composer.draft.model,
                    changedEffort = it.changedEffort || draft.effort != composer.draft.effort)
            }
            view.copy(composer = composer.copy(draft = draft, editing = edit))
        }
    }

    fun submit(action: Submission, afterTurn: Boolean = false) { trySubmit(action, afterTurn) }

    /** False when the chat cannot take [action] now. */
    tailrec fun trySubmit(action: Submission, afterTurn: Boolean): Boolean {
        val scope = visitScope?.takeIf { it.isActive } ?: return false
        val view = state.value
        val resolved = if (action == Submission.Send) view.sendAction() ?: return false else action
        val allowed = when (resolved) {
            is ChatCommand, is EditMessage -> view.sendAction() == resolved
            is QueueChange -> view.accepts(resolved)
            is WorkspaceChange -> view.accepts(resolved)
            is ContextAction -> view.accepts(resolved)
            is ToolReply -> view.accepts(resolved)
            is WorkspaceAnswer -> view.accepts(resolved)
            Submission.Send -> view.canSend
            is Spoken -> view.canSpeak
            Submission.Interrupt -> view.canInterrupt
            Submission.Plan -> view.editable && view.composer.pending == null && view.composer.connected
        }
        if (!allowed) return false
        val submission = SubmissionRequest(resolved, view, afterTurn)
        if (!state.compareAndSet(view, submission.begin())) return trySubmit(action, afterTurn)
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            // A screen transition cancels the socket, not a write already accepted by the user.
            withContext(NonCancellable) {
                try {
                    val reply = session.request(submission.request(requests))
                    if (resolved == Submission.Send || resolved is Spoken || resolved is ToolReply) recentModels.record(view.selectedModel?.id)
                    state.update { submission.finish(it, reply = reply) }
                } catch (e: IOException) {
                    state.update { submission.finish(it, e) }
                }
                if (resolved != Submission.Interrupt && resolved !is QueueChange.Promote) refresh()
            }
        }
        return true
    }

    fun update(event: ChatWatch) {
        if (event.kind == "fork_change") {
            // It comes after the status change, so the read for that can still have the old value.
            val waits = event.activity?.get(id) ?: return
            // A read that is on its way can bring the value of an earlier event.
            val told = lastWaits
            lastWaits = waits
            if (waits != state.value.record?.summary?.waitsForAnswer || told != null && told != waits) refresh()
            return
        }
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
            when (error.status) {
                400 -> state.update { it.copy(failure = LoadFailure.Failed) }
                404, 403 -> state.update { it.copy(failure = LoadFailure.Missing) }
                else -> throw error
            }
        } finally {
            visitScope = null
            // A visit ends by cancellation, which would cut this short once it suspends.
            withContext(NonCancellable) {
                if (state.value.failure == LoadFailure.Missing) {
                    prompts.forget()
                    copies?.delete(copyName)
                }
                keepDraft()
                state.update { if (it.failure == null && it.history != null) it.left(it.history) else ConversationView(failure = it.failure) }
            }
        }
    }

    // For the next visit, and for one after this feed or the process is gone.
    private suspend fun keepDraft() {
        val view = state.value
        if (view.history == null) return
        val composer = view.composer
        if (view.owned && savedDrafts != null) withContext(Dispatchers.Default) {
            savedDrafts.save(id, composer.editing?.previous ?: composer.draft)
        }
        if (composer.draft.copy(sharedTextRemoved = false) == ComposerDraft() && composer.error == null && composer.editing == null) drafts.remove(id)
        else drafts[id] = Composer(draft = composer.draft.parked(), error = composer.error,
            editing = composer.editing?.let { it.copy(previous = it.previous.parked()) })
    }

    private suspend fun writeCopy(copies: SavedCopies) {
        val view = state.value
        val record = view.record ?: return
        val server = record.server ?: return
        val history = view.history ?: return
        val chat = JSONObject(server.json.toString())
            .put("title", record.title)
            .put("archived", record.archived)
            .put("status", (view.status ?: record.status).wire)
        val page = history.encodeCopy(chat, chatCopyBytes)
        if (page == null) copies.delete(copyName)
        else if (copies.write(copyName, page.toString().toByteArray(Charsets.UTF_8),
            confirmedAt = view.copiedAt?.toEpochMilli())) onCopied(chat)
    }

    // What a visit leaves on screen for the next one.
    private fun ConversationView.left(history: ConversationState) = copy(history = history.nextVisit(), paging = Paging.Ready,
        notice = null, contextRefresh = ContextRefresh.Idle, compactionSave = CompactionSave.Idle, startError = null,
        composer = composer.copy(draft = composer.draft.withoutUploadedBytes(), connected = false, pending = null,
            sendingDraft = null, stopRequested = false,
            editing = composer.editing?.let { it.copy(previous = it.previous.withoutUploadedBytes()) }))

    private suspend fun observe() = coroutineScope {
        refreshes.tryReceive()
        // Completes once the record is current.
        val fresh = CompletableDeferred<Unit>()
        if (state.value.history == null) savedView()?.let { state.value = it }
        val returning = state.value.history != null
        if (returning) {
            state.update { it.copy(composer = it.composer.copy(pickedMcp = visitMcp)).followQueue() }
            visitScope = this
            inner.nextVisit()
            refresh()
        } else try {
            state.value = ConversationView()
            val initial = load().followQueue()
            visitScope = this
            state.value = initial
            fresh.complete(Unit)
        } catch (e: IOException) {
            state.value = ConversationView(failure = if (e is HttpFailure && (e.status == 404 || e.status == 403)) LoadFailure.Missing else LoadFailure.Failed)
            return@coroutineScope
        } catch (_: JSONException) {
            state.value = ConversationView(failure = LoadFailure.Failed)
            return@coroutineScope
        }
        launch {
            // Files that wait for the workspace go up by themselves, whoever starts it.
            state.collect { state.update { it.withWaitingFiles() } }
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
        // Undispatched: a visit that ends at once would cancel this before it starts, and nothing would be written.
        if (copies != null) launch(start = CoroutineStart.UNDISPATCHED) {
            val initialReopened = copies.reopened.value
            try {
                fresh.await()
                launch {
                    copies.reopened.collect { reopened ->
                        if (reopened != initialReopened && !state.value.active) writeCopy(copies)
                    }
                }
                state.map { it.active to it.copiedAt }.distinctUntilChanged().drop(1).collect { (active, _) ->
                    if (!active) writeCopy(copies)
                }
            } finally {
                // Do not write before this visit has confirmed the chat with the server.
                if (fresh.isCompleted) withContext(NonCancellable) { writeCopy(copies) }
            }
        }
        launch {
            val started = mutableSetOf<suspend () -> Unit>()
            loads.collect { wanted ->
                for (load in wanted) if (started.add(load)) launch {
                    load()
                    loads.update { it - load }
                }
            }
        }
        launch {
            for (menu in workspaceMenus) {
                state.update { it.copy(workspaceListFailed = false) }
                val rows = optionalRequest { decodeWorkspaces(session.get(NewChatRequests(session.account.origin).workspaces)) }
                state.update { it.copy(workspaces = rows, workspaceListFailed = rows == null) }
            }
        }
        launch { fetchPages() }
        launch {
            fresh.await()
            launch { watchInnerCalls() }
            nestedCalls.observe()
        }
        launch { refreshRecord(fresh) }
        launch { state.watchWorkspace(session, requests, sockets, workspaceRetries, ::refresh) }
        // Each of these asks once, so without a network they would replace what the last visit loaded.
        launch {
            fresh.await()
            launch { loadParent() }
            launch { loadCatalog() }
            launch { loadContextSettings() }
            launch { loadSkills() }
            launch { prompts.observe() }
            launch { queuePermissions() }
            launch { state.watchCapacity(session) }
            launch { state.watchWorkspaceRequest(session, requests) }
            launch { previews?.load() }
            if (returning) launch {
                val history = state.value.history
                val turnStart = history?.turnStartId
                val first = history?.messages?.firstOrNull()
                // The size limit can cut a copy inside its last turn.
                if (turnStart != null && first != null && turnStart < first.id) older()
                val version = overviewOrder.version
                val preferences = preferences() ?: return@launch
                state.update { view ->
                    view.copy(preferences = if (overviewOrder.accepts(version)) preferences else preferences.copy(overviewOrder = view.preferences.overviewOrder))
                }
            }
            state.first { it.portForwardAgent != null }
            proxies.region.collect { region -> state.update { it.copy(region = region) } }
        }
        var reloadAfterReject = false
        session.watch(
            requestUrl = { requests.stream(state.value.history!!.version) },
            sockets = sockets,
            onRejected = { error ->
                if (error.status != 400) return@watch false
                // A 400 rejects the snapshot position after a restore; it is not a dropped connection.
                if (reloadAfterReject) throw error
                try {
                    val replacement = newestHistory()
                    state.update { view ->
                        val current = view.history!!
                        val history = replacement.copy(promptRevision = current.promptRevision + 1,
                            historyGeneration = current.historyGeneration + 1).retainNested(current).mergeNested()
                        view.copy(history = history, composer = view.composer.copy(connected = false)).followQueue()
                    }
                    reloadAfterReject = true
                    true
                } catch (_: IOException) {
                    false
                } catch (_: JSONException) {
                    false
                }
            },
            onOpen = {
                reloadAfterReject = false
                state.update { it.copy(history = it.history!!.reopened(), notice = null, composer = it.composer.copy(connected = true)) }
                if (state.value.copiedAt != null) refresh()
            },
            onDisconnect = {
                reloadAfterReject = false
                state.update { view ->
                    val history = view.history!!
                    val unsettled = view.active || history.retry != null || history.live.blocks.isNotEmpty() || !fresh.isCompleted
                    view.copy(composer = view.composer.copy(connected = false)).let { if (unsettled) it.reconnecting() else it }
                        .let { if (session.online.value) it else it.disconnected() }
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
                val arrived = after.history.arrived
                if (arrived.isNotEmpty()) previews?.published?.tryEmit(arrived)
                if (refreshChat) refresh()
            } catch (_: JSONException) {
                state.update { it.copy(notice = StreamNotice.Malformed) }
                throw IOException()
            }
        }
    }

    private suspend fun load() = coroutineScope {
        val record = async { record() }
        val prefs = async { preferences() ?: DisplayPreferences() }
        val history = newestHistory()
        val current = record.await()
        view(history, current, prefs.await())
    }

    private suspend fun view(history: ConversationState, record: ChatRecord, preferences: DisplayPreferences): ConversationView {
        val restored = if (record.owned) drafts[id] ?: savedDrafts?.load(id)?.let { Composer(draft = it) } else null
        return ConversationView(history, preferences = preferences, composer = (restored ?: Composer()).copy(pickedMcp = visitMcp))
            .withWorkspace(record, null)
    }

    private suspend fun savedView(): ConversationView? {
        val store = copies ?: return null
        val copy = store.read(copyName) ?: return null
        try {
            val page = JSONObject(copy.json)
            val history = decodeCopy(id, page)
            if (history.version <= 0) throw JSONException("Invalid snapshot version")
            val record = decodeRecord(page.getJSONObject("chat"))
            return view(history, record, DisplayPreferences()).copy(copiedAt = Instant.ofEpochMilli(copy.confirmedAt))
        } catch (_: JSONException) {
            store.delete(copyName)
            return null
        }
    }

    private suspend fun newestHistory(): ConversationState {
        val history = ConversationState.seed(id, requests.page(fetch = session::get))
        if (history.version <= 0) throw IOException()
        return history
    }

    private suspend fun preferences() = optionalRequest {
        parsePreferences(JSONObject(session.get(requests.preferences)), defaultShell = DisplayPreferences().shell)
    }

    private fun ConversationView.reconnecting() =
        if (notice != null || history?.error != null || status == ChatStatus.Error) this else copy(notice = StreamNotice.Reconnecting)

    // The last known state stays on screen, but nothing in it looks live.
    private fun ConversationView.disconnected() = if (copiedAt != null) this else copy(copiedAt = Instant.now(),
        record = record?.copy(status = status ?: record.status),
        history = history?.copy(status = null, subagentStatus = emptyMap(), retry = null))

    private suspend fun record(): ChatRecord {
        val chat = JSONObject(session.get(requests.chat))
        if (chat.getString("id") != id) throw IOException()
        return decodeRecord(chat)
    }

    private fun decodeRecord(chat: JSONObject): ChatRecord {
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
        return ChatRecord(chat.getString("title"), ChatStatus.of(chat.getString("status")), chat.optBoolean("archived"),
            chat.optional("workspace_id")?.takeIf(::validResourceId), TurnError.decode(chat.optJSONObject("last_error")),
            settings, settings.owner == session.account.id, titleUpdatedAt, chat.optional("agent_id"),
            chat.optJSONObject("context")?.let(PinnedContext::decode), summary, chat.linkedChatFiles(),
            chat.string("build_id").takeIf(::validWorkspaceId), chat.opt("queued_for_capacity") == true, ServerRow(chat))
    }

    private suspend fun loadParent() {
        state.map { it.record?.summary?.parentId }.distinctUntilChanged().collectLatest { parent ->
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
        val before = state.value.contextSettings
        val thresholds = async { optionalRequest { JSONObject(session.get(origin.compactionThresholds)) } }
        val overrides = optionalRequest { JSONObject(session.get(origin.contextOverrides(organization))) }
        val settings = ContextSettings.decode(thresholds.await(), overrides)
        // A threshold saved in the meantime is newer.
        state.update { if (it.contextSettings?.personal == before?.personal) it.copy(contextSettings = settings) else it }
    }

    private suspend fun loadCatalog() = coroutineScope {
        catalogs.tryReceive()
        while (true) {
            val record = state.value.record ?: return@coroutineScope
            val org = record.settings?.organization?.takeIf(::validResourceId) ?: return@coroutineScope
            val models = async { optionalRequest { session.modelCatalog(org) } }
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

    private suspend fun refreshRecord(fresh: CompletableDeferred<Unit>) {
        while (true) {
            val record = state.value.record!!
            if (!fresh.isCompleted || state.value.copiedAt != null ||
                record.status == ChatStatus.Running && !record.archived) withTimeoutOrNull(5000) { refreshes.receive() }
            else refreshes.receive()
            if (state.value.composer.pending is WorkspaceChange) continue
            val before = state.value.record
            val updated = optionalRequest(allowMissing = false) { record() }
            if (updated == null) {
                if (!fresh.isCompleted) state.update { it.reconnecting() }
                continue
            }
            var applied = false
            state.update { view ->
                applied = view.record === before && view.composer.pending !is WorkspaceChange
                if (!applied) return@update view
                val next = view.withWorkspace(updated, view.workspace.takeIf { before?.workspaceId == updated.workspaceId }).afterStop()
                    .copy(copiedAt = null)
                // The stream can be back before the record.
                if (!fresh.isCompleted && next.composer.connected && next.notice == StreamNotice.Reconnecting) next.copy(notice = null)
                else next
            }
            if (applied) fresh.complete(Unit)
        }
    }

    private suspend fun fetchPages() {
        for (before in pages) {
            val history = state.value.history!!
            if (!history.hasMore || history.messages.firstOrNull()?.id != before) continue
            state.update { it.copy(paging = Paging.Loading) }
            val page = optionalRequest(allowMissing = false) { requests.page(before, session::get) }
            try {
                state.update {
                    when {
                        history.resetVersion != it.history!!.resetVersion ||
                            history.historyGeneration != it.history.historyGeneration -> it.copy(paging = Paging.Ready)
                        page == null -> it.copy(paging = Paging.Failed)
                        else -> it.copy(history = it.history.older(page, history), paging = Paging.Ready)
                    }
                }
            } catch (_: JSONException) {
                state.update { it.copy(paging = Paging.Failed) }
            }
        }
    }
}
