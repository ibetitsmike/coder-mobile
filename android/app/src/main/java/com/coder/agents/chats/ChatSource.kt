package com.coder.agents.chats

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.auth.coderHttp
import com.coder.agents.auth.watch
import com.coder.agents.conversation.ConversationRequests
import com.coder.agents.conversation.NewChatRequests
import com.coder.agents.wire.Organization
import com.coder.agents.wire.decodeOrganizations
import com.coder.agents.wire.featureVisible
import com.coder.agents.wire.optional
import com.coder.agents.workspaces.WorkspaceBuilds
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import okhttp3.WebSocket
import org.json.JSONObject

// Everything the chats and projects screens ask the deployment. A model takes only the part it uses.
internal interface ChatSource : ProjectFormSource, ProjectSkillSource, ProjectInstructionsSource, ProjectAccessSource, ChatSharingSource {
    val writes: ChatWrites
    /** False while the deployment cannot be reached. */
    val online: StateFlow<Boolean>
    suspend fun propose(id: String): String
    suspend fun workspaceName(chat: ChatSummary): String?
    suspend fun archivePlan(chat: ChatSummary): ArchivePlan
    suspend fun page(query: ChatQuery, offset: Int): ChatPage
    /** What the phone keeps of this list, or null. */
    suspend fun saved(query: ChatQuery): SavedChatList? = null
    suspend fun projects(): List<ChatProject>
    // The organizations the create project form offers (GET /api/v2/organizations).
    suspend fun organizations(): List<Organization>
    suspend fun deleteProject(project: ChatProject)
    // The deployment prices its chats (useFeatureVisibility().aibridge).
    suspend fun showsCost(): Boolean
    suspend fun chatCost(root: String): ChatCost?
    // Asked when the chat menu opens.
    suspend fun shareAllowed(chat: ChatSummary): Boolean
    suspend fun watch(onOpen: () -> Unit, onUpdate: (ChatWatch) -> Unit)
}

