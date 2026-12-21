package com.coder.agents.conversation

import com.coder.agents.chats.webLink

internal data class SourceLink(val url: String, val title: String) {
    val href = url.webLink()
    val label = when {
        title.isNotBlank() -> title
        href == null -> url
        href.encodedPath == "/" -> href.host
        else -> href.host + href.encodedPath
    }
}

internal data class TurnPills(val sources: List<SourceLink>, val attachments: List<ChatAttachment>)

internal fun List<ChatMessage>.turnPills(active: Boolean, compacting: Boolean, collapse: Boolean): Map<Long, TurnPills> {
    if (none { it.content.sources.isNotEmpty() || it.content.blocks.any { block -> block is MessageBlock.Reference && block.attachment != null } }) return emptyMap()
    val byMessage = mutableMapOf<Long, TurnPills>()
    val sources = linkedMapOf<String, SourceLink>()
    val attachments = mutableListOf<ChatAttachment>()
    var fileOnly: ChatMessage? = null
    var host: ChatMessage? = null
    var boundary = false
    fun finish(stillActive: Boolean) {
        val row = host ?: fileOnly ?: return
        if (sources.isEmpty() && attachments.isEmpty()) return
        if (stillActive) {
            if (!boundary && !compacting) return
            val last = row.content.blocks.lastOrNull { it is MessageBlock.Text || it is MessageBlock.Tool }
            if (last !is MessageBlock.Text || last.reasoning || last.narration || last.beforeTool) return
        }
        byMessage[row.id] = TurnPills(sources.values.toList(), attachments.toList())
    }
    for (message in this) {
        if (message.startsTurn) {
            finish(false)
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
        if (collapse && blocks.isNotEmpty() && blocks.all { it.isFile }) {
            fileOnly = message
            continue
        }
        host = message
        boundary = false
    }
    finish(active)
    return byMessage
}

internal val MessageBlock.Tool.contextBoundary get() = name == "chat_summarized" || name == "chat_cleared"
