package com.coder.agents.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import com.coder.agents.conversation.PortForwardHost
import com.coder.agents.conversation.bareLinks
import com.coder.agents.conversation.markdownCode
import com.coder.agents.conversation.misleadingLabel
import com.coder.agents.conversation.parseChatMarkdown
import com.coder.agents.conversation.takeTaskMarker
import com.coder.agents.conversation.writtenNumbers
import com.coder.agents.wire.shownText
import com.coder.agents.wire.webLink
import okhttp3.HttpUrl
import org.commonmark.ext.footnotes.FootnoteDefinition
import org.commonmark.ext.footnotes.FootnoteReference
import org.commonmark.ext.gfm.strikethrough.Strikethrough
import org.commonmark.ext.gfm.tables.TableBlock
import org.commonmark.ext.gfm.tables.TableCell
import org.commonmark.ext.gfm.tables.TableRow
import org.commonmark.node.*

internal sealed interface MarkdownBlock {
    /** Prose, or code when it has a language, or the alt text of an image. */
    data class Section(val text: AnnotatedString, val language: String? = null, val image: String? = null,
        val incomplete: Boolean = false, val heading: Int = 0) : MarkdownBlock

    data class Item(val marker: String, val blocks: List<MarkdownBlock>, val checked: Boolean? = null)
    data class Items(val items: List<Item>) : MarkdownBlock
    data class Quote(val blocks: List<MarkdownBlock>) : MarkdownBlock

    /** The first row is the header, and every row has one cell per alignment. */
    data class Table(val alignments: List<TextAlign>, val rows: List<List<List<Section>>>) : MarkdownBlock
    data object Rule : MarkdownBlock
}

// Bound both the number of decoded previews and the cost of splitting styled prose.
private const val maxImages = 16
// A rendered diagram can hold up to six MiB of pixels until its message leaves composition.
private const val maxDiagrams = 4
// Every cell is its own text layout, so a larger table falls back to one text with separators.
internal const val maxTableCells = 1_024
// Deeper quotes and lists keep their text but stop narrowing the column.
private const val maxNesting = 8
private const val maxDepth = 64
// Layout on the main thread takes about half a millisecond for each block or span, and longer for each link.
private const val maxPieces = 2_000
private const val maxLinks = 500
private val lineBreakTag = Regex("<br\\s*/?>", RegexOption.IGNORE_CASE)

internal fun Node.children() = generateSequence(firstChild) { it.next }

/** What a message has left. Negative `pieces` mean that the rest shows as it was written. */
internal data class MarkdownLimits(val images: Int = maxImages, val diagrams: Int = maxDiagrams,
    val links: Int = maxLinks, val pieces: Int = maxPieces)

/** The blocks and spans below this node, counted until there are more than `limit`. */
private fun Node.pieces(limit: Int): Int {
    var count = 0
    var node = this
    while (count <= limit) {
        // A table has its own limit.
        if (node !is Text && node !is SoftLineBreak && node !is TableRow && node !is TableCell) count++
        val child = node.firstChild
        if (child != null) node = child
        else {
            while (node !== this && node.next == null) node = node.parent
            if (node === this) break
            node = node.next
        }
    }
    return count
}

internal fun formatMarkdown(text: String, code: SpanStyle, link: Color, host: PortForwardHost? = null,
    streaming: Boolean = false, preserveBreaks: Boolean = false, limits: MarkdownLimits = MarkdownLimits(),
    ask: (HttpUrl) -> Unit = {}, known: Set<String> = emptySet()): List<MarkdownBlock> =
    MarkdownFormatter(if (streaming) text.withoutOpenRow() else text, code, link, host, streaming, preserveBreaks, limits, ask, known).format()

/** The first pipe of a row that is still arriving would end the table and show as a paragraph for a moment. */
private fun String.withoutOpenRow() = if (substringAfterLast('\n').trim() == "|") substringBeforeLast('\n', "") else this

