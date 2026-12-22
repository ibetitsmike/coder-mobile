package com.coder.agents.conversation

import com.coder.agents.git.GitPanel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

// PanelPreviews: the saved tabs, their selection and their live web views.
class PreviewTabsTest {
    private val chatId = "c27b3f26"
    private val userId = "user"
    private val workspaceId = "11111111-1111-4111-8111-111111111111"
    private val agentId = "22222222-2222-4222-8222-222222222222"

    private class Store {
        val values = mutableMapOf<String, String?>()
        val written = mutableListOf<Pair<String, String?>>()
        val read: (String) -> String? = { values[it] }
        val write: (String, String?) -> Unit = { key, value ->
            written.add(key to value)
            if (value == null) values.remove(key) else values[key] = value
        }
    }

    private class Slot : PreviewWebViewSlot {
        var released = false
        override fun release() {
            released = true
        }
    }

    private fun target(title: String = "Storefront", slug: String = "preview--site", urlPath: String? = null) =
        AppPreviewTarget("tool-1", title, workspaceId, "main", slug, urlPath)

    private fun view(workspace: String = workspaceId, agent: String = "main") = ConversationView(
        record = ChatRecord("Chat", "running", false, workspace, null, agent = agentId),
        workspace = BoundWorkspace("work", ownerId = userId,
            agents = mapOf(agentId to BoundAgent(agentId, agent, true, false))))

    private fun savedTabs(store: Store) = store.values["agents.right-panel-tabs.$chatId"]?.let { JSONArray(it) }

    private fun previews(store: Store, state: MutableStateFlow<ConversationView>,
        panel: MutableStateFlow<GitPanel?> = MutableStateFlow(GitPanel()), enabled: Boolean = true) =
        PanelPreviews(chatId, state, panel, PanelPreviewSupport({ enabled }, { tab -> model(tab, Slot()) }),
            PanelTabs(chatId, state, store.read, store.write), userId, store.read, store.write)

    private fun model(tab: PanelPreviewTab, slot: Slot) = TestScope().let { scope ->
        val response = AppPreviewSignInResponse("https://app.example.com/", "https://app.example.com", "allow-scripts")
        PreviewModel(tab.target(), "https://coder.example.com/".toHttpUrl(), userId, { response }, { response },
            scope).also { it.slot = slot }
    }

    @Test fun `a preview write keeps the tabs of other kinds`() {
        val store = Store()
        store.values["agents.right-panel-tabs.$chatId"] =
            """[{"id":"terminal-abc","kind":"terminal","reconnectionToken":"tok","label":"Build"},
                {"kind":"port","port":8080}]"""
        val previews = previews(store, MutableStateFlow(view()))
        previews.open(target())
        val tabs = savedTabs(store)!!
        assertEquals(3, tabs.length())
        assertEquals("terminal", tabs.getJSONObject(0).optString("kind"))
        assertEquals("preview", tabs.getJSONObject(1).optString("kind"))
        assertEquals("port", tabs.getJSONObject(2).optString("kind"))
    }

    @Test fun `a saved preview tab restores with its fields`() {
        val store = Store()
        store.values["agents.right-panel-tabs.$chatId"] =
            """[{"id":"preview-abc","kind":"preview","label":"Web","workspaceId":"$workspaceId",
                "agentName":"main","slug":"preview--site","urlPath":"/index.html"}]"""
        val previews = previews(store, MutableStateFlow(view()))
        val tab = previews.active!!
        assertEquals("preview-abc", tab.id)
        assertEquals("Web", tab.label)
        assertEquals("/index.html", tab.urlPath)
        assertFalse(tab.opens(target(title = "Other", slug = "preview--other")))
        assertFalse(tab.opens(target(title = "Web again")))
        assertTrue(tab.opens(target(title = "Web again", urlPath = "/index.html")))
    }

    @Test fun `the same preview again takes the call title and shows its tab`() {
        val store = Store()
        val previews = previews(store, MutableStateFlow(view()))
        previews.open(target())
        val id = previews.active?.id
        previews.open(target(title = "Renamed"))
        assertEquals(1, previews.tabs.size)
        assertEquals(id, previews.active?.id)
        assertEquals("Renamed", previews.active?.label)
        assertEquals("Renamed", savedTabs(store)!!.getJSONObject(0).optString("label"))
        previews.open(target(title = "Docs", slug = "preview--docs"))
        assertEquals(2, previews.tabs.size)
    }

