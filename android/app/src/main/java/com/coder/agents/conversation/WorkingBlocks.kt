package com.coder.agents.conversation

internal val MessageBlock.isFile get() = this is MessageBlock.Reference && type == "file"
private val MessageBlock.narrated get() = this is MessageBlock.Text && narration
private val MessageBlock.work get() = this is MessageBlock.Tool || this == MessageBlock.Citations || isFile ||
    this is MessageBlock.Text && reasoning

// Needs the user or marks a place in the history, so it stays in view. The work beside it still folds.
private fun MessageBlock.staysOut() = when (this) {
    is MessageBlock.Tool -> contextBoundary || name == "ask_user_question" || name == "propose_plan" || name == requestWorkspaceTool ||
        name == "open_preview"
    is MessageBlock.Reference -> type == "hook-notice"
    else -> false
}

private class FoldPart(val row: TranscriptRow, val block: MessageBlock, val stays: Boolean) {
    var key = row.key
    var last = false
    var draft: WorkGroup? = null
}

private class WorkGroup(val key: String, val partial: Boolean) {
    var summary = WorkSummary.Empty
    val steps = mutableSetOf<String>()
    var disclosure: TranscriptRow? = null

    fun include(time: WorkSummary) { summary += time }
}

private class PartTiming(
    private val time: WorkSummary,
    private val at: FoldPart?,
    private val next: FoldPart?,
    private val previous: WorkGroup?,
    private val providerSteps: Collection<String> = emptyList(),
) {
    fun attribute() {
        val group = at?.draft ?: next?.draft ?: previous ?: return
        group.include(time)
        group.steps.addAll(providerSteps)
    }
}

private fun List<FoldPart>.visibleBlocks() = mapNotNull { if (it.block.isFile) null else it.block }

private fun List<FoldPart>.inDisplayOrder(): List<FoldPart> {
    val parts = if (none { it.block == MessageBlock.Citations }) this else toMutableList().apply {
        for (i in 1..lastIndex) {
            val text = this[i - 1].block as? MessageBlock.Text ?: continue
            if (this[i].block == MessageBlock.Citations && !text.reasoning && !text.beforeTool) {
                java.util.Collections.swap(this, i - 1, i)
            }
        }
    }
    var work = 0
    var output = 0
    var outside = 0
    var previous: FoldPart? = null
    for (part in parts) {
        val before = previous
        if (before != null && before.stays == part.stays && before.block.work == part.block.work &&
            before.block.narrated == part.block.narrated) {
            part.key = before.key
        } else if (part.stays) {
            part.key = "${part.row.key}:outside:${outside++}"
        } else {
            val ordinal = if (part.block.work) work++ else output++
            if (ordinal > 0) part.key = "${part.row.key}:$ordinal"
        }
        previous = part
    }
    previous?.last = true
    return parts
}

