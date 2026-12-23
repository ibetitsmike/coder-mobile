package com.coder.agents

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.material3.Text
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.coder.agents.auth.Account
import com.coder.agents.auth.Discovery
import com.coder.agents.auth.Endpoints
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import com.coder.agents.chats.ChatAction
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.actions
import com.coder.agents.chats.ChatWrites
import com.coder.agents.chats.ChatDiff
import com.coder.agents.chats.ChatPage
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.ChatQuery
import com.coder.agents.chats.ChatSource
import com.coder.agents.chats.ChatWatch
import com.coder.agents.chats.ChatSharingModel
import com.coder.agents.chats.ChatAcl
import com.coder.agents.chats.ShareDirectory
import com.coder.agents.chats.ShareOption
import com.coder.agents.chats.ShareGroup
import com.coder.agents.chats.ShareMember
import com.coder.agents.chats.ChatCost
import com.coder.agents.chats.ProjectAccessEntry
import com.coder.agents.chats.ProjectAccessModel
import com.coder.agents.chats.ProjectInstructionsModel
import com.coder.agents.chats.ProjectSkill
import com.coder.agents.chats.SkillMarkdownException
import com.coder.agents.chats.decodeProjectSkill
import com.coder.agents.chats.decodeProjectSkillDetail
import com.coder.agents.chats.parseSkillMarkdown
import com.coder.agents.chats.ProjectSkillDetail
import com.coder.agents.chats.ProjectSkillEdit
import com.coder.agents.chats.EmojiPickerModel
import com.coder.agents.chats.ProjectForm
import com.coder.agents.chats.ProjectPins
import com.coder.agents.chats.SkinTone
import com.coder.agents.chats.decodeEmojiData
import com.coder.agents.chats.matches
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.DiffRef
import com.coder.agents.conversation.*
import com.coder.agents.git.*
import com.coder.agents.ui.AccountButton
import android.graphics.Paint
import com.coder.agents.ui.UsageRings
import com.coder.agents.ui.UsageSettings
import com.coder.agents.ui.CapacityCallout
import com.coder.agents.ui.ChatActions
import com.coder.agents.ui.EmojiPickerSheet
import com.coder.agents.ui.ChatSharingSheet
import com.coder.agents.ui.ProjectSkillsModel
import com.coder.agents.ui.ProjectSkillsScreen
import com.coder.agents.ui.ShareTargetPicker
import com.coder.agents.ui.RenameChatDialog
import com.coder.agents.demo.DemoServer
import com.coder.agents.ui.LocalAttachmentDownload
import com.coder.agents.ui.ModelOverridesScreen
import com.coder.agents.ui.ProjectAccessScreen
import com.coder.agents.ui.ProjectInstructionsScreen
import com.coder.agents.ui.RenameDraft
import com.coder.agents.ui.chatStatus
import com.coder.agents.ui.copyChatValue
import com.coder.agents.ui.GitPanelView
import com.coder.agents.ui.AgentPanes
import com.coder.agents.ui.AgentsScreen
import com.coder.agents.ui.ConversationScreen
import com.coder.agents.ui.ChatSelection
import com.coder.agents.ui.DeploymentScreen
import com.coder.agents.ui.HomeSection
import com.coder.agents.ui.DeleteProjectDialog
import com.coder.agents.ui.ProjectFormSheet
import com.coder.agents.ui.NotificationChoices
import com.coder.agents.ui.NotificationsScreen
import com.coder.agents.ui.NotificationSettings
import com.coder.agents.ui.SecretsPage
import com.coder.agents.ui.SecretsRemoveDialog
import com.coder.agents.ui.PinnedQuestions
import com.coder.agents.ui.QuestionDraft
import com.coder.agents.ui.WelcomeScreen
import com.coder.agents.ui.WorkspaceScreen
import com.coder.agents.ui.ChatOverview
import com.coder.agents.ui.ChatOverviewView
import com.coder.agents.ui.OverviewAttachments
import com.coder.agents.conversation.OverviewCostState
import com.coder.agents.conversation.PanelTab
import com.coder.agents.ui.AddPanelMenu
import com.coder.agents.ui.AgentSheet
import com.coder.agents.ui.OpenPreviewTool
import com.coder.agents.ui.PanelTabBar
import com.coder.agents.ui.PreviewPanel
import com.coder.agents.ui.PanelTabs
import com.coder.agents.ui.TerminalPanel
import com.coder.agents.conversation.decodeProviderKeys
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.ListeningPort
import com.coder.agents.workspaces.BuildRequests
import com.coder.agents.terminal.TerminalHost
import com.coder.agents.terminal.TerminalTarget
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceAgent
import com.coder.agents.workspaces.WorkspaceDetailFeed
import com.coder.agents.workspaces.WorkspaceBuild
import com.coder.agents.workspaces.WorkspaceBuilds
import com.coder.agents.workspaces.WorkspaceController
import com.coder.agents.workspaces.WorkspaceFeed
import com.coder.agents.workspaces.WorkspaceFilterChoices
import com.coder.agents.workspaces.WorkspaceFilterTemplate
import com.coder.agents.workspaces.WorkspacePage
import com.coder.agents.workspaces.WorkspaceQuery
import java.io.IOException
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.first
import org.json.JSONObject
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okhttp3.WebSocket

class DesignActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            var screen by retain { mutableStateOf(intent.getStringExtra("CoderScreen")) }
            var choices by remember { mutableStateOf(NotificationChoices(lock = true)) }
            SampleSource.sharedProjects = false
            SampleSource.pageSample = false
            val composer = retain(screen == "08-composer-model-picker", screen == "06-conversation" || screen == "07-panel-git") {
                SampleComposer(screen)
            }
            CoderTheme {
                Surface {
                    when (screen) {
                        "02-deployment-url" -> DeploymentScreen(
                            onBack = ::finish,
                            initialAddress = "coder.example.com",
                            check = {
                                val url = "https://coder.example.com/".toHttpUrl()
                                Discovery.Found(it, "v2.35", Endpoints(url, url, url, url, url))
                            },
                            onContinue = { screen = "03-notifications-and-lock" },
                        )
                        "notification-settings" -> NotificationSettings(
                            getSharedPreferences("design-notifications", MODE_PRIVATE), "https://coder.example.com/".toHttpUrl(), ::finish,
                        )
                        "03-notifications-and-lock" -> NotificationsScreen(
                            choices, canLock = true, onChange = { choices = it }, onBack = ::finish,
                            onAllow = { screen = "04-chats" }, onSkip = { screen = "04-chats" },
                        )
                        "04-chats", "05-chat-actions", "05-chat-actions-pinned", "09-workspaces",
                        "10-workspace-actions", "10-workspace-delete", "22-workspace-schedule", "22-workspace-schedule-limit",
                        "23-agent-logs", "24-workspace-notices", "25-workspace-parameters", "25-workspace-parameters-viewer",
                        "26-workspace-terminal", "26-workspace-terminal-exited", "26-workspace-terminal-offline", "26-workspace-terminal-starting", "26-workspace-terminal-error",
                        "27-workspace-ports", "27-workspace-ports-share", "27-workspace-ports-viewer",
                        "29-workspace-filter", "29-workspace-filter-limited",
                        "13-expanded-chats", "14-expanded-panel" -> {
                            val panel = screen == "14-expanded-panel"
                            val expanded = screen == "13-expanded-chats" || panel
                            val selection = remember {
                                ChatSelection().apply {
                                    if (expanded) chatId = "2"
                                    if (screen in setOf("09-workspaces", "10-workspace-actions", "10-workspace-delete",
                                            "22-workspace-schedule", "22-workspace-schedule-limit", "23-agent-logs",
                                            "24-workspace-notices", "25-workspace-parameters", "25-workspace-parameters-viewer") ||
                                        screen.orEmpty().let { it.startsWith("26-") || it.startsWith("27-") || it.startsWith("29-") }) section = HomeSection.Workspaces
                                }
                            }
                            SampleSource.secondPin = screen == "05-chat-actions-pinned"
                            val scope = rememberCoroutineScope()
                            val workspaces = remember { sampleWorkspaces(scope, screen.orEmpty()) {
                                    assets.open("demo/$it.json").bufferedReader().use { file -> file.readText() }
                                } }
                            val chat: (String) -> Unit = { screen = "06-conversation" }
                            val host = "coder.example.com"
                            AgentsScreen(host, SampleSource, selection,
                                account = { AccountButton(host, "JL", onAccount = ::finish) },
                                usage = { UsageRings(remember { sampleUsage(45_000_000, organizations = true) }) },
                                onChat = chat, onCreate = { screen = "08-composer-model-picker" },
                                initialActions = when (screen) {
                                    "05-chat-actions" -> "3"
                                    "05-chat-actions-pinned" -> "6"
                                    else -> null
                                },
                                detail = if (!expanded) null else { width, list ->
                                    AgentPanes(width, true, list, chat = { split ->
                                        val back = { screen = "04-chats" }
                                        SampleThread(composer, back.takeUnless { split }, panel) {
                                            screen = if (panel) "13-expanded-chats" else "14-expanded-panel"
                                        }
                                    }, panel = if (!panel) null else { pane ->
                                        SampleGit(composer, pane, expanded = true) { screen = "13-expanded-chats" }
                                    })
                                },
                                workspacesHideTabs = workspaces.terminal != null,
                                workspaces = { list ->
                                    WorkspaceScreen(workspaces, remember(screen) { sampleDetailFeed(workspaces, screen.orEmpty()) }, list, host,
                                        chat, openDashboard = { finish() },
                                        initialActions = when (screen) {
                                            "10-workspace-actions" -> "quota-api"
                                            "10-workspace-delete" -> "legacy-auth"
                                            else -> null
                                        },
                                        initialDelete = screen == "10-workspace-delete",
                                        initialDetail = when (screen) {
                                            "22-workspace-schedule" -> "coder-dev-demo"
                                            "22-workspace-schedule-limit" -> "quota-api"
                                            "23-agent-logs" -> "coder-dev-demo"
                                            "24-workspace-notices" -> "edge-runner"
                                            "25-workspace-parameters", "25-workspace-parameters-viewer" -> "coder-dev-demo"
                                            "27-workspace-ports", "27-workspace-ports-share", "27-workspace-ports-viewer" -> "coder-dev-demo"
                                            else -> null
                                        },
                                        initialLogs = if (screen == "23-agent-logs") "agent" else null,
                                        initialPorts = if (screen == "27-workspace-ports-share" || screen == "27-workspace-ports-viewer") "agent" else null,
                                        initialFiltering = screen.orEmpty().startsWith("29-"))
                                },
                                settings = {
                                    NotificationsScreen(choices, canLock = true, onChange = { choices = it },
                                        onBack = { selection.section = HomeSection.Agents },
                                        onAllow = { selection.section = HomeSection.Agents }, onSkip = ::finish)
                                })
                        }
                        "projects-list", "project-page" -> {
                            SampleSource.sharedProjects = true
                            SampleSource.pageSample = screen == "project-page"
                            val selection = remember {
                                ChatSelection().apply {
                                    if (screen == "project-page") projectPage = "p" else managingProjects = true
                                }
                            }
                            val pins = samplePins()
                            LaunchedEffect(pins) { pins.load() }
                            AgentsScreen("coder.example.com", SampleSource, selection, pins = pins,
                                account = { AccountButton("coder.example.com", "JL", onAccount = ::finish) },
                                onChat = { screen = "04-chats" },
                                onCreate = { screen = "08-composer-model-picker" })
                        }
                        "project-form" -> {
                            var model by remember { mutableStateOf<ProjectForm?>(null) }
                            LaunchedEffect(Unit) {
                                model = ProjectForm(SampleSource, null, SampleSource.organizations())
                            }
                            model?.let {
                                ProjectFormSheet(it, onSaved = {}, onDismiss = ::finish)
                            }
                        }
                        "project-instructions", "project-access" -> {
                            val project = ChatProject("p", "Platform API", "org", update = true, share = true)
                            if (screen == "project-access") {
                                val model = remember { ProjectAccessModel(SampleSource, project) }
                                LaunchedEffect(model) { model.load() }
                                ProjectAccessScreen(model, ::finish)
                            } else {
                                val model = remember { ProjectInstructionsModel(SampleSource, project) }
                                LaunchedEffect(model) { model.load() }
                                ProjectInstructionsScreen(model, ::finish)
                            }
                        }
                        "project-skills" -> {
                            val model = remember {
                                ProjectSkillsModel(SampleSource, ChatProject("p", "Platform API", "org",
                                    owner = SampleSource.userId, description = "coderd endpoints and database.",
                                    memberCount = 3, update = true, delete = true))
                            }
                            LaunchedEffect(model) { model.load() }
                            CompositionLocalProvider(LocalAttachmentDownload provides null) {
                                ProjectSkillsScreen(model, onBack = ::finish)
                            }
                        }
                        "emoji-picker" -> {
                            val context = LocalContext.current
                            var picker by remember { mutableStateOf<EmojiPickerModel?>(null) }
                            LaunchedEffect(Unit) {
                                picker = withContext(Dispatchers.Default) {
                                    val body = context.assets.open("EmojiPickerData.json").use { bytes ->
                                        bytes.readBytes().toString(Charsets.UTF_8)
                                    }
                                    EmojiPickerModel(decodeEmojiData(body).drawable { Paint().hasGlyph(it) },
                                        SkinTone.None) {}
                                }
                            }
                            picker?.let { EmojiPickerSheet(it, onPick = {}, onDismiss = ::finish) }
                        }
                        "project-delete" -> DeleteProjectDialog(
                            ChatProject("p", "Platform API", "org", update = true, delete = true),
                            deleting = false, error = null, dismiss = ::finish) {}
                        "06-conversation", "07-panel-git" -> {
                            SampleThread(composer, { screen = "04-chats" }) { screen = "07-panel-git" }
                            if (screen == "07-panel-git") SampleGit(composer) { screen = "06-conversation" }
                        }
                        "07-panel-terminal", "07-panel-terminal-stopped", "07-panel-add-panel" ->
                            SamplePanelTerminal(screen.orEmpty())
                        "07-panel-preview-loading", "07-panel-preview-failed", "07-panel-preview-frame" ->
                            SamplePanelPreview(screen.orEmpty())
                        "tool-open-preview" -> SampleOpenPreviewTool()
                        "28-chat-overview", "28-chat-overview-empty" -> SampleOverview(screen == "28-chat-overview")
                        "chat-sharing", "chat-sharing-picker" -> {
                            val chat = remember { sampleChats().first { it.id == "3" } }
                            val model = remember { ChatSharingModel(chat, SampleSource) }
                            LaunchedEffect(model.attempt) { model.load() }
                            if (screen == "chat-sharing-picker") {
                                ShareTargetPicker(model, onDismiss = { screen = "chat-sharing" })
                            } else {
                                ChatSharingSheet(model, onDismiss = ::finish, notify = {})
                            }
                        }
                        "markdown" -> ConversationScreen(remember { sampleMarkdown() }, onBack = ::finish, onRetry = {}, onOlder = {}) {}
                        "questions" -> {
                            val view = remember { sampleQuestions() }
                            val draft = retain { mutableStateOf<QuestionDraft?>(null) }
                            ConversationScreen(view, onBack = ::finish, onRetry = {}, onOlder = {}) {
                                PinnedQuestions(view, {}, draft)
                                composer.Controls(view)
                            }
                        }
                        "queued-capacity", "queued-capacity-licensed", "queued-capacity-hours", "queued-capacity-admin",
                        "queued-capacity-admin-licensed" -> {
                            val view = remember { sampleConversation() }
                            val licensed = screen != "queued-capacity" && screen != "queued-capacity-admin"
                            val hours = if (screen == "queued-capacity-hours") ""","agent_runtime_hours":{"enabled":true,"actual":500,"hard_limit":500}""" else ""
                            val notice = CapacityNotice.decode(JSONObject("""{"has_license":$licensed,"features":{"aibridge":{}$hours}}"""),
                                managesLicenses = screen in setOf("queued-capacity-admin", "queued-capacity-admin-licensed"))
                            ConversationScreen(view, onBack = ::finish, onRetry = {}, onOlder = {}) {
                                CapacityCallout(notice, "https://coder.example.com/".toHttpUrl())
                                composer.Controls(view)
                            }
                        }
                        "work-summary" -> ConversationScreen(remember { sampleSteps() }, onBack = ::finish, onRetry = {}, onOlder = {}) {}
                        "usage", "usage-warning", "usage-exceeded", "usage-organizations" -> UsageSettings(remember {
                            sampleUsage(when (screen) {
                                "usage-warning" -> 45_000_000
                                "usage-exceeded" -> 52_100_000
                                else -> 18_420_000
                            }, organizations = screen == "usage-organizations")
                        }, ::finish)
                        "08-composer-model-picker", "new-chat-organization" -> composer.NewChat { screen = "04-chats" }
                        "model-overrides" -> {
                            val session = remember {
                                DemoServer { name -> assets.open("demo/$name.json").bufferedReader().use { it.readText() } }.session()
                            }
                            ModelOverridesScreen(session, remember { ProviderKeyWrites() }, ::finish)
                        }
                        "secrets", "secrets-remove", "secrets-empty" -> {
                            val session = remember { sampleSecretsSession(screen == "secrets-empty") }
                            SecretsPage(session, remember { ProviderKeyWrites() }, onBack = ::finish)
                            if (screen == "secrets-remove") {
                                val row = remember { decodeProviderKeys(sampleSecretsRows(false)).first { it.hasUserKey } }
                                SecretsRemoveDialog(row, busy = false, onConfirm = {}, onDismiss = {})
                            }
                        }
                        else -> WelcomeScreen(onConnect = { screen = "02-deployment-url" }, onDocs = ::finish)
                    }
                }
            }
        }
    }
}