    @Test fun `closing the active tab picks the next neighbor, else the previous, else Summary`() {
        val store = Store()
        val shown = MutableStateFlow<GitPanel?>(GitPanel(tab = PanelTab.Summary))
        val previews = previews(store, MutableStateFlow(view()), shown)
        previews.open(target(slug = "preview--a"))
        val first = previews.active!!.id
        previews.open(target(slug = "preview--b"))
        val second = previews.active!!.id
        previews.close(first)
        assertEquals(second, previews.active?.id)
        assertEquals(second, store.values["agents.last-active-tab.$chatId"])
        previews.close(second)
        assertNull(previews.active)
        assertEquals(PanelTab.Summary, shown.value?.tab)
        assertEquals("summary", store.values["agents.last-active-tab.$chatId"])
        assertEquals(0, savedTabs(store)!!.length())
    }

    @Test fun `closing another tab keeps the active one`() {
        val store = Store()
        val previews = previews(store, MutableStateFlow(view()))
        previews.open(target(slug = "preview--a"))
        previews.open(target(slug = "preview--b"))
        val active = previews.active!!.id
        previews.close(previews.tabs.first().id)
        assertEquals(active, previews.active?.id)
    }

    @Test fun `tabs show only the chat's workspace, agent and experiment`() {
        val store = Store()
        val state = MutableStateFlow(view())
        val previews = previews(store, state)
        previews.open(target())
        assertEquals(1, previews.tabs.size)
        assertEquals(0, previews(store, MutableStateFlow(view()), enabled = false).tabs.size)
        assertEquals(0, previews(store, MutableStateFlow(view(workspace = "other"))).tabs.size)
        assertEquals(0, previews(store, MutableStateFlow(view(agent = "secondary"))).tabs.size)
        assertEquals(0, previews(store, MutableStateFlow(ConversationView())).tabs.size)
    }

    @Test fun `at most three previews keep a web view and the oldest drops`() = runTest {
        val store = Store()
        val state = MutableStateFlow(view())
        val slots = mutableListOf<Slot>()
        val response = AppPreviewSignInResponse("https://app.example.com/", "https://app.example.com", "allow-scripts")
        val previews = PanelPreviews(chatId, state, MutableStateFlow(GitPanel()),
            PanelPreviewSupport({ true }, { tab ->
                val slot = Slot()
                slots.add(slot)
                PreviewModel(tab.target(), "https://coder.example.com/".toHttpUrl(), userId, { response },
                    { response }, this).also { it.slot = slot }
            }), PanelTabs(chatId, state, store.read, store.write), userId, store.read, store.write)
        val tabs = (1..4).map { number ->
            previews.open(target(slug = "preview--tab$number"))
            previews.model(previews.active!!)!!
            previews.active!!
        }
        assertTrue(slots[0].released)
        assertFalse(slots[1].released)
        assertFalse(slots[2].released)
        assertFalse(slots[3].released)
        assertEquals(4, slots.size)
        // Showing the first again builds a fresh web view.
        previews.model(tabs[0])!!
        assertFalse(slots[4].released)
    }

    @Test fun `leaving the session releases every web view`() = runTest {
        val store = Store()
        val state = MutableStateFlow(view())
        val slot = Slot()
        val response = AppPreviewSignInResponse("https://app.example.com/", "https://app.example.com", "allow-scripts")
        val previews = PanelPreviews(chatId, state, MutableStateFlow(GitPanel()),
            PanelPreviewSupport({ true }, { tab ->
                PreviewModel(tab.target(), "https://coder.example.com/".toHttpUrl(), userId, { response },
                    { response }, this).also { it.slot = slot }
            }), PanelTabs(chatId, state, store.read, store.write), userId, store.read, store.write)
        previews.open(target())
        previews.model(previews.active!!)
        previews.disconnect()
        assertTrue(slot.released)
    }

    @Test fun `an archived chat writes nothing`() {
        val store = Store()
        val previews = previews(store, MutableStateFlow(view().let {
            it.copy(record = it.record?.copy(archived = true))
        }))
        previews.open(target())
        assertTrue(store.written.isEmpty())
    }
}
