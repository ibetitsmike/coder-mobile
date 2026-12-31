package com.coder.agents.git

import com.coder.agents.wire.shownText

import com.coder.agents.ui.fileLanguage
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

// The golden files come from the web's own libraries (tools/worddiff).
class WordDiffTest {
    private fun fixture(name: String) = JSONObject(requireNotNull(javaClass.getResourceAsStream("/$name.json")).bufferedReader().use { it.readText() })
    private fun JSONArray.rows() = List(length()) { getJSONObject(it) }
    private fun JSONArray.ranges() = List(length()) { getJSONArray(it).let { range -> range.getInt(0) until range.getInt(1) } }

    private fun checkPairs(name: String, count: Int) {
        val pairs = fixture(name).getJSONArray("pairs").rows()
        assertEquals(count, pairs.size)
        for (pair in pairs) {
            val old = pair.getString("old")
            val new = pair.getString("new")
            var oldEnd = 0
            var newEnd = 0
            val changes = WordDiff.diff(old, new).map { change ->
                val text = if (change.kind == WordDiff.Kind.Removed) old.substring(oldEnd, oldEnd + change.length)
                    else new.substring(newEnd, newEnd + change.length)
                if (change.kind != WordDiff.Kind.Removed) newEnd += change.length
                if (change.kind == WordDiff.Kind.Removed) oldEnd += change.length
                if (change.kind == WordDiff.Kind.Common) oldEnd += change.length
                listOf(when (change.kind) { WordDiff.Kind.Common -> 0; WordDiff.Kind.Added -> 1; WordDiff.Kind.Removed -> -1 }, change.count, text)
            }
            val expected = pair.getJSONArray("changes").let { all ->
                List(all.length()) { index -> all.getJSONArray(index).let { listOf(it.getInt(0), it.getInt(1), it.getString(2)) } }
            }
            assertEquals("$old -> $new", expected, changes)
            val emphasis = pair.optJSONObject("emphasis")?.let {
                LineEmphasis(it.getJSONArray("deletion").ranges(), it.getJSONArray("addition").ranges())
            }
            assertEquals("$old -> $new", emphasis, LineEmphasis.of(old, new))
        }
    }

    @Test fun `corpus pairs match jsdiff and Pierre`() = checkPairs("words", 73)

    @Test fun `random pairs match jsdiff and Pierre`() = checkPairs("fuzz", 2400)

    private val types = fixture("filetypes").getJSONObject("types")

    private fun DiffFile.words() = emphasis({ types.fileLanguage(path) == null && (oldPath == null || types.fileLanguage(oldPath) == null) })

    private fun JSONObject.kind() = when (getString("type")) { "change-deletion" -> '-'; "change-addition" -> '+'; else -> ' ' }

    @Test fun `patches get the spans the web draws`() {
        for (patch in fixture("patches").getJSONArray("patches").rows()) {
            val name = patch.getString("name")
            val file = parseUnifiedDiff(patch.getString("patch")).first()
            val words = file.words()
            for (line in patch.getJSONArray("lines").rows()) {
                val index = file.lines.indexOfFirst { it.kind == line.kind() && it.number == line.getInt("number") }
                assertEquals(name, line.getString("text"), file.lines[index].text)
                assertEquals("$name $line", line.getJSONArray("spans").ranges(), words[index].orEmpty())
            }
        }
    }

    @Test fun `a long file without a language gets none`() {
        val patches = fixture("patches").getJSONArray("patches").rows().associate { it.getString("name") to it.getString("patch") }
        fun count(name: String) = parseUnifiedDiff(patches.getValue(name)).first().words().size
        assertEquals(0, count("generated-1001-rows.txt"))
        assertEquals(998, count("generated-1000-rows.txt"))
        assertEquals(1000, count("generated-1001-rows.go"))
    }

    @Test fun `hidden tag before a changed word keeps ranges in shown text`() {
        val old = "\uDB40\uDC78old value"
        val new = "\uDB40\uDC78old changed"
        val emphasis = requireNotNull(LineEmphasis.of(old, new))
        assertEquals("value", old.substring(emphasis.deletion.single()))
        assertEquals("changed", new.substring(emphasis.addition.single()))
        assertEquals("value", shownText(old).substring(emphasis.deletion.single()))
    }

    @Test fun `emphasis stops at the file work limit`() {
        val deletion = "a!".repeat(500)
        val addition = "b?".repeat(500)
        val patch = buildString {
            append("--- a/file.txt\n+++ b/file.txt\n@@ -1,500 +1,500 @@\n")
            repeat(500) { append('-').append(deletion).append('\n') }
            repeat(500) { append('+').append(addition).append('\n') }
        }
        val file = parseUnifiedDiff(patch).single()
        var steps = 0L
        var lastStep = 0
        val words = file.emphasis({ false }) {
            steps += it
            lastStep = it
        }
        val firstDeletion = file.lines.indexOfFirst { it.kind == '-' }
        val lastDeletion = file.lines.indexOfLast { it.kind == '-' }
        val firstAddition = file.lines.indexOfFirst { it.kind == '+' }
        val lastAddition = file.lines.indexOfLast { it.kind == '+' }
        assertTrue(words.containsKey(firstDeletion))
        assertTrue(words.containsKey(firstAddition))
        assertFalse(words.containsKey(lastDeletion))
        assertFalse(words.containsKey(lastAddition))
        assertTrue(steps > 10_000_000L)
        assertTrue(steps <= 10_000_000L + lastStep)
    }

    @Test fun `side-by-side rows match the web`() {
        val patches = fixture("rows").getJSONArray("patches").rows()
        assertTrue(patches.any { it.getString("name") == "rows/realign-three-to-one.patch" })
        for (patch in patches) {
            val file = parseUnifiedDiff(patch.getString("patch")).first()
            // The web joins a side's missing rows into one buffer, up to a line both sides have.
            fun column(side: (SplitRow) -> Int?, number: (DiffLine) -> Int?) = buildList {
                for (row in file.splitRows()) {
                    val line = side(row)?.let(file.lines::get)
                    if (line?.kind == '@') continue
                    val before = lastOrNull()
                    when {
                        line != null -> add(line.kind to number(line))
                        before?.first == 'b' -> this[lastIndex] = 'b' to before.second!! + 1
                        else -> add('b' to 1)
                    }
                }
            }
            fun golden(side: String) = patch.getJSONObject("split").getJSONArray(side).rows().map {
                if (it.has("buffer")) 'b' to it.getInt("buffer") else it.kind() to it.getInt("number")
            }
            assertEquals(patch.getString("name"), golden("deletions"), column(SplitRow::left, DiffLine::oldNumber))
            assertEquals(patch.getString("name"), golden("additions"), column(SplitRow::right, DiffLine::newNumber))
        }
    }

    @Test fun `a missing newline does not split a change`() {
        val file = parseUnifiedDiff("--- a/a.kt\n+++ b/a.kt\n@@ -1 +1 @@\n-val a = 1\n\\ No newline at end of file\n+val a = 2\n\\ No newline at end of file\n").single()
        assertEquals(listOf(SplitRow(0, 0), SplitRow(1, 3)), file.splitRows())
        assertEquals(mapOf(1 to listOf(8..8), 3 to listOf(8..8)), file.words())
    }
}
