package com.coder.agents.git

import com.coder.agents.chats.DiffRef
import com.coder.agents.conversation.ConversationRequests
import java.io.IOException
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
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

    @Test fun `a diff that needs the owner's sign-in names the provider and links only to its page`() {
        val origin = "https://coder.example.com/".toHttpUrl()
        fun signIn(url: String) = origin.remoteDiff("""{"chat_id":"chat","external_auth_required":{"provider_id":"github-test",
            "display_name":"GitHub","display_icon":"","authenticate_url":"$url"}}""", "chat")
        val page = "https://coder.example.com/external-auth/github-test"
        assertEquals(RemoteDiff(emptyList(), GitSignIn("GitHub", page.toHttpUrl())), signIn(page))
        for (other in listOf("https://other.example.com/external-auth/github-test", "http://coder.example.com/external-auth/github-test",
            "https://coder.example.com:8443/external-auth/github-test", "https://guest@coder.example.com/external-auth/github-test",
            "https://coder.example.com/external-auth/another-provider", "$page?redirect=https://other.example.com",
            "$page/../other", "https://coder.example.com/external-auth%2Fgithub-test", "")) {
            assertEquals(other, GitSignIn("GitHub", null), signIn(other).signIn)
        }
    }

    @Test fun `a server without the sign-in field sends the diff`() {
        val origin = "https://coder.example.com/".toHttpUrl()
        val diff = origin.remoteDiff("""{"chat_id":"chat","diff":"--- a/one.go\n+++ b/one.go\n@@ -1 +1 @@\n-a\n+b\n"}""", "chat")
        assertEquals(listOf("one.go"), diff.files.map { it.path })
        assertNull(diff.signIn)
        assertEquals(RemoteDiff(emptyList()), origin.remoteDiff("""{"chat_id":"chat"}""", "chat"))
        assertThrows(IOException::class.java) { origin.remoteDiff("""{"chat_id":"another"}""", "chat") }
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

    @Test fun `the last roots stay known until the next snapshot`() {
        val tree = WorkingTree().changed("""{"type":"changes","repositories":[{"repo_root":"/b","unified_diff":"one"}]}""")
        assertTrue(tree.lastKnownRoots.isEmpty())
        val away = tree.copy(connected = false, received = false)
        assertEquals(setOf("/b"), away.lastKnownRoots)
        assertEquals(setOf("/b"), away.changed("{}").lastKnownRoots)
        val empty = away.changed("""{"type":"changes","repositories":[]}""")
        assertTrue(empty.repositories.isEmpty())
        assertTrue(empty.lastKnownRoots.isEmpty())
        val previous = WorkingTree(previousRoots = setOf("/a"))
        assertEquals(setOf("/a"), previous.lastKnownRoots)
        assertTrue(previous.changed("""{"type":"changes","repositories":[]}""").previousRoots.isEmpty())
    }
}
