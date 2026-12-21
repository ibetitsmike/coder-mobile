package com.coder.agents.git

import com.coder.agents.chats.DiffRef
import com.coder.agents.conversation.ConversationRequests
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class GitFeedTest {
    private val requests = ConversationRequests("https://coder.example.com/".toHttpUrl(), "chat")

    @Test fun `only a keyless primary omits both remote selectors`() {
        assertEquals("https://coder.example.com/api/v2/chats/chat/diff", requests.diffUrl(DiffRef("", "")).toString())
        val branch = requests.diffUrl(DiffRef("", "fix/branch#1"))
        assertEquals("", branch.queryParameter("origin"))
        assertEquals("fix/branch#1", branch.queryParameter("branch"))
        val origin = requests.diffUrl(DiffRef("git@example.org:org/repo?name=x&branch=y", ""))
        assertEquals(2, origin.querySize)
        assertEquals("git@example.org:org/repo?name=x&branch=y", origin.queryParameter("origin"))
        assertEquals("", origin.queryParameter("branch"))
    }

    @Test fun `only changes replace the initial snapshot and clean repos remain selectable until removed`() {
        val empty = WorkingTree()
        val initial = empty.changed("""{"type":"changes","repositories":[{"repo_root":"/b","branch":"dev","unified_diff":"one"},
            {"repo_root":"/clean"},{"repo_root":"/a","unified_diff":"two"}]}""")
        assertTrue(initial.received)
        assertEquals(listOf("/a", "/b"), initial.repositories.keys.toList())
        val update = initial.changed("""{"type":"changes","repositories":[{"repo_root":"/b","branch":"main"}]}""")
        assertEquals("two", update.repositories.getValue("/a").diff)
        assertEquals(LocalRepository("/b", "main", null, ""), update.repositories["/b"])
        assertEquals("one", initial.repositories.getValue("/b").diff)
        val reconnect = update.copy(received = false)
        for (invalid in listOf("{", "{}", """{"type":"error"}""", """{"type":"changes","repositories":[{}]}""")) {
            assertSame(reconnect, reconnect.changed(invalid))
        }
        val replaced = reconnect.changed("""{"type":"changes","repositories":[{"repo_root":"/a"}]}""")
        assertEquals(setOf("/a"), replaced.repositories.keys)
        val removed = replaced.changed("""{"type":"changes","repositories":[{"repo_root":"/a","removed":true}]}""")
        assertTrue(removed.repositories.isEmpty())
        assertFalse("/a" in removed.everDirty)
        assertTrue(removed.changed("""{"type":"changes","repositories":[{"repo_root":"/a"}]}""").repositories.isEmpty())
        assertTrue(reconnect.changed("""{"type":"changes"}""").repositories.isEmpty())
    }
}
