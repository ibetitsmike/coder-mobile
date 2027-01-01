package com.coder.agents.conversation

import androidx.compose.runtime.Immutable

// One item of the transcript list. An expanded work summary spreads over several items,
// so a turn with hundreds of steps composes only the ones on screen.
@Immutable
internal sealed interface ThreadItem {
    val key: String
    // The next item continues the same card.
    val joined: Boolean

    data class Row(val row: TranscriptRow, val expanded: Boolean, override val joined: Boolean) : ThreadItem {
        override val key get() = row.key
    }

    data class Step(override val key: String, val blocks: List<MessageBlock>, override val joined: Boolean,
        val endsLive: Boolean, val working: Boolean, val pills: TurnPills?) : ThreadItem {
        val isTool get() = blocks.last() is MessageBlock.Tool
    }
}

internal fun List<TranscriptRow>.threadItems(expanded: (TranscriptRow) -> Boolean): List<ThreadItem> = buildList {
    for (row in this@threadItems) {
        val open = row.steps && expanded(row)
        val steps = if (open) row.threadSteps() else emptyList()
        add(ThreadItem.Row(row, open, joined = steps.isNotEmpty()))
        addAll(steps)
    }
}

private fun TranscriptRow.threadSteps(): List<ThreadItem.Step> {
    val groups = blocks.groupedReads()
    val end = groups.indexOfLast { it.last() != MessageBlock.Citations }
    val seen = mutableSetOf<String>()
    var tool = ""
    var texts = 0
    return groups.mapIndexedNotNull { index, group ->
        val block = group.last()
        if (block == MessageBlock.Citations) return@mapIndexedNotNull null
        // Text has no ID. Count it from the tool before it, so an older page does not shift every key.
        val name = if (block is MessageBlock.Tool) {
            tool = block.id
            texts = 0
            "tool:$tool"
        } else "text:$tool:${texts++}"
        // The list fails on a repeated key, and a history can repeat a call ID.
        var unique = name
        var copy = 1
        while (!seen.add(unique)) unique = "$name#${copy++}"
        ThreadItem.Step("$key/$unique", group, joined = index != end, endsLive = endsLive && index == groups.lastIndex,
            working = working, pills = pills.takeIf { index == end })
    }
}

/** The key of the row that has the files of a stored message. The files of an answer are at the end of its turn. */
internal fun List<TranscriptRow>.rowWithFiles(message: Long, history: List<ChatMessage>): String? {
    find { it.role == "user" && it.messageId == message }?.let { return it.key }
    val prompt = history.lastOrNull { it.startsTurn && it.id < message }?.id
    // The prompt can be on an older page. A message that is not stored yet has no ID either.
    val start = if (prompt == null) 0 else indexOfFirst { it.messageId == prompt } + 1
    val turn = drop(start).takeWhile { it.role != "user" }
    return (turn.findLast { it.attachments.isNotEmpty() } ?: turn.find { it.messageId == message } ?: turn.lastOrNull())?.key
}

/** The item that shows the files of [row]. Expanded, they are at its last step and not at its heading. */
internal fun List<ThreadItem>.itemWithFiles(row: String): String =
    find { it is ThreadItem.Step && it.key.startsWith("$row/") && it.pills?.attachments.orEmpty().isNotEmpty() }?.key ?: row

// The user messages before and after a user message, by row key.
internal data class MessageNeighbors(val previous: String?, val next: String?)

internal fun List<TranscriptRow>.messageNeighbors(): Map<String, MessageNeighbors> {
    val keys = filter { it.role == "user" }.map { it.key }
    return keys.withIndex().associate { (index, key) -> key to MessageNeighbors(keys.getOrNull(index - 1), keys.getOrNull(index + 1)) }
}
