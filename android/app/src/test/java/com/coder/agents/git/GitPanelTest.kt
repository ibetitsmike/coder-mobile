package com.coder.agents.git

import com.coder.agents.conversation.ComposerDraft
import com.coder.agents.conversation.FileReference
import com.coder.agents.conversation.LineComment
import org.junit.Assert.*
import org.junit.Test

class GitPanelTest {
    private val repo = LocalRepository("/work/app", "main", null, """
        --- a/lib/code
        +++ b/lib/code
        @@ -11,2 +11,3 @@
        -old
        +  one
        +two
         more
    """.trimIndent())
    private val file = repo.files.single()

    @Test fun `card links prefer exact repo relative paths without guessing across roots`() {
        val tree = WorkingTree(mapOf(repo.root to repo))
        val panel = GitPanel(GitView.Working(repo.root), file.path)
        assertEquals(panel, tree.findFile("./lib/code"))
        assertEquals(panel, tree.findFile("/work/app/lib/code"))
        assertNull(tree.findFile("code"))
        val other = repo.copy(root = "/work/other")
        val two = tree.copy(repositories = tree.repositories + (other.root to other))
        assertNull(two.findFile("lib/code"))
        assertEquals(panel, two.findFile("/work/app/lib/code"))
    }

    @Test fun `reverse, cross-side and context selections use only the end image`() {
        assertNull(file.reference(0, 0))
        assertNull(file.reference(1, 77))
        assertEquals(FileReference(file.path, 11, 11, "old"), file.reference(3, 1))
        assertEquals(FileReference(file.path, 12, 12, "two"), file.reference(1, 3))
        val range = FileReference(file.path, 11, 13, "  one\ntwo\nmore")
        assertEquals(range, file.reference(4, 2))
        assertEquals(setOf(2, 3, 4), file.markedLines(listOf(LineComment(range))))
        assertEquals(emptySet<Int>(), file.markedLines(listOf(LineComment(range.copy(path = "other")))))
    }

    @Test fun `a comment keeps the side it was made on`() {
        val moved = parseUnifiedDiff("--- a/a.go\n+++ b/a.go\n@@ -10,4 +10,5 @@\n+first\n-old\n+new\n same\n+more\n last\n end\n").single()
        // Lines: header, +first, -old, +new, same, +more, last, end.
        val same = moved.reference(4, 4, old = true)!!
        assertEquals(FileReference("a.go", 11, 11, "same"), same)
        assertEquals(FileReference("a.go", 12, 12, "same"), moved.reference(4, 4, old = false))
        assertEquals(moved.reference(4, 4, old = false), moved.reference(4, 4))
        val before = moved.reference(2, 6, old = true)!!
        assertEquals(FileReference("a.go", 10, 12, "old\nsame\nlast"), before)
        assertEquals(before, moved.reference(6, 2, old = true))
        assertEquals(FileReference("a.go", 12, 14, "same\nmore\nlast"), moved.reference(4, 6, old = false))
        assertNull(moved.reference(5, 5, old = true))
        assertEquals(setOf(4), moved.markedLines(listOf(LineComment(same))))
        assertEquals(setOf(2, 4, 6), moved.markedLines(listOf(LineComment(before))))
    }

    @Test fun `back dismisses the current comment then file then panel without changing roots`() {
        val working = GitPanel(GitView.Working(repo.root))
        val diff = working.copy(path = file.path)
        val note = diff.copy(comment = LineComment(file.reference(2, 2)!!, "review"))
        assertEquals(diff, note.back())
        assertEquals(working, diff.back())
        assertNull(working.back())
        assertNull(GitPanel(target = file.path).back())
    }

    @Test fun `next goes through the files and starts again`() {
        val files = listOf(file, file.copy(path = "b.go"), file.copy(path = "c.go"))
        assertEquals("b.go", files.next(file.path))
        assertEquals(file.path, files.next("c.go"))
        assertNull(files.take(1).next(file.path))
    }

    @Test fun `draft additions preserve previous text and references`() {
        val draft = ComposerDraft("First", model = "test", effort = "high")
        val note = LineComment(file.reference(2, 2)!!, "review")
        assertEquals(draft.copy(text = "First\n\nPrompt", comments = listOf(note.copy(position = 5))),
            draft.addComment(note).appendCommit("Prompt"))
        assertEquals("Prompt", ComposerDraft().appendCommit("Prompt").text)
    }
}
