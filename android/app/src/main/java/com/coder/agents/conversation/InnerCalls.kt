package com.coder.agents.conversation

import com.coder.agents.wire.optional
import com.coder.agents.wire.partTime
import java.time.Instant
import okhttp3.HttpUrl
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener

/** One call of the journal: a tool that a command of a `bash` call ran (DECISIONS O17). */
internal data class InnerCall(
    val id: String,
    val messageId: Long,
    val bashId: String,
    val seq: Long,
    val toolId: String,
    val state: String,
    /** Null after the server dropped it. */
    val args: Payload?,
    /** The journal has this in place of an input above its size limit. */
    val omitted: Boolean,
    val rewritten: Boolean,
    val status: String?,
    val error: String?,
    val value: Payload?,
    val userValue: Payload?,
    val notices: List<String>,
    val createdAt: Instant?,
) {
    val running get() = state == "started" || state == "associated"
}

internal enum class InnerNoteKind { Canceled, Denied, Uncertain, Dropped, InputOmitted, PolicyPaths, PolicyInput, Notice }

internal data class InnerNote(val kind: InnerNoteKind, val text: String? = null)

/** What the card of an inner call shows, and the quiet line below it. */
internal data class InnerTool(val tool: MessageBlock.Tool, val result: ToolResult?, val running: Boolean,
    val notes: List<InnerNote> = emptyList()) {
    private val waits = tool.name in keptTools
    private val failed = !running && result?.failed == true
    /** The group's label counts these. */
    val failure = failed && !waits
    /** Shows also in a closed group. */
    val pinned = running || failed || waits
    val plainRead = tool.name == "read_file" && !running && !failed && notes.isEmpty()
}

// UNCOLLAPSIBLE_TOOLS (workingBlockGrouping.ts).
private val keptTools = setOf("ask_user_question", "propose_plan", "open_preview", "chat_summarized", "chat_cleared")
private val fileWriteTools = setOf("write_file", "edit_files")
private val userControlTools = setOf("ask_user_question", "propose_plan")
// WHOLE_CALL_TOOLS (forkNestedTools.ts). A command runs these only alone, so the bash call has their result.
private val wholeCallTools = userControlTools + setOf(
    "Task", "acp_interrupt_agent", "acp_message_agent", "acp_spawn_agent", "acp_wait_agent", "advisor", "archive_agent",
    "await_workflow", "consolidate_memory", "create_workspace", "delete_memory", "interrupt_agent", "list_agents",
    "list_family_chats", "list_workflows", "list_workspaces", "manage_automations", "message_agent", "message_family_chat",
    "new_context", "notify_user", "read_chat_transcript", "read_memory", "recall_memory", "request_workspace", "run_workflow",
    "save_memory", "schedule_wakeup", "search_chats", "spawn_agent", "start_workspace", "stop_workspace", "wait_agent",
    "wait_for_events", "workflow_report",
)

// A page has 200 calls.
private const val maxPages = 50

/** [cursor] is the one of the first page, so a watch after it misses no change of a later page. */
internal class InnerSnapshot(val calls: List<InnerCall>, val cursor: Long)

internal suspend fun ConversationRequests.readInnerCalls(messageId: Long, get: suspend (HttpUrl) -> String): InnerSnapshot {
    var calls = emptyList<InnerCall>()
    var cursor: Long? = null
    var page: String? = null
    repeat(maxPages) {
        val body = JSONObject(get(nestedCalls(messageId, page)))
        if (cursor == null) cursor = body.integer("cursor") ?: 0
        calls = body.objects("calls").mapNotNull { it.innerCall(chatId) }.newest(calls)
        page = body.optional("next_page")?.takeIf { it.isNotEmpty() } ?: return InnerSnapshot(calls, cursor ?: 0)
    }
    return InnerSnapshot(calls, cursor ?: 0)
}

