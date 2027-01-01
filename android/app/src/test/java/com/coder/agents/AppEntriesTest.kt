package com.coder.agents

import com.coder.agents.assistant.assistantTitle
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.named
import com.coder.agents.ui.ChatSelection
import com.coder.agents.ui.HomeSection
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import org.junit.Assert.*
import org.junit.Test
import java.time.Instant

@OptIn(ExperimentalCoroutinesApi::class)
class AppEntriesTest {
    private val entries = AppEntries()
    private val selection = ChatSelection()

    private fun held(result: CompletableDeferred<HomeChat>) : suspend (String?) -> HomeChat? = {
        withContext(NonCancellable) { result.await() }
    }

    @Test fun `new chat opens once after account setup without discarding previous selection`() {
        selection.open("previous")
        selection.section = HomeSection.Settings
        entries.receive("com.coder.agents.NEW_CHAT")
        entries.receive("android.intent.action.MAIN")
        assertFalse(selection.creating)
        entries.open(selection)
        assertEquals(HomeSection.Agents, selection.section)
        assertTrue(selection.creating)
        assertEquals("previous", selection.chatId)
        selection.creating = false
        entries.open(selection)
        assertFalse(selection.creating)
    }

    @Test fun `the voice tile opens a new chat`() {
        selection.section = HomeSection.Settings
        entries.receive("com.coder.agents.VOICE")
        assertEquals(Shortcut.Voice, entries.pending)
        entries.open(selection)
        assertEquals(HomeSection.Agents, selection.section)
        assertTrue(selection.creating)
        assertNull(entries.pending)
    }

    @Test fun `a chat named by an assistant opens once found, and otherwise shows the search`() {
        val target = NamedChat.from("com.coder.agents.OPEN_NAMED_CHAT", " Fork maintainer ")!!
        assertEquals("Fork maintainer", target.name)
        assertNull(NamedChat.from("com.coder.agents.OPEN_NAMED_CHAT", " "))
        assertNull(NamedChat.from("android.intent.action.VIEW", "Fork maintainer"))
        selection.section = HomeSection.Settings
        entries.receive(target)
        entries.open(selection)
        assertEquals("Fork maintainer", selection.requestedSearch)
        assertNull(selection.chatId)
        selection.requestedSearch = null
        entries.receive(target)
        entries.open(selection, "chat")
        assertEquals("chat", selection.chatId)
        assertNull(selection.requestedSearch)
    }

    @Test fun `a name means one chat, by its whole title before a part of it`() {
        fun chat(id: String, title: String) = ChatSummary(id, title, ChatStatus.Waiting, Instant.EPOCH)
        val rows = listOf(chat("1", "Fork maintainer"), chat("2", "Fork maintainer notes"), chat("3", "Release"))
        assertEquals("1", rows.named("fork MAINTAINER ")?.id)
        assertEquals("3", rows.named("rele")?.id)
        assertNull(rows.named("fork"))
        assertNull(rows.named("missing"))
        assertNull((rows + chat("4", "Release")).named("release"))
    }

    @Test fun `a long title the report shortened still names its chat`() {
        val chat = ChatSummary("1", "Plan the next release ".repeat(10), ChatStatus.Waiting, Instant.EPOCH)
        val name = NamedChat.from("com.coder.agents.OPEN_NAMED_CHAT", assistantTitle(chat.title))!!.name
        assertEquals("1", listOf(chat).named(name)?.id)
    }

    @Test fun `latest valid destination wins and sign out drops pending navigation`() {
        entries.receive("com.coder.agents.NEW_CHAT")
        entries.receive("com.coder.agents.WORKSPACES")
        entries.open(selection)
        assertEquals(HomeSection.Workspaces, selection.section)
        assertFalse(selection.creating)
        entries.receive("com.coder.agents.NEW_CHAT")
        entries.clear()
        entries.open(selection)
        assertEquals(HomeSection.Workspaces, selection.section)
        assertNull(entries.pending)
    }