internal class WorkingBlocks(
    private val ended: Boolean,
    private var partial: Boolean,
    private val results: Map<String, ToolResult>,
    private val kept: Set<String>,
    private var anchor: String,
    private val streamAfter: Long?,
) {
    private val rows = mutableListOf<TranscriptRow>()
    private val parts = mutableListOf<FoldPart>()
    private var ordinal = 0
    private var open: WorkGroup? = null
    private var pending = 0
    private var detached = WorkSummary.Empty
    private val detachedSteps = mutableListOf<String>()
    private val clocks = mutableListOf<PartTiming>()

    /** A [boundary] shows the whole row outside the work. [waits] tells which of its calls wait for the user. */
    fun add(row: TranscriptRow, times: Map<Int, WorkSummary>, boundary: Boolean, waits: (MessageBlock.Tool) -> Boolean) {
        if (!boundary && row.blocks.isEmpty() && !row.live && row.pills == null) {
            val hidden = times[-1] ?: return
            if (hidden.hiddenSteps > 0) {
                detached += hidden
                if (row.role == "assistant") detachedSteps.add(row.key)
            } else open?.include(hidden)
            return
        }
        if (boundary || row.role != "assistant" || row.blocks.isEmpty() && row.pills != null) {
            flush()
            if (row.role != "assistant") {
                anchor = row.key
                ordinal = 0
            }
            emit(if (row.role == "assistant") row.copy(blocks = row.blocks.filterNot { it.isFile }) else row)
            return
        }
        val before = open
        val parsed = row.blocks.map { FoldPart(row, it, it.staysOut() || it is MessageBlock.Tool && waits(it)) }
        val pieces = parsed.inDisplayOrder()
        for (part in pieces) assign(part)
        if (detached != WorkSummary.Empty) {
            clocks.add(PartTiming(detached, pieces.firstOrNull(), null, before, detachedSteps.toList()))
            detachedSteps.clear()
            detached = WorkSummary.Empty
        }
        if (row.live) {
            times[-1]?.let { includeStream(it, pieces, parsed, before) }
        } else {
            for ((index, time) in times) {
                clocks.add(PartTiming(time, parsed.getOrNull(index), parsed.getOrNull(index + 1), before.takeIf { index == -1 },
                    if (time.hiddenSteps > 0) listOf(row.key) else emptyList()))
            }
        }
    }

    private fun assign(part: FoldPart) {
        parts.add(part)
        if (part.stays || !part.block.work && (!ended || !part.block.narrated)) {
            if (part.stays || !ended) {
                open = null
                pending = parts.size
                partial = false
            }
            return
        }
        val draft = open ?: WorkGroup(if (ordinal == 0) "work:$anchor" else "work:$anchor:$ordinal", partial)
            .also { open = it; ordinal++ }
        while (pending < parts.size) parts[pending++].draft = draft
        val tool = part.block as? MessageBlock.Tool ?: return
        draft.summary = draft.summary.include(tool.startedAt).include(results[tool.id]?.createdAt)
    }

    private fun includeStream(time: WorkSummary, pieces: List<FoldPart>, parsed: List<FoldPart>, before: WorkGroup?) {
        val lead = parsed.indexOfLast { it.block is MessageBlock.Text && it.block.beforeTool }
        val first = pieces.firstOrNull { it.block.work && !it.stays }?.draft ?: before.takeIf { lead == -1 }
        if (time.start != null) first?.include(time.copy(hiddenSteps = 0))
        if (time.hiddenSteps > 0) {
            val cited = pieces.firstOrNull { it.block == MessageBlock.Citations }?.draft
            val search = cited ?: parsed.getOrNull(lead)?.draft ?: parsed.getOrNull(lead + 1)?.draft ?: before.takeIf { lead == -1 }
            search?.include(WorkSummary(hiddenSteps = 1))
            search?.steps?.add("live")
        }
    }

    private fun disclosure(draft: WorkGroup, members: List<FoldPart>, liveTail: Boolean): TranscriptRow? {
        val last = members.last()
        val work = members.filter { it.block.work }
        val through = work.lastOrNull { !it.row.live }?.key ?: if (last.row.live) draft.key else last.row.key
        val liveOnly = last.row.live && work.all { it.row.live }
        val liveKey = if (streamAfter != null && !ended && liveOnly) {
            "stream:$streamAfter:${work.firstOrNull()?.key ?: last.key}"
        } else null
        // Parallel calls are separate activities but only one model step per assistant message.
        for (part in members) if (!part.block.isFile) draft.steps.add(part.row.key)
        val aliases = buildSet {
            if (!draft.partial || liveKey == null && liveOnly) add(draft.key)
            if (liveKey != null) add(liveKey)
            for (part in work) if (!part.row.live) add("piece:${part.key}")
            if (ended) add("turn:$through")
        }.toList()
        val row = TranscriptRow(liveKey ?: draft.key, "assistant", members.map { it.block },
            live = last.row.live, endsLive = last.row.live && last.last,
            pills = members.firstNotNullOfOrNull { if (it.last) it.row.pills else null },
            work = draft.summary, partial = draft.partial, modelSteps = draft.steps.size, working = liveTail,
            expansionKeys = aliases)
        return row.takeIf { it.stepCount > 0 || liveTail || row.key in kept || draft.key in kept || members.any { part -> part.block.narrated } }
    }

    private fun emit(row: TranscriptRow) {
        if (row.pills != null || row.blocks.any { it != MessageBlock.Citations }) rows.add(row)
    }

    private fun flush(liveTail: Boolean = false) {
        clocks.forEach { it.attribute() }
        clocks.clear()
        open?.steps?.addAll(detachedSteps)
        detachedSteps.clear()
        open?.include(detached)
        detached = WorkSummary.Empty
        var start = 0
        while (start < parts.size) {
            val draft = parts[start].draft
            var end = start + 1
            while (end < parts.size && parts[end].draft === draft) end++
            if (draft != null) draft.disclosure = disclosure(draft, parts.subList(start, end), liveTail && draft === open)
            start = end
        }
        start = 0
        while (start < parts.size) {
            val first = parts[start]
            val folded = first.draft?.disclosure
            var end = start + 1
            while (end < parts.size && parts[end].draft?.disclosure === folded && (folded != null || parts[end].row === first.row)) end++
            if (folded != null) rows.add(folded) else {
                val last = parts[end - 1].last
                val blocks = parts.subList(start, end).visibleBlocks()
                emit(first.row.copy(key = first.key, blocks = blocks, endsLive = first.row.live && last,
                    copyText = first.row.copyText.takeIf { last }, pills = first.row.pills.takeIf { last }))
            }
            start = end
        }
        parts.clear()
        pending = 0
        open = null
        partial = false
    }

    fun finish(liveTail: Boolean): List<TranscriptRow> {
        flush(liveTail)
        return rows
    }
}
