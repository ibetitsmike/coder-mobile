package com.coder.agents.conversation

import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import com.coder.agents.terminal.TerminalHost
import com.coder.agents.terminal.TerminalStatus
import com.coder.agents.terminal.TerminalTarget
import com.coder.agents.terminal.newTerminalToken
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import org.json.JSONArray
import org.junit.Assert.assertEquals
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

    private fun view(status: String = "running", archived: Boolean = false, agentConnected: Boolean = true) =
        ConversationView(
            record = ChatRecord("Chat", "running", archived, workspaceId, null, agent = agentId),
            workspace = BoundWorkspace("work", status = status,
                agents = mapOf(agentId to BoundAgent(agentId, "main", agentConnected, false,
                    if (agentConnected) "connected" else "connecting"))))

    private fun session() = Session(Account("https://coder.example.com/".toHttpUrl(), "client",
        "https://coder.example.com/".toHttpUrl(), "https://coder.example.com/".toHttpUrl(), "user", "demo",
        Tokens("access", "refresh")), OAuth(OkHttpClient.Builder().addInterceptor { throw java.io.IOException() }.build())) {}

    private fun terminals(store: Store, state: MutableStateFlow<ConversationView>, pty: Pty? = null,
        show: MutableList<PanelTab> = mutableListOf(), scope: TestScope? = null) = PanelTerminals(chatId, state,
        if (pty == null) ({ _, _ -> error("no host in this test") })
        else { title, target -> TerminalHost(title, target, session(), scope!!, pty) },
        store.read, store.write) { show.add(it) }

    private fun savedTabs(store: Store) = store.values["agents.right-panel-tabs.$chatId"]?.let { JSONArray(it) }

    private fun TestScope.settle() {
        advanceTimeBy(600)
        runCurrent()
    }

    @Test fun `decoding keeps unknown kinds and drops broken terminal entries`() {
        val saved = """[{"id":"terminal-abc","kind":"terminal","reconnectionToken":"tok","label":"Build"},
            {"id":"preview-1","kind":"preview","label":"Web","workspaceId":"w"},
            {"id":"terminal-x","kind":"terminal"},
            {"kind":"port","port":8080}]"""
        val (terminals, others) = decodePanelTabs(saved)
        assertEquals(listOf("terminal-abc"), terminals.map { it.id })
        assertEquals(listOf("preview", "terminal", "port"), others.map { it.optString("kind") })
        assertEquals(emptyList<PanelTerminalTab>(), decodePanelTabs("not json").first)
        assertEquals(emptyList<PanelTerminalTab>(), decodePanelTabs(null).first)
    }

    @Test fun `a write keeps the entries of kinds this app does not open`() {
        val store = Store()
        store.values["agents.right-panel-tabs.$chatId"] =
            """[{"id":"preview-1","kind":"preview","label":"Web","workspaceId":"w"}]"""
        val state = MutableStateFlow(view())
        val panel = terminals(store, state)
        panel.newTerminal()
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
        val state = MutableStateFlow(view())
        val show = mutableListOf<PanelTab>()
        val panel = terminals(store, state, show = show)
        panel.newTerminal()
        panel.newTerminal()
        val second = panel.tabs[1].id
        val third = panel.tabs[2].id
        panel.select(second)
        assertEquals(PanelTab.Terminal, show.last())
        panel.closeTerminal(second)
        assertEquals(third, panel.activeID)
        assertEquals(third, store.values["agents.last-active-tab.$chatId"])
        panel.closeTerminal(third)
        assertEquals(PanelTerminalTab.builtInID, panel.activeID)
        panel.closeTerminal(PanelTerminalTab.builtInID)
        assertEquals(PanelTab.Git, show.last())
        assertNull(panel.activeID)
    }

    @Test fun `the hidden built-in terminal reopens with its token`() {
        val store = Store()
        store.values["agents.default-terminal-hidden.$chatId"] = "true"
        store.values["agents.default-terminal-reconnection-token.$chatId"] = "kept"
        val panel = terminals(store, MutableStateFlow(view()))
        assertEquals(emptyList<PanelTerminalTab>(), panel.tabs)
        panel.newTerminal()
        assertEquals("false", store.values["agents.default-terminal-hidden.$chatId"])
        assertEquals(listOf(PanelTerminalTab.builtInID), panel.tabs.map { it.id })
        assertEquals("kept", panel.tabs.first().reconnectionToken)
        assertNull(savedTabs(store))
    }

    @Test fun `a manual close keeps the built-in token and an exit rotates it`() {
        val store = Store()
        val panel = terminals(store, MutableStateFlow(view()))
        panel.closeTerminal(PanelTerminalTab.builtInID)
        assertNull(store.values["agents.default-terminal-reconnection-token.$chatId"])
        assertEquals("true", store.values["agents.default-terminal-hidden.$chatId"])

        val exitStore = Store()
        val exitPanel = terminals(exitStore, MutableStateFlow(view()))
        exitPanel.closeTerminal(PanelTerminalTab.builtInID, shellExit = true)
        assertNotEquals(chatId, exitStore.values["agents.default-terminal-reconnection-token.$chatId"])
        assertEquals("true", exitStore.values["agents.default-terminal-hidden.$chatId"])
    }

    @Test fun `restart saves a new token for the built-in and user tabs`() {
        val store = Store()
        val state = MutableStateFlow(view())
        val panel = terminals(store, state)
        panel.newTerminal()
        val user = panel.tabs[1].id
        val userToken = panel.tabs[1].reconnectionToken
        panel.restartTerminal(user)
        val saved = savedTabs(store)!!
        assertEquals(user, saved.getJSONObject(0).optString("id"))
        assertNotEquals(userToken, saved.getJSONObject(0).optString("reconnectionToken"))
        panel.restartTerminal(PanelTerminalTab.builtInID)
        assertNotEquals(chatId, store.values["agents.default-terminal-reconnection-token.$chatId"])
    }

    @Test fun `a command app reuses its terminal tab`() {
        val store = Store()
        val panel = terminals(store, MutableStateFlow(view()))
        panel.openCommandApp("app1", "npm test", "Test")
        panel.openCommandApp("app1", "npm test", "Test")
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
        panel.newTerminal()
        panel.closeTerminal(PanelTerminalTab.builtInID)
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

    @Test fun `an exited shell closes its tab and leaves no socket open`() = runTest {
        val pty = Pty()
        val store = Store()
        val show = mutableListOf<PanelTab>()
        val panel = terminals(store, MutableStateFlow(view()), pty, show, this)
        val host = panel.host(panel.tabs.first())!!
        host.attach()
        settle()
        pty.open()
        runCurrent()
        assertEquals(TerminalStatus.Connected, host.status)
        pty.end(4000, "0")
        settle()
        assertTrue(host.status is TerminalStatus.Exited)
        assertTrue(pty.socket.closed || pty.socket.cancelled)
        assertEquals(PanelTab.Git, show.last())
        assertNotEquals(chatId, store.values["agents.default-terminal-reconnection-token.$chatId"])
        assertEquals("true", store.values["agents.default-terminal-hidden.$chatId"])
    }

    @Test fun `closing the tab cancels its socket`() = runTest {
        val pty = Pty()
        val panel = terminals(Store(), MutableStateFlow(view()), pty, scope = this)
        val host = panel.host(panel.tabs.first())!!
        host.attach()
        settle()
        pty.open()
        runCurrent()
        panel.closeTerminal(PanelTerminalTab.builtInID)
        runCurrent()
        assertTrue(pty.socket.cancelled)
    }
}
