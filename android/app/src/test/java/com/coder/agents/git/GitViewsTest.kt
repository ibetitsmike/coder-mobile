package com.coder.agents.git

import com.coder.agents.chats.ChatDiff
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.DiffRef
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class GitViewsTest {
    private val legacy = ChatDiff(DiffRef("", ""), "open", "https://example.org/org/repo/pull/4", 0, 1)
    private val pr = legacy.copy(ref = DiffRef("origin", "dev"))
    private val branch = pr.copy(ref = DiffRef("origin", "main"), state = "", url = null)
    private val repo = LocalRepository("/work/api", "dev", "origin", "patch")
    private val working = WorkingTree(mapOf(repo.root to repo))
    private val chat = ChatSummary("id", "Chat", ChatStatus.Waiting, Instant.EPOCH, diffs = listOf(branch, legacy, pr), primary = pr)

    @Test fun `only the primary can be keyless and a removed working repo falls back to the tracked primary`() {
        val views = GitViews(chat, working)
        assertEquals(listOf(branch.ref, pr.ref), views.remotes.keys.toList())
        assertEquals(GitView.Remote(pr.ref), views.resolve(null))
        val local = GitView.Working(repo.root)
        assertEquals(local, views.resolve(local))
        assertEquals(pr, views.tracked(repo))
        assertNull(views.tracked(repo.copy(origin = "unrelated")))
        assertEquals(GitView.Remote(pr.ref), GitViews(chat, WorkingTree()).resolve(local))
        assertEquals(GitView.Remote(legacy.ref), GitViews(chat.copy(primary = legacy), working).resolve(null))
        val noRemote = chat.copy(primary = null, diffs = listOf(legacy))
        assertEquals(local, GitViews(noRemote, working).resolve(GitView.Remote(pr.ref)))
        assertNull(GitViews(noRemote, WorkingTree()).resolve(null))
    }

    @Test fun `remote selection stays safe when sorted working changes arrive`() {
        val views = GitViews(chat, working.copy(repositories = sortedMapOf(repo.root to repo)))
        val selected = views.resolve(null)
        assertNull(views.local(selected))
        assertNull(views.local(null))
        assertEquals(pr, views.remote(selected))
        assertEquals(repo, views.local(GitView.Working(repo.root)))
    }

    @Test fun `repository labels show paths only and never URL credentials or query fragments`() {
        assertEquals("org/api", repoLabel("https://user:secret@example.org/org/api.git/?token=value#ref"))
        assertEquals("group/sub/repo", repoLabel("git@example.org:group/sub/repo.git"))
        assertEquals("org/api", repoLabel("ssh://git@example.org:2222/org/api.git"))
        assertNull(repoLabel("https://user:secret@example.org"))
        assertNull(repoLabel("https://invalid host/org/repo"))
    }
}
