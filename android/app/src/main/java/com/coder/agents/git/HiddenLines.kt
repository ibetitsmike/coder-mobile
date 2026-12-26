package com.coder.agents.git

import kotlin.math.min

/** The most lines one tap opens (expansionLineCount in @pierre/diffs). */
internal const val expandedAtOnce = 100

/** Unchanged lines that a diff leaves out before its [hunk], or after the last one. [count] is null until the file is known. */
internal data class HiddenLines(val hunk: Int, val count: Int?, val first: Boolean, val last: Boolean) {
    val inSteps get() = count != null && count > expandedAtOnce
}

/** The lines opened in one stretch: after the previous change, and before the next one. */
internal data class OpenedLines(val fromStart: Int = 0, val fromEnd: Int = 0)

// 0-based positions, with an exclusive end.
private class HunkRange(val header: DiffLine, val old: Int, val oldEnd: Int, val new: Int, val newEnd: Int, val lines: List<DiffLine>)

private fun DiffFile.hunks(): List<HunkRange>? {
    val starts = lines.indices.filter { lines[it].kind == '@' }
    if (starts.firstOrNull() != 0) return null
    return starts.mapIndexed { index, start ->
        val (old, oldCount, new, newCount) = lines[start].text.hunkRange() ?: return null
        // An empty side is numbered by the line before it.
        val oldStart = if (oldCount == 0) old else old - 1
        val newStart = if (newCount == 0) new else new - 1
        HunkRange(lines[start], oldStart, oldStart + oldCount, newStart, newStart + newCount,
            lines.subList(start + 1, starts.getOrNull(index + 1) ?: lines.size))
    }
}

/** Whether the workspace's file can fill in this diff. A patch holds all of a new or deleted file, a symlink and a submodule. */
internal val DiffFile.expandable get() = (status == "M" || status == "R") && !whole && lines.isNotEmpty()

/** Splits like the patch parser, so that LF and CRLF are equal. */
internal class WorkspaceText(contents: String) {
    val lines = contents.split(Regex("\r?\n")).let { if (it.last().isEmpty()) it.dropLast(1) else it }
    val terminated = contents.endsWith('\n')
}

/** Whether every visible line is still in the file (reconstructDiffSides.ts). */
internal fun DiffFile.matches(text: WorkspaceText): Boolean {
    val hunks = hunks() ?: return false
    var old = 0
    var new = 0
    var ended = false
    for (hunk in hunks) {
        // Between two hunks both sides are the same.
        if (ended || hunk.new < new || hunk.new - new != hunk.old - old || hunk.newEnd > text.lines.size) return false
        hunk.lines.forEachIndexed { index, line ->
            if (line.kind == '\\') return@forEachIndexed
            val unterminated = hunk.lines.getOrNull(index + 1)?.kind == '\\'
            if (line.newNumber != null) {
                val at = line.newNumber - 1
                val last = at == text.lines.lastIndex
                if (text.lines[at] != line.text || unterminated != (last && !text.terminated)) return false
            } else if (unterminated) ended = true
        }
        old = hunk.oldEnd
        new = hunk.newEnd
    }
    // Nothing can follow a last line without a newline.
    return !ended || new == text.lines.size
}

/** The diff with the opened lines filled in. Each stretch that still hides some keeps its header, whose place is a key of the map. */
internal fun DiffFile.expanded(text: WorkspaceText?, opened: Map<Int, OpenedLines>): Pair<DiffFile, Map<Int, HiddenLines>> {
    val hunks = hunks() ?: return this to emptyMap()
    val hidden = mutableMapOf<Int, HiddenLines>()
    val shown = buildList {
        var old = 0
        var new = 0
        fun fill(from: Int, until: Int) {
            for (offset in from until until) add(DiffLine(' ', text!!.lines[new + offset], old + offset + 1, new + offset + 1))
        }
        fun stretch(index: Int, count: Int, header: DiffLine) {
            val first = index == 0
            val last = index == hunks.size
            val open = opened[index] ?: OpenedLines()
            // The web shows a single hidden line at once.
            val all = text != null && (count <= 1 || open.fromStart + open.fromEnd >= count)
            val start = if (all) count else if (text == null) 0 else min(open.fromStart, count)
            val end = if (all || text == null) 0 else open.fromEnd
            fill(0, start)
            if (count - start - end > 0) {
                hidden[size] = HiddenLines(index, count - start - end, first, last)
                add(header)
            }
            fill(count - end, count)
        }
        hunks.forEachIndexed { index, hunk ->
            stretch(index, hunk.new - new, hunk.header)
            addAll(hunk.lines)
            old = hunk.oldEnd
            new = hunk.newEnd
        }
        val header = DiffLine('@', "")
        if (text != null) stretch(hunks.size, text.lines.size - new, header)
        else {
            hidden[size] = HiddenLines(hunks.size, null, first = false, last = true)
            add(header)
        }
    }
    return copy(lines = shown) to hidden
}
