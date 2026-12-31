package com.coder.agents

import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.Paint
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.material3.Surface
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.edit
import com.coder.agents.alerts.NotificationChoices
import com.coder.agents.auth.Discovery
import com.coder.agents.auth.Endpoints
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.ChatSharingModel
import com.coder.agents.chats.EmojiPickerModel
import com.coder.agents.chats.ProjectAccessModel
import com.coder.agents.chats.ProjectForm
import com.coder.agents.chats.ProjectInstructionsModel
import com.coder.agents.chats.SkinTone
import com.coder.agents.chats.decodeEmojiData
import com.coder.agents.conversation.*
import com.coder.agents.conversation.decodeProviderKeys
import com.coder.agents.demo.DemoServer
import com.coder.agents.ui.AccountButton
import com.coder.agents.ui.AgentPanes
import com.coder.agents.ui.AgentsScreen
import com.coder.agents.ui.CapacityCallout
import com.coder.agents.ui.ChatSelection
import com.coder.agents.ui.ChatSharingSheet
import com.coder.agents.ui.ConversationScreen
import com.coder.agents.ui.DeleteProjectDialog
import com.coder.agents.ui.FeedbackPage
import com.coder.agents.ui.DeploymentScreen
import com.coder.agents.ui.EmojiPickerSheet
import com.coder.agents.ui.HomeSection
import com.coder.agents.ui.LocalAttachmentDownload
import com.coder.agents.ui.LinkQuestions
import com.coder.agents.ui.ModelOverridesScreen
import com.coder.agents.ui.NotificationSettings
import com.coder.agents.ui.NotificationsScreen
import com.coder.agents.ui.PinnedQuestions
import com.coder.agents.ui.ProjectAccessScreen
import com.coder.agents.ui.ProjectFormSheet
import com.coder.agents.ui.ProjectInstructionsScreen
import com.coder.agents.ui.ProjectSkillsModel
import com.coder.agents.ui.ProjectSkillsScreen
import com.coder.agents.ui.QuestionDraft
import com.coder.agents.ui.SecretsPage
import com.coder.agents.ui.SecretsRemoveDialog
import com.coder.agents.ui.SessionEndedScreen
import com.coder.agents.ui.ShareTargetPicker
import com.coder.agents.ui.UsageRings
import com.coder.agents.ui.UsageSettings
import com.coder.agents.ui.VoiceSettingsPage
import com.coder.agents.ui.WelcomeScreen
import com.coder.agents.ui.WorkspaceProxySettings
import com.coder.agents.ui.WorkspaceScreen
import com.coder.agents.ui.WhatsNewSheet
import com.coder.agents.ui.WorkspaceSelection
import com.coder.agents.news.WhatsNew
import com.coder.agents.ui.rememberChatActions
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject

class DesignActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            var screen by retain { mutableStateOf(intent.getStringExtra("CoderScreen")) }
            var choices by remember { mutableStateOf(NotificationChoices(lock = true)) }
            SampleSource.sharedProjects = false
            SampleSource.projectNameOverride = null
            SampleSource.pageSample = false
            val composer = retain(screen == "08-composer-model-picker", screen == "06-conversation" || screen == "07-panel-git") {
                SampleComposer(screen)
            }
            CoderTheme {
                Surface {
                    LinkQuestions { when (screen) {
                        "02-deployment-url" -> DeploymentScreen(
                            onBack = ::finish,
                            initialAddress = "coder.example.com",
                            check = {
                                val url = "https://coder.example.com/".toHttpUrl()
                                Discovery.Found(it, "v2.35", Endpoints(url, url, url, url, url))
                            },
                            onContinue = { screen = "03-notifications-and-lock" },
                        )
                        "02-deployment-recent", "02-deployment-failed" -> {
                            val failed = screen == "02-deployment-failed"
                            val day = 86_400_000L
                            var recents by remember {
                                val now = System.currentTimeMillis()
                                mutableStateOf(listOf("coder.example.com" to now - 3 * day, "staging.coder.example.com" to now - 35 * day))
                            }
                            DeploymentScreen(onBack = ::finish, initialAddress = if (failed) "coder.example.com" else "", check = {
                                Discovery.Failed(Discovery.Failure.Network, it,
                                    attempt = Discovery.Attempt("GET /api/v2/buildinfo", "Unable to resolve host \"$it\""))
                            }, onContinue = {}, recents = recents, onRemoveRecent = { host -> recents = recents.filter { it.first != host } })
                        }
                        "02-deployment-provider-off" -> DeploymentScreen(onBack = ::finish, initialAddress = "coder.example.com", check = {
                            Discovery.Failed(Discovery.Failure.Provider, it, "v2.40.0", Discovery.Attempt("GET /api/v2/buildinfo", "HTTP 200"))
                        }, onContinue = {}, onToken = { _, _, onFailure -> onFailure(R.string.token_rejected) })
                        "02-session-ended" -> SessionEndedScreen("coder.example.com", onSignIn = ::finish, onSwitch = ::finish)
                        "32-voice-listening", "32-voice-working", "32-voice-speaking", "32-voice-question",
                        "32-voice-failures" -> SampleVoice(screen.orEmpty(), ::finish)
                        "32-voice-settings" -> VoiceSettingsPage(::finish)
                        "feedback", "feedback-no-mail" -> {
                            val noMail = screen == "feedback-no-mail"
                            FeedbackPage(
                                address = "feedback@example.com",
                                onBack = ::finish,
                                facts = sampleFeedbackFacts,
                                startMail = if (noMail) {
                                    { _: Intent -> throw ActivityNotFoundException() }
                                } else null,
                                initialText = "The workspace list did not open.",
                                mailUnavailable = noMail,
                            )
                        }
                        "whats-new" -> {
                            val news = remember(screen) {
                                val prefs = getSharedPreferences("design-whats-new", MODE_PRIVATE)
                                prefs.edit { clear() }
                                WhatsNew(prefs, sampleNews(), 100, 200).apply { start(true) }
                            }
                            WhatsNewSheet(news, "feedback@example.com", onFeedback = { screen = "feedback" })
                        }
                        "notification-settings" -> NotificationSettings(
                            getSharedPreferences("design-notifications", MODE_PRIVATE), "https://coder.example.com/".toHttpUrl(), ::finish,
                        )
                        "03-notifications-and-lock" -> NotificationsScreen(
                            choices, canLock = true, onChange = { choices = it }, onBack = ::finish,
                            onAllow = { screen = "04-chats" }, onSkip = { screen = "04-chats" },
                        )
                        "04-chats", "05-chat-actions", "05-chat-actions-pinned", "09-workspaces",
                        "10-workspace-actions", "10-workspace-delete", "22-workspace-schedule", "22-workspace-schedule-limit",
                        "22-workspace-schedule-form", "22-workspace-schedule-form-limited",
                        "23-agent-logs", "24-workspace-notices", "25-workspace-parameters", "25-workspace-parameters-viewer",
                        "26-workspace-terminal", "26-workspace-terminal-exited", "26-workspace-terminal-offline", "26-workspace-terminal-starting", "26-workspace-terminal-error",
                        "27-workspace-ports", "27-workspace-ports-share", "27-workspace-ports-viewer",
                        "29-workspace-filter", "29-workspace-filter-limited",
                        "30-workspace-sharing", "30-workspace-sharing-viewer",
                        "13-expanded-chats", "14-expanded-panel" -> {
                            val panel = screen == "14-expanded-panel"
                            val expanded = screen == "13-expanded-chats" || panel
                            val selection = remember {
                                ChatSelection().apply {
                                    if (expanded) chatId = "2"
                                    if (screen in setOf("09-workspaces", "10-workspace-actions", "10-workspace-delete",
                                            "22-workspace-schedule", "22-workspace-schedule-limit",
                                            "22-workspace-schedule-form", "22-workspace-schedule-form-limited", "23-agent-logs",
                                            "24-workspace-notices", "25-workspace-parameters", "25-workspace-parameters-viewer") ||
                                        screen.orEmpty().let { it.startsWith("26-") || it.startsWith("27-") || it.startsWith("29-") || it.startsWith("30-") }) section = HomeSection.Workspaces
                                }
                            }
                            SampleSource.secondPin = screen == "05-chat-actions-pinned"
                            val actions = rememberChatActions(SampleSource)
                            val sheet = when (screen) {
                                "05-chat-actions" -> "3"
                                "05-chat-actions-pinned" -> "6"
                                else -> null
                            }
                            // The sheet closes itself when its chat has not loaded.
                            if (sheet != null && SampleSource.loaded) LaunchedEffect(sheet) { actions.show(sheet, fromList = true) }
                            val scope = rememberCoroutineScope()
                            val workspaces = remember { sampleWorkspaces(scope, screen.orEmpty()) {
                                    assets.open("demo/$it.json").bufferedReader().use { file -> file.readText() }
                                } }
                            val chat: (String) -> Unit = { screen = "06-conversation" }
                            val host = "coder.example.com"
                            val designChatList = screen == "04-chats"
                            SampleSource.projectNameOverride = if (designChatList) intent.getStringExtra("project") else null
                            val ringCount = intent.getStringExtra("rings")?.toIntOrNull()?.coerceIn(0, 2) ?: 2
                            val chatUsage = if (designChatList) remember(ringCount) {
                                sampleUsage(45_000_000, organizations = true, rings = ringCount)
                            } else null
                            if (designChatList) {
                                val requestedProject = intent.getStringExtra("project")
                                LaunchedEffect(requestedProject) {
                                    if (requestedProject != null) {
                                        val project = SampleSource.projects().firstOrNull { it.name == requestedProject }
                                        if (project != null) selection.projectId = project.id
                                    }
                                }
                            }
                            AgentsScreen(host, SampleSource, selection,
                                account = { AccountButton(host, "JL", onAccount = ::finish) },
                                usage = { sideBySide, observe ->
                                    val feed = chatUsage ?: remember { sampleUsage(45_000_000, organizations = true) }
                                    UsageRings(feed, sideBySide, observe)
                                },
                                onChat = chat, onCreate = { screen = "08-composer-model-picker" },
                                actions = actions,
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
                                        selection = rememberSaveable(saver = WorkspaceSelection.saver) {
                                            sampleWorkspaceSelection(screen.orEmpty())
                                        })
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
                        "06-conversation", "07-panel-git", "07-panel-git-sign-in" -> {
                            SampleThread(composer, { screen = "04-chats" }) { screen = "07-panel-git" }
                            if (screen == "07-panel-git") SampleGit(composer) { screen = "06-conversation" }
                            if (screen == "07-panel-git-sign-in") SampleGitSignIn { screen = "06-conversation" }
                        }
                        "07-panel-terminal", "07-panel-terminal-stopped", "07-panel-add-panel" ->
                            SamplePanelTerminal(screen.orEmpty())
                        "07-panel-preview-loading", "07-panel-preview-failed", "07-panel-preview-frame" ->
                            SamplePanelPreview(screen.orEmpty())
                        "tool-open-preview" -> SampleOpenPreviewTool()
                        "33-attachments", "33-attachments-viewer" -> SampleAttachments(open = screen == "33-attachments-viewer")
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
                        "automations", "automations-empty", "automations-failed", "automations-unavailable",
                        "automations-reports" -> SampleAutomations(screen.orEmpty(), ::finish)
                        "automation", "automation-chat", "automation-event", "automation-gone" ->
                            SampleAutomation(screen.orEmpty(), ::finish)
                        "automation-sheet", "automation-sheet-off", "automation-run", "automation-delete" ->
                            SampleAutomationActions(screen.orEmpty(), ::finish)
                        "31-workspace-proxy", "31-workspace-proxy-refreshing" -> WorkspaceProxySettings(remember {
                            sampleProxies(refreshing = screen == "31-workspace-proxy-refreshing")
                        }, ::finish)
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
                    } }
                }
            }
        }
    }
}
