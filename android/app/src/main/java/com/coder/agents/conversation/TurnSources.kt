package com.coder.agents.conversation

import com.coder.agents.wire.webLink
import java.time.Instant

internal data class SourceLink(val url: String, val title: String) {
    val href = url.webLink()
    val label = when {
        title.isNotBlank() -> title
        href == null -> url
        href.encodedPath == "/" -> href.host
        else -> href.host + href.encodedPath
    }
}

/** [finished] is set only on the newest finished turn, which always shows its time (DECISIONS P70). */
internal data class TurnPills(val sources: List<SourceLink>, val attachments: List<ChatAttachment>, val finished: Instant? = null)

/** [pills] by the message that shows them, and when each turn ended by the user message that started it. */
internal class TurnEnds(val pills: Map<Long, TurnPills>, val finished: Map<Long, Instant>)

internal fun List<ChatMessage>.turnEnds(active: Boolean, compacting: Boolean): TurnEnds {
    val byMessage = mutableMapOf<Long, TurnPills>()
    val finished = mutableMapOf<Long, Instant>()
    var newest: ChatMessage? = null
    var prompt: ChatMessage? = null
    val sources = linkedMapOf<String, SourceLink>()
    val attachments = mutableListOf<ChatAttachment>()
    var fileOnly: ChatMessage? = null
    var host: ChatMessage? = null
    var boundary = false
    fun finish(stillActive: Boolean) {
        val row = host ?: fileOnly ?: return
        if (stillActive) {
            if (!boundary && !compacting) return
            val last = row.content.blocks.lastOrNull { it is MessageBlock.Text || it is MessageBlock.Tool }
            if (last !is MessageBlock.Text || last.reasoning || last.narration || last.beforeTool) return
        }
        if (sources.isNotEmpty() || attachments.isNotEmpty()) byMessage[row.id] = TurnPills(sources.values.toList(), attachments.asReversed().toList())
        newest = row
        prompt?.let { start -> row.createdAt?.let { finished[start.id] = it } }
    }
    for (message in this) {
        if (message.startsTurn) {
            finish(false)
            prompt = message
            sources.clear()
            attachments.clear()
            fileOnly = null
            host = null
            boundary = false
            continue
        }
        if (message.role != "assistant") continue
        val blocks = message.content.blocks
        if (blocks.isEmpty() && message.content.sources.isEmpty()) continue
        blocks.mapNotNullTo(attachments) { (it as? MessageBlock.Reference)?.attachment }
        for (source in message.content.sources) {
            val previous = sources[source.url]
            if (previous == null || previous.title.isBlank() || previous.title == source.url) sources[source.url] = source
        }
        if (blocks.any { it is MessageBlock.Tool && it.contextBoundary }) {
            boundary = true
            continue
        }
        if (blocks.isNotEmpty() && blocks.all { it.isFile }) {
            fileOnly = message
            continue
        }
        host = message
        boundary = false
    }
    finish(active)
    newest?.let { row ->
        if (row.createdAt != null) byMessage[row.id] = (byMessage[row.id] ?: TurnPills(emptyList(), emptyList())).copy(finished = row.createdAt)
    }
    return TurnEnds(byMessage, finished)
}

internal val MessageBlock.Tool.contextBoundary get() = name == "chat_summarized" || name == "chat_cleared"
