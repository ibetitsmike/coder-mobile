package com.coder.agents.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.ChatStatus
import com.coder.agents.conversation.*
import com.coder.agents.git.GitPanel
import com.coder.agents.files.fileNameText
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.optional
import org.json.JSONObject

@Composable
internal fun ConversationTools(tools: List<MessageBlock.Tool>, transcript: Transcript,
    state: Transcript.Tools, view: ConversationView, feed: ConversationFeed?) {
    @Composable
    fun Render(tool: MessageBlock.Tool) {
        ConversationTool(tool, state.result(tool), state.running(tool), view, transcript, state, feed)
    }
    if (tools.size == 1) {
        Render(tools.single())
        return
    }
    if (tools.any { it.rewritten }) Text(stringResource(R.string.tool_policy), style = CoderTheme.type.label)
    FoldedReads(tools.size, tools.any(state::running), tools.any { state.result(it)?.failed == true }) {
        tools.forEach { tool -> key(tool.id) { Render(tool) } }
    }
}

@Composable
internal fun FoldedReads(count: Int, reading: Boolean, failed: Boolean, content: @Composable () -> Unit) {
    val label = stringResource(if (reading) R.string.tool_reading_files else R.string.tool_read_files, count)
    val saved = rememberSaveableStateHolder()
    ToolCard(label, detail = null, running = reading, failed = failed,
        initiallyExpanded = false, leadingIcon = { ToolIcon("read_file", reading) }) {
        saved.SaveableStateProvider("files") {
            Column(Modifier.padding(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) { content() }
        }
    }
}

private const val maxAcpDepth = 3

@Composable
internal fun ConversationTool(tool: MessageBlock.Tool, result: ToolResult?, running: Boolean,
    view: ConversationView, transcript: Transcript, state: Transcript.Tools, feed: ConversationFeed?, depth: Int = 0,
    signals: Map<String, String> = transcript.signals) {
    val prefs = view.preferences
    val args = remember(tool.args) { tool.args.fields() }
    val output = remember(result?.value) { result?.value.fields() }
    val name = tool.name
    val failed = result?.failed == true || when (name) {
        "process_signal" -> output?.opt("success") == false
        "create_workspace", "start_workspace", "stop_workspace" -> !output?.optional("error").isNullOrEmpty()
        "advisor" -> output?.optional("type") == "error"
        else -> false
    }
    if (tool.rewritten) Text(stringResource(R.string.tool_policy), style = CoderTheme.type.label)
    val mcp = view.composer.mcp
    val servers = mcp.enabled
    if (name == "read_file") {
        val path = args.string("path").trim(Char::isJsWhitespace).ifEmpty { "file" }
        val failure = if (!failed) null else output.string("error").ifEmpty { output.string("message") }
            .ifEmpty { stringResource(R.string.tool_read_failed) }
        ReadFileTool(path, output.string("content"), running, failure, toolOrigin(tool, result, showsIntent = false, mcp))
        return
    }
    val action = childAction(name)
    if (action != null) {
        val children = state.children
        val child = remember(children, action, name, args, output) { children.describe(action, name, args, output) }
        val override = if (tool.live && depth == 0) view.history?.subagentStatus?.get(child.chatId) else null
        val status = remember(result, output, running, override) { childStatus(result, output, running, override) }
        SubagentTool(child, status, args, output, view, feed)
        return
    }
    val acp = AcpAction.from(name)
    if (acp != null) {
        if (depth < maxAcpDepth) {
            val live = view.history?.shownLive ?: MessageContent()
            val session = remember(transcript, args, output, live) { transcript.acpSessions.resolve(args, output, live) }
            AcpTool(acp, session, args, output, result, running, prefs.thinking) { nested, nestedResult ->
                ConversationTool(nested, nestedResult, nestedResult.streaming, view, transcript, state, feed = null, depth = depth + 1)
            }
            return
        }
        val failure = remember(result, output) { acpFailure(result, output) }
        if (failure != null) {
            ToolCard(toolLabel(tool, args, output, running, failed = true), failure.ifEmpty { null },
                running = running, failed = true, initiallyExpanded = false, leadingIcon = { ToolIcon(name) })
            return
        }
    }
    val error = output?.optional("error") ?: output?.optional("message")
    if (name == "ask_user_question" || name == "propose_plan") {
        if (failed) {
            val fallback = if (name == "ask_user_question") R.string.question_failed else R.string.plan_failed
            Text(error ?: result?.value?.raw?.takeIf { output == null } ?: stringResource(fallback),
                style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentDestructive)
        } else if (name == "ask_user_question") {
            val items = remember(args, output) { toolQuestions(args, output) }
            QuestionRecord(tool.id, items, transcript.questions, running, pinned = result != null && view.editable)
        } else {
            val file = args?.optional("path")?.substringAfterLast('/')?.takeIf { it.isNotBlank() } ?: "PLAN.md"
            Text(stringResource(if (running) R.string.tool_proposing else R.string.tool_proposed, file), style = CoderTheme.type.listTitle)
            ProposedPlan(tool.id, output, running, view, feed.takeIf { result != null })
        }
        return
    }
    val shell = remember(tool, result, running, signals) { tool.shell(result, running, signals) }
    if (shell != null) {
        val runsTools = name == "bash" && depth == 0 && !tool.providerExecuted
        val message = if (runsTools && feed != null) remember(transcript, tool) { transcript.messageId(tool) } else null
        ShellTool(tool, shell, result?.media, running, failed, prefs.shell, toolOrigin(tool, result, showsIntent = false, mcp),
            calls = if (message == null || feed == null) null else ({ InnerToolCards(message, tool, result, running, view, transcript, state, feed) }))
        if (runsTools && running && view.history?.status == ChatStatus.RequiresAction) InnerNoteText(stringResource(R.string.inner_waiting))
        return
    }
    if (name == "edit_files" || name == "write_file") {
        val files = remember(name, args, output, failed) { fileChanges(name, args, output, failed) }
        if (files.isNotEmpty()) {
            val origin = toolOrigin(tool, result, showsIntent = false, mcp)
            val show = prefs.diff == DisplayPreferences.Expanded ||
                (prefs.diff == DisplayPreferences.Auto && name == "edit_files")
            files.forEachIndexed { index, file ->
                key(index, file.path, prefs.diff, file.large) {
                    val path = fileNameText(file.path)
                    val label = if (LocalInsideReceipt.current) {
                        receiptFileLabel(name, path.substringAfterLast('/'), running, failed)
                    } else path
                    ToolCard(label, error.takeIf { failed }, running, failed, file = file,
                        initiallyExpanded = show && !file.large, origin = origin,
                        leadingIcon = origin?.server?.let { server -> { ToolIcon(name, running, server) } },
                        open = if (feed == null || running || failed) null else ({ feed.git.panel.value = GitPanel(target = file.path) }))
                }
            }
            return
        }
    }
    if (name == "web_search" && tool.providerExecuted) {
        WebSearch(tool.pages, args, running, failed, result?.value != null, error)
        return
    }
    val label = toolLabel(tool, args, output, running, failed)
    if (name.isWorkspaceTool()) {
        WorkspaceTool(name, label, output, running, failed, view)
        return
    }
    if (name == "open_preview") {
        OpenPreviewTool(tool.mcpServerConfigId ?: result?.mcpServerConfigId, args, output, running, failed, view, feed?.previews)
        return
    }
    if (name == "find_tools") {
        val found = remember(output) { foundTools(output) }
        if (running || failed || found != null) {
            ToolCard(label, (error ?: result?.value?.raw?.takeIf { output == null }).takeIf { failed }, running, failed,
                initiallyExpanded = false, leadingIcon = { ToolIcon(name, running) },
                content = if (failed || found.isNullOrEmpty()) null else ({ FoundTools(found, servers) }))
            return
        }
    }
    val media = result?.media
    val shown = when (name) {
        "read_skill_file" -> output?.optional("content")
        "read_skill" -> output?.optional("body")
        "chat_summarized" -> output?.optional("summary")
        "advisor" -> listOfNotNull(args?.optional("question"), result?.reasoning?.ifBlank { null }, output?.optional("advice")).joinToString("\n")
        "computer" -> if (media != null) null else output?.optional("text") ?: output?.optional("output") ?: output?.optional("attachment_name")
        "read_template", "chat_cleared" -> null
        else -> {
            val input = tool.args?.raw
            val value = result?.value?.raw?.takeIf { media == null }
            val heading = stringResource(R.string.tool_input_heading)
            val outputHeading = stringResource(R.string.tool_output_heading)
            listOfNotNull(input?.let { "$heading\n$it" }, value?.let { "$outputHeading\n$it" }).joinToString("\n\n")
        }
    }
    val detail = if (failed) error ?: shown else shown
    val origin = toolOrigin(tool, result, showsIntent = label == shownIntent(args), mcp)
    val screenshot = name == "computer" && media != null
    // A screenshot opens its card when it arrives.
    key(screenshot) {
        ToolCard(label, detail, running = running, failed = failed,
            initiallyExpanded = name == "advisor" && running || screenshot,
            leadingIcon = { ToolIcon(name, running, servers.running(tool, result)) },
            proseHeader = name == "chat_summarized" || name == "chat_cleared" || name == "request_workspace", origin = origin,
            content = if (media == null) null else ({
                if (!detail.isNullOrBlank()) ToolDetail(AnnotatedString(detail))
                ToolMediaContent(media, stringResource(if (screenshot) R.string.tool_screenshot_image else R.string.tool_media_image))
            }))
    }
}

@Composable
private fun ReadFileTool(path: String, content: String, running: Boolean, failure: String?, origin: ToolOrigin?) {
    val name = path.substringAfterLast('/').ifEmpty { path }
    val label = receiptFileLabel("read_file", name, running, failure != null)
    val source = remember(content) { content.trim(Char::isJsWhitespace) }
    ToolCard(label, null, running, failure != null, initiallyExpanded = false, proseHeader = true, origin = origin,
        leadingIcon = { ToolIcon("read_file", running, origin?.server) },
        content = if (source.isEmpty() && failure == null) null else ({
            if (failure != null) Text(failure, Modifier.padding(12.dp), style = CoderTheme.type.bodySmall,
                color = CoderTheme.colors.contentDestructive)
            if (source.isNotEmpty()) {
                val description = stringResource(R.string.tool_read_contents, path)
                SelectionContainer {
                    CodeViewport(AnnotatedString(source), Modifier.fillMaxWidth().semantics { contentDescription = description },
                        path = path)
                }
            }
        }))
}

@Composable
internal fun toolLabel(tool: MessageBlock.Tool, args: JSONObject?, output: JSONObject?, running: Boolean, failed: Boolean,
    receipt: Boolean = LocalInsideReceipt.current): String {
    val name = tool.name
    catalogToolLabel(name, args, output, running, failed)?.let { return it }
    val path = args?.optional("path")?.substringAfterLast('/')?.takeIf { it.isNotBlank() }
    return when (name) {
        "process_signal" -> signalLabel(args, output)
        "process_list" -> stringResource(R.string.tool_process_list)
        "attach_file" -> stringResource(R.string.tool_attachment, output?.optional("name") ?: args?.optional("name") ?: path ?: "file")
        else -> shownIntent(args) ?: if (receipt) humanize(name.substringAfterLast("__")) else name
    }
}

private fun shownIntent(args: JSONObject?): String? =
    args?.optional("model_intent")?.takeIf { it.isNotBlank() }?.replaceFirstChar { it.uppercase() }

@Composable
private fun signalLabel(args: JSONObject?, output: JSONObject?): String {
    val signal = args?.optional("signal")
    val process = args?.optional("process_id").orEmpty().take(8)
    val label = when {
        output == null -> when (signal) {
            "kill" -> R.string.tool_killing
            "terminate" -> R.string.tool_terminating
            else -> R.string.tool_sending_signal
        }
        output.optBoolean("success") -> if (signal == "kill") R.string.tool_killed else R.string.tool_terminated
        signal == "kill" -> R.string.tool_kill_failed
        signal == "terminate" -> R.string.tool_terminate_failed
        else -> R.string.tool_signal_failed
    }
    return stringResource(label, process).trimEnd()
}
