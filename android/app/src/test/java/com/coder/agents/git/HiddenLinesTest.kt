package com.coder.agents.git

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HiddenLinesTest {
    private val all = List(9) { it to OpenedLines(Int.MAX_VALUE / 2, Int.MAX_VALUE / 2) }.toMap()
    private fun numbered(range: IntRange) = range.joinToString("") { "line $it\n" }

    // One changed line, 150 lines into a file of 400.
    private val file = parseUnifiedDiff("diff --git a/f b/f\nindex 1..2 100644\n--- a/f\n+++ b/f\n" +
        "@@ -149,3 +149,4 @@ fun\n line 149\n-line 150\n+LINE 150\n+extra\n line 151\n").single()
    private val text = WorkspaceText(numbered(1..149) + "LINE 150\nextra\n" + numbered(151..400))

    @Test fun `the shared cases restore both sides or reject the file`() {
        val cases = JSONObject(javaClass.getResourceAsStream("/contracts/local-diff-lines.json")!!.reader().readText()).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val name = case.getString("name")
            val diff = parseUnifiedDiff(case.getString("patch")).single()
            val contents = WorkspaceText(case.getString("contents"))
            assertTrue(name, diff.expandable)
            assertEquals(name, !case.isNull("old"), diff.matches(contents))
            if (case.isNull("old")) continue
            val (full, hidden) = diff.expanded(contents, all)
            assertTrue(name, hidden.isEmpty())
            val old = full.lines.filter { it.oldNumber != null }
            val new = full.lines.filter { it.newNumber != null }
            assertEquals(name, WorkspaceText(case.getString("old")).lines, old.map { it.text })
            assertEquals(name, contents.lines, new.map { it.text })
            assertEquals(name, old.indices.map { it + 1 }, old.map { it.oldNumber })
            assertEquals(name, new.indices.map { it + 1 }, new.map { it.newNumber })
        }
    }

    @Test fun `each stretch says how many lines it hides and opens in steps`() {
        assertEquals(mapOf(0 to HiddenLines(0, 148, first = true, last = false), 6 to HiddenLines(1, null, first = false, last = true)),
            file.expanded(null, emptyMap()).second)
        assertTrue(file.matches(text))
        val (shown, hidden) = file.expanded(text, mapOf(0 to OpenedLines(fromEnd = 100), 1 to OpenedLines(fromStart = 100)))
        assertEquals(listOf(48, 149), hidden.values.map { it.count })
        assertEquals("The header stays above the lines that opened", '@', shown.lines[0].kind)
        assertEquals(DiffLine(' ', "line 49", 49, 49), shown.lines[1])
        assertEquals(DiffLine(' ', "line 251", 251, 252), shown.lines[shown.lines.size - 2])
        assertEquals("The quoted lines keep the file's numbers", "line 48\nline 49",
            file.expanded(text, all).first.reference(47, 48)!!.content)
        assertEquals(file.additions, shown.additions)
    }

    @Test fun `only text files with a visible change can open`() {
        fun diff(header: String) = parseUnifiedDiff("diff --git a/f b/f\n$header\n--- a/f\n+++ b/f\n@@ -1 +1 @@\n-a\n+b\n").single()
        assertTrue(diff("index 1..2 100644").expandable)
        assertFalse(diff("index 1..2 120000").expandable)
        assertFalse(diff("index 1..2 160000").expandable)
        assertFalse(parseUnifiedDiff("--- /dev/null\n+++ b/f\n@@ -0,0 +1 @@\n+a\n").single().expandable)
        assertFalse(parseUnifiedDiff("diff --git a/f b/g\nrename from f\nrename to g\n").single().expandable)
    }
}
