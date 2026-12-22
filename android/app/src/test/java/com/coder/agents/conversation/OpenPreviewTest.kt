package com.coder.agents.conversation

import com.coder.agents.R
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

// parseOpenPreviewResult and previewUnavailableReason (OpenPreviewTool.tsx).
class OpenPreviewTest {
    private fun result(title: String = "Storefront", workspace: String = "w1", agent: String = "main",
        slug: String = "preview--site", urlPath: String? = null): JSONObject {
        val row = JSONObject().put("title", title).put("workspace_id", workspace).put("agent_name", agent)
            .put("preview_slug", slug)
        urlPath?.let { row.put("url_path", it) }
        return row
    }

    @Test fun `a result keeps the web's fields and the tool id`() {
        val target = parseOpenPreviewResult(result(urlPath = "/index.html"), "tool-1")!!
        assertEquals("tool-1", target.id)
        assertEquals("Storefront", target.title)
        assertEquals("w1", target.workspaceId)
        assertEquals("main", target.agentName)
        assertEquals("preview--site", target.slug)
        assertEquals("/index.html", target.urlPath)
        assertNull(parseOpenPreviewResult(result(urlPath = "index.html"), "tool-1"))
        assertNull(parseOpenPreviewResult(result().put("url_path", JSONObject.NULL), "tool-1"))
    }

    @Test fun `a result without the web's fields is dropped`() {
        assertNull(parseOpenPreviewResult(null, "tool-1"))
        for (field in listOf("title", "workspace_id", "agent_name")) {
            val row = result()
            row.remove(field)
            assertNull(parseOpenPreviewResult(row, "tool-1"))
        }
        assertNull(parseOpenPreviewResult(result(slug = "site"), "tool-1"))
        assertNull(parseOpenPreviewResult(result().put("url_path", 3), "tool-1"))
    }

    @Test fun `a disguised or oversized title is dropped`() {
        assertNull(parseOpenPreviewResult(result(title = "Sto\u0000re"), "tool-1"))
        assertNull(parseOpenPreviewResult(result(title = "Sto\u202ere"), "tool-1"))
        assertNull(parseOpenPreviewResult(result(title = "Sto\u2028re"), "tool-1"))
        assertNull(parseOpenPreviewResult(result(title = "a".repeat(81)), "tool-1"))
        assertEquals(80, parseOpenPreviewResult(result(title = "a".repeat(80)), "tool-1")?.title?.length)
    }

    @Test fun `the reason rejects an mcp result, then another workspace or agent`() {
        val target = AppPreviewTarget("id", "Title", "w1", "main", "preview--site")
        assertEquals(R.string.preview_mcp_only, previewUnavailableReason(target, "w1", "main", "cfg"))
        assertEquals(R.string.preview_other_workspace, previewUnavailableReason(target, "w2", "main", null))
        assertEquals(R.string.preview_other_workspace, previewUnavailableReason(target, "w1", "other", null))
        assertNull(previewUnavailableReason(target, "w1", "main", null))
    }

    @Test fun `only the workspace owner may open a preview`() = runTest {
        val view = ConversationView(
            record = ChatRecord("Chat", "running", false, "w1", null, agent = "agent-id"),
            workspace = BoundWorkspace("work", ownerId = "someone-else",
                agents = mapOf("agent-id" to BoundAgent("agent-id", "main", true, false))))
        val access = previews(MutableStateFlow(view)).access(view)
        assertEquals(R.string.preview_owner_only, access?.unavailableReason)
        val owned = view.copy(workspace = view.workspace?.copy(ownerId = "user"))
        assertNull(previews(MutableStateFlow(owned)).access(owned)?.unavailableReason)
        assertEquals("w1", access?.workspaceId)
        assertEquals("main", access?.agentName)
    }

    @Test fun `a chat without a workspace, agent or experiment has no access`() = runTest {
        val view = ConversationView(record = ChatRecord("Chat", "running", false, "w1", null, agent = "agent-id"))
        assertNull(previews(MutableStateFlow(view)).access(view))
        val off = previews(MutableStateFlow(view()), enabled = false)
        assertNull(off.access(view()))
    }

    private fun view() = ConversationView(
        record = ChatRecord("Chat", "running", false, "w1", null, agent = "agent-id"),
        workspace = BoundWorkspace("work", ownerId = "user",
            agents = mapOf("agent-id" to BoundAgent("agent-id", "main", true, false))))

    private fun previews(state: MutableStateFlow<ConversationView>, enabled: Boolean = true) =
        PanelPreviews("chat", state, MutableStateFlow(null),
            PanelPreviewSupport({ enabled }, { tab -> previewModel(tab) }),
            PanelTabs("chat", state, { null }, { _, _ -> }), "user", { null }, { _, _ -> })

    private fun previewModel(tab: PanelPreviewTab): PreviewModel {
        val response = AppPreviewSignInResponse("https://app.example.com/", "https://app.example.com", "allow-scripts")
        return PreviewModel(tab.target(), "https://coder.example.com/".toHttpUrl(), "user", { response },
            { response }, kotlinx.coroutines.test.TestScope())
    }
}
