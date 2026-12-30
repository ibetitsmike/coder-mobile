package com.coder.agents

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.ArchivePlan
import com.coder.agents.chats.ChatAcl
import com.coder.agents.chats.ChatCost
import com.coder.agents.chats.ChatDiff
import com.coder.agents.chats.ChatPage
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.ChatQuery
import com.coder.agents.chats.ChatSource
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.ChatWatch
import com.coder.agents.chats.ChatWrites
import com.coder.agents.chats.DiffRef
import com.coder.agents.chats.ProjectAccessEntry
import com.coder.agents.chats.ProjectPins
import com.coder.agents.chats.ProjectSkillEdit
import com.coder.agents.chats.ShareDirectory
import com.coder.agents.chats.ShareGroup
import com.coder.agents.chats.ShareMember
import com.coder.agents.chats.ShareOption
import com.coder.agents.chats.decodeProjectSkill
import com.coder.agents.chats.decodeProjectSkillDetail
import com.coder.agents.chats.matches
import com.coder.agents.demo.createProjectSkill
import com.coder.agents.demo.demoSkills
import com.coder.agents.demo.updateProjectSkill
import com.coder.agents.wire.Organization
import java.time.Instant
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.flow.MutableStateFlow
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject

internal object SampleSource : ChatSource {
    // The pinned reorder example adds a second pin so the sheet of the last
    // pinned chat shows both Move up and Move down.
    var secondPin = false
    // The sharing sheets share one ACL and directory so remove and add work.
    private var sharedAcl = ChatAcl(
        groups = listOf(ShareGroup("g", "release", "Release managers", 4, "org")),
        users = listOf(ShareMember("u", "priya", "Priya Sharma", null)),
    )
    private val directory = ShareDirectory(
        members = listOf(
            ShareMember("u", "priya", "Priya Sharma", "priya@example.com"),
            ShareMember("u2", "sam", "Sam Ortiz", "sam@example.com"),
        ),
        groups = listOf(
            ShareGroup("g", "release", "Release managers", 4, "org"),
            ShareGroup("g2", "platform", "Platform team", 7, "org"),
        ),
    )
    // The projects screens add the shared Docs project; the project page also
    // adds an older Platform API chat and prices its chats.
    var sharedProjects = false
    var projectNameOverride: String? = null
    var pageSample = false
    var loaded by mutableStateOf(false)
        private set
    override val userId = "sample"
    override val origin = "https://coder.example.com".toHttpUrl()
    override val writes = ChatWrites { _, _ -> }
    override val online = MutableStateFlow(true)
    override suspend fun archivePlan(chat: ChatSummary) = ArchivePlan(null, confirm = false)
    override suspend fun chatAcl(chatId: String): ChatAcl = sharedAcl
    override suspend fun changeAcl(chatId: String, target: ShareOption, read: Boolean) {
        sharedAcl = when (target) {
            is ShareOption.User -> sharedAcl.copy(users = sharedAcl.users.filter { it.id != target.id } + listOfNotNull(target.member.takeIf { read }))
            is ShareOption.Group -> sharedAcl.copy(groups = sharedAcl.groups.filter { it.id != target.id } + listOfNotNull(target.group.takeIf { read }))
        }
    }

    override suspend fun shareDirectory(organization: String) = directory
    override suspend fun shareAllowed(chat: ChatSummary) = chat.id != "5"
    override suspend fun propose(id: String) = "Add workspace quota endpoint"
    override suspend fun workspaceName(chat: ChatSummary) = if (chat.id == "3") "quota-api" else null

