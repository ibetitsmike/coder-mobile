package com.coder.agents.conversation

import org.commonmark.ext.footnotes.FootnotesExtension
import org.commonmark.ext.gfm.strikethrough.StrikethroughExtension
import org.commonmark.ext.gfm.tables.TablesExtension
import org.commonmark.node.ListItem
import org.commonmark.node.Node
import org.commonmark.node.OrderedList
import org.commonmark.node.Paragraph
import org.commonmark.node.Text
import org.commonmark.parser.IncludeSourceSpans
import org.commonmark.parser.Parser

private val parser = Parser.builder().includeSourceSpans(IncludeSourceSpans.BLOCKS).extensions(listOf(
    FootnotesExtension.create(),
    // In chat one tilde means "about" or a range.
    StrikethroughExtension.builder().requireTwoTildes(true).build(),
    TablesExtension.builder().maxCells(16_384).build(),
)).build()

internal fun parseChatMarkdown(text: String): Node = try {
    parser.parse(text)
} catch (_: IllegalArgumentException) {
    // Sparse tables expand to a full grid. Keep the source readable if the parser rejects its size.
    Text(text)
}

internal fun ListItem.takeTaskMarker(source: String): Boolean? {
    val paragraph = firstChild as? Paragraph ?: return null
    val text = paragraph.firstChild as? Text ?: return null
    val value = text.literal
    if (value.length < 4 || value[0] != '[' || value[2] != ']' || value[3] !in " \t") return null
    val checked = when (value[1]) {
        'x', 'X' -> true
        ' ' -> false
        else -> return null
    }
    // CommonMark decodes escapes and character references into identical Text nodes.
    val start = paragraph.sourceSpans.firstOrNull()?.inputIndex ?: return null
    if (!source.regionMatches(start, value, 0, 4)) return null
    text.literal = value.substring(4).trimStart(' ', '\t')
    return checked
}

/** Counts from the first number, unless the written numbers skip or go back. */
internal fun OrderedList.writtenNumbers(source: String): List<Int> {
    val items = generateSequence(firstChild) { it.next }.filterIsInstance<ListItem>().toList()
    val counted = items.indices.map { (markerStartNumber ?: 1) + it }
    val written = items.map { item ->
        val start = item.sourceSpans.firstOrNull()?.inputIndex ?: return counted
        val end = (start until source.length).firstOrNull { source[it] !in '0'..'9' } ?: source.length
        source.substring(start, end).toIntOrNull() ?: return counted
    }
    return if (written.distinct().size == 1) counted else written
}
