package com.coder.agents.git

/** One row of the side-by-side view, as positions in [DiffFile.lines]. A header has the same line on both sides. */
internal data class SplitRow(val left: Int?, val right: Int?)

// A run of changed lines, or one line that both sides show.
private sealed interface DiffBlock {
    data class Same(val line: Int) : DiffBlock
    data class Change(val deletions: List<Int>, val additions: List<Int>) : DiffBlock
}

// parsePatchFiles.js keeps only the counts of a run of changed lines, so their order inside the run is lost.
private fun DiffFile.blocks(): List<DiffBlock> = buildList {
    val deletions = mutableListOf<Int>()
    val additions = mutableListOf<Int>()
    fun flush() {
        if (deletions.isNotEmpty() || additions.isNotEmpty()) addAll(realigned(deletions.toList(), additions.toList()))
        deletions.clear()
        additions.clear()
    }
    lines.forEachIndexed { index, line ->
        when (line.kind) {
            '-' -> deletions += index
            '+' -> additions += index
            // "No newline at end of file" can stand between the two halves of a change.
            '\\' -> Unit
            else -> {
                flush()
                add(DiffBlock.Same(index))
            }
        }
    }
    flush()
}

// realignChangeBlock (utils/realignChangeContent.js): the shorter side pairs
// with the stretch of the longer one that it resembles most.
private fun DiffFile.realigned(deletions: List<Int>, additions: List<Int>): List<DiffBlock> {
    val whole = listOf(DiffBlock.Change(deletions, additions))
    val pairs = minOf(deletions.size, additions.size)
    val surplus = maxOf(deletions.size, additions.size) - pairs
    if (pairs == 0 || surplus == 0 || pairs * (surplus + 1L) > 4096) return whole
    fun stripped(rows: List<Int>) = rows.map { row -> lines[row].text.filterNot { WordDiff.isSpace(it.code) } }
    val added = additions.size > deletions.size
    val short = stripped(if (added) deletions else additions)
    val long = stripped(if (added) additions else deletions)
    var offset = 0
    var best = -1.0
    for (candidate in 0..surplus) {
        val score = (0 until pairs).sumOf { similarity(short[it], long[it + candidate]) }
        if (candidate == 0) best = score + pairs * 0.5
        else if (score > best) {
            best = score
            offset = candidate
        }
    }
    if (offset == 0) return whole
    val rows = if (added) additions else deletions
    fun alone(rows: List<Int>) = if (added) DiffBlock.Change(emptyList(), rows) else DiffBlock.Change(rows, emptyList())
    val stretch = rows.subList(offset, offset + pairs)
    val rest = rows.drop(offset + pairs)
    return listOfNotNull(alone(rows.take(offset)),
        if (added) DiffBlock.Change(deletions, stretch) else DiffBlock.Change(stretch, additions),
        alone(rest).takeIf { rest.isNotEmpty() })
}

// lineSimilarity: the shared start and end over the longer length.
private fun similarity(a: String, b: String): Double {
    if (a == b) return 1.0
    val shortest = minOf(a.length, b.length)
    if (shortest == 0) return 0.0
    val prefix = a.commonPrefixWith(b).length
    var suffix = 0
    while (suffix < shortest - prefix && a[a.length - 1 - suffix] == b[b.length - 1 - suffix]) suffix++
    return (prefix + suffix).toDouble() / maxOf(a.length, b.length)
}

internal fun DiffFile.splitRows(): List<SplitRow> = blocks().flatMap { block ->
    when (block) {
        is DiffBlock.Same -> listOf(SplitRow(block.line, block.line))
        is DiffBlock.Change -> List(maxOf(block.deletions.size, block.additions.size)) {
            SplitRow(block.deletions.getOrNull(it), block.additions.getOrNull(it))
        }
    }
}

private class EmphasisLimit : Exception(null, null, false, false)

/**
 * The changed words of each line, by its position in [DiffFile.lines] (renderDiffWithHighlighter).
 * [isPlainText] is asked only about a file with many rows.
 */
internal fun DiffFile.emphasis(isPlainText: () -> Boolean, check: (Int) -> Unit = {}): Map<Int, List<IntRange>> {
    if (isLong() && (lines.size > 100_000 || isPlainText())) return emptyMap()
    val result = mutableMapOf<Int, List<IntRange>>()
    var steps = 0L
    fun counted(count: Int) {
        check(count)
        steps += count
        if (steps > 10_000_000) throw EmphasisLimit()
    }
    try {
        for (block in blocks()) {
            if (block !is DiffBlock.Change) continue
            for ((deletion, addition) in block.deletions.zip(block.additions)) {
                val changed = LineEmphasis.of(lines[deletion].text, lines[addition].text, ::counted) ?: continue
                if (changed.deletion.isNotEmpty()) result[deletion] = changed.deletion
                if (changed.addition.isNotEmpty()) result[addition] = changed.addition
            }
        }
    } catch (_: EmphasisLimit) {
        // Keep the completed pairs and leave the rest of the file unmarked.
    }
    return result
}

// Whether the unified view has over 1000 rows, counting those between hunks. The split view never has more.
private fun DiffFile.isLong(): Boolean {
    var rows = lines.count { it.kind in " +-" }
    var end = 0
    for (line in lines) {
        if (line.kind != '@') continue
        val (_, _, first, count) = line.text.hunkRange() ?: continue
        val start = if (count == 0) first else first - 1
        rows += maxOf(start - end, 0)
        end = start + count
    }
    return rows > 1000
}
