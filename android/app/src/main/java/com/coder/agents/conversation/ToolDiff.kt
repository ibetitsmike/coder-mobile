package com.coder.agents.conversation

import com.coder.agents.git.DiffFile
import com.coder.agents.git.DiffLine
import com.coder.agents.git.parseToolPatch
import org.json.JSONObject

internal fun fileChanges(name: String, args: JSONObject?, result: JSONObject?, failed: Boolean): List<DiffFile> {
    if (name == "write_file") {
        val path = args.string("path").trim().ifEmpty { return emptyList() }
        val text = if (failed) "" else args.string("content").trim()
        val lines = if (text.isEmpty()) emptyList() else text.lines().mapIndexed { i, line ->
            DiffLine('+', line, newNumber = i + 1)
        }
        return listOf(DiffFile(path, null, "A", lines))
    }
    val diffs = if (failed) emptyMap() else serverEditDiffs(result)
    val snippets = SnippetDiffer()
    return args.objects("files").mapNotNull { file ->
        val path = file.string("path").ifBlank { return@mapNotNull null }
        val patch = diffs[path]
        val lines = when {
            failed -> emptyList()
            patch != null -> parseToolPatch(patch)
            else -> snippets.diff(file.fileEdits())
        }
        DiffFile(path, null, "M", lines)
    }
}

// Retain the line terminator for comparison: adding a final newline changes a line.
private fun String.snippetLines(): List<String> = buildList {
    var start = 0
    for (i in this@snippetLines.indices) if (this@snippetLines[i] == '\n') {
        add(substring(start, i + 1))
        start = i + 1
    }
    if (start < length) add(substring(start))
}

private class SnippetDiffer {
    // Limit the LCS table across the whole tool call to 1 MiB. Beyond that budget
    // keep common ends but show the intervening block as a replacement.
    private var cells = 256 * 1024

    fun diff(edits: List<FileEdit>): List<DiffLine> = buildList {
        var old = 1
        var new = 1
        for (edit in edits) {
            val before = edit.search.snippetLines()
            val after = edit.replace.snippetLines()
            if (before != after) addAll(compare(before, after, old, new))
            old += before.size
            new += after.size
        }
    }

    private fun table(before: List<String>, after: List<String>, start: Int, rows: Int, cols: Int): IntArray? {
        val stride = cols + 1
        val size = (rows + 1L) * stride
        if (rows == 0 || cols == 0 || size > cells) return null
        cells -= size.toInt()
        val table = IntArray(size.toInt())
        for (i in rows - 1 downTo 0) for (j in cols - 1 downTo 0) {
            val k = i * stride + j
            table[k] = if (before[start + i] == after[start + j]) table[k + stride + 1] + 1
                else maxOf(table[k + stride], table[k + 1])
        }
        return table
    }

    private fun compare(before: List<String>, after: List<String>, old: Int, new: Int): List<DiffLine> {
        val limit = minOf(before.size, after.size)
        var start = 0
        while (start < limit && before[start] == after[start]) start++
        var tail = 0
        while (tail < limit - start && before[before.lastIndex - tail] == after[after.lastIndex - tail]) tail++
        val oldEnd = before.size - tail
        val newEnd = after.size - tail
        val stride = newEnd - start + 1
        val lcs = table(before, after, start, oldEnd - start, newEnd - start)
        val lines = mutableListOf<DiffLine>()
        var i = maxOf(0, start - 4)
        var j = i
        fun context() {
            lines.add(DiffLine(' ', before[i].trimEnd('\r', '\n'), old + i, new + j))
            i++
            j++
        }
        while (i < start) context()
        while (i < oldEnd || j < newEnd) {
            val k = (i - start) * stride + j - start
            when {
                i < oldEnd && j < newEnd && before[i] == after[j] -> context()
                j == newEnd || i < oldEnd && (lcs == null || lcs[k + stride] >= lcs[k + 1]) -> {
                    lines.add(DiffLine('-', before[i].trimEnd('\r', '\n'), oldNumber = old + i++))
                }
                else -> lines.add(DiffLine('+', after[j].trimEnd('\r', '\n'), newNumber = new + j++))
            }
        }
        repeat(minOf(4, tail)) { context() }
        return lines
    }
}