private object SampleSource : ChatSource {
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
    var pageSample = false
    override val userId = "sample"
    override val origin = "https://coder.example.com".toHttpUrl()
    override val writes = ChatWrites { _, _ -> }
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
        ChatProject("p", "Platform API", "org", owner = userId, description = "coderd endpoints and database.", memberCount = 3, groupCount = 1,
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
    private var skillRows = demoSkills().associateBy { it.getString("name") }.toMutableMap()
    override suspend fun projectSkills(project: ChatProject): List<ProjectSkill> =
        skillRows.values.map { decodeProjectSkill(it) }
    override suspend fun projectSkill(project: ChatProject, name: String): ProjectSkillDetail {
        val row = skillRows[name] ?: throw HttpFailure(404)
        return decodeProjectSkillDetail(row.toString())
    }
    override suspend fun saveProjectSkill(project: ChatProject, name: String?, edit: ProjectSkillEdit) {
        if (name == null) {
            val content = requireNotNull(edit.content)
            val parsed = try {
                parseSkillMarkdown(content)
            } catch (_: SkillMarkdownException) {
                throw HttpFailure(400)
            }
            if (parsed.name in skillRows) throw HttpFailure(409)
            skillRows[parsed.name] = skillRow(parsed.name, parsed.description, parsed.body,
                action = edit.action ?: false, displayName = edit.displayName.orEmpty(),
                modelInvocable = edit.modelInvocable ?: true)
            return
        }
        val row = skillRows[name] ?: throw HttpFailure(404)
        edit.enabled?.let { row.put("enabled", it) }
        edit.action?.let { row.put("action", it) }
        edit.modelInvocable?.let { row.put("model_invocable", it) }
        edit.content?.let { content ->
            val parsed = try {
                parseSkillMarkdown(content)
            } catch (_: SkillMarkdownException) {
                throw HttpFailure(400)
            }
            row.put("name", parsed.name).put("description", parsed.description).put("content", content)
        }
        if (row.optBoolean("action")) row.put("display_name", edit.displayName ?: row.optString("display_name"))
        row.put("updated_at", Instant.now().toString())
    }
    override suspend fun deleteProjectSkill(project: ChatProject, name: String) {
        skillRows.remove(name) ?: throw HttpFailure(404)
    }

    override suspend fun page(query: ChatQuery, offset: Int): ChatPage {
        val rows = sampleChats(secondPin, pageSample)
            .filter { query.matches(it) && it.title.contains(query.search.trim(), ignoreCase = true) }
        return ChatPage(rows, rows.size)
    }

    override suspend fun showsCost() = pageSample

    override suspend fun chatCost(root: String) = if (pageSample) ChatCost(1_284_000, 2) else null

    override suspend fun watch(onOpen: () -> Unit, onUpdate: (ChatWatch) -> Unit) = Unit
}

// A stand-in for the account session's ProjectPins, keeping pin orders in
// memory so the pin menu and the move actions work in the harness.
@Composable
private fun samplePins(): ProjectPins {
    val orders = remember { java.util.concurrent.ConcurrentHashMap(mutableMapOf("p" to 1)) }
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
    val rows = org.json.JSONArray()
    for (id in listOf("p", "d", "r", "s")) {
        val chats = own[id].orEmpty()
        val statuses = chats.map { it.status }
        val row = org.json.JSONObject()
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

private fun sampleChats(secondPin: Boolean = false, pageSample: Boolean = false): List<ChatSummary> {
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

@Composable
private fun SampleThread(composer: SampleComposer, back: (() -> Unit)?, panel: Boolean = false, toggle: () -> Unit) {
    val context = LocalContext.current
    val view = remember(panel) { sampleConversation(panel) }
    var row by retain { mutableStateOf(sampleChats().first { it.id == "2" }) }
    var menu by remember { mutableStateOf(false) }
    var rename by remember { mutableStateOf(false) }
    var sharing by remember { mutableStateOf(false) }
    val current = view.copy(record = view.record?.copy(title = row.title))
    ConversationScreen(current, onBack = back, onRetry = {}, onOlder = {}, onPanel = toggle,
        panelOpen = panel, onActions = if (panel) null else ({ menu = true })) {
        composer.Controls(current)
    }
    if (menu) {
        val project = "Reliability"
        val subtitle = listOfNotNull(chatStatus(row.status), view.workspaceName, project).joinToString(" · ")
        ChatActions(row, subtitle, project, null, row.actions(SampleSource.userId, current = true,
            listRow = false, canShare = true), onAction = { action ->
            menu = false
            when (action) {
                ChatAction.Pin -> row = row.copy(pinOrder = 1)
                ChatAction.Unpin -> row = row.copy(pinOrder = null)
                ChatAction.Rename -> rename = true
                ChatAction.Share -> sharing = true
                ChatAction.CopyId -> context.copyChatValue(row, action)
                else -> Unit
            }
        }, onDismiss = { menu = false })
    }
    if (sharing) {
        val model = remember { ChatSharingModel(row, SampleSource) }
        LaunchedEffect(model.attempt) { model.load() }
        ChatSharingSheet(model, onDismiss = { sharing = false }, notify = {})
    }
    if (rename) RenameChatDialog(row.title, saving = false, draft = remember(row.id) { RenameDraft(row.id) },
        onSave = { row = row.copy(title = it); rename = false }, onPropose = { SampleSource.propose(row.id) },
        onDismiss = { rename = false })
}

// Matches the iOS OverviewHarness. The empty variant has nothing to list.
@Composable
private fun SampleOverview(full: Boolean) {
    val (chat, workspace) = remember(full) { sampleOverview(full) }
    val overview = remember(chat) { ChatOverview(chat, WorkingTree(if (full) sampleOverviewRepos() else emptyMap())) }
    Column(Modifier.fillMaxSize().background(CoderTheme.colors.surfacePrimary).safeDrawingPadding()) {
        PanelTabs(pane = true, tab = PanelTab.Summary, tabs = listOf(PanelTab.Summary, PanelTab.Git)) {}
        ChatOverviewView(overview, chat, workspace, workspace?.agents?.values?.firstOrNull(), workspaceFailed = false,
            cost = if (full) OverviewCostState.Value(ChatCost(1_284_500, 2)) else OverviewCostState.Hidden,
            attachments = OverviewAttachments(if (full) sampleOverviewAttachments() else emptyList(), complete = !full, failed = full),
            onRetry = {}, onOpenGit = {}, onOpenChat = {}, onOpenWorkspace = {}, onOpenAttachment = {})
    }
}

private fun sampleOverview(full: Boolean): Pair<ChatSummary, BoundWorkspace?> {
    val now = Instant.now()
    val origin = "https://example.com/coder/coder.git"
    val diffs = if (full) listOf(
        ChatDiff(DiffRef(origin, "chore/bump-terraform"), "", null, 12, 12),
        ChatDiff(DiffRef(origin, "main"), "merged", "https://example.com/coder/coder/pull/18402", 318, 24,
            number = 18402, title = "Add workspace quota endpoint"),
        ChatDiff(DiffRef(origin, "fix/provisioner-heartbeat-race"), "open",
            "https://example.com/coder/coder/pull/18411", 42, 7, number = 18411, title = "Fix the provisioner heartbeat race",
            baseBranch = "main", commits = 3, draft = true),
    ) else emptyList()
    val statuses = listOf(ChatStatus.Running, ChatStatus.RequiresAction, ChatStatus.Error,
        ChatStatus.Waiting, ChatStatus.Paused, ChatStatus.Running, ChatStatus.Interrupting)
    val children = if (full) statuses.mapIndexed { index, status ->
        ChatSummary((10 + index).toString(), "Subagent ${index + 1}", status, now.minusSeconds((index + 1) * 60L))
    } else emptyList()
    val chat = ChatSummary("2", "Fix flaky provisioner test", ChatStatus.Running, now,
        summaryText = if (full) "Found the race: the test asserts on job status before the heartbeat goroutine has flushed.\n" +
            "Replaced the sleep with a trap on the heartbeat ticker and reran the suite 200 times." else null,
        createdAt = now.minusSeconds(7200), diffs = diffs, children = children,
        primary = diffs.lastOrNull())
    val workspace = if (full) BoundWorkspace("coder-dev-demo", status = BuildStatus.Running,
        agents = mapOf("agent" to BoundAgent("agent", "main", true, false)), healthy = true) else null
    return chat to workspace
}

private fun sampleOverviewRepos(): Map<String, LocalRepository> {
    fun diff(plus: Int, minus: Int) = buildString {
        appendLine("--- a/file.go")
        appendLine("+++ b/file.go")
        appendLine("@@ -1,$minus +1,$plus @@")
        repeat(plus) { appendLine("+    tick()") }
        repeat(minus) { appendLine("-    sleep()") }
    }
    val rows = listOf(
        LocalRepository("/home/coder/provisionerd", "fix/provisioner-heartbeat-race",
            "https://example.com/coder/coder.git", diff(42, 7)),
        LocalRepository("/home/coder/site", "main", "", ""),
        LocalRepository("/home/coder/terraform-provider-coder", "", "", ""),
        LocalRepository("/home/coder/vscode-coder", "feat/remote-auth", "", diff(3, 1)),
    )
    return rows.associateBy { it.root }
}

private fun sampleOverviewAttachments() = listOf(
    ChatAttachment("pipeline-notes.txt", "text/plain", null, "U3Bpa2Ugbm90ZXM="),
    ChatAttachment("coverage.csv", "text/csv", null, "aWQsY292ZXJhZ2UK"),
)

private fun sampleConversation(panel: Boolean = false): ConversationView {
    val prompt = MessageBlock.Text("TestProvisionerJob_Timeout fails about 1 in 20 runs on CI. Find the race and fix it.", false, false)
    val diff = buildString {
        repeat(18) { appendLine("+ tick()") }
        repeat(5) { appendLine("- sleep()") }
    }
    val changes = org.json.JSONObject().put("files", org.json.JSONArray().put(
        org.json.JSONObject().put("path", "provisionerd/runner.go").put("diff", diff)))
    val answer = MessageContent(listOf(
        MessageBlock.Text("The test asserts on job status before the heartbeat goroutine has flushed.", true, false),
        MessageBlock.Text("The test asserts on job status before the heartbeat goroutine has flushed. Reproducing it first.", false, false),
        MessageBlock.Tool("test", "execute", Payload("""{"command":"go test ./provisionerd -run Timeout -count=50"}""", false), false),
        MessageBlock.Tool("edit", "edit_files", Payload("""{"files":[{"path":"provisionerd/runner.go"}]}""", false), false),
        MessageBlock.Text("Replaced the sleep with a trap on the heartbeat ticker, so the test waits for the flush. Running it 200 times now.", false, false),
    ), mapOf(
        "test" to ToolResult(Payload("""{"output":"--- FAIL: TestProvisionerJob_Timeout (0.31s)\n    runner_test.go:412: want \"failed\", got \"running\"","exit_code":1}""", false), true, false, ""),
        "edit" to ToolResult(Payload(changes.toString(), false), false, false, ""),
    ))
    val live = MessageContent(listOf(MessageBlock.Tool("again", "execute", Payload("""{"command":"go test -count=200"}""", false), false, live = true)))
    val response = ChatMessage(2, "assistant", if (panel) answer.copy(blocks = answer.blocks.takeLast(2)) else answer,
        usage = TokenUsage(38_000, 100_000))
    val messages = if (panel) listOf(response) else listOf(ChatMessage(1, "user", MessageContent(listOf(prompt))), response)
    return ConversationView(
        history = ConversationState("2", messages, emptyList(), false, 1, live = live),
        record = ChatRecord("Fix flaky provisioner test", ChatStatus.Running, false, "work", null, owned = true),
        workspace = BoundWorkspace("coder-dev-demo"), preferences = DisplayPreferences(shell = "auto", diff = "always_collapsed"),
    )
}

private fun sampleSteps(): ConversationView {
    fun tool(id: String, name: String, args: String, live: Boolean = false) =
        MessageBlock.Tool(id, name, Payload(args, false), false, live = live)
    fun result(output: String, failed: Boolean = false) = ToolResult(Payload(output, false), failed, false, "")
    val done = MessageContent(listOf(
        MessageBlock.Text("**Checking the deployment**\n\nThe poll should finish before the merge hold lifts.", true, false),
        tool("poll", "process_output", """{"process_id":"deploy-poll"}"""),
        tool("git", "execute", """{"command":"cd coder && git fetch && git status && git rev-parse HEAD"}"""),
        tool("agents", "list_agents", "{}"),
        tool("read", "read_file", """{"path":"provisionerd/runner.go"}"""),
        tool("edit", "edit_files", """{"files":[{"path":"provisionerd/runner.go"}]}"""),
        tool("test", "execute", """{"command":"go test ./provisionerd"}"""),
        tool("web", "web_search", "{}"),
        tool("start", "start_workspace", "{}"),
        tool("spawn", "spawn_agent", """{"title":"Review the fix","prompt":"Review the diff."}"""),
        tool("memory", "memory__consolidate", """{"model_intent":"Consolidate memory"}"""),
    ), mapOf(
        "poll" to result("""{"output":"deployed","exit_code":0}"""),
        "git" to result("""{"output":"On branch main","exit_code":0,"wall_duration_ms":4200}"""),
        "agents" to result("""{"agents":[{}],"total":52}"""),
        "read" to result("""{"content":"package provisionerd"}"""),
        "edit" to result("""{"files":[{"path":"provisionerd/runner.go","diff":"--- a/runner.go\n+++ b/runner.go\n@@ -1,2 +1,3 @@\n-sleep()\n+tick()\n+flush()\n"}]}"""),
        "test" to result("""{"output":"FAIL","exit_code":1,"wall_duration_ms":65000}""", failed = true),
        "web" to result("""{"results":[]}"""),
        "start" to result("""{"workspace_name":"dev"}"""),
        "spawn" to result("""{"chat_id":"9","status":"completed"}"""),
        "memory" to result("{}"),
    ))
    val live = MessageContent(listOf(tool("again", "execute", """{"command":"go test -count=200"}""", live = true)))
    return ConversationView(
        history = ConversationState("2", listOf(
            ChatMessage(1, "user", MessageContent(listOf(MessageBlock.Text("Is it deployed?", false, false)))),
            ChatMessage(2, "assistant", done),
            ChatMessage(3, "assistant", MessageContent(listOf(MessageBlock.Text("**Deployed.** Production matches `main`.", false, false)))),
        ), emptyList(), false, 1, live = live),
        record = ChatRecord("Fork maintainer", ChatStatus.Running, false, "work", null, owned = true),
        workspace = BoundWorkspace("fork-maintainer"), preferences = DisplayPreferences(diff = "always_collapsed"),
    )
}

// A demo session would send the terminal's socket to the demo server.
private fun sampleTerminalHost(title: String, target: TerminalTarget, scope: CoroutineScope, screen: String): TerminalHost {
    val origin = "https://coder.example.com/".toHttpUrl()
    val client = OkHttpClient.Builder().addInterceptor { throw java.io.IOException() }.build()
    val session = Session(Account(origin, "client", origin, origin, "sample", "demo", Tokens("sample", "sample")), OAuth(client)) {}
    return TerminalHost(title, target, session, scope, SampleTerminal(screen))
}

// Runs against the demo server with a terminal that only prints a sample.
@Composable
private fun SamplePanelTerminal(screen: String) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val feed = remember(screen) {
        val session = DemoServer { name -> context.assets.open("demo/$name.json").bufferedReader().use { it.readText() } }.session()
        val chat = if (screen == "07-panel-terminal-stopped") "63ac7357-c372-539c-bf82-a5cceccd8488"
        else "c27b3f26-8151-5236-863e-3db86343f3d1"
        ConversationFeed(session, chat, terminalFor = { title, target ->
            sampleTerminalHost(title, target, scope, screen)
        })
    }
    val terminals = feed.terminals ?: return
    LaunchedEffect(feed) { feed.run() }
    LaunchedEffect(feed) {
        feed.view.first { terminals.canCreate }
        terminals.create()
        terminals.select(PanelTerminalTab.builtInId)
    }
    val view by feed.view.collectAsState()
    AgentSheet(onDismissRequest = {}) {
        if (screen == "07-panel-add-panel") {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp)) {
                PanelTabs(false, PanelTab.Terminal, tabs = PanelTab.entries - PanelTab.Preview, modifier = Modifier.weight(1f)) {}
                AddPanelMenu(remember { samplePanelMenuView() }, terminals, pane = false, feed.origin, { "http" },
                    { listOf(ListeningPort("storefront-server", 8080), ListeningPort("metrics", 9090)) }, initiallyOpen = true)
            }
        } else PanelTabBar(feed, view, pane = false, tab = PanelTab.Terminal) {}
        Box(Modifier.fillMaxHeight(0.86f)) { TerminalPanel(feed, view, pane = false) }
    }
}

private fun samplePanelMenuView(): ConversationView {
    val row = JSONObject("""{"id":"58214e84-4735-5358-88ef-730918b8fb6a","name":"storefront-api",
        "owner_name":"sample","owner_id":"9d2e2e42-7cb1-57e5-90c6-d2a98de60c49","status":"running",
        "latest_build":{"id":"b","status":"running","transition":"start",
        "template_version_id":"648a38e9-b5da-5a49-8202-06caf067725c","resources":[{"agents":[
        {"id":"a3d1f8ca-04cb-562d-9f6b-3bc3702b6979","name":"main","status":"connected",
        "display_apps":["port_forwarding_helper"],"apps":[
        {"id":"app-browser","slug":"agent-browser","display_name":"Browser","url":"","health":"healthy"},
        {"id":"app-shell","slug":"dev-shell","display_name":"Dev shell","command":"bash","health":"healthy"},
        {"id":"app-ide","slug":"ide","display_name":"IDE","external":true,
        "url":"vscode://coder.coder-remote/open?token=${'$'}SESSION_TOKEN","health":"healthy"},
        {"id":"app-status","slug":"status","display_name":"Status page","external":true,
        "url":"https://status.example.com/","health":"healthy"}]}]}]}}""")
    val workspace = BoundWorkspace.decode(row)
    val record = ChatRecord("Add rate limiting to the checkout API", ChatStatus.Waiting, false,
        "58214e84-4735-5358-88ef-730918b8fb6a", null, agent = "a3d1f8ca-04cb-562d-9f6b-3bc3702b6979")
    return ConversationView(record = record, workspace = workspace, proxyWildcard = "*.apps.example.com")
}

private const val sampleOwner = "9d2e2e42-7cb1-57e5-90c6-d2a98de60c49"
private val samplePreview = AppPreviewTarget("Storefront", "58214e84-4735-5358-88ef-730918b8fb6a", "main", "preview--8080")

@Composable
private fun rememberSamplePreviews(screen: String): ConversationFeed {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    return remember(screen) {
        val session = DemoServer { name -> context.assets.open("demo/$name.json").bufferedReader().use { it.readText() } }.session()
        ConversationFeed(session, "c27b3f26-8151-5236-863e-3db86343f3d1", previewSupport = PreviewSupport(sampleOwner, { true }, {}) { target ->
            PreviewModel(target, session.account.origin, "sample", scope) { _, _ ->
                when (screen) {
                    "07-panel-preview-loading" -> awaitCancellation()
                    "07-panel-preview-failed" -> throw HttpFailure(500, "The preview host is unreachable.")
                    else -> JSONObject("""{"url":"https://8080--main.example.com/","origin":"https://8080--main.example.com","sandbox":"allow-scripts"}""")
                }
            }
        })
    }
}

@Composable
private fun SamplePanelPreview(screen: String) {
    val feed = rememberSamplePreviews(screen)
    val previews = feed.previews ?: return
    LaunchedEffect(feed) { feed.run() }
    LaunchedEffect(feed) {
        feed.view.first { it.boundAgent != null }
        previews.open(samplePreview.copy(title = "Checkout report", slug = "preview--file"))
        previews.open(samplePreview)
    }
    val view by feed.view.collectAsState()
    AgentSheet(onDismissRequest = {}) {
        PanelTabBar(feed, view, pane = false, tab = PanelTab.Preview) {}
        Box(Modifier.fillMaxHeight(0.86f)) {
            PreviewPanel(previews, view) { _, _, title ->
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { Text(title, color = CoderTheme.colors.contentSecondary) }
            }
        }
    }
}

@Composable
private fun SampleOpenPreviewTool() {
    val previews = rememberSamplePreviews("tool").previews
    val view = remember { samplePanelMenuView() }
    @Composable
    fun card(output: String?, workspace: String = samplePreview.workspaceId, mcp: String? = null) = OpenPreviewTool(
        mcp, JSONObject("""{"title":"Storefront"}"""),
        output?.let(::JSONObject) ?: JSONObject().put("title", samplePreview.title).put("workspace_id", workspace)
            .put("agent_name", samplePreview.agentName).put("preview_slug", samplePreview.slug),
        running = output == "{}", failed = output?.contains("error") == true, view, previews)
    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        card("{}")
        card(null)
        card(null, workspace = "another")
        card(null, mcp = "server")
        card("""{"error":"The port is not listening."}""")
    }
}