internal class DeploymentChats(
    private val session: Session,
    private val observe: (ChatSummary, String?) -> Unit,
    private val sockets: WebSocket.Factory = coderHttp,
    private val savedChats: SavedChats? = null,
    private val onWatch: (Boolean) -> Unit = {},
    private val waiting: (Map<String, Boolean>, Boolean) -> Unit = { _, _ -> },
    /** The snapshot of the launcher has this chat as one that waits for the user. */
    private val knownWaiting: (String) -> Boolean = { false },
    private val onArchived: suspend (String) -> Unit = {},
) : ChatSource {
    override val origin = session.account.origin

    override val userId = session.account.id
    private val builds = WorkspaceBuilds(origin, send = session::request)
    val attentionChanges = Channel<Unit>(Channel.CONFLATED)
    // Subagents that started to wait, which a refresh on its way may not know yet.
    private val waitingSubagents = mutableSetOf<String>()

    override val writes = ChatWrites { id, change ->
        session.request(ConversationRequests(origin, id).change(change))
        if (change == ChatEdit.Archive(true) || change is ChatEdit.ArchiveAndDelete) onArchived(id)
        if (change is ChatEdit.ArchiveAndDelete && change.workspace != null) stalled = builds.deleteArchived(change.workspace)
    }

    override val online get() = session.online

    override suspend fun propose(id: String): String {
        val body = session.request(ConversationRequests(origin, id).proposeTitle())
        return JSONObject(body).getString("title").also {
            require(it.isNotBlank() && it.codePointCount(0, it.length) <= maxChatTitle)
        }
    }

    override suspend fun workspaceName(chat: ChatSummary): String? {
        val workspace = chat.workspaceId ?: return null
        val url = ConversationRequests(origin, chat.id).workspace(workspace)
        return JSONObject(session.get(url)).optional("name")?.ifBlank { null }
    }

    override suspend fun archivePlan(chat: ChatSummary) = builds.archivePlan(requireNotNull(chat.workspaceId), chat.createdAt)

    override suspend fun saved(query: ChatQuery): SavedChatList? =
        if (query.saved) savedChats?.load() else null

    override suspend fun page(query: ChatQuery, offset: Int): ChatPage {
        val body = session.get(query.url(origin, offset))
        if (query.saved && offset == 0) savedChats?.savePage(body)
        val page = withContext(Dispatchers.Default) {
            decodeChatPage(body, search = query.search.isNotBlank(), archived = query.filters.archived)
        }
        if (query.search.isBlank()) {
            page.rows.forEach { observe(it, null) }
            waiting(page.rows.associate { it.id to it.waitsForAnswer }, false)
        }
        return page
    }

    override suspend fun projects(): List<ChatProject> {
        val body = session.get(projectsUrl(origin))
        return withContext(Dispatchers.Default) { decodeProjects(body) }
    }

    override suspend fun organizations(): List<Organization> {
        val body = session.get(NewChatRequests(origin).organizations)
        return withContext(Dispatchers.Default) { decodeOrganizations(body) }
    }

    override suspend fun createProject(organization: String, name: String, description: String, icon: String): ChatProject {
        val body = session.request(origin.projectCreate(organization, name, description, icon))
        return withContext(Dispatchers.Default) { decodeProject(JSONObject(body)) }
    }

    override suspend fun updateProject(project: ChatProject, name: String, description: String, icon: String): ChatProject {
        val body = session.request(origin.projectUpdate(requireNotNull(project.organization), project.id, name, description, icon))
        return withContext(Dispatchers.Default) { decodeProject(JSONObject(body)) }
    }

    override suspend fun deleteProject(project: ChatProject) {
        session.request(origin.projectDelete(requireNotNull(project.organization), project.id))
    }

    override suspend fun projectSkills(project: ChatProject): List<ProjectSkill> {
        val body = session.get(ProjectSkillRequests(origin, requireNotNull(project.organization), project.id).list)
        return withContext(Dispatchers.Default) { decodeProjectSkills(body) }
    }

    override suspend fun projectSkill(project: ChatProject, name: String): ProjectSkillDetail {
        val body = session.get(ProjectSkillRequests(origin, requireNotNull(project.organization), project.id).detail(name))
        return withContext(Dispatchers.Default) { decodeProjectSkillDetail(body) }
    }

    override suspend fun saveProjectSkill(project: ChatProject, name: String?, edit: ProjectSkillEdit) {
        val requests = ProjectSkillRequests(origin, requireNotNull(project.organization), project.id)
        val request = if (name == null) requests.create(edit) else requests.update(name, edit)
        session.request(request)
    }

    override suspend fun deleteProjectSkill(project: ChatProject, name: String) {
        session.request(ProjectSkillRequests(origin, requireNotNull(project.organization), project.id).delete(name))
    }

    override suspend fun showsCost(): Boolean = try {
        featureVisible(session.get(NewChatRequests(origin).entitlements), "aibridge")
    } catch (e: HttpFailure) {
        if (e.status == 404) false else throw e
    }

    override suspend fun chatCost(root: String): ChatCost? {
        val url = origin.resolve("/api/v2/chats")!!.newBuilder().addPathSegment(root).addPathSegment("cost").build()
        return try {
            val body = session.get(url)
            withContext(Dispatchers.Default) { decodeChatCost(body) }
        } catch (e: HttpFailure) {
            if (e.status == 404) null else throw e
        }
    }

    override suspend fun chatAcl(chatId: String): ChatAcl = session.chatAcl(chatId)

    override suspend fun changeAcl(chatId: String, target: ShareOption, read: Boolean) = session.changeAcl(chatId, target, read)

    override suspend fun shareDirectory(organization: String): ShareDirectory = session.shareDirectory(organization)

    override suspend fun shareAllowed(chat: ChatSummary): Boolean = session.shareAllowed(chat)

    override suspend fun projectInstructions(project: ChatProject): String =
        decodeProjectInstructions(session.get(ProjectInstructionsRequests(origin, project).url))

    override suspend fun saveProjectInstructions(project: ChatProject, instructions: String): String =
        decodeProjectInstructions(session.request(ProjectInstructionsRequests(origin, project).save(instructions)))

    override suspend fun deleteProjectInstructions(project: ChatProject) {
        session.request(ProjectInstructionsRequests(origin, project).delete())
    }

    override suspend fun projectAccess(project: ChatProject): List<ProjectAccessEntry> {
        val body = session.get(ProjectAccessRequests(origin, project).url)
        return withContext(Dispatchers.Default) { decodeProjectAccess(body) }
    }

    override suspend fun changeProjectAccess(project: ChatProject, id: String, group: Boolean, role: String) {
        session.request(ProjectAccessRequests(origin, project).change(id, group, role))
    }

    /** Every turn of a subagent sends events. Only the start and the end of waiting for the user are worth a refresh. */
    private fun changesWaitingSubagent(event: ChatWatch): Boolean {
        val id = event.chat.id
        val known = id in waitingSubagents || knownWaiting(id)
        val waits = event.kind != "deleted" && (event.kind == "action_required" || event.chat.waitsForUser)
        if (waits) waitingSubagents.add(id) else waitingSubagents.remove(id)
        return waits != known
    }

    override suspend fun watch(onOpen: () -> Unit, onUpdate: (ChatWatch) -> Unit) {
        var live = false
        try {
            session.watch({ origin.resolve("/api/v2/chats/watch")!! }, sockets, onOpen = {
                if (!live) {
                    live = true
                    onWatch(true)
                }
                attentionChanges.trySend(Unit)
                onOpen()
            }, onDisconnect = {
                if (live) {
                    live = false
                    onWatch(false)
                }
            }) { text ->
                val event = withContext(Dispatchers.Default) { decodeWatch(text) } ?: return@watch
                if (event.kind == "fork_change") {
                    if (event.activity != null) {
                        attentionChanges.trySend(Unit)
                        waiting(event.activity, true)
                    }
                } else {
                    when (event.kind) {
                        "created", "deleted", "status_change", "title_change", "action_required" ->
                            if (event.parentId == null || changesWaitingSubagent(event)) attentionChanges.trySend(Unit)
                    }
                    observe(event.chat, event.kind)
                    event.waitsForAnswer?.let { waiting(mapOf(event.chat.id to it), true) }
                }
                onUpdate(event)
                // Archiving on another device sends this too.
                if (event.kind == "deleted") onArchived(event.chat.id)
            }
        } finally {
            if (live) {
                live = false
                onWatch(false)
            }
        }
    }
}
