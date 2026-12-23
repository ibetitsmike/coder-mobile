package com.coder.agents.conversation

import com.coder.agents.chats.ChatStatus
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class RowInputsTest {
    private fun part(json: String) = JSONObject(json)
    private fun message(id: Long, role: String, vararg parts: JSONObject) = ChatMessage(id, role, JSONArray(parts.toList()).content(),
        draft = if (role == "user") ComposerDraft("Go") else null)
    private fun call(id: String, name: String) =
        part("""{"type":"tool-call","tool_name":"$name","tool_call_id":"$id","args":{"command":"ls"}}""")
    private fun result(id: String) = part("""{"type":"tool-result","tool_call_id":"$id","result":{}}""")
    private fun live(vararg parts: JSONObject) = parts.fold(MessageContent()) { content, next -> content.append(next, true) }

    private val model = ChatModel("m", "Model", "p", "Provider", listOf("low"), "low")
    private val view = ConversationView(
        history = ConversationState("c", listOf(message(5, "user", part("""{"type":"text","text":"Go"}"""))), emptyList(), false, 1),
        record = ChatRecord("title", ChatStatus.Running, false, null, null, ChatSettings.decode(JSONObject()), owned = true),
        composer = Composer(catalog = ModelCatalog(listOf(model), "m", false), connected = true),
    )

    private fun ConversationView.typed(text: String) = copy(composer = composer.copy(draft = composer.draft.copy(text = text)))
    private fun ConversationView.streamed(text: String) =
        copy(history = history!!.copy(version = history.version + 1, live = live(part("""{"type":"text","text":"$text"}"""))))

    @Test fun `typing and streaming leave a finished row alone`() {
        val before = view.forRows(live = false)
        assertEquals(before, view.typed("a").forRows(live = false))
        assertEquals(before, view.typed("ab").streamed("reply").forRows(live = false))
        assertNotEquals(before, view.copy(history = view.history!!.copy(status = ChatStatus.Waiting)).forRows(live = false))
        assertNotEquals(before, view.copy(notice = StreamNotice.Reconnecting).forRows(live = false))
        // Tool rows draw the icons of their MCP servers.
        val mcp = McpServers(listOf(McpServer("m", "Linear", false, true, false, true, "", "linear", "/icon/linear.svg")))
        assertEquals(mcp, view.copy(composer = view.composer.copy(mcp = mcp)).forRows(live = false).composer.mcp)
        assertNotEquals(view.streamed("a").forRows(live = true), view.streamed("ab").forRows(live = true))
    }

    @Test fun `a row offers editing exactly when the whole view does`() {
        val uploading = DraftFile(TestFile("text/plain"))
        val views = listOf(view, view.typed("text"), view.copy(composer = view.composer.copy(pending = Submission.Send)),
            view.copy(composer = view.composer.copy(draft = ComposerDraft(files = listOf(uploading)))),
            view.copy(composer = view.composer.copy(catalog = null)), view.beginHistory(5))
        assertEquals(listOf(true, true, false, false, false, false), views.map { it.historyDraft(5) != null })
        for (each in views) assertEquals(each.historyDraft(5), each.forRows(live = false).historyDraft(5))
    }

    @Test fun `only a row with an agent session reads what is still arriving`() {
        fun blocks(name: String) = message(6, "assistant", call("t", name)).content.blocks
        assertFalse(blocks("execute").readsLive)
        assertTrue(blocks("acp_wait_agent").readsLive)
    }

    @Test fun `live results reach only the rows they can change`() {
        val messages = listOf(message(6, "assistant", call("done", "execute")), message(7, "tool", result("done")),
            message(8, "assistant", call("open", "execute")))
        val transcript = Transcript(messages, ChatStatus.Running)
        val finished = messages[0].content.blocks
        val waiting = messages[2].content.blocks
        val first = transcript.tools(live(result("open")).results)
        val second = transcript.tools(live(result("open")).results)
        assertNotSame(first, second)
        assertSame(transcript.toolsFor(finished, first), transcript.toolsFor(finished, second))
        assertSame(second, transcript.toolsFor(waiting, second))
    }
}