@Composable
private fun SampleGit(composer: SampleComposer, pane: Boolean = false, expanded: Boolean = false, dismiss: () -> Unit) {
    val repo = remember {
        val diff = buildString {
            fun file(name: String, plus: Int, minus: Int) {
                appendLine("--- a/provisionerd/$name")
                appendLine("+++ b/provisionerd/$name")
                appendLine("@@ -212,$minus +212,$plus @@")
                repeat(minus) { appendLine("-    sleep()") }
                repeat(plus) { appendLine("+    tick()") }
            }
            if (expanded) appendLine("""
                --- a/provisionerd/runner.go
                +++ b/provisionerd/runner.go
                @@ -212,9 +212,11 @@ func (r *Runner) heartbeat
                 ticker := r.clock.NewTicker(
                -    time.Second)
                +    r.updateInterval, "heartbeat")
                 defer ticker.Stop()
                -time.Sleep(50 * time.Millisecond)
                +${SampleComposer.line}
                +r.flushed = make(chan struct{})
                +defer close(r.flushed)
                 for {
                     select {
                     case <-ctx.Done():
                         return
                -    case <-ticker.C:
                +    case now := <-ticker.C:
            """.trimIndent()) else file("runner.go", 18, 5)
            file("runner_test.go", 24, 2)
        }
        LocalRepository("/coder", "fix/provisioner-heartbeat-race", "https://example.com/coder/coder.git", diff)
    }
    val views = remember {
        val origin = requireNotNull(repo.origin)
        val branch = ChatDiff(DiffRef(origin, "main"), "", null, 42, 7, files = 5)
        val pr = ChatDiff(DiffRef(origin, repo.branch), "open", "https://example.com/coder/coder/pull/18411", 42, 7,
            number = 18411, baseBranch = "main", commits = 3, draft = true)
        GitViews(sampleChats()[1].copy(diffs = listOf(branch, pr), primary = pr), WorkingTree(mapOf(repo.root to repo)))
    }
    val working = GitView.Working(repo.root)
    val prompt = stringResource(R.string.git_prompt)
    var panel by retain { mutableStateOf(GitPanel(working, repo.files.first().path.takeIf { expanded })) }
    GitPanelView(views, panel.selected, panel, Result.success(repo.files), waiting = false, editable = true,
        pane = pane, pending = composer.draft.comments, tab = PanelTab.Git, tabs = { PanelTabs(pane, tab = PanelTab.Git, tabs = listOf(PanelTab.Summary, PanelTab.Git)) {} }, onNavigate = { if (it == null) dismiss() else panel = it },
        onRefresh = {}, onCommit = { composer.commit(prompt); dismiss() }, onAdd = {
            composer.add(it)
            if (pane) panel = panel.copy(comment = null) else dismiss()
        }, onViewPr = {})
}

