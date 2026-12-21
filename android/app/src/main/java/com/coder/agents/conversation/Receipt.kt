package com.coder.agents.conversation

internal enum class ReceiptGroup { Command, Edit, Read, Search, Agent, Other }
internal enum class ReceiptState { Running, Killed, Unknown, Failed, Ok }
internal enum class ReceiptShape { Header, Line, Card }

internal data class ReceiptCall(val tool: MessageBlock.Tool, val result: ToolResult?, val running: Boolean)

internal data class ReceiptInput(
    val calls: List<ReceiptCall>,
    val live: Boolean,
    val thinking: MessageBlock.Text?,
    val signals: Map<String, String>,
)

internal fun TranscriptRow.receiptInput(tools: Transcript.Tools, signals: Map<String, String>): ReceiptInput {
    val calls = blocks.filterIsInstance<MessageBlock.Tool>().distinctBy { it.id }.map {
        ReceiptCall(it, tools.result(it), working && tools.running(it))
    }
    val thought = (blocks.lastOrNull() as? MessageBlock.Text)?.takeIf { working && endsLive && it.reasoning && it.live }
    return ReceiptInput(calls, working, thought, signals)
}

internal data class Receipt(val shape: ReceiptShape, val lines: List<ReceiptLine>,
    val tally: Map<ReceiptGroup, Int> = emptyMap(), val failures: Int = 0)

internal data class ReceiptLine(
    val call: ReceiptCall? = null,
    val shell: ShellCommand? = null,
    val thinking: ThinkingTitle? = null,
    val state: ReceiptState,
    val paths: List<String> = emptyList(),
    val added: Int = 0,
    val removed: Int = 0,
    val agents: Int = 0,
    val pages: Int = 0,
    val actions: Int = 0,
    val exitCode: Int? = null,
    val signal: String? = null,
    val policy: Boolean = false,
    val durationMs: Long? = null,
    val startedAt: Long? = null,
) {
    val failed get() = state == ReceiptState.Failed
    val running get() = state == ReceiptState.Running
}

private val lookups = setOf("read_skill", "read_skill_file", "read_template", "list_templates", "list_agents",
    "list_subagent_models", "find_tools", "process_list")
private val whitespace = Regex("\\s+")

internal fun MessageBlock.Tool.receiptGroup() = when (name) {
    "execute" -> ReceiptGroup.Command
    "edit_files", "write_file" -> ReceiptGroup.Edit
    "read_file", "read_skill", "read_skill_file", "read_template" -> ReceiptGroup.Read
    "web_search" -> if (providerExecuted) ReceiptGroup.Search else ReceiptGroup.Other
    else -> if (childAction(name) == ChildAction.Spawn || name == AcpAction.Spawn.tool) ReceiptGroup.Agent else ReceiptGroup.Other
}

private class Fact(val call: ReceiptCall, signals: Map<String, String>) {
    val name = call.tool.name
    val group = call.tool.receiptGroup()
    private val args = call.tool.args.fields()
    private val output = call.result?.value.fields()
    private val shell = if (name == "execute" || name == "process_output")
        shellCommand(args, output, signals, poll = name == "process_output") else null
    val background = shell?.backgrounded == true
    private val signal = shell?.signal ?: "kill".takeIf { output?.opt("canceled") == true }
    private val exit = shell?.exitCode?.takeIf { it > 0 }
    val state = when {
        call.running -> ReceiptState.Running
        signal != null -> ReceiptState.Killed
        call.result == null -> ReceiptState.Unknown
        call.result.failed || exit != null || shell != null && output.string("error").isNotBlank() ||
            (name == "wait_agent" || name == "acp_wait_agent") && output?.opt("timed_out") == true ||
            name == "advisor" && output.string("type") == "error" -> ReceiptState.Failed
        else -> ReceiptState.Ok
    }
    val paths = when (name) {
        "edit_files" -> args.objects("files").map { it.string("path").trim() }.filter { it.isNotEmpty() }
        "read_file", "write_file" -> listOfNotNull(args.string("path").trim().ifEmpty { null })
        else -> emptyList()
    }
    val retryKey = when (name) {
        "execute" -> call.tool.commandSummary.ifEmpty { args.string("command").trim().replace(whitespace, " ") }
        "read_file", "write_file", "edit_files" -> paths.sorted().joinToString("\n")
        else -> listOf("workspace_name", "workspace", "name", "chat_id", "url", "process_id", "session_id")
            .firstNotNullOfOrNull { args.string(it).ifBlank { null } }.orEmpty()
    }.let { name to it }
    private val start = call.tool.startedAt?.toEpochMilli()
    val duration = when {
        background || call.running -> null
        else -> shell?.durationMs?.takeIf { it >= 0 }?.toLong() ?: start?.let { call.result?.createdAt?.toEpochMilli()?.minus(it) }?.takeIf { it >= 0 }
    }

