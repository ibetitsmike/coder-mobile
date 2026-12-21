package com.coder.agents.conversation

import com.coder.agents.git.DiffLine
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ToolDiffTest {
    @Test fun `matching server result wins even when empty and missing paths get only their own edits`() {
        val args = JSONObject("""{"files":[
            {"path":"one","edits":[{"old_text":"x","new_text":"y"}]},
            {"path":"two","edits":[{"search":"b","replace":"c"}]},
            {"path":"three","edits":[{"old_text":"z","new_text":""}]}
        ]}""")
        val result = JSONObject("""{"files":[
            {"path":"two","diff":""},
            {"path":"one","diff":"--- a/one\n+++ b/one\n@@ -5 +6,2 @@\n--- body\n+++ line\n+other\n"}
        ]}""")
        val files = fileChanges("edit_files", args, result, false)
        assertEquals(listOf(2, 0, 0), files.map { it.additions })
        assertEquals(listOf(1, 0, 1), files.map { it.deletions })
        assertEquals(DiffLine('-', "-- body", oldNumber = 5), files.first().lines[1])
        assertEquals(DiffLine('+', "other", newNumber = 7), files.first().lines.last())
        assertTrue(files[1].lines.isEmpty())
        assertTrue(fileChanges("edit_files", args, result, true).all { it.lines.isEmpty() })
    }

    @Test fun `writing trims content and never mistakes a line starting with two pluses for a patch header`() {
        val args = JSONObject("""{"path":" file.txt ","content":"\n++ hi\n\nlast\n"}""")
        val file = fileChanges("write_file", args, null, false).single()
        assertEquals(3, file.additions)
        assertEquals("file.txt", file.path)
        assertEquals(DiffLine('+', "", newNumber = 2), file.lines[1])
        assertTrue(fileChanges("write_file", args, null, true).single().lines.isEmpty())
    }

    private fun snippets(vararg edits: Pair<String, String>): List<DiffLine> {
        val items = JSONArray()
        for ((before, after) in edits) items.put(JSONObject().put("old_text", before).put("new_text", after))
        val entry = JSONObject().put("path", "/src/app.kt").put("edits", items)
        val args = JSONObject().put("files", JSONArray().put(entry))
        return fileChanges("edit_files", args, null, false).single().lines
    }

    @Test fun `adjacent edits never correlate and deletion shifts only old offsets`() {
        val lines = snippets("same\n" to "same\n", "a\nb\n" to "", "c" to "c\na\nb\n")
        assertEquals(listOf(
            DiffLine('-', "a", oldNumber = 2), DiffLine('-', "b", oldNumber = 3),
            DiffLine('-', "c", oldNumber = 4), DiffLine('+', "c", newNumber = 2),
            DiffLine('+', "a", newNumber = 3), DiffLine('+', "b", newNumber = 4),
        ), lines)
    }

    @Test fun `changed ends do not swallow shared middle lines or invent a final blank row`() {
        val lines = snippets("one\r\nmid\r\nlast\r\n" to "start\r\nmore\r\nmid\r\nend\r\n")
        assertEquals("-++ -+", lines.map { it.kind }.joinToString(""))
        assertEquals(DiffLine(' ', "mid", 2, 3), lines[3])
        assertEquals(DiffLine('+', "end", newNumber = 4), lines.last())
    }

    @Test fun `large unequal inputs keep common ends without allocating a quadratic table`() {
        val lines = snippets("first\n" + "gone\n".repeat(65_536) + "last" to
            "first\n" + "next\n".repeat(65_536) + "last")
        assertEquals(131_074, lines.size)
        assertEquals(DiffLine(' ', "first", 1, 1), lines.first())
        assertEquals(DiffLine(' ', "last", 65_538, 65_538), lines.last())
    }
}