    @Test fun `external chat actions must resolve to a current account row before navigation`() {
        val key = "a".repeat(64)
        val action = "com.coder.agents.OPEN.$key"
        selection.section = HomeSection.Workspaces
        entries.receive(action)
        assertEquals(key, (entries.pending as ChatRoute).key)
        entries.open(selection)
        assertNull(selection.chatId)
        assertEquals(HomeSection.Workspaces, selection.section)
        entries.receive(action)
        entries.open(selection, "chat-1")
        assertEquals("chat-1", selection.chatId)
        assertEquals(HomeSection.Agents, selection.section)
        assertNull(entries.pending)
    }

    @Test fun `alert routes are opaque navigation keys and do not accept broadcast actions`() {
        val key = "00000000-0000-4000-8000-000000000001"
        entries.receive(AlertRoute.prefix + key + ":stop")
        assertNull(entries.pending)
        entries.receive(AlertRoute.prefix + "chat-1")
        assertNull(entries.pending)
        entries.receive(AlertRoute.prefix + key)
        assertEquals(key, (entries.pending as AlertRoute).key)
        entries.open(selection)
        assertNull(selection.chatId)
        entries.receive(AlertRoute.prefix + key)
        entries.open(selection, "owned-chat")
        assertEquals("owned-chat", selection.chatId)
        assertNull(entries.pending)
    }

    @Test fun `home chat ids keep their own account and chat`() {
        val target = HomeChat.from("chat:account:chat:part")!!
        assertEquals("account", target.account)
        assertEquals("chat:part", target.chat)
        for (bad in listOf(null, "", "chat:account", "chat::chat", "chat:account:", "other:account:chat")) {
            assertNull(HomeChat.from(bad))
        }
    }

    @Test fun `a home chat entry opens the chat in its shortcut id`() {
        entries.receive(HomeChat.from("chat:account:c1"))
        entries.open(selection, "resolved-chat")
        assertEquals("c1", selection.chatId)
        assertNull(entries.pending)
    }

    @Test fun `a share opens the chat it was sent to, or a new one`() {
        val share = IncomingShare("text", emptyList(), "chat:account:c1")
        entries.receive(share)
        entries.open(selection, "c1")
        assertEquals("c1" to false, selection.chatId to selection.creating)
        entries.receive(share)
        entries.open(selection)
        assertTrue(selection.creating)
    }

    @Test fun `a link opens a chat, a workspace or a new chat`() {
        val id = "9e1f6c2a-3b4d-4e5f-8a7b-1c2d3e4f5a6b"
        fun link(value: String) = AppLink.from("com.coder.mobile://$value")
        assertEquals(AppLink.Chat(id), link("chat/$id"))
        assertEquals(AppLink.Workspace(id), link("workspace/$id/"))
        assertEquals(AppLink.NewChat(), link("new-chat"))
        assertEquals(AppLink.Agents, link("agents"))
        assertEquals(AppLink.Agents, link("agents?other=1&prompt=%20"))
        for (bad in listOf("chat", "chat/", "chat/1", "chat/$id/x", "chat/..", "oauth2/callback?code=1", "agents/x", "")) assertNull(bad, link(bad))
        assertNull(AppLink.from("coder-ios://chat/$id"))
        assertNull(AppLink.from(null))
        entries.receive(link("workspace/$id"))
        entries.open(selection)
        assertEquals(HomeSection.Workspaces to id, selection.section to selection.workspaceId)
        entries.receive(link("chat/$id"))
        entries.open(selection)
        assertEquals(HomeSection.Agents to id, selection.section to selection.chatId)
        assertFalse(selection.creating)
        entries.receive(link("new-chat"))
        entries.open(selection)
        assertTrue(selection.creating)
        assertNull(entries.pending)
    }

