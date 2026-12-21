package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import com.coder.agents.R
import com.coder.agents.chats.webLink
import com.coder.agents.conversation.PortForwardHost
import com.coder.agents.conversation.bareLinks
import com.coder.agents.conversation.markdownCode
import com.coder.agents.conversation.parseChatMarkdown
import com.coder.agents.conversation.takeTaskMarker
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import org.commonmark.ext.footnotes.FootnoteDefinition
import org.commonmark.ext.footnotes.FootnoteReference
import org.commonmark.ext.gfm.strikethrough.Strikethrough
import org.commonmark.ext.gfm.tables.TableBody
import org.commonmark.ext.gfm.tables.TableCell
import org.commonmark.ext.gfm.tables.TableHead
import org.commonmark.ext.gfm.tables.TableRow
import org.commonmark.node.*

internal val LocalPortForwardHost = compositionLocalOf<PortForwardHost?> { null }

private const val checkedTask = "[x]"
private const val uncheckedTask = "[ ]"

private val taskContent = listOf(checkedTask, uncheckedTask).associateWith { marker ->
    InlineTextContent(Placeholder(1.35.em, 1.35.em, PlaceholderVerticalAlign.TextCenter)) {
        val colors = CoderTheme.colors
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Checkbox(checked = marker == checkedTask, onCheckedChange = null,
                colors = CheckboxDefaults.colors(checkedColor = colors.contentLink, uncheckedColor = colors.borderControl))
        }
    }
}

@Composable
internal fun MessageMarkdown(
    text: String,
    modifier: Modifier = Modifier,
    secondary: Boolean = false,
    streaming: Boolean = false,
    smooth: Boolean = true,
    style: TextStyle = if (secondary) CoderTheme.type.bodySmall.copy(textDirection = TextDirection.Content) else CoderTheme.type.prose,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val host = LocalPortForwardHost.current
    val engine = if (streaming) LocalMarkdownEngine.current else null
    val rendered by key(host) {
        val initial = if (streaming) emptyList() else listOf(MarkdownSection(AnnotatedString(text)))
        val code = SpanStyle(fontFamily = type.mono.fontFamily, background = colors.surfaceSecondary, fontSize = 0.9.em)
        rememberRenderedText(text, streaming, initial, colors, engine, smooth = smooth) { source ->
            val display = engine?.repair(source) ?: source
            withContext(Dispatchers.Default) {
                formatMarkdown(display, code, colors.contentLink, host, streaming)
            }
        }
    }
    SelectionContainer {
        Column(modifier, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            for (part in rendered) {
                if (part.image != null) {
                    MarkdownImage(part.image, part.text.text)
                } else if (part.language == null) {
                    Text(part.text, style = style, inlineContent = taskContent,
                        color = if (secondary) colors.contentSecondary else colors.contentPrimary)
                } else if (part.language == "mermaid") {
                    DiagramPreview(part.text.text, part.incomplete) { CodeBlock(part.text, part.language) }
                } else CodeBlock(part.text, part.language, part.incomplete)
            }
        }
    }
}

@Composable
private fun CodeBlock(content: AnnotatedString, language: String, incomplete: Boolean = false) {
    val colors = CoderTheme.colors
    val shape = RoundedCornerShape(8.dp)
    Row(Modifier.fillMaxWidth().background(colors.surfacePrimary, shape).border(1.dp, colors.borderDefault, shape)) {
        CodeViewport(content, Modifier.weight(1f), language = language, incomplete = incomplete)
        CopyButton(content.text, stringResource(R.string.markdown_copy_code))
    }
}

internal data class MarkdownSection(val text: AnnotatedString, val language: String? = null,
    val image: String? = null, val incomplete: Boolean = false)

private data class ImageSpan(val start: Int, val end: Int, val url: String)

// Bound both the number of decoded previews and the cost of splitting styled prose.
private const val maxImages = 16
// A rendered diagram can hold up to six MiB of pixels until its message leaves composition.
private const val maxDiagrams = 4