private fun sampleDetailFeed(workspaces: WorkspaceController, screen: String): WorkspaceDetailFeed {
    val origin = "https://coder.example.com/".toHttpUrl()
    // The web's port forward button needs a wildcard host and the agent's
    // port forwarding display app (DECISIONS P24).
    val ports = screen.startsWith("27-")
    val shares = mutableListOf(org.json.JSONObject("""{"agent_name":"main","port":8080,"share_level":"authenticated","protocol":"http"}"""))
    fun response(request: Request, body: String) = Response.Builder().request(request).protocol(Protocol.HTTP_1_1)
        .code(200).message("OK").body(body.toResponseBody()).build()
    fun workspace(id: String): String {
        val row = workspaces.feed.page?.rows.orEmpty().first { it.id == id }
        val running = row.build.status == BuildStatus.Running
        val apps = """"display_apps":["web_terminal"${if (ports) ",\"port_forwarding_helper\"" else ""}],"apps":[
            {"id":"htop","slug":"htop","display_name":"htop","command":"htop","health":"disabled"},
            {"id":"code","slug":"code-server","display_name":"code-server","health":"healthy"},
            {"id":"jupyter","slug":"jupyter","display_name":"Jupyter Notebook","health":"disabled"},
            {"id":"ide","slug":"ide","display_name":"Desktop IDE","external":true,"url":"vscode://open","health":"disabled"}],
            "log_sources":[{"id":"startup","display_name":"Startup Script"},{"id":"agent","display_name":"Agent"}],
            "scripts":[{"log_source_id":"startup","run_on_start":true,"exit_code":0,"status":"ok"},
            {"log_source_id":"agent","run_on_start":false,"exit_code":1,"status":"exit"}]"""
        // An unhealthy workspace reports its failing agent so the notice cards
        // and the agent rows agree.
        val agent = when {
            !running -> ""
            !row.health.healthy -> """{"id":"agent","name":"main","status":"connected","lifecycle_state":"ready",
            "health":{"healthy":false},"troubleshooting_url":"https://coder.example.com/troubleshooting",
            $apps}"""
            else -> """{"id":"agent","name":"main","status":"connected","lifecycle_state":"ready",
            "health":{"healthy":true},$apps}"""
        }
        val build = row.build
        val updated = build.updated ?: build.created ?: Instant.now()
        val max = updated.plusSeconds(24L * 3600)
        val deadline = build.deadline ?: if (running) updated.plusSeconds(4L * 3600) else null
        val failing = row.health.failingAgents.joinToString(",", "[", "]") { "\"$it\"" }
        return """{"id":"$id","name":"${row.name}","owner_id":"${row.ownerId}","owner_name":"${row.ownerName}",
            "template_id":"${row.templateId}","template_name":"${row.template}","last_used_at":"${row.lastUsed ?: Instant.now()}",
            "outdated":${row.outdated},"template_active_version_id":${row.activeVersion?.let { "\"$it\"" }},
            "template_require_active_version":${row.requiresUpdate},"automatic_updates":null,
            "autostart_schedule":"${row.autostartSchedule ?: ""}","dormant_at":${row.dormantAt?.let { "\"$it\"" }},
            "deleting_at":${row.deletingAt?.let { "\"$it\"" }},
            "health":{"healthy":${row.health.healthy},"failing_agents":$failing},
            "latest_build":{"id":"${build.id}","workspace_id":"$id",
            "status":"${build.status.wire}","transition":"start","template_version_name":"brave_lamport4",
            "template_version_id":"${build.version}","deadline":"$deadline","max_deadline":"$max","updated_at":"$updated",
            "created_at":${build.created?.let { "\"$it\"" }},
            "job":{"status":"${build.jobStatus?.wire}","queue_position":${build.queuePosition},"queue_size":${build.queueSize}},
            "resources":[{"agents":[$agent]}]}}"""
    }
    val client = OkHttpClient.Builder().addInterceptor { chain ->
        val request = chain.request()
        val path = request.url.pathSegments
        val id = path.last()
        when {
            path.last() == "ssh" -> response(request, """{"hostname_suffix":"coder"}""")
            path.last() == "listening-ports" -> response(request,
                """{"ports":[{"process_name":"storefront","network":"tcp","port":8080},
                {"process_name":"webdev","network":"tcp","port":3000},{"process_name":"","network":"udp","port":9090}]}""")
            path.last() == "port-share" -> {
                if (request.method != "GET") {
                    val change = org.json.JSONObject(okio.Buffer().also { request.body!!.writeTo(it) }.readUtf8())
                    if (change.getInt("port") == 9999) throw com.coder.agents.auth.HttpFailure(500, "Port 9999 cannot be shared.")
                    shares.removeAll { it.getInt("port") == change.getInt("port") }
                    if (request.method == "POST") shares.add(change)
                }
                response(request, org.json.JSONObject().put("shares", org.json.JSONArray(shares)).toString())
            }
            path[path.lastIndex - 1] == "workspaces" -> response(request, workspace(path.last()))
            path[path.lastIndex - 1] == "templates" -> response(request,
                if (id == "legacy") """{"id":"legacy","deprecated":true,
                "deprecation_message":"Use **docker-v2** instead. It ships Node 22, keeps your home directory and starts faster. Update the workspace's parameters first, then ask your template admin to move any saved snapshots before this template is removed."}"""
                else """{"id":"$id","deprecated":false,"max_port_share_level":${
                    if (screen == "27-workspace-ports-share") "\"authenticated\"" else "\"public\""
                }}"""")
            path[path.lastIndex - 1] == "templateversions" -> response(request,
                """{"id":"$id","template_id":"template","message":"Adds **Node 22** and new sandbox sizes."}""")
            path.last() == "resolve-autostart" -> response(request,
                """{"parameter_mismatch":${path[path.lastIndex - 1] == "api-gateway"}}""")
            // The shared ports' controls need the workspace update permission,
            // which the sheet checks through authcheck (BuildRequests.updateCheck).
            path.last() == "authcheck" -> response(request,
                if (screen == "27-workspace-ports-viewer") "{}" else """{"update":true}""")
            path.last() == "entitlements" -> {
                val entitlements = org.json.JSONObject(
                    """{"has_license":true,"features":{"advanced_template_scheduling":{"entitlement":"entitled","enabled":true}}}""")
                if (ports) entitlements.getJSONObject("features").put("control_shared_ports",
                    org.json.JSONObject("""{"entitlement":"entitled","enabled":true}"""))
                response(request, entitlements.toString())
            }
            else -> throw IOException()
        }
    }.build()
    val account = Account(origin, "client", origin, origin, "sample", "demo", Tokens("sample", "sample"))
    val sockets = WebSocket.Factory { request, listener ->
        val socket = object : WebSocket {
            override fun request() = request
            override fun queueSize() = 0L
            override fun send(text: String) = false
            override fun send(bytes: okio.ByteString) = false
            override fun close(code: Int, reason: String?) = true
            override fun cancel() = Unit
        }
        listener.onOpen(socket, response(request, ""))
        if (request.url.pathSegments.getOrNull(2) == "workspaceagents" && request.url.pathSegments.last() == "logs") {
            // The startup logs socket stays open and answers the after cursor,
            // so a reconnect after the last line sees no duplicates.
            val after = request.url.queryParameter("after")?.toLongOrNull() ?: 0
            val stamp = Instant.now().toString()
            val startup = listOf(
                """{"id":1,"created_at":"$stamp","level":"info","source_id":"startup","output":"+ set -e"}""",
                """{"id":2,"created_at":"$stamp","level":"info","source_id":"startup","output":"+ git -C /home/coder pull --ff-only"}""",
                """{"id":3,"created_at":"$stamp","level":"info","source_id":"startup","output":"Already up to date."}""")
            val agent = listOf(
                """{"id":4,"created_at":"$stamp","level":"info","source_id":"agent","output":"Starting agent process"}""",
                """{"id":5,"created_at":"$stamp","level":"error","source_id":"agent","output":"\u001B[31magent exited with code 1\u001B[0m"}""")
            val lines = (startup + agent).filter { org.json.JSONObject(it).getLong("id") > after }
            listener.onMessage(socket, lines.joinToString(",", "[", "]"))
        } else if (request.url.encodedPath.endsWith("watch-metadata-ws")) {
            fun item(key: String, label: String, value: String) = """{"description":{"key":"$key","display_name":"$label","interval":10,
                "timeout":1},"result":{"value":"$value","age":1,"error":"","collected_at":"${Instant.now()}"}}"""
            listener.onMessage(socket, """{"type":"data","data":[${item("cpu", "CPU usage", "34%")},
                ${item("ram", "Memory usage", "5.1 / 16 GB")},${item("disk", "Home disk", "61%")},${item("up", "Uptime", "3 days")}]}""")
        }
        socket
    }
    // A deployment without a wildcard host shows no port rows, so the ports
    // samples pass the wildcard the ports poll and URLs need (DECISIONS P24).
    return WorkspaceDetailFeed(Session(account, OAuth(client)) {}, BuildRequests(origin), sockets,
        wildcard = { if (ports) "*.coder.example.com" else null })
}

private fun Workspace.matches(query: WorkspaceQuery) = (query.status == null || build.status == query.status) &&
    (query.template == null || template == query.template) &&
    (!query.outdated || outdated) && (!query.dormant || dormant) &&
    name.contains(query.search.trim(), ignoreCase = true)

private fun sampleWorkspaces(scope: CoroutineScope, screen: String,
    fixture: (String) -> String): WorkspaceController {
    val parameters = com.coder.agents.demo.DemoParameters(fixture)
    val nodeV12 = "cc86e8c5-ecc0-5243-8824-4e975a9456ce"
    val now = Instant.now()
    fun row(name: String, template: String, status: BuildStatus, seconds: Long, chat: String? = null): Workspace {
        val build = WorkspaceBuild(name, status, if (status == BuildStatus.Stopped) "stop" else "start", "version",
            if (status == BuildStatus.Starting) BuildStatus.Running else BuildStatus.Succeeded, initiator = "sample", created = now.minusSeconds(seconds),
            error = "Build failed 5h ago".takeIf { status == BuildStatus.Failed })
        return Workspace(name, name, "sample", "demo", "template", template, build, lastUsed = now.minusSeconds(seconds),
            outdated = name == "gpu-sandbox", activeVersion = "next", allowsCancel = true, chatId = chat,
            created = now.minusSeconds(2_592_000))
    }
    val rows = listOf(
        row("coder-dev-demo", "Coder dev", BuildStatus.Running, 0, "2").let {
            it.copy(build = it.build.copy(deadline = now.plusSeconds(4L * 3600), updated = now), agents = listOf(
                WorkspaceAgent("sample-agent", "main", "connected", when (screen) {
                    "26-workspace-terminal-starting" -> "starting"
                    "26-workspace-terminal-error" -> "start_error"
                    else -> "ready"
                }, displayApps = listOf("web_terminal"))).takeIf { screen.startsWith("26-") }.orEmpty())
        },
        row("quota-api", "Coder dev", BuildStatus.Running, 3_600, "3").let {
            val updated = it.build.created
            it.copy(build = it.build.copy(deadline = updated?.plusSeconds(24L * 3600), updated = updated))
        },
        row("docs-preview", "Docs", BuildStatus.Starting, 40),
        row("gpu-sandbox", "ML GPU", BuildStatus.Stopped, 259_200),
        row("legacy-auth", "Coder dev", BuildStatus.Failed, 18_000),
        row("scratch", "Ubuntu", BuildStatus.Stopped, 604_800),
    ) + (if (screen.startsWith("29-")) listOf(
        row("docs-archive", "Docs", BuildStatus.Stopped, 30L * 86_400)
            .copy(dormant = true, dormantAt = now.minusSeconds(30L * 86_400)),
    ) else emptyList()) + if (screen == "24-workspace-notices") listOf(
        // One workspace per notice: agents needing attention, dormant under a
        // deprecated template, a queued build and an autostart the required
        // update blocks.
        row("edge-runner", "Coder dev", BuildStatus.Running, 3_600)
            .copy(health = com.coder.agents.workspaces.WorkspaceHealth(false, listOf("agent"))),
        row("docs-archive", "Docs", BuildStatus.Stopped, 30L * 86_400)
            .copy(templateId = "legacy", lastUsed = now.minusSeconds(60L * 86_400),
                dormantAt = now.minusSeconds(30L * 86_400)),
        row("sandbox-pool", "ML GPU", BuildStatus.Pending, 30)
            .copy(build = WorkspaceBuild("sandbox-pool", BuildStatus.Pending, "start", "version", BuildStatus.Pending,
                initiator = "sample", queuePosition = 2, queueSize = 3, created = now.minusSeconds(30))),
        row("api-gateway", "Coder dev", BuildStatus.Running, 7_200)
            .copy(outdated = true, requiresUpdate = true, autostartSchedule = "CRON_TZ=UTC 30 9 * * 1-5"),
    ) else emptyList()
    val builds = WorkspaceBuilds("https://coder.example.com".toHttpUrl()) { request ->
        when (request.url.pathSegments.last()) {
            "authcheck" -> if (screen == "25-workspace-parameters-viewer" || screen == "27-workspace-ports-viewer") "{}" else """{"start":true,"stop":true,"update":true,"deleteFailedWorkspace":true}"""
            "logs" -> "[]"
            "next" -> """{"id":"next","template_id":"template","message":""}"""
            "extend" -> ""
            "parameters" -> parameters.values("mobile-app").toString()
            "evaluate" -> {
                val inputs = org.json.JSONObject(okio.Buffer().also { request.body!!.writeTo(it) }.readUtf8()).getJSONObject("inputs")
                org.json.JSONObject().put("parameters", parameters.evaluate(nodeV12, inputs)).toString()
            }
            else -> throw java.io.IOException()
        }
    }
    val names = listOf("Coder dev" to "Acme", "Docs" to "Acme", "ML GPU" to "Research", "Ubuntu" to "Research")
    val all = names.map { (name, organization) -> WorkspaceFilterTemplate(name, name, organization.lowercase(), organization) }
    val limited = screen == "29-workspace-filter-limited"
    val choices = WorkspaceFilterChoices(if (limited) all.take(1) else all, dormant = !limited, everyone = !limited)
    return WorkspaceController("sample", builds, scope, terminalFor = { title, target ->
        sampleTerminalHost(title, target, scope, screen)
    }, choicesFor = { choices }) { query ->
        val matches = rows.filter { it.matches(query) }
        WorkspaceFeed { WorkspacePage(matches, matches.size) }
    }.also {
        if (screen.startsWith("25-")) it.openParameters(rows.first())
        if (screen.startsWith("26-")) it.openTerminal(rows.first(), rows.first().agents.first(), "Terminal")
    }
}

private fun sampleUsage(spend: Long, organizations: Boolean): UsageFeed {
    val period = """"period_start":"${Instant.now().minusSeconds(10L * 86400)}","period_end":"${Instant.now().plusSeconds(20L * 86400)}""""
    fun amount(spend: Long) = """"effective_budget":{"spend_limit_micros":50000000,"limit_source":"group"},"current_spend_micros":$spend"""
    fun organization(name: String, spend: Long) =
        """{"organization":{"id":"$name","name":"$name","display_name":"$name"},${amount(spend)}}"""
    val rows = listOfNotNull(organization("Coder", spend), organization("Platform team", 52_100_000).takeIf { organizations })
    val client = OkHttpClient.Builder().addInterceptor { chain ->
        val path = chain.request().url.encodedPath
        val data = when {
            path.endsWith("/entitlements") -> """{"has_license":true,"features":{"aibridge":{"entitlement":"entitled","enabled":true}}}"""
            path.endsWith("/ai/spend") -> "{$period,${amount(spend)}}"
            path.endsWith("/ai/spend/organizations") -> """{$period,"organization_id":"Coder","organizations":[${rows.joinToString()}]}"""
            path.endsWith("/workspace-quota") -> """{"credits_consumed":24,"budget":120}"""
            path.endsWith("/organizations") -> """[{"id":"Coder","name":"Coder","is_default":true}]"""
            else -> """{"count":3}"""
        }
        Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(200).message("OK")
            .body(data.toResponseBody("application/json".toMediaType())).build()
    }.build()
    val origin = "https://coder.example.com/".toHttpUrl()
    return UsageFeed(Session(Account(origin, "client", origin, origin, "sample", "demo", Tokens("sample", "sample")), OAuth(client)) {})
}

private fun sampleSecretsRows(empty: Boolean = false): String {
    if (empty) return "[]"
    fun provider(id: String, name: String, display: String) = org.json.JSONObject()
        .put("id", id).put("type", "openai-compat").put("name", name).put("display_name", display)
        .put("icon", "").put("enabled", true).put("deleted", false)
    fun row(provider: org.json.JSONObject, user: Boolean, shared: Boolean, byok: Boolean) =
        org.json.JSONObject().put("provider", provider).put("has_user_api_key", user)
            .put("has_provider_api_key", shared).put("byok_enabled", byok)
    val rows = org.json.JSONArray()
        .put(row(provider("78339770-90c6-58a2-b446-89d338182bd7", "demo", "Demo models"), false, true, false))
        .put(row(provider("1e6b8385-494f-4bd4-8d2d-c9d32c1b1b1a", "personal", "Personal key"), true, false, true))
        .put(row(provider("d0a7ff1a-6a2f-4a7c-9f62-cbc98e6d3aa2", "shared", "Shared key"), false, true, true))
        .put(row(provider("f4a0b0c6-c8e7-45d8-9d1a-2f6a1b0d8bb3", "empty", "No key"), false, false, true))
    return rows.toString()
}

private val secretsModels = """{"providers":[
    {"id":"78339770-90c6-58a2-b446-89d338182bd7","type":"openai-compat","display_name":"Demo models","enabled":true,"available":true},
    {"id":"1e6b8385-494f-4bd4-8d2d-c9d32c1b1b1a","type":"openai-compat","display_name":"Personal key","enabled":true,"available":true}],
    "models":[
    {"id":"m1","organization_id":"org","ai_provider_id":"78339770-90c6-58a2-b446-89d338182bd7","model":"demo-fast","display_name":"Demo Fast","enabled":true},
    {"id":"m2","organization_id":"org","ai_provider_id":"78339770-90c6-58a2-b446-89d338182bd7","model":"demo-deep","display_name":"Demo Deep","enabled":true},
    {"id":"m3","organization_id":"org","ai_provider_id":"1e6b8385-494f-4bd4-8d2d-c9d32c1b1b1a","model":"sonnet","display_name":"Sonnet","enabled":true}]}"""

private fun secretsResponse(request: Request, body: String) = Response.Builder().request(request)
    .protocol(Protocol.HTTP_1_1).code(if (body.isEmpty()) 204 else 200).message("OK")
    .body(body.toResponseBody()).build()

// The secrets harness serves one organization's provider keys and models so
// the page, its writes and the empty state render offline.
private fun sampleSecretsSession(empty: Boolean): Session {
    val keys = sampleSecretsRows(empty)
    val rows = List(org.json.JSONArray(keys).length()) { org.json.JSONArray(keys).getJSONObject(it) }.toMutableList()
    val origin = "https://coder.example.com/".toHttpUrl()
    val client = OkHttpClient.Builder().addInterceptor { chain ->
        val request = chain.request()
        val path = request.url.encodedPath
        val result = when {
            path == "/api/v2/users/me/ai-provider-keys" -> org.json.JSONArray(rows).toString()
            path.startsWith("/api/v2/users/me/ai-provider-keys/") -> {
                val row = rows.first { it.getJSONObject("provider").getString("id") == path.substringAfterLast('/') }
                val apiKey = request.body?.let { body ->
                    val buffer = okio.Buffer()
                    body.writeTo(buffer)
                    org.json.JSONObject(buffer.readUtf8()).optString("api_key").trim()
                }.orEmpty()
                if (apiKey.isEmpty()) {
                    row.put("has_user_api_key", request.method == "DELETE" && row.optBoolean("has_user_api_key"))
                    ""
                } else {
                    row.put("has_user_api_key", true)
                    row.toString()
                }
            }
            path == "/api/v2/users/me" -> """{"id":"sample","username":"sample","organization_ids":["org"]}"""
            path == "/api/v2/organizations" -> """[{"id":"org","name":"Sample org","is_default":true}]"""
            path == "/api/v2/organizations/org/chats/models" -> secretsModels
            else -> throw IOException()
        }
        secretsResponse(request, result)
    }.build()
    val account = Account(origin, "client", origin, origin, "sample", "demo", Tokens("sample", "sample"))
    return Session(account, OAuth(client)) {}
}
// Two seeded skill rows for the project-skills screen, one shown as an
// action. The store's rows carry the whole SkillMetadata plus content, so
// the screen's decode paths and editor all read them.
private fun demoSkills(): List<org.json.JSONObject> = listOf(
    skillRow("review-database-query", "How to inspect and query the review database safely.",
        "Use when a task mentions the review database.\n\n1. Connect read-only before exploring.\n2. Confirm the schema with a limited SELECT first.",
        updated = Instant.now().minusSeconds(3 * 3600)),
    skillRow("release-notes", "Drafts release notes from merged pull requests.",
        "Call this when someone asks for release notes.\n\nGroup merged pull requests by feature area and keep each note to one line.",
        action = true, displayName = "Release notes", updated = Instant.now().minusSeconds(26 * 3600)),
)

private fun skillRow(name: String, description: String, body: String, action: Boolean = false,
    displayName: String = "", modelInvocable: Boolean = true, updated: Instant = Instant.now()): org.json.JSONObject =
    org.json.JSONObject()
        .put("id", java.util.UUID.randomUUID().toString())
        .put("name", name)
        .put("description", description)
        .put("enabled", true)
        .put("display_name", displayName)
        .put("action", action)
        .put("model_invocable", modelInvocable)
        .put("created_at", Instant.now().toString())
        .put("updated_at", updated.toString())
        .put("content", "---\nname: $name\ndescription: \"$description\"\n---\n$body\n")