    // Older agents supply only search/replace snippets. A write is against an empty file even for overwrites.
    fun changes() = fileChanges(name, args, output, failed = false)

    fun line(): ReceiptLine {
        val changes = if (group == ReceiptGroup.Edit && state == ReceiptState.Ok) changes() else emptyList()
        return ReceiptLine(call, shell = shell, state = state, paths = paths, added = changes.sumOf { it.additions },
            removed = changes.sumOf { it.deletions }, pages = if (group == ReceiptGroup.Search) call.tool.pages.size else 0,
            exitCode = exit.takeIf { state == ReceiptState.Failed }, signal = signal.takeIf { state == ReceiptState.Killed },
            policy = call.tool.rewritten, durationMs = duration, startedAt = start.takeIf { call.running })
    }
}

internal fun ReceiptInput.summarize(): Receipt {
    if (live) {
        val running = calls.asSequence().filter { it.running }.take(2).map { Fact(it, signals).line() }.toList()
        val lines = if (running.isNotEmpty() || thinking == null) running else listOf(ReceiptLine(
            thinking = thinkingTitle(thinking.value, streaming = true), state = ReceiptState.Running,
            startedAt = thinking.startedAt?.toEpochMilli()))
        return Receipt(ReceiptShape.Card, lines)
    }
    if (calls.isEmpty()) return Receipt(ReceiptShape.Header, emptyList())
    val facts = calls.map { Fact(it, signals) }
    if (facts.size == 1) return Receipt(ReceiptShape.Line, listOf(facts.single().line()))
    return Receipt(ReceiptShape.Card, facts.asReversed().pickLines(), facts.groupingBy { it.group }.eachCount(),
        facts.count { it.state == ReceiptState.Failed })
}

// Newest first: a success quiets only earlier failures, and ties go to the newest command.
private fun List<Fact>.pickLines(): List<ReceiptLine> = buildList {
    val recovered = mutableSetOf<Pair<String, String>>()
    val remaining = mutableListOf<Fact>()
    for (fact in this@pickLines) {
        if (fact.state == ReceiptState.Ok) recovered.add(fact.retryKey)
        if (fact.state != ReceiptState.Failed) remaining.add(fact)
        else if (fact.retryKey !in recovered) {
            add(fact.line())
            if (size == 2) return@buildList
        }
    }
    val edits = remaining.filter { it.group == ReceiptGroup.Edit && it.state == ReceiptState.Ok }
    if (edits.isNotEmpty()) {
        val representative = edits.firstOrNull { it.name == "edit_files" } ?: edits.first()
        var added = 0
        var removed = 0
        for (edit in edits) for (file in edit.changes()) {
            added += file.additions
            removed += file.deletions
        }
        add(ReceiptLine(representative.call, state = ReceiptState.Ok, paths = edits.flatMap { it.paths }.distinct(),
            added = added, removed = removed, policy = edits.any { it.call.tool.rewritten }))
        if (size == 2) return@buildList
    }
    remaining.filter { it.group == ReceiptGroup.Command }
        .maxWithOrNull(compareBy<Fact> { !it.background }.thenBy { it.duration })?.let { add(it.line()) }
    if (size == 2) return@buildList
    remaining.firstOrNull { it.name.isWorkspaceTool() }?.let { add(it.line()) }
    if (size == 2) return@buildList
    val agents = remaining.filter { it.group == ReceiptGroup.Agent }
    if (agents.isNotEmpty()) {
        add(agents.first().line().copy(agents = agents.size, durationMs = null))
        if (size == 2) return@buildList
    }
    val searches = remaining.filter { it.group == ReceiptGroup.Search }
    if (searches.isNotEmpty()) {
        add(searches.first().line().copy(pages = searches.sumOf { it.call.tool.pages.size }, durationMs = null))
        if (size == 2) return@buildList
    }
    remaining.firstOrNull { it.group == ReceiptGroup.Other && !it.name.isWorkspaceTool() && it.name !in lookups }?.let {
        add(if (it.name != "computer") it.line() else it.line().copy(actions = remaining.count { f -> f.name == "computer" }, durationMs = null))
    }
    if (isNotEmpty()) return@buildList
    val reads = remaining.filter { it.name == "read_file" }
    if (reads.isNotEmpty()) add(reads.first().line().copy(paths = reads.flatMap { it.paths }.distinct(), durationMs = null))
    else remaining.firstOrNull { it.name in lookups }?.let { add(it.line()) }
}