internal fun formatMarkdown(text: String, code: SpanStyle, link: Color, host: PortForwardHost? = null,
    streaming: Boolean = false): List<MarkdownSection> = buildList {
    var prose = AnnotatedString.Builder()
    val images = mutableListOf<ImageSpan>()
    var remaining = maxImages
    var diagrams = 0
    var inAlt = false
    fun flush() {
        if (prose.length == 0 && images.isEmpty()) return
        val value = prose.toAnnotatedString()
        if (images.isEmpty()) add(MarkdownSection(value)) else {
            var start = 0
            fun fragment(end: Int) {
                while (start < end && value[start] == '\n') start++
                var stop = end
                while (stop > start && value[stop - 1] == '\n') stop--
                if (start < stop) add(MarkdownSection(value.subSequence(start, stop)))
            }
            for (image in images) {
                fragment(image.start)
                val alt = value.text.substring(image.start, image.end)
                add(MarkdownSection(AnnotatedString(alt), image = image.url))
                start = image.end
            }
            fragment(value.length)
            images.clear()
        }
        prose = AnnotatedString.Builder()
    }
    fun AnnotatedString.Builder.web(url: HttpUrl?, content: () -> Unit) {
        val destination = if (host == null || url == null) url else host.rewrite(url)
        if (destination == null) content()
        else withLink(LinkAnnotation.Url(destination.toString(), TextLinkStyles(SpanStyle(color = link)))) { content() }
    }
    fun AnnotatedString.Builder.proseLinks(value: String) {
        var start = 0
        for (match in bareLinks(value)) {
            append(value, start, match.start)
            web(match.url) { append(value, match.start, match.end) }
            start = match.end
        }
        append(value, start, value.length)
    }
    fun render(node: Node, depth: Int, indent: Int, autoLink: Boolean = true) {
        fun children() {
            if (depth >= 64) return
            var child = node.firstChild
            var number = (node as? OrderedList)?.markerStartNumber ?: 1
            while (child != null) {
                val block = child.markdownCode()
                if (block != null) {
                    flush()
                    val open = streaming && child is FencedCodeBlock && child.closingFenceLength == null
                    val diagram = block.language == "mermaid"
                    if (diagram) diagrams++
                    val language = if (diagram && diagrams > maxDiagrams) "text" else block.language
                    add(MarkdownSection(AnnotatedString(block.content), language, incomplete = open))
                    child = child.next
                    continue
                }
                if (child.previous != null) when (child) {
                    // Empty cells and rows still count, even at the start of a prose section.
                    is TableCell -> prose.append(" │ ")
                    is TableRow, is TableBody -> prose.append('\n')
                    is Block -> if (prose.length > 0) {
                        val compact = node is ListBlock || (node is ListItem && child is ListBlock)
                        prose.append(if (compact) "\n" else "\n\n")
                    }
                }
                if (child is ListItem) {
                    repeat(indent) { prose.append('\u2003') }
                    val prefix = if (node is OrderedList) "${number++}. " else "• "
                    val task = child.takeTaskMarker(text)
                    if (task == null) prose.append(prefix) else {
                        val marker = if (task) checkedTask else uncheckedTask
                        prose.appendInlineContent(marker, marker)
                        prose.append(' ')
                    }
                }
                render(child, depth + 1, if (child is ListItem) indent + 1 else indent,
                    autoLink && node !is Link && node !is Image)
                child = child.next
            }
        }
        with(prose) {
            when (node) {
                is org.commonmark.node.Text -> if (autoLink) proseLinks(node.literal) else append(node.literal)
                is SoftLineBreak, is HardLineBreak -> append('\n')
                is Code -> withStyle(code) { append(node.literal) }
                is FencedCodeBlock -> withStyle(code) { append(node.literal.trimEnd('\n')) }
                is IndentedCodeBlock -> withStyle(code) { append(node.literal.trimEnd('\n')) }
                is HtmlInline -> append(node.literal)
                is HtmlBlock -> append(node.literal)
                is FootnoteReference -> append("[^${node.label}]")
                is FootnoteDefinition -> { append("[^${node.label}]: "); children() }
                is Strikethrough -> withStyle(SpanStyle(textDecoration = TextDecoration.LineThrough)) { children() }
                is StrongEmphasis, is TableHead -> withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { children() }
                is Emphasis -> withStyle(SpanStyle(fontStyle = FontStyle.Italic)) { children() }
                is Heading -> withStyle(SpanStyle(fontWeight = FontWeight.SemiBold, fontSize = 1.15.em)) { children() }
                is BlockQuote -> { append("│ "); children() }
                is Image -> if (inAlt || remaining == 0 || node.destination.isEmpty()) children() else {
                    val start = length
                    inAlt = true
                    children()
                    inAlt = false
                    images.add(ImageSpan(start, length, node.destination))
                    remaining--
                }
                is Link -> web(node.destination.webLink()) { children() }
                else -> children()
            }
        }
    }
    render(parseChatMarkdown(text), 0, 0)
    flush()
}
