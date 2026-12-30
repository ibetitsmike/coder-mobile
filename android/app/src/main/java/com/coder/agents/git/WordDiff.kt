package com.coder.agents.git

// jsdiff's diffWordsWithSpace (diff 9.0.0, which @pierre/diffs 1.5.1 uses in
// the pinned web), tie breaks included. Offsets are UTF-16 units, as in
// JavaScript. The golden files are the iOS app's.
internal object WordDiff {
    enum class Kind { Common, Added, Removed }

    /** [count] is in tokens, [length] in UTF-16 units. */
    data class Change(val kind: Kind, val count: Int, val length: Int)

    /** [check] runs once per edit step, to stop a diff nobody waits for. */
    fun diff(old: String, new: String, check: (Int) -> Unit = {}): List<Change> {
        val oldTokens = tokens(old)
        val newTokens = tokens(new)
        val ids = HashMap<String, Int>()
        fun List<String>.ids() = IntArray(size) { ids.getOrPut(this[it]) { ids.size } }
        var oldPosition = 0
        var newPosition = 0
        return Myers(oldTokens.ids(), newTokens.ids(), check).run().map { part ->
            val tokens = if (part.kind == Kind.Removed) oldTokens else newTokens
            val start = if (part.kind == Kind.Removed) oldPosition else newPosition
            if (part.kind != Kind.Added) oldPosition += part.count
            if (part.kind != Kind.Removed) newPosition += part.count
            Change(part.kind, part.count, (start until start + part.count).sumOf { tokens[it].length })
        }
    }

    // (\r?\n)|[extendedWordChars]+|[^\S\n\r]+|[^extendedWordChars], which covers every character.
    fun tokens(text: String): List<String> = buildList {
        var index = 0
        while (index < text.length) {
            val start = index
            val first = text.codePointAt(index)
            index += Character.charCount(first)
            fun take(accepts: (Int) -> Boolean) {
                while (index < text.length) {
                    val next = text.codePointAt(index)
                    if (!accepts(next)) return
                    index += Character.charCount(next)
                }
            }
            when {
                first == '\r'.code && text.getOrNull(index) == '\n' -> index++
                isWord(first) -> take(::isWord)
                isBlank(first) -> take(::isBlank)
            }
            add(text.substring(start, index))
        }
    }

    private fun isBlank(value: Int) = isSpace(value) && value != '\n'.code && value != '\r'.code

    private fun isWord(value: Int) = when (value) {
        in 0x30..0x39, in 0x41..0x5A, 0x5F, in 0x61..0x7A, 0xAD, in 0xC0..0xD6, in 0xD8..0xF6, in 0xF8..0x2C6,
        in 0x2C8..0x2D7, in 0x2DE..0x2FF, in 0x1E00..0x1EFF -> true
        else -> false
    }

    // JavaScript's \s, which differs from Kotlin's isWhitespace.
    fun isSpace(value: Int) = when (value) {
        in 0x09..0x0D, 0x20, 0xA0, 0x1680, in 0x2000..0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF -> true
        else -> false
    }

    private class Part(val kind: Kind, val count: Int, val previous: Part?)

    private class Path(val old: Int, val last: Part?)

    // Diff.diffWithOptionsObj (base.js) without options.
    private class Myers(private val old: IntArray, private val new: IntArray, private val check: (Int) -> Unit) {
        fun run(): List<Part> {
            val longest = old.size + new.size
            val offset = longest + 1
            val best = arrayOfNulls<Path>(2 * longest + 3)
            var lowest = Int.MIN_VALUE
            var highest = Int.MAX_VALUE
            best[offset] = follow(Path(-1, null), 0)
            for (edits in 0..longest) {
                val diagonals = (minOf(highest, edits) - maxOf(lowest, -edits)) / 2 + 1
                check(diagonals.coerceAtLeast(1))
                if (edits == 0) {
                    if (best[offset]!!.ends(0)) return best[offset]!!.parts()
                    continue
                }
                var diagonal = maxOf(lowest, -edits)
                while (diagonal <= minOf(highest, edits)) {
                    val remove = best[offset + diagonal - 1]
                    val add = best[offset + diagonal + 1]
                    best[offset + diagonal - 1] = null
                    val canAdd = add != null && add.old - diagonal in new.indices
                    val canRemove = remove != null && remove.old + 1 < old.size
                    if (!canAdd && !canRemove) best[offset + diagonal] = null
                    else {
                        val step = if (!canRemove || canAdd && remove!!.old < add!!.old) add!!.step(Kind.Added, 0) else remove!!.step(Kind.Removed, 1)
                        val path = follow(step, diagonal)
                        if (path.ends(diagonal)) return path.parts()
                        best[offset + diagonal] = path
                        if (path.old + 1 >= old.size) highest = minOf(highest, diagonal - 1)
                        if (path.old - diagonal + 1 >= new.size) lowest = maxOf(lowest, diagonal + 1)
                    }
                    diagonal += 2
                }
            }
            return emptyList()
        }

        private fun Path.ends(diagonal: Int) = old + 1 >= this@Myers.old.size && old - diagonal + 1 >= new.size

        private fun Path.step(kind: Kind, taken: Int) = Path(old + taken,
            if (last?.kind == kind) Part(kind, last.count + 1, last.previous) else Part(kind, 1, last))

        private fun follow(path: Path, diagonal: Int): Path {
            var position = path.old
            while (position + 1 < old.size && position - diagonal + 1 < new.size && old[position + 1] == new[position - diagonal + 1]) position++
            return if (position == path.old) path else Path(position, Part(Kind.Common, position - path.old, path.last))
        }

        private fun Path.parts() = generateSequence(last) { it.previous }.toList().asReversed()
    }
}

/** The changed words of a deleted line and of the added line it became. */
internal data class LineEmphasis(val deletion: List<IntRange>, val addition: List<IntRange>) {
    companion object {
        private const val longestLine = 1000

        // computeLineDiffDecorations with the default "word-alt". One unchanged
        // character between two changes joins them, except at the line's end.
        fun of(deletion: String, addition: String, check: (Int) -> Unit = {}): LineEmphasis? {
            if (deletion.length > longestLine || addition.length > longestLine) return null
            val changes = WordDiff.diff(deletion, addition, check)
            val sides = List(2) { Spans() }
            changes.forEachIndexed { index, change ->
                val last = index == changes.lastIndex
                if (change.kind != WordDiff.Kind.Added) sides[0].push(change.kind != WordDiff.Kind.Common, change.length, last)
                if (change.kind != WordDiff.Kind.Removed) sides[1].push(change.kind != WordDiff.Kind.Common, change.length, last)
            }
            return LineEmphasis(sides[0].ranges(), sides[1].ranges())
        }
    }

    private class Spans {
        private val spans = mutableListOf<Pair<Boolean, Int>>()

        fun push(changed: Boolean, length: Int, last: Boolean) {
            val before = spans.lastOrNull()
            if (before != null && !last && (changed == before.first || length == 1 && before.first)) {
                spans[spans.lastIndex] = before.first to before.second + length
            } else spans += changed to length
        }

        fun ranges(): List<IntRange> {
            var start = 0
            return spans.mapNotNull { (changed, length) -> (start until start + length).also { start += length }.takeIf { changed } }
        }
    }
}