    override suspend fun projects() = listOf(
        ChatProject("p", projectNameOverride?.takeIf { it.isNotBlank() } ?: "Platform API", "org", owner = userId, description = "coderd endpoints and database.", memberCount = 3, groupCount = 1,
            update = true, delete = true),
        ChatProject("d", "Dashboard", "org", owner = userId, description = "Frontend work under site/", memberCount = 3, groupCount = 1,
            update = true, delete = true),
        ChatProject("r", "Reliability", "org", owner = userId, description = "Flaky tests and CI", memberCount = 3, groupCount = 1),
    ) + if (sharedProjects) listOf(
        ChatProject("s", "Docs", "example-corp", owner = "priya", description = "Guides and release notes", memberCount = 5,
            update = true, delete = true, share = true)
    ) else emptyList()

    // The form and the picker read these; the sample has one organization.
    override suspend fun organizations() = listOf(Organization("org", "Coder", default = true))

    // The sample form keeps its edits in memory until the harness resets.
    private var edits = mutableMapOf<String, Triple<String, String, String>>()
    override suspend fun createProject(organization: String, name: String, description: String, icon: String) =
        ChatProject("p", name, organization, icon = icon.ifBlank { null }, owner = userId, description = description,
            memberCount = 1, update = true, delete = true)

    override suspend fun updateProject(project: ChatProject, name: String, description: String, icon: String): ChatProject {
        edits[project.id] = Triple(name, description, icon)
        return project.copy(name = name, description = description, icon = icon.ifBlank { null })
    }

    override suspend fun deleteProject(project: ChatProject) {
        edits.remove(project.id)
    }

    private var instructions = "Run `go test ./...` before opening a pull request.\nMoney is integer cents, never a float."
    override suspend fun projectInstructions(project: ChatProject) = instructions
    override suspend fun saveProjectInstructions(project: ChatProject, instructions: String): String {
        this.instructions = instructions
        return instructions
    }
    override suspend fun deleteProjectInstructions(project: ChatProject) { instructions = "" }

    private var access = listOf(
        ProjectAccessEntry("sample", "Demo User", "demo"),
        ProjectAccessEntry("u", "Priya Sharma", "priya", role = "admin"),
        ProjectAccessEntry("g", "Release managers", group = ShareGroup("g", "release", "Release managers", 4, "org"), role = "use"),
    )
    override suspend fun projectAccess(project: ChatProject) = access
    override suspend fun changeProjectAccess(project: ChatProject, id: String, group: Boolean, role: String) {
        access = access.filter { it.id != id || role.isNotEmpty() }.map { if (it.id == id) it.copy(role = role) else it }
    }

    // The skills screen edits this store in memory until the harness resets.
    private val skills = demoSkills().toMutableMap().apply {
        getValue("review-database-query").put("updated_at", Instant.now().minusSeconds(3 * 3600).toString())
        getValue("release-notes").put("updated_at", Instant.now().minusSeconds(26 * 3600).toString())
    }
    private fun skill(name: String) = skills[name] ?: throw HttpFailure(404)
    override suspend fun projectSkills(project: ChatProject) = skills.values.map(::decodeProjectSkill)
    override suspend fun projectSkill(project: ChatProject, name: String) = decodeProjectSkillDetail(skill(name).toString())
    override suspend fun saveProjectSkill(project: ChatProject, name: String?, edit: ProjectSkillEdit) {
        if (name == null) createProjectSkill(skills, edit.toBody()) else updateProjectSkill(skill(name), edit.toBody())
    }
    override suspend fun deleteProjectSkill(project: ChatProject, name: String) {
        skills.remove(name) ?: throw HttpFailure(404)
    }

    override suspend fun page(query: ChatQuery, offset: Int): ChatPage {
        val rows = sampleChats(secondPin, pageSample)
            .filter { query.matches(it) && it.title.contains(query.search.trim(), ignoreCase = true) }
        loaded = true
        return ChatPage(rows, rows.size)
    }

    override suspend fun showsCost() = pageSample

    override suspend fun chatCost(root: String) = if (pageSample) ChatCost(1_284_000, 2) else null

    override suspend fun watch(onOpen: () -> Unit, onUpdate: (ChatWatch) -> Unit) = Unit
}