/** ChatNestedCallEvent. Null for an event that the app cannot read. */
internal fun ConversationRequests.innerEvent(text: String): InnerEvent? = parsedOrNull {
    val event = JSONObject(text)
    event.integer("cursor")?.let { InnerEvent(it, event.optJSONObject("call")?.innerCall(chatId)) }
}

/** Keeps the newest copy of each call. These calls win over [others] that are as new. */
internal fun List<InnerCall>.newest(others: List<InnerCall>): List<InnerCall> {
    val latest = linkedMapOf<String, InnerCall>()
    for (call in this + others) if (call.seq > (latest[call.id]?.seq ?: -1)) latest[call.id] = call
    return latest.values.ordered()
}

private fun Collection<InnerCall>.ordered() = sortedWith(compareBy<InnerCall> { it.createdAt }.thenBy { it.id })

private fun JSONObject.innerCall(chatId: String): InnerCall? {
    val key = nestedKey(chatId) ?: return null
    val toolId = opt("tool_id") as? String ?: return null
    val result = optJSONObject("result")
    val input = opt("input")?.takeUnless { it == JSONObject.NULL }
    val omitted = input is JSONObject && input.length() == 2 && input.opt("omitted") is String && input.opt("bytes") is Number
    return InnerCall(key.id, key.messageId, key.bashId, integer("seq") ?: 0, toolId, string("state"),
        args = input?.let { nestedPayload(it) }, omitted = omitted,
        rewritten = !optional("rewritten_by").isNullOrEmpty(),
        status = result?.optional("status"), error = result?.optJSONObject("error")?.string("message"),
        value = result?.takeIf { it.optJSONObject("error") == null }?.objects("content")?.firstOrNull()?.contentValue(),
        userValue = nestedPayload(opt("user_result")),
        notices = result?.optJSONArray("notices").strings(), createdAt = partTime("created_at"))
}

private fun JSONArray?.strings(): List<String> =
    if (this == null) emptyList() else (0 until length()).mapNotNull { opt(it) as? String }

private fun JSONObject.contentValue(): Payload? {
    if (opt("type") == "json") return nestedPayload(opt("json"))
    val text = string("text")
    return Payload(if (text.isJson()) text else JSONObject().put("output", text).toString(), false)
}

private fun String.isJson(): Boolean = parsedOrNull {
    val tokens = JSONTokener(this)
    val value = tokens.nextValue()
    (value is JSONObject || value is JSONArray) && tokens.nextClean() == '\u0000'
} == true

/** The name as a direct call has it, so a tool of an MCP server never gets the card of a builtin. */
private fun toolIdentity(toolId: String, servers: List<McpServer>): Pair<String, String?> {
    val source = toolId.substringBefore(':', "")
    val scoped = toolId.substringAfter(':', "")
    if (!source.startsWith("mcp")) return scoped.ifEmpty { toolId } to null
    val name = scoped.substringAfter('/')
    // The ID has the routing name, which has the server's name in it.
    if (source == "mcp_workspace") return name to null
    val scope = scoped.substringBefore('/', "")
    val slug = servers.find { it.id == scope }?.slug ?: "mcp"
    return "${slug}__$name" to scope
}

// Without their content these cards show only the paths.
private fun Payload?.pathsOnly(): Payload {
    val input = fields()
    val files = input?.optJSONArray("files") ?: return Payload(JSONObject().put("path", input?.opt("path")).toString(), false)
    val rows = JSONArray()
    for (index in 0 until files.length()) {
        rows.put(JSONObject().put("path", files.optJSONObject(index)?.opt("path")).put("edits", JSONArray()))
    }
    return Payload(JSONObject().put("files", rows).toString(), false)
}

