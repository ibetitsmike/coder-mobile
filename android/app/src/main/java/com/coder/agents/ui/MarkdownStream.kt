package com.coder.agents.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.SpanStyle
import com.coder.agents.conversation.PortForwardHost
import com.coder.agents.conversation.parseChatMarkdown
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import org.commonmark.node.Document

/**
 * Formats a message that is still arriving. A finished top-level block is parsed once, and each
 * render parses only the end of the text that can still change, like MarkdownStreamParser on iOS.
 * The result is the full parse of the text.
 */
internal class MarkdownStream(private val code: SpanStyle, private val link: Color, private val host: PortForwardHost?,
    private val preserveBreaks: Boolean, private val ask: (HttpUrl) -> Unit = {}, private val known: Set<String> = emptySet()) {
    // Immutable, because a cancelled render can still run while the next one starts.
    private class State(val source: String = "", val finishedLength: Int = 0, val finished: List<MarkdownBlock> = emptyList(),
        val limits: MarkdownLimits = MarkdownLimits())

    @Volatile private var state = State()
    val finishedLength get() = state.finishedLength

    suspend fun render(source: String, repair: suspend (text: String, finished: Boolean) -> String = { text, _ -> text }): List<MarkdownBlock> {
        val current = withContext(Dispatchers.Default) { advance(source, repair) }
        state = current
        val tail = repair(source.substring(current.finishedLength), false)
        return withContext(Dispatchers.Default) {
            current.finished + formatMarkdown(tail, code, link, host, streaming = true, preserveBreaks, current.limits, ask, known)
        }
    }

    private suspend fun advance(source: String, repair: suspend (String, Boolean) -> String): State {
        // A link or footnote definition changes earlier blocks, and each one holds "]:".
        if ("]:" in source || '\r' in source) return State(source)
        val last = state.takeIf { source.startsWith(it.source) } ?: State()
        // Only a new line can finish a block, and none finishes once the rest shows as written.
        if (last.limits.pieces < 0 || source.indexOf('\n', last.source.length) < 0) return State(source, last.finishedLength, last.finished, last.limits)
        val tail = source.substring(last.finishedLength)
        val nodes = (parseChatMarkdown(tail) as? Document)?.children()?.toList().orEmpty()
        val starts = nodes.map { it.sourceSpans.firstOrNull()?.inputIndex ?: return State(source) }
        // The last line can open the block before it again: "#" is a heading after a paragraph,
        // and "#x" continues the paragraph. So that block and all after it still change.
        val lastLine = tail.lastIndexOf('\n') + 1
        val open = starts.indexOfLast { it < lastLine }
        if (open <= 0) return State(source, last.finishedLength, last.finished, last.limits)
        val length = tail.lastIndexOf('\n', starts[open] - 1) + 1
        val formatter = MarkdownFormatter(repair(tail.substring(0, length), true), code, link, host, streaming = true, preserveBreaks, last.limits, ask, known)
        val finished = formatter.format()
        return State(source, last.finishedLength + length, last.finished + finished, formatter.limits)
    }
}
