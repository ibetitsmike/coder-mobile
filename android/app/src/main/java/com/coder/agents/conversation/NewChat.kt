package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import com.coder.agents.chats.ChatProject
import com.coder.agents.wire.Organization
import com.coder.agents.wire.decodeOrganizations
import com.coder.agents.wire.validResourceId
import java.io.IOException
import com.coder.agents.workspaces.BuildRequests
import com.coder.agents.workspaces.Workspace
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal data class NewChatOptions(
    val organization: String,
    val catalog: ModelCatalog,
    val personal: ModelOverride,
    val mcp: McpServers,
)

internal data class NewChatState(
    val organizations: List<Organization> = emptyList(),
    val organization: String? = null,
    val workspaces: List<ChatWorkspace> = emptyList(),
    val workspace: String? = null,
    val project: String? = null,
    val options: NewChatOptions? = null,
    val setup: ModelSetup? = null,
    val skills: Skills? = null,
    val draft: ComposerDraft = ComposerDraft(),
    val pickedMcp: List<String>? = null,
    val planning: Boolean = false,
    val modifierEnter: Boolean = true,
    val loading: Boolean = true,
    val denied: Boolean = false,
    val submitting: Boolean = false,
    val created: String? = null,
    val failed: Boolean = false,
    val error: String? = null,
    val starting: Boolean = false,
    val startError: StartError? = null,
) {
    val mcpIds get() = pickedMcp ?: options?.mcp?.defaults.orEmpty()
    val skillScope get() = organization?.let { SkillScope(it, project) }
    val model get() = options?.catalog?.selected(draft.model, options.personal.model)
    val effort get() = model?.let { selected ->
        selected.effort(draft.effort ?: options?.personal?.takeIf { it.model == selected.id }?.effort)
    }
    val canDraft get() = !denied && !loading && !submitting && created == null &&
        organization != null && options?.organization == organization
    /** Text can be written after a failed load too. Everything else needs what the load brings. */
    val canWrite get() = enabled || failed && options == null && !denied && !loading && !submitting && created == null
    val enabled get() = canDraft && model != null
    val connectedWorkspace get() = availableWorkspaces.find { it.id == workspace && it.connected }?.id
    val selectedWorkspace get() = availableWorkspaces.find { it.id == workspace }
    /** Null while no workspace is selected. */
    val uploadGate get() = selectedWorkspace?.bound?.uploadGate(null, starting)
    val canSend get() = enabled && draft.sendable && (connectedWorkspace != null || draft.files.none { it.deferred && it.workspace })
    val availableWorkspaces get() = workspaces.filter { it.organization == organization }
    fun projects(all: List<ChatProject>) = all.filter { it.organization == organization }
}

private const val linkSlot = "link"