internal class MarkdownFormatter(private val source: String, private val code: SpanStyle, private val link: Color,
    private val host: PortForwardHost?, private val streaming: Boolean, private val preserveBreaks: Boolean, limits: MarkdownLimits,
    private val ask: (HttpUrl) -> Unit = {}, private val known: Set<String> = emptySet()) {
    private class ImageSpan(val start: Int, val end: Int, val url: String)

    private var remainingImages = limits.images
    private var remainingDiagrams = limits.diagrams
    private var remainingLinks = limits.links
    private var remainingPieces = limits.pieces
    val limits get() = MarkdownLimits(remainingImages, remainingDiagrams, remainingLinks, remainingPieces)

    fun format(): List<MarkdownBlock> {
        val root = parseChatMarkdown(source)
        if (root !is Document) return inline(root)
        return buildList {
            for (node in root.children()) {
                if (remainingPieces >= 0) remainingPieces -= node.pieces(remainingPieces)
                if (remainingPieces < 0) {
                    val rest = source.substring(node.sourceSpans.first().inputIndex).trimEnd()
                    // It can hold code, where hidden characters are marked.
                    add(MarkdownBlock.Section(AnnotatedString(shownText(rest, file = false))))
                    break
                }
                addAll(block(node, 1, 0))
            }
        }
    }

    private fun blocks(parent: Node, depth: Int, nesting: Int): List<MarkdownBlock> =
        if (depth >= maxDepth) emptyList() else parent.children().flatMap { block(it, depth + 1, nesting) }.toList()

    private fun block(node: Node, depth: Int, nesting: Int): List<MarkdownBlock> {
        val block = node.markdownCode()
        if (block != null) {
            val open = streaming && node is FencedCodeBlock && node.closingFenceLength == null
            val diagram = block.language == "mermaid"
            val language = if (diagram && remainingDiagrams == 0) "text" else block.language
            if (diagram && remainingDiagrams > 0) remainingDiagrams--
            return listOf(MarkdownBlock.Section(AnnotatedString(block.content), language, incomplete = open))
        }
        return when (node) {
            is Paragraph -> inline(node)
            is Heading -> inline(node).map { if (it.image == null) it.copy(heading = node.level) else it }
            is FencedCodeBlock -> blankCode(node.literal)
            is IndentedCodeBlock -> blankCode(node.literal)
            is HtmlBlock -> listOf(MarkdownBlock.Section(AnnotatedString(node.literal)))
            is ThematicBreak -> listOf(MarkdownBlock.Rule)
            is TableBlock -> table(node)
            is BlockQuote -> blocks(node, depth, nesting + 1).let {
                if (nesting >= maxNesting || it.isEmpty()) it else listOf(MarkdownBlock.Quote(it))
            }
            is ListBlock -> list(node, depth, nesting)
            is FootnoteDefinition -> listOf(MarkdownBlock.Items(listOf(
                MarkdownBlock.Item("[^${node.label}]:", blocks(node, depth, nesting + 1)))))
            else -> emptyList()
        }
    }

    private fun blankCode(literal: String): List<MarkdownBlock> {
        val text = literal.trimEnd('\n')
        return if (text.isEmpty()) emptyList()
        else listOf(MarkdownBlock.Section(AnnotatedString(text, listOf(AnnotatedString.Range(code, 0, text.length)))))
    }

    private fun list(node: ListBlock, depth: Int, nesting: Int): List<MarkdownBlock> {
        val numbers = (node as? OrderedList)?.writtenNumbers(source)
        val items = node.children().filterIsInstance<ListItem>().mapIndexed { index, item ->
            val checked = item.takeTaskMarker(source)
            MarkdownBlock.Item(if (numbers == null) "•" else "${numbers[index]}.", blocks(item, depth, nesting + 1), checked)
        }.toList()
        return if (nesting >= maxNesting) items.flatMap { it.blocks } else listOf(MarkdownBlock.Items(items))
    }

    private fun table(node: TableBlock): List<MarkdownBlock> {
        val rows = node.children().flatMap { it.children() }.filterIsInstance<TableRow>()
            .map { row -> row.children().filterIsInstance<TableCell>().toList() }.toList()
        val header = rows.firstOrNull() ?: return emptyList()
        if (rows.size * header.size > maxTableCells) return listOf(MarkdownBlock.Section(flatTable(rows)))
        return listOf(MarkdownBlock.Table(header.map {
            when (it.alignment) {
                TableCell.Alignment.CENTER -> TextAlign.Center
                TableCell.Alignment.RIGHT -> TextAlign.End
                else -> TextAlign.Start
            }
        }, rows.map { row -> row.map(::inline) }))
    }

    private fun flatTable(rows: List<List<TableCell>>) = with(AnnotatedString.Builder()) {
        // Alt text is enough here, so no cell may claim an image slot.
        val images = remainingImages
        remainingImages = 0
        rows.forEachIndexed { index, row ->
            if (index > 0) append('\n')
            val start = length
            row.forEachIndexed { column, cell ->
                if (column > 0) append(" │ ")
                inline(cell).forEach { append(it.text) }
            }
            if (index == 0) addStyle(SpanStyle(fontWeight = FontWeight.SemiBold), start, length)
        }
        remainingImages = images
        toAnnotatedString()
    }

    private fun inline(node: Node): List<MarkdownBlock.Section> {
        val images = mutableListOf<ImageSpan>()
        val value = with(AnnotatedString.Builder()) {
            if (node is Text) write(node, 0, true, images) else node.children().forEach { write(it, 0, true, images) }
            toAnnotatedString()
        }
        if (images.isEmpty()) return if (value.isEmpty()) emptyList() else listOf(MarkdownBlock.Section(value))
        return buildList {
            var start = 0
            fun fragment(end: Int) {
                while (start < end && value[start].isWhitespace()) start++
                var stop = end
                while (stop > start && value[stop - 1].isWhitespace()) stop--
                if (start < stop) add(MarkdownBlock.Section(value.subSequence(start, stop)))
            }
            for (image in images) {
                fragment(image.start)
                add(MarkdownBlock.Section(AnnotatedString(value.text.substring(image.start, image.end)), image = image.url))
                start = image.end
            }
            fragment(value.length)
        }
    }

    /** Images record their span, or are null inside alt text, where nested images are plain text. */
    private fun AnnotatedString.Builder.write(node: Node, depth: Int, autoLink: Boolean, images: MutableList<ImageSpan>?, replaceHidden: Boolean = true) {
        fun children(nested: MutableList<ImageSpan>? = images) {
            if (depth < maxDepth) node.children().forEach {
                write(it, depth + 1, autoLink && node !is Link && node !is Image, nested, replaceHidden)
            }
        }
        when (node) {
            is Text -> if (autoLink) proseLinks(node.literal) else append(node.literal)
            is SoftLineBreak -> append(if (preserveBreaks) '\n' else ' ')
            is HardLineBreak -> append('\n')
            is Code -> withStyle(code) { append(if (replaceHidden) shownText(node.literal, file = false) else node.literal) }
            // A table row is one source line, so a tag is the only way to break a line in a cell.
            is HtmlInline -> append(if (lineBreakTag.matches(node.literal) && node.inTable()) "\n" else node.literal)
            is FootnoteReference -> append("[^${node.label}]")
            is Strikethrough -> withStyle(SpanStyle(textDecoration = TextDecoration.LineThrough)) { children() }
            is StrongEmphasis -> withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { children() }
            is Emphasis -> withStyle(SpanStyle(fontStyle = FontStyle.Italic)) { children() }
            is Image -> if (images == null || remainingImages == 0 || node.destination.isEmpty()) children() else {
                val start = length
                children(null)
                images.add(ImageSpan(start, length, node.destination))
                remainingImages--
            }
            is Link -> {
                val labelBuilder = AnnotatedString.Builder()
                if (depth < maxDepth) node.children().forEach {
                    labelBuilder.write(it, depth + 1, false, null, replaceHidden = false)
                }
                val label = labelBuilder.toAnnotatedString().text
                web(node.destination.webLink(), label) { children() }
            }
            else -> children()
        }
    }

    private fun Node.inTable() = generateSequence(parent) { it.parent }.any { it is TableCell }

    private fun AnnotatedString.Builder.web(url: HttpUrl?, label: String? = null, content: () -> Unit) {
        if (url == null || remainingLinks == 0) {
            content()
            return
        }
        val destination = if (host == null) url else host.rewrite(url)
        if (destination == null) {
            content()
            return
        }
        remainingLinks--
        val styles = TextLinkStyles(SpanStyle(color = link))
        val annotation = if (label != null && misleadingLabel(label, url, known)) {
            LinkAnnotation.Clickable(label, styles) { ask(destination) }
        } else LinkAnnotation.Url(destination.toString(), styles)
        withLink(annotation) { content() }
    }

    private fun AnnotatedString.Builder.proseLinks(value: String) {
        var start = 0
        for (match in bareLinks(value)) {
            append(value, start, match.start)
            web(match.url) { append(value, match.start, match.end) }
            start = match.end
        }
        append(value, start, value.length)
    }
}