// A stand-in for the account session's ProjectPins, keeping pin orders in
// memory so the pin menu and the move actions work in the harness.
@Composable
internal fun samplePins(): ProjectPins {
    val orders = remember { ConcurrentHashMap(mutableMapOf("p" to 1)) }
    return remember {
        ProjectPins(ProjectPins.Service(
            summaries = { sampleSummaries(orders) },
            pin = { _, project -> orders[project] = (orders.values.maxOrNull() ?: 0) + 1 },
            unpin = { _, project -> orders.remove(project) },
            reorder = { ids ->
                val next = LinkedHashMap<String, Int>()
                ids.forEachIndexed { index, id -> next[id] = index + 1 }
                orders.entries.sortedBy { it.value }.map { it.key }
                    .filter { it !in next }
                    .forEachIndexed { index, id -> next[id] = ids.size + index + 1 }
                orders.clear()
                orders.putAll(next)
            },
        ))
    }
}

private fun sampleSummaries(pinned: Map<String, Int>): String {
    val own = sampleChats().filter { !it.archived && it.parentId == null && it.ownerId == SampleSource.userId && it.projectId != null }
        .groupBy { it.projectId!! }
    val rows = JSONArray()
    for (id in listOf("p", "d", "r", "s")) {
        val chats = own[id].orEmpty()
        val statuses = chats.map { it.status }
        val row = JSONObject()
            .put("project_id", id)
            .put("pinned", pinned.containsKey(id))
            .put("pin_order", pinned[id] ?: 0)
            .put("own_chat_count", chats.size)
            .put("own_unread_count", chats.count { it.unread })
            .put("own_running", statuses.any { it.working })
            .put("own_needs_attention", statuses.any { it == ChatStatus.RequiresAction || it == ChatStatus.Error || it == ChatStatus.Paused })
        chats.maxOfOrNull { it.updatedAt }?.let { row.put("last_activity_at", it.toString()) }
        rows.put(row)
    }
    return rows.toString()
}

internal fun sampleChats(secondPin: Boolean = false, pageSample: Boolean = false): List<ChatSummary> {
    val now = Instant.now()
    val rows = listOf(
        ChatSummary("1", "Migrate auth callbacks to OIDC", ChatStatus.RequiresAction, now.minusSeconds(120),
            unread = true, pinOrder = 1, projectId = "p", lastTurn = "Asked: keep the legacy callback route?"),
        ChatSummary("2", "Fix flaky provisioner test", ChatStatus.Running, now,
            projectId = "r", lastTurn = "Sonnet streaming…", diffs = listOf(ChatDiff(DiffRef("", ""), "draft", "https://example.com/org/api/pull/5", 42, 7))),
        ChatSummary("3", "Add workspace quota endpoint", ChatStatus.Waiting, now.minusSeconds(3600),
            projectId = "p", workspaceId = "workspace", lastTurn = "Opened PR #18402 with tests", shared = true,
            diffs = listOf(ChatDiff(DiffRef("", ""), "open", "https://example.com/org/api/pull/18402", 318, 24))),
        ChatSummary("4", "Investigate slow dashboard queries", ChatStatus.Error, now.minusSeconds(18000),
            projectId = "d", lastTurn = "Workspace startup failed"),
        ChatSummary("5", "Draft release notes for 2.35", ChatStatus.Paused, now.minusSeconds(21600)),
    )
    val pinned = ChatSummary("6", "Onboard the analytics agent", ChatStatus.Waiting, now.minusSeconds(600),
        pinOrder = 2, lastTurn = "Shared the first-run checklist")
    val audit = ChatSummary("7", "Paginate audit log queries", ChatStatus.Waiting, now.minusSeconds(86_400),
        projectId = "p", lastTurn = "Merged yesterday")
    return ((if (secondPin) rows + pinned else rows) + if (pageSample) listOf(audit) else emptyList())
        .map { it.copy(ownerId = "sample", organizationId = "org") }
}
