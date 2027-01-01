package com.coder.agents.conversation

import com.coder.agents.chats.ChatStatus
import com.coder.agents.git.GitPanel
import com.coder.agents.terminal.TerminalHost
import com.coder.agents.terminal.TerminalStatus
import com.coder.agents.terminal.TerminalTarget
import com.coder.agents.terminal.copyLimit
import com.coder.agents.testSession
import com.coder.agents.workspaces.BuildStatus
import java.io.IOException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class PanelTerminalsTest {
    private val workspaceId = "11111111-1111-4111-8111-111111111111"
    private val agentId = "22222222-2222-4222-8222-222222222222"
    private val chatId = "c27b3f26"

    private class Store {
        val values = mutableMapOf<String, String?>()
        val written = mutableListOf<Pair<String, String?>>()
        val read: (String) -> String? = { values[it] }
        val write: (String, String?) -> Unit = { key, value ->
            written.add(key to value)
            if (value == null) values.remove(key) else values[key] = value
        }
    }

    private class Pty : WebSocket.Factory {
        val requests = mutableListOf<Request>()
        lateinit var listener: WebSocketListener
        lateinit var socket: Socket

        override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
            requests.add(request)
            this.listener = listener
            return Socket(request).also { socket = it }
        }

        fun open() = listener.onOpen(socket, Response.Builder().request(requests.last()).protocol(Protocol.HTTP_1_1)
            .code(101).message("").build())

        fun end(code: Int, reason: String) = listener.onClosing(socket, code, reason)
    }

    private class Socket(val request: Request) : WebSocket {
        var closed = false
        var cancelled = false
        override fun request() = request
        override fun queueSize() = 0L
        override fun send(text: String) = true
        override fun send(bytes: ByteString) = true
        override fun close(code: Int, reason: String?): Boolean {
            closed = true
            return true
        }
        override fun cancel() {
            cancelled = true
        }
    }

    private fun view(status: BuildStatus = BuildStatus.Running, archived: Boolean = false, agentConnected: Boolean = true) =
        ConversationView(
            record = ChatRecord("Chat", ChatStatus.Running, archived, workspaceId, null, agent = agentId),
            workspace = BoundWorkspace("work", status = status,
                agents = mapOf(agentId to BoundAgent(agentId, "main", agentConnected, false,
                    if (agentConnected) "connected" else "connecting"))))

    private fun session() = testSession(ownThread = true) { throw IOException() }

    private fun terminals(store: Store, state: MutableStateFlow<ConversationView>, pty: Pty = Pty(),
        panel: MutableStateFlow<GitPanel?> = MutableStateFlow(GitPanel(tab = PanelTab.Terminal)), scope: TestScope = TestScope()) =
        PanelTerminals(chatId, state, panel, { title, target -> TerminalHost(title, target, session(), scope, pty) },
            SavedPanelTabs(chatId, state, store.read, store.write), store.read)

    private fun savedTabs(store: Store) = store.values["agents.right-panel-tabs.$chatId"]?.let { JSONArray(it) }

    private fun TestScope.settle() {
        advanceTimeBy(600)
        runCurrent()
    }

    @Test fun `broken and unknown entries give no tabs and survive a write`() {
        val store = Store()
        store.values["agents.right-panel-tabs.$chatId"] = """[{"id":"terminal-abc","kind":"terminal","reconnectionToken":"tok","label":"Build"},
            {"id":"terminal-x","kind":"terminal"}, {"id":"preview-x","kind":"preview"}, {"kind":"port","port":8080}, 7]"""
        val saved = SavedPanelTabs(chatId, MutableStateFlow(view()), store.read, store.write)
        assertEquals(listOf("terminal-abc"), saved.terminals.map { it.id })
        assertTrue(saved.previews.isEmpty())
        saved.save()
        val written = savedTabs(store)!!
        assertEquals(listOf("terminal", "terminal", "preview", "port"), List(written.length()) { written.getJSONObject(it).getString("kind") })
        store.values["agents.right-panel-tabs.$chatId"] = "not json"
        assertTrue(SavedPanelTabs(chatId, MutableStateFlow(view()), store.read, store.write).terminals.isEmpty())
    }

    @Test fun `a write keeps the entries of kinds this app does not open`() {
        val store = Store()
        store.values["agents.right-panel-tabs.$chatId"] =
            """[{"id":"preview-1","kind":"preview","label":"Web","workspaceId":"w"}]"""
        val state = MutableStateFlow(view())
        val panel = terminals(store, state)
        panel.create()
        val tabs = savedTabs(store)!!
        assertEquals(2, tabs.length())
        assertEquals("terminal", tabs.getJSONObject(0).optString("kind"))
        assertEquals("preview", tabs.getJSONObject(1).optString("kind"))
    }

    @Test fun `unlabeled tabs are named Terminal, Terminal 2 by position`() {
        val named = namedTerminals(listOf(PanelTerminalTab.builtIn("t"), PanelTerminalTab.make(),
            PanelTerminalTab.make(label = "Build"))) { n -> if (n == 1) "Terminal" else "Terminal $n" }
        assertEquals(listOf("Terminal", "Terminal 2", "Build"), named.map { it.label })
    }

    @Test fun `closing the active tab picks the next neighbor, else the previous, else Git`() {
        val store = Store()
        val shown = MutableStateFlow<GitPanel?>(GitPanel(tab = PanelTab.Terminal))
        val panel = terminals(store, MutableStateFlow(view()), panel = shown)
        panel.create()
        panel.create()
        val (_, second, third) = panel.tabs.map { it.id }
        panel.select(second)
        panel.close(second)
        assertEquals(third, panel.active?.id)
        assertEquals(third, store.values["agents.last-active-tab.$chatId"])
        panel.close(third)
        assertEquals(PanelTerminalTab.builtInId, panel.active?.id)
        assertEquals(PanelTab.Terminal, shown.value?.tab)
        panel.close(PanelTerminalTab.builtInId)
        assertEquals(PanelTab.Git, shown.value?.tab)
        assertEquals("git", store.values["agents.last-active-tab.$chatId"])
        assertNull(panel.active)
    }

    @Test fun `closing another tab keeps the active one`() {
        val panel = terminals(Store(), MutableStateFlow(view()))
        panel.create()
        val second = panel.tabs[1].id
        panel.close(PanelTerminalTab.builtInId)
        assertEquals(second, panel.active?.id)
    }

    @Test fun `a program copies only after the user allowed it, until the session ends`() = runTest {
        val host = TerminalHost("t", TerminalTarget(workspaceId, agentId, "token"), session(), backgroundScope, Pty())
        val copied = mutableListOf<String>()
        host.onCopy = { copied += it }
        host.programCopies("hidden")
        assertNull(host.copyRequest)
        host.attach()
        host.programCopies("x".repeat(copyLimit + 1))
        host.programCopies("")
        assertNull(host.copyRequest)
        host.programCopies("first")
        host.programCopies("second")
        assertEquals("second", host.copyRequest)
        assertTrue(copied.isEmpty())
        host.answerCopy(true)
        host.programCopies("third")
        assertEquals(listOf("second", "third"), copied)
        host.refresh()
        host.programCopies("fourth")
        host.detach()
        host.programCopies("hidden")
        assertEquals("fourth", copied.last())
        host.attach()
        host.restart("other")
        host.programCopies("fifth")
        assertEquals("fifth", host.copyRequest)
        host.answerCopy(false)
        host.programCopies("sixth")
        assertNull(host.copyRequest)
        assertEquals(listOf("second", "third", "fourth"), copied)
        host.close()
    }

    @Test fun `a new terminal shows its tab`() {
        val shown = MutableStateFlow<GitPanel?>(GitPanel(tab = PanelTab.Summary))
        val panel = terminals(Store(), MutableStateFlow(view()), panel = shown)
        panel.create()
        assertEquals(PanelTab.Terminal, shown.value?.tab)
        assertEquals(panel.tabs[1].id, panel.active?.id)
    }

    @Test fun `showing the terminals keeps the active tab and reopens a closed one`() {
        val store = Store()
        val shown = MutableStateFlow<GitPanel?>(null)
        val panel = terminals(store, MutableStateFlow(view()), panel = shown)
        panel.show()
        assertEquals(PanelTab.Terminal, shown.value?.tab)
        assertEquals(1, panel.tabs.size)
        panel.create()
        val second = panel.active?.id
        shown.value = null
        panel.show()
        assertEquals(PanelTab.Terminal, shown.value?.tab)
        assertEquals(second, panel.active?.id)
        panel.tabs.forEach { panel.close(it.id) }
        panel.show()
        assertEquals(listOf(PanelTerminalTab.builtInId), panel.tabs.map { it.id })
    }

    @Test fun `the hidden built-in terminal reopens with its token`() {
        val store = Store()
        store.values["agents.default-terminal-hidden.$chatId"] = "true"
        store.values["agents.default-terminal-reconnection-token.$chatId"] = "kept"
        val panel = terminals(store, MutableStateFlow(view()))
        assertEquals(emptyList<PanelTerminalTab>(), panel.tabs)
        panel.create()
        assertEquals("false", store.values["agents.default-terminal-hidden.$chatId"])
        assertEquals(listOf(PanelTerminalTab.builtInId), panel.tabs.map { it.id })
        assertEquals("kept", panel.tabs.first().reconnectionToken)
        assertNull(savedTabs(store))
    }

    @Test fun `a manual close keeps the built-in token and an exit rotates it`() {
        val store = Store()
        val panel = terminals(store, MutableStateFlow(view()))
        panel.close(PanelTerminalTab.builtInId)
        assertNull(store.values["agents.default-terminal-reconnection-token.$chatId"])
        assertEquals("true", store.values["agents.default-terminal-hidden.$chatId"])

        val exitStore = Store()
        val exitPanel = terminals(exitStore, MutableStateFlow(view()))
        exitPanel.close(PanelTerminalTab.builtInId, ended = true)
        assertNotEquals(chatId, exitStore.values["agents.default-terminal-reconnection-token.$chatId"])
        assertEquals("true", exitStore.values["agents.default-terminal-hidden.$chatId"])
    }

    @Test fun `restart saves a new token for the built-in and user tabs`() {
        val store = Store()
        val state = MutableStateFlow(view())
        val panel = terminals(store, state)
        panel.create()
        val user = panel.tabs[1].id
        val userToken = panel.tabs[1].reconnectionToken
        panel.restart(user)
        val saved = savedTabs(store)!!
        assertEquals(user, saved.getJSONObject(0).optString("id"))
        assertNotEquals(userToken, saved.getJSONObject(0).optString("reconnectionToken"))
        panel.restart(PanelTerminalTab.builtInId)
        assertNotEquals(chatId, store.values["agents.default-terminal-reconnection-token.$chatId"])
    }

    @Test fun `a command app reuses its terminal tab`() {
        val store = Store()
        val panel = terminals(store, MutableStateFlow(view()))
        panel.openApp("app1", "Test", "npm test")
        panel.openApp("app1", "Test", "npm test")
        val tabs = savedTabs(store)!!
        assertEquals(1, tabs.length())
        assertEquals("app1", tabs.getJSONObject(0).optString("sourceAppId"))
        assertEquals("Test", tabs.getJSONObject(0).optString("label"))
        assertEquals("npm test", tabs.getJSONObject(0).optString("initialCommand"))
        assertEquals("app1", panel.tabs[1].sourceAppId)
    }

    @Test fun `an archived chat writes nothing`() {
        val store = Store()
        val panel = terminals(store, MutableStateFlow(view(archived = true)))
        panel.create()
        panel.close(PanelTerminalTab.builtInId)
        assertTrue(store.written.isEmpty())
    }

    @Test fun `a tab's host is reused until the workspace or agent changes`() = runTest {
        val store = Store()
        val state = MutableStateFlow(view())
        val panel = terminals(store, state, Pty(), scope = this)
        val host = panel.host(panel.tabs.first())!!
        assertSame(host, panel.host(panel.tabs.first()))
        state.update { it.copy(record = it.record?.copy(workspaceId = "other-workspace")) }
        val next = panel.host(panel.tabs.first())!!
        assertNotEquals(host, next)
        assertSame(next, panel.host(panel.tabs.first()))
    }

    private fun TestScope.end(pty: Pty, host: TerminalHost) {
        host.attach()
        settle()
        pty.open()
        runCurrent()
        assertEquals(TerminalStatus.Connected, host.status)
        pty.end(4000, "0")
        settle()
        assertEquals(TerminalStatus.Exited(0), host.status)
        assertTrue(pty.socket.closed || pty.socket.cancelled)
    }

    @Test fun `a shell that ends closes its tab, but does not open a closed panel`() = runTest {
        val pty = Pty()
        val store = Store()
        store.values["agents.last-active-tab.$chatId"] = "terminal"
        val shown = MutableStateFlow<GitPanel?>(null)
        val panel = terminals(store, MutableStateFlow(view()), pty, shown, this)
        end(pty, panel.host(panel.tabs.first())!!)
        assertTrue(panel.tabs.isEmpty())
        assertNull(shown.value)
        assertEquals("git", store.values["agents.last-active-tab.$chatId"])
        assertNotEquals(chatId, store.values["agents.default-terminal-reconnection-token.$chatId"])
    }

    @Test fun `a command that ends keeps its tab, and Restart saves its new token`() = runTest {
        val pty = Pty()
        val store = Store()
        val panel = terminals(store, MutableStateFlow(view()), pty, scope = this)
        panel.openApp("app1", "Test", "npm test")
        val tab = panel.active!!
        val host = panel.host(tab)!!
        end(pty, host)
        assertEquals(tab.id, panel.active?.id)
        panel.restart(tab.id)
        val restarted = panel.active!!
        assertNotEquals(tab.reconnectionToken, restarted.reconnectionToken)
        assertSame(host, panel.host(restarted))
        settle()
        assertEquals(restarted.reconnectionToken, pty.requests.last().url.queryParameter("reconnect"))
        assertEquals(restarted.reconnectionToken, savedTabs(store)!!.getJSONObject(0).getString("reconnectionToken"))
        panel.disconnect()
    }

    @Test fun `a terminal stays connected while one of two windows shows it`() = runTest {
        val pty = Pty()
        val panel = terminals(Store(), MutableStateFlow(view()), pty, scope = this)
        val host = panel.host(panel.tabs.first())!!
        host.attach()
        settle()
        pty.open()
        runCurrent()
        host.attach()
        host.detach()
        advanceTimeBy(60_000)
        assertEquals(1, pty.requests.size)
        assertFalse(pty.socket.cancelled)
        host.detach()
        advanceTimeBy(60_000)
        assertTrue(pty.socket.cancelled)
    }

    @Test fun `leaving the session closes every socket`() = runTest {
        val pty = Pty()
        val panel = terminals(Store(), MutableStateFlow(view()), pty, scope = this)
        val host = panel.host(panel.tabs.first())!!
        host.attach()
        settle()
        pty.open()
        panel.disconnect()
        runCurrent()
        assertTrue(pty.socket.cancelled)
    }

    @Test fun `closing the tab cancels its socket`() = runTest {
        val pty = Pty()
        val panel = terminals(Store(), MutableStateFlow(view()), pty, scope = this)
        val host = panel.host(panel.tabs.first())!!
        host.attach()
        settle()
        pty.open()
        runCurrent()
        panel.close(PanelTerminalTab.builtInId)
        runCurrent()
        assertTrue(pty.socket.cancelled)
    }
}
