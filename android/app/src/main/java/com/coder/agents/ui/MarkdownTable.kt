package com.coder.agents.ui

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.HorizontalDivider
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.semantics.CollectionInfo
import androidx.compose.ui.semantics.collectionInfo
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import com.coder.agents.ui.theme.CoderTheme

private val columnGap = 16.dp
private val rowGap = 8.dp
private val imageCell = 160.dp
// A wrapped column stays readable, and one long cell cannot push the others far off screen.
private val narrowColumn = 88.dp
private val wideColumn = 240.dp

/** Columns wrap to fit the message. A table that is still too wide scrolls sideways. */
@Composable
internal fun MarkdownTable(table: MarkdownBlock.Table, style: TextStyle, color: Color) {
    val colors = CoderTheme.colors
    val columns = table.alignments.size
    val cell = style.copy(fontSize = style.fontSize * 0.9f, lineHeight = style.fontSize * (0.9f * 1.4f))
    // Scrolling removes the maximum width but keeps the minimum, which is then the width of the message.
    Layout({
        table.rows.forEachIndexed { index, row ->
            row.forEachIndexed { column, sections ->
                val aligned = cell.copy(textAlign = table.alignments[column],
                    fontWeight = if (index == 0) FontWeight.SemiBold else cell.fontWeight)
                val role = if (index == 0) Modifier.semantics { heading() } else Modifier
                if (sections.any { it.image != null }) {
                    Column(role.layoutId(imageCell).width(imageCell), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        sections.forEach { MarkdownSection(it, aligned, color) }
                    }
                } else MarkdownSection(sections.firstOrNull() ?: emptyCell, aligned, color, role)
            }
        }
        repeat(table.rows.size - 1) { HorizontalDivider(color = if (it == 0) colors.borderSecondary else colors.borderDefault) }
    }, Modifier.fillMaxWidth().padding(vertical = 4.dp).horizontalScroll(rememberScrollState())
        .semantics { collectionInfo = CollectionInfo(table.rows.size, columns) }) { measurables, constraints ->
        val cells = measurables.take(table.rows.size * columns)
        val natural = IntArray(columns)
        val least = IntArray(columns)
        cells.forEachIndexed { index, item ->
            val column = index % columns
            val image = item.layoutId == imageCell
            natural[column] = maxOf(natural[column], if (image) imageCell.roundToPx() else item.maxIntrinsicWidth(Constraints.Infinity))
            least[column] = maxOf(least[column], if (image) imageCell.roundToPx() else item.minIntrinsicWidth(Constraints.Infinity))
        }
        val gap = columnGap.roundToPx()
        val gaps = gap * (columns - 1)
        val widths = columnWidths(natural, least, constraints.minWidth - gaps, narrowColumn.roundToPx(), wideColumn.roundToPx())
        val width = widths.sum() + gaps
        val placed = cells.mapIndexed { index, item ->
            val column = widths[index % columns]
            item.measure(Constraints(minWidth = column, maxWidth = column))
        }
        val lines = measurables.drop(cells.size).map { it.measure(Constraints.fixedWidth(width)) }
        val space = rowGap.roundToPx()
        val heights = placed.chunked(columns) { row -> row.maxOf { it.height } }
        val height = heights.sum() + lines.sumOf { it.height + 2 * space }
        layout(maxOf(width, constraints.minWidth), height) {
            var y = 0
            heights.forEachIndexed { index, rowHeight ->
                var x = 0
                for (column in 0 until columns) {
                    placed[index * columns + column].placeRelative(x, y)
                    x += widths[column] + gap
                }
                y += rowHeight + space
                lines.getOrNull(index)?.let {
                    it.placeRelative(0, y)
                    y += it.height + space
                }
            }
        }
    }
}

private val emptyCell = MarkdownBlock.Section(AnnotatedString(""))

/**
 * Natural widths when they fit. Otherwise the columns that need less than an equal share keep their width and
 * the others divide the rest. No column gets narrower than its longest word or [narrow], up to [wide].
 */
internal fun columnWidths(natural: IntArray, least: IntArray, available: Int, narrow: Int, wide: Int): IntArray {
    if (natural.sum() <= available) return natural
    val floor = IntArray(natural.size) { minOf(natural[it], maxOf(narrow, minOf(least[it], wide))) }
    if (floor.sum() > available) return IntArray(natural.size) { maxOf(floor[it], minOf(natural[it], wide)) }
    val widths = floor.copyOf()
    var rest = available - floor.sum()
    while (rest > 0) {
        // The narrowest column that can still grow takes the next pixels, which evens the columns out.
        val growing = widths.indices.filter { widths[it] < natural[it] }
        if (growing.isEmpty()) break
        val low = growing.minOf { widths[it] }
        val lowest = growing.filter { widths[it] == low }
        val next = growing.filter { widths[it] > low }.minOfOrNull { widths[it] } ?: Int.MAX_VALUE
        val target = minOf(next, lowest.minOf { natural[it] })
        val step = minOf(target - low, rest / lowest.size)
        if (step == 0) {
            lowest.take(rest).forEach { widths[it]++ }
            break
        }
        lowest.forEach { widths[it] += step }
        rest -= step * lowest.size
    }
    return widths
}
