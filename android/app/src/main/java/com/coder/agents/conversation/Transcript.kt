package com.coder.agents.conversation

import androidx.compose.runtime.Immutable
import com.coder.agents.chats.ChatStatus
import java.time.Instant

// A row is composed again only when it is unequal to the last one. So it gets no draft and
// no queue, which change with every key press, and live content only if it asks for it.
internal fun ConversationView.forRows(live: Boolean): ConversationView = ConversationView(
    history = history?.copy(queue = emptyList(), version = 0, live = if (live) history.live else MessageContent()),
    record = record, workspace = workspace, preferences = preferences, notice = notice,
    // Editing a message waits for uploads and needs a model.
    composer = Composer(draft = ComposerDraft(model = composer.draft.model, files = composer.draft.files.filter { it.uploading }),
        catalog = composer.catalog, mcp = composer.mcp, connected = composer.connected, pending = composer.pending, editing = composer.editing),
    spawnModels = spawnModels, plans = plans, workspaceFailed = workspaceFailed, region = region,
)

@Immutable
internal data class TranscriptRow(
    val key: String,
    val role: String,
    val blocks: List<MessageBlock>,
    val live: Boolean = false,
    val endsLive: Boolean = live,
    val pills: TurnPills? = null,
    val copyText: String? = null,
    val editableId: Long? = null,
    // Unlike the display key, this never identifies a live, pending or merged row.
    val messageId: Long? = null,
    val work: WorkSummary = WorkSummary.Empty,
    val partial: Boolean = false,
    val modelSteps: Int = 0,
    val working: Boolean = false,
    val expansionKeys: List<String> = emptyList(),
    // When the turn that this user message started ended.
    val finished: Instant? = null,
) {
    val steps get() = expansionKeys.isNotEmpty()
    // Fold eligibility counts activities, not the model steps shown in the receipt header.
    val stepCount: Int get() {
        val tools = blocks.filterIsInstance<MessageBlock.Tool>()
        val citations = if (work.hiddenSteps > 0 || tools.any { it.providerExecuted }) 0
            else blocks.count { it == MessageBlock.Citations }
        return tools.distinctBy { it.id }.size + work.hiddenSteps + citations
    }
    val sources get() = pills?.sources.orEmpty()
    val attachments get() = pills?.attachments.orEmpty()
}

private val ChatMessage.durableId get() = id.takeIf { it > 0 && !it.isPendingId() }

private fun ChatMessage.copyText(): String? {
    val text = content.markdown ?: return null
    val last = content.blocks.lastOrNull { it != MessageBlock.Citations }
    if (role != "user" && (last !is MessageBlock.Text || last.reasoning)) return null
    if (content.blocks.any { it is MessageBlock.Reference && (it.type == "file" || it.type == "workspace-file-reference") }) return null
    return text
}

// An agent session shows output that is still arriving in another row.
internal val List<MessageBlock>.readsLive get() = any { it is MessageBlock.Tool && AcpAction.from(it.name) != null }

private fun MessageBlock.isRead() = this is MessageBlock.Tool && name == "read_file"

internal fun List<MessageBlock>.groupedReads(): List<List<MessageBlock>> {
    val groups = mutableListOf<List<MessageBlock>>()
    var reads = mutableListOf<MessageBlock>()
    fun flush() {
        if (reads.isEmpty()) return
        groups.add(reads)
        reads = mutableListOf()
    }
    for (block in this) {
        if (block.isRead()) reads.add(block)
        else {
            flush()
            groups.add(listOf(block))
        }
    }
    flush()
    return groups
}

