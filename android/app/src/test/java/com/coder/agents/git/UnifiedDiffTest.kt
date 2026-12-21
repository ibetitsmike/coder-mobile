package com.coder.agents.git

import org.junit.Assert.*
import org.junit.Test

class UnifiedDiffTest {
    @Test fun `paired line numbers keep whitespace, literal headers and no newline markers`() {
        val patch = listOf("diff --git a/foo bar b/foo bar", "--- a/foo bar\t", "+++ b/foo bar\t",
            "@@ -1,2 +8,3 @@ function", " ", "--- x", "+++ y", "+  ok ", "\\ No newline at end of file",
            "@@ -5 +18 @@", " more").joinToString("\n")
        val file = parseUnifiedDiff(patch).single()
        assertEquals("foo bar", file.path)
        assertEquals("M", file.status)
        assertEquals(2, file.additions)
        assertEquals(1, file.deletions)
        assertEquals(listOf(DiffLine('@', "@@ -1,2 +8,3 @@ function"), DiffLine(' ', "", 1, 8),
            DiffLine('-', "-- x", 2), DiffLine('+', "++ y", null, 9), DiffLine('+', "  ok ", null, 10),
            DiffLine('\\', "\\ No newline at end of file"), DiffLine('@', "@@ -5 +18 @@"),
            DiffLine(' ', "more", 5, 18)), file.lines)
    }

    @Test fun `keeps first duplicate, original deletion path and rename without hunks`() {
        val files = parseUnifiedDiff("""
            --- /dev/null
            +++ b/lib/new.kt
            @@ -0,0 +1 @@
            +first
            --- a/lib/new.kt
            +++ b/lib/new.kt
            @@ -1 +1 @@
            -a
            +duplicate
            --- a/gone
            +++ /dev/null
            @@ -23 +0,0 @@
            -gone
            diff --git a/old b/new
            rename from old dir/file
            rename to new dir/file
            diff --git "a/\303\251.kt" "b/\303\251.kt"
            Binary files differ
        """.trimIndent())
        assertEquals(listOf("lib/new.kt", "gone", "new dir/file", "é.kt"), files.map { it.path })
        assertEquals(listOf("A", "D", "R", "M"), files.map { it.status })
        assertEquals("first", files.first().lines.last().text)
        assertEquals(23, files[1].lines.last().oldNumber)
        assertEquals("old dir/file", files[2].oldPath)
        assertTrue(files.last().lines.isEmpty())
    }

    @Test fun `empty context, rename metadata and binary paths stay scoped to their file`() {
        val files = parseUnifiedDiff("""
            diff --git a/before b/after
            rename from before
            rename to after
            --- a/before
            +++ b/after
            @@ -1,2 +1,3 @@
             x

            +y
            diff --git a/lib b/icon b/lib b/icon
            Binary files /dev/null and b/lib b/icon differ
            diff --git a/old.png b/old.png
            Binary files a/old.png and /dev/null differ
        """.trimIndent())
        assertEquals(listOf("after", "lib b/icon", "old.png"), files.map { it.path })
        assertEquals(listOf("R", "A", "D"), files.map { it.status })
        assertEquals(DiffLine(' ', "", 2, 2), files[0].lines[2])
        assertEquals(DiffLine('+', "y", null, 3), files[0].lines.last())
    }

    @Test fun `malformed counts cannot allocate large arrays or wrap line coordinates`() {
        assertTrue(parseUnifiedDiff("garbage\n@@ -1 +1 @@\n+x").isEmpty())
        assertTrue(parseUnifiedDiff("--- a/x\n").isEmpty())
        assertTrue(parseUnifiedDiff("+++ b/x\n@@ -1 +1 @@\n-y\n+z").isEmpty())
        val header = "--- a/a\n+++ b/a\n"
        for (range in listOf("0,1", "2147483647,2", "2147483648", "9".repeat(2000))) {
            assertTrue(parseUnifiedDiff("$header@@ -0,0 +$range @@\n+x").single().lines.isEmpty())
        }
        assertEquals(1, parseUnifiedDiff("$header@@ -0,0 +1,2147483647 @@\n+x").single().additions)
    }
}