private fun InnerCall.notes(writesFiles: Boolean): List<InnerNote> = buildList {
    val dropped = status != null && args == null
    val outcome = when (state) {
        "canceled" -> InnerNoteKind.Canceled
        "denied" -> InnerNoteKind.Denied
        "uncertain" -> InnerNoteKind.Uncertain
        else -> null
    }
    if (outcome != null) add(InnerNote(outcome, error?.takeIf { it.isNotEmpty() && !dropped }))
    if (dropped) {
        add(InnerNote(InnerNoteKind.Dropped))
        return@buildList
    }
    if (omitted) add(InnerNote(InnerNoteKind.InputOmitted))
    if (rewritten) add(InnerNote(if (writesFiles) InnerNoteKind.PolicyPaths else InnerNoteKind.PolicyInput))
}

private fun InnerCall.failure(name: String): Payload? {
    val message = error ?: return null
    val subagent = childAction(name) != null && Payload(message, false).fields()?.toolError() != null
    return Payload(if (subagent) message else JSONObject().put("error", message).toString(), false)
}

/** toMergedTool and attachToTool (forkNestedTools.ts). [bash] is the result of the `bash` call. */
internal fun InnerCall.tool(bash: ToolResult?, servers: List<McpServer>): InnerTool {
    val (name, server) = toolIdentity(toolId, servers)
    val writesFiles = name in fileWriteTools
    val failed = !running && status != "completed"
    val input = args.takeUnless { omitted }
    // The result of edit_files has the diff of the changed input. An open call can still get a new input.
    val hidesContent = writesFiles && (running || rewritten)
    // Without the original, the card would show the changed questions.
    val hidesResult = hidesContent && !failed || name == "ask_user_question" && rewritten && input == null
    val own = if (hidesResult) null else userValue ?: if (error != null) failure(name) else value
    // The journal drops large and old results, so a link or an answer comes from the bash call.
    val fallback = bash?.value?.takeIf {
        own == null && !hidesResult && name in wholeCallTools && !running && !failed && !bash.failed && !bash.streaming
    }
    val complete = fallback != null && !rewritten && (input != null || name in userControlTools)
    // The bash card shows the image, and its output has the right notices.
    val extra = if (args == null || bash?.media != null) emptyList() else notices.map { InnerNote(InnerNoteKind.Notice, it) }
    return InnerTool(
        MessageBlock.Tool(id, name, if (hidesContent) input.pathsOnly() else input, rewritten = false,
            startedAt = createdAt, mcpServerConfigId = server),
        if (running) null else ToolResult(own ?: fallback, failed, streaming = false, reasoning = "", mcpServerConfigId = server),
        running, if (complete) emptyList() else notes(writesFiles) + extra)
}

internal fun innerSignals(calls: List<InnerTool>): Map<String, String> = buildMap {
    for (call in calls) {
        if (call.tool.name != "process_signal" || call.result?.value.fields()?.opt("success") != true) continue
        val args = call.tool.args.fields()
        val signal = args.string("signal")
        if (signal == "kill" || signal == "terminate") put(args.string("process_id"), signal)
    }
}

/** The parts of a group. An open group shows [first] before the button for more, then the [pinned] rest. */
internal class InnerGroup(calls: List<InnerTool>, choice: Boolean?, limit: Int) {
    val failures = calls.count { it.failure }
    private val folded = calls.filter { it.failure }.dropLast(20).toSet()
    private val kept = calls.filter { it.pinned && it !in folded }.toSet()
    val foldable = kept.size < calls.size
    val open = choice ?: (calls.size <= 20)
    val first = if (open) calls.take(limit) else emptyList()
    private val rest = calls.drop(first.size)
    val pinned = rest.filter { it in kept }
    val hidden = rest.size - pinned.size
}

/** Reads next to each other share a row, as direct calls do. */
internal fun List<InnerTool>.grouped(): List<List<InnerTool>> {
    val groups = mutableListOf<MutableList<InnerTool>>()
    for (call in this) {
        val last = groups.lastOrNull()
        if (last != null && last[0].plainRead && call.plainRead) last += call else groups += mutableListOf(call)
    }
    return groups
}
