package com.coder.agents.conversation

internal enum class ReceiptGroup { Command, Edit, Read, Search, Agent, Other }
internal enum class ReceiptState { Running, Killed, Unknown, Failed, Ok }
internal enum class ReceiptShape { Header, Line, Card }

internal data class ReceiptCall(val tool: MessageBlock.Tool, val result: ToolResult?, val running: Boolean)

/** One of the newest steps of a block that is still working. */
internal sealed interface LiveStep {
    /** One call, or reads in a row, which share a line as in the open block. */
    data class Calls(val calls: List<ReceiptCall>) : LiveStep
    data class Thought(val text: MessageBlock.Text, val running: Boolean) : LiveStep
    /** The next step has not started streaming. */
    data object Waiting : LiveStep
}

/** [newest] is null for a finished block, which sums up all of its [calls]. */
internal data class ReceiptInput(
    val calls: List<ReceiptCall>,
    val newest: List<LiveStep>?,
    val signals: Map<String, String>,
    val activity: Activity? = null,
)

/** Which step started last: the newest call, or a later thought by its place after that call. */
internal data class Activity(val call: String?, val thoughts: Int)

private const val newestSteps = 3

internal fun TranscriptRow.receiptInput(tools: Transcript.Tools, signals: Map<String, String>): ReceiptInput {
    val calls = blocks.filterIsInstance<MessageBlock.Tool>().distinctBy { it.id }.map {
        ReceiptCall(it, tools.result(it), working && tools.running(it))
    }
    return if (working) ReceiptInput(emptyList(), newestSteps(calls), signals, activity(calls)) else ReceiptInput(calls, null, signals)
}

private fun TranscriptRow.activity(calls: List<ReceiptCall>): Activity {
    val call = calls.lastOrNull()?.tool?.id
    val later = blocks.drop(blocks.indexOfFirst { it is MessageBlock.Tool && it.id == call } + 1)
    return Activity(call, later.count { it is MessageBlock.Text && it.reasoning })
}

// WorkingBlockPeek.tsx in coder/coder#32550, and init(newest:) in ReceiptSummary.swift.
private fun TranscriptRow.newestSteps(calls: List<ReceiptCall>): List<LiveStep> {
    val byId = calls.associateByTo(mutableMapOf()) { it.tool.id }
    val steps = blocks.mapNotNull { block ->
        when {
            // A repeated call is one step, where it first ran.
            block is MessageBlock.Tool -> byId.remove(block.id)?.let { LiveStep.Calls(listOf(it)) }
            block is MessageBlock.Text && block.reasoning ->
                LiveStep.Thought(block, running = endsLive && block.live && block === blocks.last())
            else -> null
        }
    }
    val waits = calls.none { it.running } && (steps.lastOrNull() as? LiveStep.Thought)?.running != true
    val newest = ArrayDeque<LiveStep>()
    if (waits) newest.add(LiveStep.Waiting)
    for (step in steps.asReversed()) {
        val next = newest.firstOrNull()
        if (step is LiveStep.Calls && next is LiveStep.Calls && step.isRead && next.isRead) newest[0] = LiveStep.Calls(step.calls + next.calls)
        else if (newest.size == newestSteps) break
        else newest.addFirst(step)
    }
    return newest
}

private val LiveStep.Calls.isRead get() = calls.first().tool.name == "read_file"

internal data class Receipt(val shape: ReceiptShape, val lines: List<ReceiptLine>,
    val tally: Map<ReceiptGroup, Int> = emptyMap(), val failures: Int = 0, val activity: Activity? = null)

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

internal fun MessageBlock.Tool.receiptGroup(running: Boolean = false) = if (isShellCall(running)) ReceiptGroup.Command else when (name) {
    "edit_files", "write_file" -> ReceiptGroup.Edit
    "read_file", "read_skill", "read_skill_file", "read_template" -> ReceiptGroup.Read
    "web_search" -> if (providerExecuted) ReceiptGroup.Search else ReceiptGroup.Other
    else -> if (childAction(name) == ChildAction.Spawn || name == AcpAction.Spawn.tool) ReceiptGroup.Agent else ReceiptGroup.Other
}

private class Fact(val call: ReceiptCall, signals: Map<String, String>) {
    val name = call.tool.name
    val group = call.tool.receiptGroup(call.running)
    private val args = call.tool.args.fields()
    private val output = call.result?.value.fields()
    private val shell = call.tool.shell(call.result, call.running, signals)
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
    val retryKey = if (group == ReceiptGroup.Command) {
        name to call.tool.commandSummary.ifEmpty { args.string("command").trim().replace(whitespace, " ") }
    } else when (name) {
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

private fun LiveStep.line(signals: Map<String, String>, previous: List<ReceiptLine>): ReceiptLine = when (this) {
    LiveStep.Waiting -> ReceiptLine(thinking = ThinkingTitle(""), state = ReceiptState.Running)
    is LiveStep.Thought -> ReceiptLine(thinking = thinkingTitle(text.value, streaming = running),
        state = if (running) ReceiptState.Running else ReceiptState.Ok, startedAt = text.startedAt?.toEpochMilli().takeIf { running })
    is LiveStep.Calls -> {
        val call = calls.first()
        if (calls.size > 1) {
            val reads = calls.map { Fact(it, signals) }
            // The open block's order: any read that runs or failed marks the row.
            val state = listOf(ReceiptState.Running, ReceiptState.Failed).firstOrNull { state -> reads.any { it.state == state } }
            ReceiptLine(call, state = state ?: ReceiptState.Ok, paths = reads.flatMap { it.paths }.distinct(),
                policy = calls.any { it.tool.rewritten })
        } else {
            // A thought streams many times beside a finished edit, whose diff is slow to count.
            previous.firstOrNull { it.call == call && it.shell == null } ?: Fact(call, signals).line()
        }
    }
}

/** [previous] is this block's last summary. */
internal fun ReceiptInput.summarize(previous: Receipt? = null): Receipt {
    if (newest != null) {
        val known = previous?.takeIf { it.shape == ReceiptShape.Card && it.tally.isEmpty() }?.lines.orEmpty()
        return Receipt(ReceiptShape.Card, newest.map { it.line(signals, known) }, activity = activity)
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
