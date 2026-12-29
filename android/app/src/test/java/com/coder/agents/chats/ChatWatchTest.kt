package com.coder.agents.chats

import com.coder.agents.TestSocket
import com.coder.agents.answer
import com.coder.agents.testSession
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.Request
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatWatchTest {
    private fun frame(kind: String, edit: (JSONObject) -> Unit = {}): ChatWatch {
        val data = requireNotNull(javaClass.getResourceAsStream("/chat-watch/$kind.json"))
            .bufferedReader().use { JSONObject(it.readText()) }
        edit(data)
        return requireNotNull(decodeWatch(data.toString()))
    }

    @Test fun `watch reports its lifetime when cancelled`() = runBlocking {
        val states = mutableListOf<Boolean>()
        val firstConnection = CompletableDeferred<Unit>()
        val secondConnection = CompletableDeferred<Unit>()
        val firstOpened = CompletableDeferred<Unit>()
        val secondOpened = CompletableDeferred<Unit>()
        val connections = mutableListOf<Pair<WebSocketListener, TestSocket>>()
        val sockets = object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                val socket = TestSocket(request)
                connections += listener to socket
                if (connections.size == 1) firstConnection.complete(Unit)
                if (connections.size == 2) secondConnection.complete(Unit)
                return socket
            }
        }
        val chats = DeploymentChats(testSession { answer(it, 200, "{}") }, { _, _ -> }, sockets,
            onWatch = { states += it })
        var opens = 0
        val job = launch {
            chats.watch(onOpen = {
                if (opens++ == 0) firstOpened.complete(Unit) else secondOpened.complete(Unit)
            }, onUpdate = {})
        }
        withTimeout(3_000) { firstConnection.await() }
        assertTrue(states.isEmpty())
        fun open(index: Int) {
            val (listener, socket) = connections[index]
            listener.onOpen(socket, answer(socket.request(), 101, ""))
        }
        open(0)
        withTimeout(3_000) { firstOpened.await() }
        assertEquals(listOf(true), states)
        val (firstListener, firstSocket) = connections[0]
        firstListener.onFailure(firstSocket, IOException(), null)
        withTimeout(3_000) { secondConnection.await() }
        assertEquals(listOf(true, false), states)
        open(1)
        withTimeout(3_000) { secondOpened.await() }
        assertEquals(listOf(true, false, true), states)
        job.cancelAndJoin()
        assertEquals(listOf(true, false, true, false), states)
    }

    @Test fun `watch ignores a drop before the first open`() = runBlocking {
        val states = mutableListOf<Boolean>()
        val retrying = CompletableDeferred<Unit>()
        var connections = 0
        val sockets = object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                val socket = TestSocket(request)
                if (connections++ == 0) listener.onFailure(socket, IOException(), null)
                else retrying.complete(Unit)
                return socket
            }
        }
        val chats = DeploymentChats(testSession { answer(it, 200, "{}") }, { _, _ -> }, sockets,
            onWatch = { states += it })
        val job = launch { chats.watch(onOpen = {}, onUpdate = {}) }
        withTimeout(3_000) { retrying.await() }
        assertTrue(states.isEmpty())
        job.cancelAndJoin()
        assertTrue(states.isEmpty())
    }

    @Test fun `watch replay orders titles separately and status sets unread only outside the active chat`() {
        val create = frame("created")
        val rows = create.applyTo(emptyList())
        assertEquals(rows, create.applyTo(rows))
        val title = frame("title_change")
        val titled = title.applyTo(rows)
        assertEquals(rows.single().updatedAt, titled.single().updatedAt)
        val status = frame("status_change")
        val updated = status.applyTo(titled)
        assertTrue(updated.single().unread)
        assertEquals(ChatStatus.Waiting, updated.single().status)
        assertEquals(title.chat.title, updated.single().title)
        assertFalse(status.applyTo(rows.map { it.copy(unread = false) }, activeChat = create.chat.id).single().unread)
        val summary = frame("summary_change")
        assertEquals(summary.chat.lastTurn, summary.applyTo(updated).single().summary)
        assertTrue(frame("deleted").applyTo(updated).isEmpty())
    }

    @Test fun `stale events cannot overwrite newer status or title but independent summary still applies`() {
        val fresh = frame("title_change").chat.copy(status = ChatStatus.Waiting, unread = false, lastTurn = "new")
        val stale = frame("created").copy(kind = "status_change")
        assertEquals(fresh, stale.applyTo(listOf(fresh)).single())
        assertEquals(fresh, stale.copy(kind = "title_change").applyTo(listOf(fresh)).single())
        val summary = stale.copy(kind = "summary_change", chat = stale.chat.copy(lastTurn = "latest"))
        assertEquals(fresh.copy(lastTurn = "latest"), summary.applyTo(listOf(fresh)).single())
        val move = stale.copy(kind = "project_change", chat = stale.chat.copy(projectId = null))
        assertNull(move.applyTo(listOf(fresh.copy(projectId = "before"))).single().projectId)
    }

    @Test fun `child creation update and archive never promote it to the root list`() {
        fun child(kind: String) = frame(kind) { it.getJSONObject("chat").put("parent_chat_id", "parent") }
        val create = child("created")
        val root = create.chat.copy(id = "parent", parentId = null)
        assertTrue(create.applyTo(emptyList()).isEmpty())
        val rows = create.applyTo(listOf(root))
        assertEquals(rows, create.applyTo(rows))
        val updated = child("status_change").applyTo(rows)
        assertEquals(ChatStatus.Waiting, updated.single().children.single().status)
        assertEquals(listOf(root), child("deleted").applyTo(updated))
    }

    @Test fun `diff event uses one changed ref and a tombstone beats a stale primary`() {
        val primary = JSONObject("""{"git_branch":"main","url":"u","pull_request_state":"open","additions":4}""")
        fun diff(status: JSONObject) = frame("created") {
            it.put("kind", "diff_status_change")
            it.getJSONObject("chat").put("diff_status", primary)
            it.put("changed_diff_status", JSONObject().put("ref", JSONObject().put("git_branch", "main")).put("status", status))
        }
        val updated = diff(JSONObject(primary.toString()).put("additions", 7))
            .applyTo(listOf(frame("created").chat.copy(diffs = emptyList())))
        assertEquals(7, updated.single().additions)
        assertEquals(7, updated.single().primary?.additions)
        assertTrue(updated.single().openPr)
        val removed = diff(JSONObject()).applyTo(updated).single()
        assertTrue(removed.diffs.isEmpty())
        assertNull(removed.primary)
    }

    @Test fun `malformed frames are ignored and unknown kinds preserve the row`() {
        assertNull(decodeWatch("{"))
        assertNull(decodeWatch("{}"))
        val event = frame("created").copy(kind = "future_event")
        assertEquals(listOf(event.chat), event.applyTo(listOf(event.chat)))
    }
}
