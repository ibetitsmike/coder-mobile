package com.coder.agents

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import com.coder.agents.chats.ChatAction
import com.coder.agents.chats.ChatSharingModel
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.actions
import com.coder.agents.conversation.*
import com.coder.agents.ui.ChatActions
import com.coder.agents.ui.ChatSharingSheet
import com.coder.agents.ui.ConversationScreen
import com.coder.agents.ui.RenameChatDialog
import com.coder.agents.ui.RenameDraft
import com.coder.agents.ui.chatStatus
import com.coder.agents.ui.copyChatValue
import org.json.JSONArray
import org.json.JSONObject

@Composable
internal fun SampleThread(composer: SampleComposer, back: (() -> Unit)?, panel: Boolean = false, toggle: () -> Unit) {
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

internal fun sampleConversation(panel: Boolean = false): ConversationView {
    val prompt = MessageBlock.Text("TestProvisionerJob_Timeout fails about 1 in 20 runs on CI. Find the race and fix it.", false, false)
    val diff = buildString {
        repeat(18) { appendLine("+ tick()") }
        repeat(5) { appendLine("- sleep()") }
    }
    val changes = JSONObject().put("files", JSONArray().put(
        JSONObject().put("path", "provisionerd/runner.go").put("diff", diff)))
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

internal fun sampleSteps(): ConversationView {
    fun tool(id: String, name: String, args: String, live: Boolean = false) =
        MessageBlock.Tool(id, name, Payload(args, false), false, live = live)
    fun result(output: String, failed: Boolean = false) = ToolResult(Payload(output, false), failed, false, "")
    val done = MessageContent(listOf(
        MessageBlock.Text("**Checking the deployment**\n\nThe poll should finish before the merge hold lifts.", true, false),
        tool("poll", "process_output", """{"process_id":"deploy-poll"}"""),
        tool("git", "execute", """{"command":"cd coder && git fetch && git status && git rev-parse HEAD"}"""),
        tool("bash", "bash", """{"command":"set -e\ncd site\npnpm lint\npnpm test","description":"Lint and test the site"}"""),
        tool("server", "bash", """{"command":"pnpm dev","description":"Start the dev server","async_after_ms":0}"""),
        tool("tool", "bash", """{"command":"coder tool list_agents","description":"List the running agents"}"""),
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
        "bash" to result("""{"output":"FAIL src/App.test.tsx","exit_code":2,"wall_duration_ms":8100,"note":"This workspace agent is older than this server."}"""),
        "server" to result("""{"success":true,"exit_code":0,"backgrounded":true,"background_process_id":"dev"}"""),
        "tool" to result("""{"agents":[{"title":"Review the fix","status":"running"}],"path":"/home/coder"}"""),
        "agents" to result("""{"agents":[{}],"total":52}"""),
        "read" to result("""{"content":"package provisionerd"}"""),
        "edit" to result("""{"files":[{"path":"provisionerd/runner.go","diff":"--- a/runner.go\n+++ b/runner.go\n@@ -1,2 +1,3 @@\n-sleep()\n+tick()\n+flush()\n"}]}"""),
        "test" to result("""{"output":"FAIL","exit_code":1,"wall_duration_ms":65000}""", failed = true),
        "web" to result("""{"results":[]}"""),
        "start" to result("""{"workspace_name":"dev"}"""),
        "spawn" to result("""{"chat_id":"9","status":"completed"}"""),
        "memory" to result("{}"),
    ))
    val live = MessageContent(listOf(tool("again", "bash", """{"command":"go test -count=200","description":"Run the timeout test 200 times"}""", live = true)))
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
