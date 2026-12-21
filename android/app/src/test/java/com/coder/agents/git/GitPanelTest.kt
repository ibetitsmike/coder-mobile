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

    @Test fun `back dismisses the current comment then file then panel without changing roots`() {
        val working = GitPanel(GitView.Working(repo.root))
        val diff = working.copy(path = file.path)
        val note = diff.copy(comment = LineComment(file.reference(2, 2)!!, "review"))
        assertEquals(diff, note.back())
        assertEquals(working, diff.back())
        assertNull(working.back())
        assertNull(GitPanel(target = file.path).back())
    }

    @Test fun `draft additions preserve previous text and references`() {
        val draft = ComposerDraft("First", model = "test", effort = "high")
        val note = LineComment(file.reference(2, 2)!!, "review")
        assertEquals(draft.copy(text = "First\n\nPrompt", comments = listOf(note.copy(position = 5))),
            draft.addComment(note).appendCommit("Prompt"))
        assertEquals("Prompt", ComposerDraft().appendCommit("Prompt").text)
    }
}
