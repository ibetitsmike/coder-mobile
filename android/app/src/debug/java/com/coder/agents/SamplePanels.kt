package com.coder.agents

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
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
import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.ChatDiff
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.DiffRef
import com.coder.agents.conversation.*
import com.coder.agents.demo.DemoServer
import com.coder.agents.git.*
import com.coder.agents.ui.AddPanelMenu
import com.coder.agents.ui.AgentSheet
import com.coder.agents.ui.GitPanelView
import com.coder.agents.ui.OpenPreviewTool
import com.coder.agents.ui.PanelTabBar
import com.coder.agents.ui.PanelTabs
import com.coder.agents.ui.GitSignInCard
import com.coder.agents.ui.PreviewPanel
import com.coder.agents.ui.TerminalPanel
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.ListeningPort
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.first
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject

// Runs against the demo server with a terminal that only prints a sample.
@Composable
internal fun SamplePanelTerminal(screen: String) {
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
    return ConversationView(record = record, workspace = workspace, region = sampleRegion)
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
internal fun SamplePanelPreview(screen: String) {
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
internal fun SampleOpenPreviewTool() {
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
internal fun SampleGit(composer: SampleComposer, pane: Boolean = false, expanded: Boolean = false, dismiss: () -> Unit) {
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
        pane = pane, pending = composer.draft.comments, style = remember { DiffStyle() }, tab = PanelTab.Git, tabs = { PanelTabs(pane, tab = PanelTab.Git, tabs = listOf(PanelTab.Summary, PanelTab.Git)) {} }, onNavigate = { if (it == null) dismiss() else panel = it },
        onRefresh = {}, onCommit = { composer.commit(prompt); dismiss() }, onAdd = {
            composer.add(it)
            panel = panel.copy(comment = null)
        }, onViewPr = {}, onReview = dismiss)
}

@Composable
internal fun SampleGitSignIn(dismiss: () -> Unit) {
    val views = remember {
        val diff = ChatDiff(DiffRef("https://example.com/coder/coder.git", "fix/provisioner-heartbeat-race"), "", null, 42, 7)
        GitViews(sampleChats()[1].copy(diffs = listOf(diff), primary = diff), WorkingTree())
    }
    val panel = GitPanel(views.resolve(null), tab = PanelTab.Git)
    GitPanelView(views, panel.selected, panel, Result.success(emptyList()), waiting = false, editable = true, pane = false,
        pending = emptyList(), style = remember { DiffStyle() }, tab = PanelTab.Git,
        tabs = { PanelTabs(false, tab = PanelTab.Git, tabs = listOf(PanelTab.Summary, PanelTab.Git)) {} },
        onNavigate = { if (it == null) dismiss() }, onRefresh = {}, onCommit = {}, onAdd = {}, onViewPr = {}, onReview = {},
        signIn = { GitSignInCard(GitSignIn("GitHub", "https://coder.example.com/external-auth/github".toHttpUrl()), owned = true) {} })
}