internal class NewChat(
    internal val session: Session,
    private val preference: (String) -> String?,
    private val skillDirectory: SkillDirectory = SkillDirectory(session),
    internal val writes: ProviderKeyWrites = ProviderKeyWrites(),
    private val savedDrafts: ChatDraftStore? = null,
    // Outlives the screen, whose last change is saved as it closes.
    private val scope: CoroutineScope = CoroutineScope(Dispatchers.Unconfined),
    val recentModels: RecentModels = RecentModels(),
    val favoriteModels: FavoriteModels = FavoriteModels(session, scope),
    private val save: (String, String?) -> Unit,
) {
    private val origin = session.account.origin
    val mcpConnections = origin.mcpConnections
    private val requests = NewChatRequests(origin)
    private val builds = BuildRequests(origin)
    var state by mutableStateOf(NewChatState())
        private set

    /** The chat opens in voice mode. */
    var speaking by mutableStateOf(false)
        private set
    /** The prompt's dictation has not started yet. It starts once, not each time the form shows. */
    var dictates by mutableStateOf(false)
        private set

    fun speak(on: Boolean) {
        speaking = on
        dictates = on
    }

    fun dictationStarted() { dictates = false }

    private suspend fun organizations(): List<Organization> = coroutineScope {
        val permission = async { JSONObject(session.request(requests.permissions())).getBoolean("createChat") }
        val entitlements = async {
            try {
                multipleOrganizations(session.get(requests.entitlements))
            } catch (e: HttpFailure) {
                if (e.status != 404) throw e
                false
            }
        }
        val orgs = decodeOrganizations(session.get(requests.organizations))
        if (!permission.await()) return@coroutineScope emptyList()
        if (orgs.size <= 1 && !entitlements.await()) return@coroutineScope orgs
        val allowed = JSONObject(session.request(requests.permissions(orgs)))
        orgs.filter { allowed.optBoolean(it.id) }
    }

    private suspend fun options(org: String): NewChatOptions = coroutineScope {
        val models = async { session.modelCatalog(org) }
        val personal = async { rootOverride(session.get(requests.overrides(org))) }
        val mcp = McpServers.decode(session.get(origin.mcpServers(org)), preference(mcpKey(org)))
        NewChatOptions(org, models.await(), personal.await(), mcp)
    }

    private var entry: ChatProject? = null
    private var beforeEntry: String? = null
    private var entryApplied = false

    /** The failed build the form opened for. */
    private var debugged: String? = null
    var debug by mutableStateOf<BuildDebug?>(null)
        private set
    private val debugs get() = debug == BuildDebug.Loading || debug == BuildDebug.Ready

    /** The form holds the text of a link, apart from the user's own draft. */
    var linked by mutableStateOf(false)
        private set

    // The form has one draft of its own and one for each project it opens from (NewChatModel.swift, draftStorageKey).
    // The prompt of a build or a link has a slot that is never saved, so it does not replace the user's own draft.
    private val slot get() = if (debugs) "debug-build" else if (linked) linkSlot else entry?.let { "new-chat:${it.id}" } ?: "new-chat"
    /** The drafts read so far, with the local files that cannot be saved. */
    private val drafts = mutableMapOf<String, SavedDraft>()

    suspend fun restoreDraft() {
        val key = slot
        if (key in drafts) return
        val saved = savedDrafts?.find(key) ?: SavedDraft()
        if (key in drafts) return
        drafts[key] = saved
        if (key == slot) showDraft()
    }

    private fun showDraft() {
        val saved = drafts[slot] ?: SavedDraft()
        val organization = state.organization ?: preference("agents.selected-organization-id") ?: saved.organization
        state = state.copy(organization = organization,
            draft = if (organization == saved.organization) saved.draft else saved.draft.withoutOrganization())
    }

    private fun keepDraft() {
        // Before it is read, the saved draft must not be replaced by an empty one.
        if (state.submitting || slot !in drafts) return
        val ownProject = entry != null && (!entryApplied || state.project == entry?.id)
        val draft = if (ownProject) state.draft else state.draft.dropSkills(setOf(SkillSource.Project))
        val kept = SavedDraft(draft.parked(), state.organization)
        drafts[slot] = kept
        val key = slot
        if (savedDrafts != null && !debugs && !linked) scope.launch { savedDrafts.save(key, kept.draft, kept.organization) }
    }

    suspend fun saveDrafts() {
        try {
            snapshotFlow { state.takeUnless { it.submitting }?.let { SavedDraft(it.draft, it.organization) } }.filterNotNull().collect {
                keepDraft()
                delay(250)
            }
        } finally {
            keepDraft()
        }
    }

    /** A provider key or model override change can move the models while the form keeps its draft. */
    val stale get() = keysVersion != writes.version
    private var keysVersion = writes.version

    suspend fun load() {
        keysVersion = writes.version
        if (state.submitting || state.created != null) return
        restoreDraft()
        state = state.copy(loading = true, setup = null, failed = false, denied = false, error = null)
        try {
            // The draft can change while this loads, so only the loaded values go in.
            val apply: (NewChatState) -> NewChatState = withContext(Dispatchers.Default) {
                val workspaces = async { decodeWorkspaces(session.get(requests.workspaces)) }
                val shortcut = async {
                    JSONObject(session.get(origin.userPreferences)).modifierEnter
                }
                val orgs = organizations()
                val project = entry
                val selected = project?.organization ?: state.organization ?: preference("agents.selected-organization-id")
                // A project's chat belongs in its own organization, so it has no fallback.
                val org = orgs.find { it.id == selected }
                    ?: if (project == null) orgs.find { it.default } ?: orgs.firstOrNull() else null
                val options = org?.let { options(it.id) }
                val available = workspaces.await()
                val workspace = (state.workspace ?: preference("agents.selected-workspace-id"))?.takeIf { id ->
                    available.any { it.id == id && it.organization == org?.id }
                }
                val modifierEnter = shortcut.await();
                { it.copy(organizations = orgs, organization = org?.id, denied = org == null, workspaces = available,
                    workspace = workspace, options = options, modifierEnter = modifierEnter, loading = false) }
            }
            val loaded = apply(state)
            val selected = loaded.model?.id
            val stored = selected?.let { preference("agents.reasoning-effort.$it") }
            val draft = if (loaded.organization == state.organization) loaded.draft else ComposerDraft(
                text = loaded.draft.text, files = loaded.draft.files.filter { it.unplaced },
                sharedTextRemoved = loaded.draft.sharedTextRemoved)
            state = loaded.copy(draft = draft.copy(effort = draft.effort ?: stored),
                pickedMcp = loaded.pickedMcp.takeIf { loaded.organization == state.organization })
            entry?.takeIf { !entryApplied && it.organization == state.organization }?.let {
                state = state.copy(project = it.id, skills = null)
                entryApplied = true
            }
            passFiles()
        } catch (e: IOException) {
            loadFailed(e)
        } catch (e: JSONException) {
            loadFailed(e)
        }
    }

    suspend fun loadSetup() {
        val options = state.options ?: return
        val slug = state.organizations.first { it.id == options.organization }.slug
        val setup = withContext(Dispatchers.Default) { session.modelSetup(options.catalog, options.organization, slug) }
        if (state.options === options) state = state.copy(setup = setup)
    }

    private fun loadFailed(error: Exception) {
        state = state.copy(loading = false, failed = true, options = null, error = (error as? HttpFailure)?.apiMessage)
    }

    suspend fun reloadSkills(refreshProject: Boolean) {
        val scope = state.skillScope ?: return
        val skills = skillDirectory.load(scope, refreshProject)
        if (state.skillScope == scope) state = state.copy(skills = skills)
    }

    fun chooseOrganization(id: String) {
        if (state.submitting || state.organization == id || state.organizations.none { it.id == id }) return
        save("agents.selected-organization-id", id)
        save("agents.selected-workspace-id", null)
        switchOrganization(id)
    }

    // A New Chat opened from a project page uses the project's organization
    // until the form closes, without touching the saved preferences
    // (AgentCreateForm.tsx:300-310). The next load fills the options and then
    // selects the project once, so a later choice in the form stands.
    fun enter(project: ChatProject) {
        val organization = project.organization ?: return
        if (state.submitting || entry?.id == project.id) return
        keepDraft()
        if (entry == null) beforeEntry = state.organization
        leavePrompt()
        entry = project
        entryApplied = false
        if (state.organization == organization) state = state.copy(loading = true) else switchOrganization(organization)
        showDraft()
    }

    private fun leavePrompt() {
        debugged = null
        debug = null
        linked = false
        drafts.remove(linkSlot)
    }

    /** Shows the text of a link alone. The user's draft comes back with [discardLink], or once the form closes. */
    fun link(prompt: String) {
        if (state.submitting) return
        if (entry != null || debugged != null || state.created != null) clear() else keepDraft()
        linked = true
        val picked = ComposerDraft(model = state.draft.model, effort = state.draft.effort)
        drafts[linkSlot] = SavedDraft(picked.adding(prompt), state.organization)
        showOtherDraft()
    }

    suspend fun discardLink() {
        if (state.submitting || !linked) return
        leavePrompt()
        restoreDraft()
        showOtherDraft()
    }

    // An error of the last send belongs to the draft that leaves. One of the load stays.
    private fun showOtherDraft() {
        showDraft()
        if (state.options != null) state = state.copy(failed = false, error = null)
    }

    /** Opens the general form with this workspace, whose organization the chat must share. */
    fun enter(workspace: Workspace) {
        if (state.submitting) return
        if (entry != null || debug != null || linked || state.created != null) clear()
        val organization = workspace.organizationId
        if (organization != null && organization != state.organization) {
            save("agents.selected-organization-id", organization)
            switchOrganization(organization)
        }
        save("agents.selected-workspace-id", workspace.id)
        state = state.copy(workspace = workspace.id, startError = null, loading = true)
    }

    fun enter(build: String) {
        if (state.submitting || debugged == build) return
        clear()
        debugged = build
        debug = BuildDebug.Loading
        drafts[slot] = SavedDraft()
        showDraft()
    }

    /** Fills the form with the build's prompt and logs (AgentCreatePage.tsx:185-273). Without them the form is the usual one. */
    suspend fun loadBuild() {
        val id = debugged?.takeIf { debug == BuildDebug.Loading } ?: return
        var filled: ComposerDraft? = null
        val result = try {
            withContext(Dispatchers.Default) {
                val build = JSONObject(session.get(builds.buildById(id)))
                buildNotFailed(build) ?: BuildDebug.Ready.also { filled = buildDebugDraft(build, JSONArray(session.get(builds.logs(id)))) }
            }
        } catch (e: IOException) {
            BuildDebug.Unavailable((e as? HttpFailure)?.apiMessage)
        } catch (_: JSONException) {
            BuildDebug.Unavailable(null)
        }
        if (debugged != id) return
        debug = result
        val draft = filled
        if (draft != null) state = state.copy(draft = state.draft.copy(text = draft.text, files = draft.files))
        else {
            restoreDraft()
            showDraft()
        }
    }

    private fun switchOrganization(id: String) {
        state = state.copy(organization = id, workspace = null, project = null, options = null, setup = null, skills = null, pickedMcp = null,
            draft = state.draft.withoutOrganization(), loading = true)
    }

    // What another organization can use: text and files that are not uploaded yet.
    private fun ComposerDraft.withoutOrganization() =
        dropSkills(setOf(SkillSource.Project, SkillSource.Organization, SkillSource.Workspace))
            .copy(files = files.filter { it.unplaced }, model = null, effort = null)

    fun toggleMcp(id: String) {
        if (!state.enabled) return
        val options = state.options ?: return
        val ids = options.mcp.toggle(id, state.mcpIds) ?: return
        state = state.copy(pickedMcp = ids)
        save(mcpKey(options.organization), JSONArray(ids).toString())
    }

    fun chooseWorkspace(id: String?) {
        if (!state.canDraft || (id != null && state.availableWorkspaces.none { it.id == id })) return
        save("agents.selected-workspace-id", id)
        state = state.copy(workspace = id, startError = null)
        if (id == null) state = state.copy(draft = state.draft.copy(files = state.draft.files.filterNot { it.workspace }))
        else passFiles()
    }

    /** Selects a workspace that was just made from this form. The draft stays. */
    suspend fun attach(workspace: Workspace) {
        val organization = state.organization
        if (state.submitting || workspace.organizationId != organization || organization == null) return
        save("agents.selected-workspace-id", workspace.id)
        state = state.copy(workspaces = state.workspaces.filterNot { it.id == workspace.id } +
            ChatWorkspace(workspace.id, workspace.name, organization), workspace = workspace.id, startError = null)
        refreshWorkspace()
    }

    // Before the chat exists, a file that can go still waits for it.
    private fun passFiles() {
        val gate = state.uploadGate ?: return
        if (gate == UploadGate.Connected && !state.enabled) return
        state = state.copy(draft = state.draft.passed(gate) { it.copy(deferred = true, issue = null) })
    }

    suspend fun startWorkspace() {
        val selected = state.selectedWorkspace ?: return
        val action = selected.bound?.startAction() ?: return
        if (state.starting) return
        state = state.copy(starting = true, startError = null)
        passFiles()
        try {
            val error = session.startWorkspace(builds, selected.id, selected.bound, action)
            if (error == null) refreshWorkspace() else state = state.copy(startError = error)
        } finally {
            state = state.copy(starting = false)
            passFiles()
        }
    }

    /** The list is only read when the form opens, so this reads the selected workspace again. */
    suspend fun refreshWorkspace() {
        val id = state.workspace ?: return
        val fresh = optionalRequest { decodeChatWorkspace(JSONObject(session.get(builds.workspace(id)))) } ?: return
        if (state.workspace != id || fresh.id != id) return
        state = state.copy(workspaces = state.workspaces.map { if (it.id == id) fresh else it })
        passFiles()
    }

    fun chooseProject(id: String?) {
        if (state.enabled && state.project != id) {
            state = state.copy(project = id, skills = null, draft = state.draft.dropSkills(setOf(SkillSource.Project)))
        }
    }
    fun plan() { if (state.enabled) state = state.copy(planning = !state.planning) }
    fun edit(change: (ComposerDraft) -> ComposerDraft) {
        if (state.canDraft) {
            val next = change(state.draft)
            state = state.copy(draft = if (next.text != state.draft.text) next.copy(sharedTextRemoved = false) else next)
        } else if (state.canWrite) state = state.copy(draft = state.draft.changed(change(state.draft).text))
    }

    /** A file for the workspace waits for one, as a picked file does. */
    suspend fun share(text: String, files: List<DraftFile>) {
        if (state.submitting) return
        if (state.created != null) clear()
        discardLink()
        restoreDraft()
        val draft = state.draft
        val next = draft.adding(text).copy(files = draft.files + files.map {
            if (it.workspace) it.copy(deferred = false, issue = UploadIssue.NoWorkspace) else it
        })
        state = if (state.enabled) state.copy(draft = next, failed = false, error = null) else state.copy(draft = next)
        passFiles()
    }

    suspend fun upload(file: DraftFile) {
        val org = state.organization ?: return
        val provider = state.model?.providerType
        val workspace = state.connectedWorkspace.takeIf { state.enabled }
        // Not edit(), which drops changes while the form reloads.
        fun store(next: DraftFile) {
            if (state.organization == org) state = state.copy(draft = state.draft.replace(file, next))
        }
        store(session.upload(file, org, provider, workspace, null, ::store))
        passFiles()
    }

    fun chooseModel(id: String) {
        if (!state.enabled || state.options?.catalog?.model(id) == null) return
        state = state.copy(draft = state.draft.copy(model = id, effort = preference("agents.reasoning-effort.$id")))
    }

    fun chooseEffort(effort: String) {
        val model = state.model ?: return
        if (!state.enabled || effort !in model.efforts) return
        save("agents.reasoning-effort.${model.id}", effort)
        state = state.copy(draft = state.draft.copy(effort = effort))
    }

    suspend fun submit(projects: List<ChatProject>) {
        val current = state
        if (!current.canSend) return
        val options = current.options ?: return
        val project = current.project?.takeIf { id -> current.projects(projects).any { it.id == id } }
        val draft = if (project == null) current.draft.dropSkills(setOf(SkillSource.Project)) else current.draft
        if (!draft.sendable) {
            state = current.copy(draft = draft, project = project)
            return
        }
        val model = current.model ?: return
        val deferred = draft.files.filter { it.deferred && it.workspace }
        state = current.copy(draft = current.draft.copy(sharedTextRemoved = false), submitting = true, failed = false, error = null)
        withContext(NonCancellable) {
            RunningUploads.track(draft.files.filter { it.deferred }) {
                try {
                    for (file in draft.files.filter { it.staged }) {
                        val result = session.upload(file.copy(deferred = false), options.organization, model.providerType, null, null)
                        state = state.copy(draft = state.draft.replace(file, result))
                        if (result.issue != null) {
                            state = state.copy(submitting = false)
                            return@track
                        }
                    }
                    val input = TurnInput(draft.text, model.id, current.effort, state.draft.uploaded, draft.skills)
                    val request = requests.create(options.organization, input, current.mcpIds, current.workspace, project, current.planning,
                        deferred = deferred.isNotEmpty())
                    val created = JSONObject(session.request(request)).getString("id")
                    if (!validResourceId(created)) throw IOException()
                    if (deferred.isNotEmpty()) sendDeferred(created, deferred, input, current.mcpIds)
                    recentModels.record(model.id)
                    state = NewChatState(created = created, loading = false)
                    keepDraft()
                } catch (e: IOException) {
                    state = state.copy(submitting = false, failed = true, error = (e as? HttpFailure)?.apiMessage)
                } catch (_: JSONException) {
                    state = state.copy(submitting = false, failed = true)
                }
            }
        }
    }

    private suspend fun sendDeferred(id: String, files: List<DraftFile>, input: TurnInput, mcpIds: List<String>) {
        val chat = ConversationRequests(origin, id)
        var sending = false
        files.forEach { it.source?.sent = 0 }
        try {
            val uploads = files.map { file ->
                val info = requireNotNull(file.info)
                val upload = chat.uploadWorkspace(info, requireNotNull(file.source))
                val response = session.request(upload)
                try {
                    UploadedFile.decode(response, requireNotNull(state.workspace))
                } catch (error: JSONException) {
                    throw IOException(error)
                }
            }
            sending = true
            session.request(requests.firstMessage(chat.chat, input.copy(files = input.files + uploads), mcpIds, state.planning))
        } catch (failure: IOException) {
            files.forEach { it.source?.sent = 0 }
            try {
                session.request(chat.archive(true))
            } catch (error: IOException) {
                if (sending && error is HttpFailure && error.status == 409) return
            }
            throw failure
        }
    }

    /** Back to the general form and its draft, after one opened for a project, a failed build or a link. */
    fun leave() { if (entry != null || debugged != null || linked) clear() }

    fun clear() {
        if (state.submitting) return
        speak(false)
        keepDraft()
        state = NewChatState(organization = if (entry != null) beforeEntry else state.organization)
        entry = null
        leavePrompt()
        showDraft()
    }
}
