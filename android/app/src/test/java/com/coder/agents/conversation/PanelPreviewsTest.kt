package com.coder.agents.conversation

import com.coder.agents.R
import com.coder.agents.chats.ChatStatus
import com.coder.agents.git.GitPanel
import com.coder.agents.workspaces.BuildStatus
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.TestScope
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class PanelPreviewsTest {
    private val values = mutableMapOf<String, String?>()
    private val released = mutableListOf<String>()
    private val shown = MutableStateFlow<GitPanel?>(GitPanel(tab = PanelTab.Git))
    private var enabled = true
    private fun view(workspace: String = "w", agent: String = "main", owner: String = "me", archived: Boolean = false) = ConversationView(
        record = ChatRecord("Chat", ChatStatus.Running, archived, workspace, null, agent = "a"),
        workspace = BoundWorkspace("work", ownerId = owner, status = BuildStatus.Running, agents = mapOf("a" to BoundAgent("a", agent, true, false))))
    private val state = MutableStateFlow(view())
    private val saved by lazy { SavedPanelTabs("c", state, values::get, values::set) }
    private val support = PreviewSupport("me", { enabled }, {}) { target ->
        PreviewModel(target, "https://coder.example.com/".toHttpUrl(), "p", TestScope()) { _, _ -> error("not asked") }.also {
            it.slot = object : PreviewWebViewSlot { override fun release() { released += target.slug } }
        }
    }
    private val previews by lazy { PanelPreviews("c", state, shown, support, saved, values::get) }
    private fun target(slug: String, title: String = slug) = AppPreviewTarget(title, "w", "main", "preview--$slug")
    private fun kinds() = JSONArray(values["agents.right-panel-tabs.c"]).let { rows -> List(rows.length()) { rows.getJSONObject(it).getString("kind") } }

    @Test fun `opening shows the tab, and the same preview again only takes the new title`() {
        previews.open(target("a", "First"))
        assertEquals(PanelTab.Preview, shown.value?.tab)
        val tab = previews.active!!
        val model = previews.model(tab)
        previews.open(target("b"))
        previews.open(target("a", "Second"))
        assertEquals(listOf("Second", "b"), previews.tabs.map { it.target.title })
        assertEquals(tab.id, previews.active?.id)
        assertEquals(1, model.mount)
        assertSame(model, previews.model(previews.active!!))
        assertEquals(tab.id, values["agents.last-active-tab.c"])
    }

    @Test fun `terminals and previews never undo each other's writes`() {
        val terminals = PanelTerminals("c", state, shown, { _, _ -> error("no host") }, saved, values::get)
        previews.open(target("a"))
        terminals.create()
        previews.open(target("b"))
        assertEquals(listOf("terminal", "preview", "preview"), kinds())
        previews.close(previews.tabs.first().id)
        terminals.create()
        assertEquals(listOf("terminal", "terminal", "preview"), kinds())
        terminals.close(terminals.tabs.last().id)
        assertEquals(listOf("terminal", "preview"), kinds())
        val restored = SavedPanelTabs("c", state, values::get, values::set)
        assertEquals(saved.previews, restored.previews)
        assertEquals(saved.terminals, restored.terminals)
    }

    @Test fun `closing goes left, then right, then to Summary`() {
        listOf("a", "b", "c").forEach { previews.open(target(it)) }
        val (a, b, c) = previews.tabs
        previews.select(b.id)
        previews.close(b.id)
        assertEquals(a, previews.active)
        previews.close(a.id)
        assertEquals(c, previews.active)
        previews.close(c.id)
        assertNull(previews.active)
        assertEquals(PanelTab.Summary, shown.value?.tab)
        assertEquals("summary", values["agents.last-active-tab.c"])
    }

    @Test fun `only three web views live, and the least recently shown goes first`() {
        val tabs = listOf("a", "b", "c", "d").onEach { previews.open(target(it)) }.let { previews.tabs }
        val first = previews.model(tabs[0])
        previews.model(tabs[1])
        previews.model(tabs[2])
        previews.model(tabs[0])
        previews.model(tabs[3])
        assertEquals(listOf("preview--b"), released)
        assertSame(first, previews.model(tabs[0]))
        previews.close(tabs[0].id)
        previews.disconnect()
        assertEquals(setOf("preview--a", "preview--b", "preview--c", "preview--d"), released.toSet())
        assertNotSame(first, previews.model(tabs[1]))
    }

    @Test fun `refresh state survives a reload and reopen but not closing the tab`() {
        previews.open(target("a"))
        val tab = previews.active!!
        val refresh = previews.autoRefresh(tab)
        refresh.message("a")
        refresh.message("b")
        previews.open(target("a", "Second"))
        assertSame(refresh, previews.autoRefresh(previews.active!!))
        assertEquals(1, refresh.changes)
        refresh.close(code = PreviewAutoRefresh.unavailableCloseCode)
        previews.open(target("a"))
        assertSame(refresh, previews.autoRefresh(previews.active!!))
        assertEquals(PreviewAutoRefresh.Status.Watching, refresh.status)
        previews.close(tab.id)
        previews.open(target("a"))
        assertNotSame(refresh, previews.autoRefresh(previews.active!!))
    }

    @Test fun `tabs follow the workspace, its agent and the experiment, and stay saved`() {
        previews.open(target("a"))
        for (other in listOf(view(workspace = "other"), view(agent = "second"), ConversationView())) {
            state.value = other
            assertTrue(previews.tabs.isEmpty())
        }
        state.value = view()
        enabled = false
        assertTrue(previews.tabs.isEmpty())
        enabled = true
        assertEquals(1, previews.tabs.size)
    }

    @Test fun `only the owner opens previews of the chat's own workspace`() {
        assertNull(previews.blocked(target("a"), view()))
        assertEquals(R.string.preview_other_workspace, previews.blocked(target("a"), view(workspace = "other")))
        assertEquals(R.string.preview_other_workspace, previews.blocked(target("a"), view(agent = "second")))
        assertEquals(R.string.preview_owner_only, previews.blocked(target("a"), view(owner = "someone")))
    }

    @Test fun `live previews stay behind the current tab while its keyboard is focused`() {
        previews.open(target("current"))
        val current = previews.active!!
        val model = previews.model(current)
        previews.addPublished(listOf(liveMessage("new")), view(), typing = true)
        assertEquals(current.id, previews.active?.id)
        assertEquals(listOf("current", "new"), previews.tabs.map { it.target.slug.removePrefix("preview--") })
        assertEquals(0, model.mount)
        previews.addPublished(listOf(liveMessage("current", "Changed")), view(), typing = true)
        assertEquals("current", previews.active?.target?.title)
        assertEquals(0, model.mount)
    }

    @Test fun `a published preview gets a tab that waits until the reader selects it`() {
        previews.addPublished(listOf(liveMessage("new")), view(), typing = false)
        assertEquals(PanelTab.Git, shown.value?.tab)
        previews.addPublished(listOf(liveMessage("new", "Again")), view(), typing = false)
        val tab = previews.tabs.single()
        assertTrue(tab.waiting)
        assertEquals("Again", tab.target.title)
        assertEquals(saved.previews, SavedPanelTabs("c", state, values::get, values::set).previews)
        previews.select(tab.id)
        assertFalse(previews.active!!.waiting)
        assertFalse(SavedPanelTabs("c", state, values::get, values::set).previews.single().waiting)
    }

    @Test fun `a published preview waits too when it takes the place of a closed one`() {
        previews.open(target("current"))
        previews.addPublished(listOf(liveMessage("new")), view(), typing = false)
        assertEquals("current", previews.active?.target?.title)
        previews.close(previews.active!!.id)
        assertTrue(previews.active!!.waiting)
    }

    @Test fun `a preview the reader opened loads again when it is published again`() {
        previews.open(target("current"))
        val model = previews.model(previews.active!!)
        shown.value = GitPanel(tab = PanelTab.Git)
        previews.addPublished(listOf(liveMessage("current", "Changed")), view(), typing = false)
        assertEquals(1, model.mount)
        assertFalse(previews.active!!.waiting)
        assertEquals(PanelTab.Git, shown.value?.tab)
    }

    @Test fun `published previews of another workspace open nothing`() {
        previews.addPublished(listOf(liveMessage("other", workspace = "other")), view(), typing = false)
        assertTrue(previews.tabs.isEmpty())
    }

    @Test fun `published previews from an MCP server open nothing`() {
        previews.addPublished(listOf(liveMessage("mcp", mcpServer = "mcp-1")), view(), typing = false)
        assertTrue(previews.tabs.isEmpty())
    }

    private fun liveMessage(slug: String, title: String = slug, workspace: String = "w",
        mcpServer: String? = null): ChatMessage {
        val result = JSONObject().put("title", title).put("workspace_id", workspace).put("agent_name", "main")
            .put("preview_slug", "preview--$slug")
        val part = JSONObject().put("type", "tool-result").put("tool_call_id", "call").put("tool_name", "open_preview")
            .put("result", result)
        if (mcpServer != null) part.put("mcp_server_config_id", mcpServer)
        return ChatMessage(1, "tool", JSONArray().put(part).content())
    }

    @Test fun `an archived chat writes nothing`() {
        state.value = view(archived = true)
        previews.open(target("a"))
        assertTrue(values.isEmpty())
    }
}