internal class Transcript(
    private val messages: List<ChatMessage>,
    private val status: ChatStatus? = null,
    private val compacting: Boolean = false,
    private val hasMore: Boolean = false,
    hasLive: Boolean = false,
    private val callout: Boolean = false,
    private val kept: Set<String> = emptySet(),
    private val streamAfter: Long? = null,
) {
    val questions = QuestionHistory(messages)
    val results = buildMap { messages.forEach { putAll(it.content.results) } }
    val acpSessions by lazy(LazyThreadSafetyMode.NONE) { AcpSessions(messages, results) }
    val signals by lazy(LazyThreadSafetyMode.NONE) { processSignals(messages, results) }
    private val open = status?.active == true
    private val active = open || hasLive
    private val durable by lazy(LazyThreadSafetyMode.NONE) { Tools(emptyMap()) }
    private val unresolvedChildren by lazy(LazyThreadSafetyMode.NONE) {
        buildSet {
            for (message in messages) for (block in message.content.blocks) {
                if (block is MessageBlock.Tool && block.id !in results && childAction(block.name) != null) add(block.id)
            }
        }
    }
    private val durableChildren by lazy(LazyThreadSafetyMode.NONE) { ChildTools(messages, results) }
    private fun resolvesChildren(live: Map<String, ToolResult>) = live.keys.any { it in unresolvedChildren }
    private val lastTurn = messages.indexOfLast { it.startsTurn } + 1
    private val earlier by lazy(LazyThreadSafetyMode.NONE) {
        fold(durable.shown.subList(0, lastTurn), ended = true, partial = hasMore, live = null, ends = durable.turns)
    }
    private val lastAssistant = messages.lastOrNull { it.role == "user" || it.role == "assistant" }
        ?.takeIf { it.role == "assistant" }
    private val pending = lastAssistant?.content?.blocks.orEmpty().filterIsInstance<MessageBlock.Tool>().map { it.id }.toSet()

    /** The stored message that has the call. A provider can use the ID of a call again. */
    fun messageId(tool: MessageBlock.Tool): Long? {
        val owners = messages.filter { row -> row.durableId != null && row.content.blocks.any { it is MessageBlock.Tool && it.id == tool.id } }
        return (owners.lastOrNull { row -> row.content.blocks.any { it is MessageBlock.Tool && it.id == tool.id && it.args == tool.args } }
            ?: owners.lastOrNull())?.id
    }

    fun shows(id: String) = id in results

    fun pending(id: String) = id in pending && id !in results

    fun hasPending(live: MessageContent) = pending.any { pending(it) && it !in live.results } ||
        live.results.any { (id, result) -> result.streaming && id !in results }

    inner class Tools(private val live: Map<String, ToolResult>) {
        val shown by lazy(LazyThreadSafetyMode.NONE) {
            messages.map { row ->
                val content = visible(row.content)
                if (content === row.content) row else row.copy(content = content)
            }
        }
        val turns by lazy(LazyThreadSafetyMode.NONE) { shown.turnEnds(active, compacting) }
        val children by lazy(LazyThreadSafetyMode.NONE) {
            if (resolvesChildren(live)) ChildTools(messages, results, live) else durableChildren
        }

        fun result(tool: MessageBlock.Tool) = results[tool.id] ?: live[tool.id]

        fun running(tool: MessageBlock.Tool) = result(tool)?.streaming ?: (tool.live ||
            (status == ChatStatus.Running || status == ChatStatus.RequiresAction) && pending(tool.id))

        private fun hidden(block: MessageBlock): Boolean {
            if (block !is MessageBlock.Tool) return false
            if (block.isShellCall(running(block))) return block.args.fields().string("command").isBlank()
            // Until its first argument arrives, a bash call can still be a command.
            if (block.name == "bash" && running(block) && block.args?.acceptsDelta != false) return block.args.fields().let { it == null || it.length() == 0 }
            return when (childAction(block.name)) {
                null, ChildAction.Spawn -> false
                else -> running(block) && block.args.fields().string("chat_id").isBlank() &&
                    result(block)?.value.fields().string("chat_id").isBlank()
            }
        }

        fun folded(content: MessageContent): MessageContent {
            if (content.blocks.none { it is MessageBlock.Tool && it.workspaceAlias != null }) return content
            return visible(content.copy(blocks = content.blocks.map {
                if (it is MessageBlock.Tool && it.workspaceAlias != null) it.copy(name = it.workspaceAlias) else it
            }))
        }

        fun visible(content: MessageContent): MessageContent {
            val first = content.blocks.indexOfFirst(::hidden)
            if (first < 0) return content
            val blocks = content.blocks.take(first).toMutableList()
            val times = content.workByBlock.filterKeys { it < first }.toMutableMap()
            for (index in first..content.blocks.lastIndex) {
                val block = content.blocks[index]
                if (index != first && !hidden(block)) blocks.add(block)
                val time = content.workByBlock[index] ?: continue
                times[blocks.lastIndex] = (times[blocks.lastIndex] ?: WorkSummary.Empty) + time
            }
            return content.copy(blocks = blocks, workByBlock = times)
        }
    }

    fun tools(results: Map<String, ToolResult>) = if (results.isEmpty()) durable else Tools(results)

    // The same instance for blocks that live results cannot change.
    fun toolsFor(blocks: List<MessageBlock>, current: Tools): Tools = if (blocks.any {
        it is MessageBlock.Tool && (it.id !in results || current.children !== durableChildren && childAction(it.name) != null)
    }) current else durable

    fun rows(live: MessageContent, tools: Tools = tools(live.results)): List<TranscriptRow> {
        val current = tools.visible(live)
        val history = if (resolvesChildren(live.results)) tools else durable
        val tail = fold(history.shown.subList(lastTurn, messages.size), !open, hasMore && lastTurn == 0, tools.folded(current), history.turns)
        return earlier + tail
    }

    private fun fold(turns: List<ChatMessage>, ended: Boolean, partial: Boolean, live: MessageContent?,
        ends: TurnEnds): List<TranscriptRow> {
        val anchor = if (live != null && lastTurn > 0) messages[lastTurn - 1].id.toString() else "start"
        val group = WorkingBlocks(ended, partial, results, kept, anchor, streamAfter)
        for (message in turns) {
            val content = durable.folded(message.content)
            val row = TranscriptRow(message.id.toString(), message.role, content.blocks, pills = ends.pills[message.id],
                copyText = message.copyText(), editableId = message.id.takeIf { message.draft != null },
                messageId = message.durableId, finished = ends.finished[message.id])
            group.add(row, content.workByBlock, boundary = message.startsTurn) {
                status == ChatStatus.RequiresAction && !ended && pending(it.id) && live?.results?.get(it.id)?.streaming != false
            }
        }
        if (live != null && (status == ChatStatus.Running || live.blocks.isNotEmpty() || live.workByBlock.isNotEmpty())) {
            val row = TranscriptRow("live", "assistant", live.blocks, live = true)
            group.add(row, live.workByBlock, callout || status == ChatStatus.Interrupting) {
                status == ChatStatus.RequiresAction && it.id !in results && live.results[it.id]?.streaming != false
            }
        }
        return group.finish(liveTail = live != null && status == ChatStatus.Running && !callout)
    }
}