    @Test fun `a new chat link reads its parameters as the web does`() {
        val build = "9e1f6c2a-3b4d-4e5f-8a7b-1c2d3e4f5a6b"
        fun prompt(query: String) = (AppLink.from("com.coder.mobile://agents?$query") as AppLink.NewChat).prompt
        assertEquals("Summarize my open PRs!", prompt("prompt=Summarize+my+open+PRs%21"))
        assertEquals("1+1", prompt("prompt=1%2B1"))
        assertEquals("100%", prompt("prompt=100%25"))
        assertEquals("50% off%zz", prompt("prompt=50%+off%zz"))
        assertEquals("line\nline", prompt("prompt=line%0Aline"))
        assertEquals("  padded  ", prompt("prompt=%20%20padded%20%20"))
        assertEquals("a=b", prompt("prompt=a=b"))
        assertEquals("first", prompt("prompt=first&prompt=second"))
        assertEquals("\uD83D\uDE80 launch", prompt("prompt=%F0%9F%9A%80%20launch"))
        assertEquals(AppLink.NewChat("hi", build), AppLink.from("com.coder.mobile://agents?debug_workspace_build=$build&prompt=hi"))
        assertEquals(AppLink.NewChat("hi"), AppLink.from("com.coder.mobile://agents?debug_workspace_build=nope&prompt=hi"))
    }

    @Test fun `an alert stays pending when an older shortcut lookup finishes`() = runTest {
        val entries = AppEntries(this)
        val result = CompletableDeferred<HomeChat>()
        entries.dispatch("chat:account:old", held(result))
        runCurrent()
        val alert = AlertRoute.from(AlertRoute.prefix + "00000000-0000-4000-8000-000000000002")!!
        entries.dispatch(alert)
        result.complete(HomeChat("account", "old"))
        runCurrent()
        assertSame(alert, entries.pending)
    }

    @Test fun `a second shortcut wins over the first`() = runTest {
        val entries = AppEntries(this)
        val first = CompletableDeferred<HomeChat>()
        val second = CompletableDeferred<HomeChat>()
        entries.dispatch("chat:account:first", held(first))
        runCurrent()
        entries.dispatch("chat:account:second", held(second))
        runCurrent()
        first.complete(HomeChat("account", "first"))
        runCurrent()
        assertNull(entries.pending)
        second.complete(HomeChat("account", "second"))
        runCurrent()
        assertEquals("second", (entries.pending as HomeChat).chat)
    }

    @Test fun `a second shortcut wins when the first lookup finishes last`() = runTest {
        val entries = AppEntries(this)
        val first = CompletableDeferred<HomeChat>()
        val second = CompletableDeferred<HomeChat>()
        entries.dispatch("chat:account:first", held(first))
        runCurrent()
        entries.dispatch("chat:account:second", held(second))
        runCurrent()
        second.complete(HomeChat("account", "second"))
        runCurrent()
        assertEquals("second", (entries.pending as HomeChat).chat)
        first.complete(HomeChat("account", "first"))
        runCurrent()
        assertEquals("second", (entries.pending as HomeChat).chat)
    }

    @Test fun `clear during a shortcut lookup leaves nothing pending`() = runTest {
        val entries = AppEntries(this)
        val result = CompletableDeferred<HomeChat>()
        entries.dispatch("chat:account:old", held(result))
        runCurrent()
        entries.clear()
        result.complete(HomeChat("account", "old"))
        runCurrent()
        assertNull(entries.pending)
    }

    @Test fun `a share keeps the chat it was picked for, and waits without one the app does not know`() = runTest {
        val entries = AppEntries(this)
        entries.dispatch(IncomingShare("text", emptyList(), "chat:other:c1")) { HomeChat.from(it) }
        runCurrent()
        val share = entries.pending as IncomingShare
        assertEquals("text", share.text)
        assertEquals("other", share.chat?.account)
        assertEquals("c1", share.chat?.chat)
        entries.dispatch(IncomingShare("text", emptyList(), "chat:other:c1")) { null }
        runCurrent()
        assertNull((entries.pending as IncomingShare).chat)
    }

    @Test fun `a shortcut lookup without another intent opens its chat`() = runTest {
        val entries = AppEntries(this)
        entries.dispatch("chat:account:chat") { HomeChat("account", "chat") }
        runCurrent()
        assertEquals("chat", (entries.pending as HomeChat).chat)
        entries.open(selection)
        assertEquals("chat", selection.chatId)
        assertNull(entries.pending)
    }

    @Test fun `unrecognized actions never open a destination`() {
        for (action in listOf(null, "", "NEW_CHAT", "com.coder.agents.OPEN.chat-1", "com.coder.agents.WORKSPACES ")) {
            entries.receive(action)
            assertNull(entries.pending)
        }
    }
}
