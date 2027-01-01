package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class InnerWatchTest : ConversationServer() {
    override val chat = """{"id":"c","title":"Chat","status":"running"}"""

    private fun call(id: String, state: String = "started", seq: Long = 1, message: Long = 2, bash: String = "a") =
        InnerCall(id, message, bash, seq, "builtin:read_file", state, null, false, false, null, null, null, null, emptyList(), null)

    private val running = ConversationState.seed("c", JSONObject().put("messages", JSONArray("""[
        {"id":2,"role":"assistant","content":[
            {"type":"tool-call","tool_call_id":"a","tool_name":"bash","args":{"command":"x","description":"x"}}]}]""")))
    private val ended = running.frame("""[{"type":"message","message":{"id":3,"role":"tool","content":[
        {"type":"tool-result","tool_call_id":"a","tool_name":"bash","result":{"exit_code":0}}]}}]""")

    private class Connection(val after: () -> Long, val onLink: (Boolean) -> Unit, val onEvent: suspend (InnerEvent) -> Unit) {
        val start = after()
        val refused = CompletableDeferred<Nothing>()
    }

    private inner class Server(private val test: TestScope) {
        var history = running
        val reads = mutableListOf<Long>()
        var answer: suspend (Long) -> InnerSnapshot = { InnerSnapshot(emptyList(), 10) }
        val connections = mutableListOf<Connection>()
        var open = 0
        val reader = InnerCallReader({ history }) { reads += it; answer(it) }
        val visit = test.backgroundScope.launch {
            reader.observe { after, onLink, onEvent ->
                val connection = Connection(after, onLink, onEvent)
                connections += connection
                open++
                try {
                    connection.refused.await()
                } finally {
                    open--
                }
            }
        }
        val calls get() = reader.state.value.messages[2]?.calls.orEmpty()
        val live get() = reader.state.value.live(2)

        fun card(message: Long = 2): Job = test.backgroundScope.launch { reader.follow(message) }.also { test.runCurrent() }

        suspend fun event(cursor: Long, call: InnerCall?) = connections.last().onEvent(InnerEvent(cursor, call))

        /** What the card of a command that ended does. */
        fun openEnded() {
            history = ended
            if (!live) reader.open(test, 2, "a")
            test.runCurrent()
        }
    }

    private fun server(test: suspend TestScope.(Server) -> Unit) = runTest {
        val server = Server(this)
        runCurrent()
        test(server)
        server.visit.cancelAndJoin()
        assertEquals(0, server.open)
    }

    @Test fun `no card that runs means no read and no watch`() = server { server ->
        advanceTimeBy(60_000)
        assertEquals(0, server.reads.size + server.connections.size)
    }

    @Test fun `open cards share one watch that starts at the oldest snapshot`() = server { server ->
        val second = CompletableDeferred<Unit>()
        val first = CompletableDeferred<Unit>()
        server.answer = { id ->
            (if (id == 4L) second else first).await()
            InnerSnapshot(emptyList(), if (id == 4L) 7 else 10)
        }
        server.card()
        server.card(4)
        server.card(4).cancel()
        first.complete(Unit)
        runCurrent()
        assertEquals(0, server.connections.size)
        second.complete(Unit)
        runCurrent()
        assertEquals(listOf(2L, 4L), server.reads)
        assertEquals(7L, server.connections.single().start)
        server.visit.cancelAndJoin()
    }

    @Test fun `a card that joins a running watch loses nothing during its read`() = server { server ->
        server.card()
        server.connections.single().onLink(true)
        val read = CompletableDeferred<Unit>()
        server.answer = { read.await(); InnerSnapshot(listOf(call("x", seq = 1, message = 4)), 11) }
        server.card(4)
        server.event(12, call("x", "completed", seq = 2, message = 4))
        server.event(13, call("y", message = 4))
        runCurrent()
        read.complete(Unit)
        advanceTimeBy(300)
        val calls = server.reader.state.value.messages.getValue(4).calls
        assertEquals(listOf("completed", "started"), calls.map { it.state })
        assertEquals(1, server.connections.size)
    }

    @Test fun `a connection goes on after the last event and a repeated one counts once`() = server { server ->
        server.card()
        val connection = server.connections.single()
        connection.onLink(true)
        server.event(11, null)
        server.event(12, call("x", "completed", seq = 2))
        connection.onLink(false)
        assertEquals(12L, connection.after())
        connection.onLink(true)
        server.event(12, call("x", "started", seq = 1))
        server.event(13, call("y"))
        advanceTimeBy(1000)
        assertEquals(listOf("completed", "started"), server.calls.map { it.state })
        assertEquals(1, server.reads.size)
    }

    @Test fun `a burst redraws at most four times a second`() = server { server ->
        server.card()
        server.connections.single().onLink(true)
        var draws = 0
        val watch = backgroundScope.launch { server.reader.state.collect { draws++ } }
        runCurrent()
        draws = 0
        repeat(200) { number -> server.event(11L + number, call("$number")); delay(5) }
        advanceTimeBy(300)
        assertEquals(200, server.calls.size)
        assertTrue("$draws", draws in 4..6)
        watch.cancel()
    }

    @Test fun `the watch stays five seconds and its calls are not read again`() = server { server ->
        val card = server.card()
        server.connections.single().onLink(true)
        card.cancel()
        server.openEnded()
        advanceTimeBy(4000)
        server.event(11, call("x", "completed"))
        advanceTimeBy(900)
        assertEquals(1, server.open)
        advanceTimeBy(200)
        assertEquals(0, server.open)
        server.openEnded()
        assertEquals("completed", server.calls.single().state)
        assertEquals(1, server.reads.size)
    }

    @Test fun `a card that opens in the five seconds keeps the watch`() = server { server ->
        val card = server.card()
        server.connections.single().onLink(true)
        card.cancel()
        advanceTimeBy(3000)
        server.card()
        advanceTimeBy(60_000)
        assertEquals(1, server.open)
        assertEquals(1, server.connections.size)
    }

    @Test fun `after a lost connection the end is read once`() = server { server ->
        val card = server.card()
        val connection = server.connections.single()
        connection.onLink(true)
        server.event(11, call("x"))
        runCurrent()
        connection.onLink(false)
        card.cancel()
        runCurrent()
        assertEquals(0, server.open)
        server.answer = { InnerSnapshot(listOf(call("x", "completed", seq = 2)), 12) }
        server.openEnded()
        server.openEnded()
        assertEquals(2, server.reads.size)
        assertFalse(server.calls.single().running)
    }

    @Test fun `a connection lost in the five seconds is read too`() = server { server ->
        val card = server.card()
        server.connections.single().onLink(true)
        card.cancel()
        server.openEnded()
        advanceTimeBy(1000)
        server.connections.single().onLink(false)
        runCurrent()
        server.openEnded()
        assertEquals(2, server.reads.size)
    }

    @Test fun `a cursor that the server refuses gets one new read`() = server { server ->
        server.card()
        server.answer = { InnerSnapshot(emptyList(), 3) }
        server.connections.single().refused.completeExceptionally(HttpFailure(400, ""))
        runCurrent()
        assertEquals(listOf(10L, 3L), server.connections.map { it.start })
        server.connections.last().refused.completeExceptionally(HttpFailure(400, ""))
        advanceTimeBy(60_000)
        assertEquals(2, server.reads.size)
        assertEquals(2, server.connections.size)
        server.openEnded()
        assertEquals(3, server.reads.size)
    }

    @Test fun `a server without the watch is asked once and the end is read as before`() = server { server ->
        server.card()
        server.connections.single().refused.completeExceptionally(HttpFailure(404, ""))
        advanceTimeBy(60_000)
        assertEquals(1, server.reads.size)
        assertEquals(1, server.connections.size)
        server.openEnded()
        assertEquals(2, server.reads.size)
    }

    @Test fun `no right to read is silent and opens no watch`() = server { server ->
        server.answer = { throw HttpFailure(403, "") }
        server.card()
        advanceTimeBy(60_000)
        assertEquals(1, server.reads.size)
        assertEquals(0, server.connections.size)
        assertNull(server.reader.state.value.messages[2])
    }

    @Test fun `a failed read waits for try again`() = server { server ->
        server.answer = { throw IOException() }
        server.card()
        advanceTimeBy(60_000)
        assertEquals(1, server.reads.size)
        server.answer = { InnerSnapshot(emptyList(), 10) }
        server.reader.retry(2)
        runCurrent()
        assertEquals(1, server.open)
    }

    @Test fun `the end of a visit closes the watch and the next one reads again`() = server { server ->
        server.card()
        server.connections.single().onLink(true)
        server.visit.cancelAndJoin()
        assertEquals(0, server.open)
        assertFalse(server.live)
        server.reader.nextVisit()
        val again = launch { server.reader.observe { _, _, _ -> awaitCancellation() } }
        runCurrent()
        assertEquals(2, server.reads.size)
        assertTrue(server.live)
        again.cancelAndJoin()
    }

    @Test fun `the feed connects again after the last event and leaving the chat closes the socket`() = runBlocking {
        val asked = CopyOnWriteArrayList<HttpUrl>()
        val history = """{"snapshot_version":1,"messages":[{"id":2,"role":"assistant","content":[
            {"type":"tool-call","tool_call_id":"a","tool_name":"bash","args":{"command":"x","description":"x"}}]}]}"""
        val feed = feed(history = { url ->
            if (url.encodedPath.endsWith("/nested-calls")) { asked += url; 200 to """{"cursor":10,"calls":[]}""" } else 200 to history
        })
        withTimeout(10_000) {
            val visit = launch { feed.run() }
            val stream = opened.receive()
            val card = launch { feed.followInnerCalls(2) }
            val first = opened.receive()
            assertEquals("/api/v2/chats/fork/c/nested-calls/watch", first.request().url.encodedPath)
            assertEquals("10", first.request().url.queryParameter("after"))
            first.listener.onMessage(first, "{")
            first.listener.onMessage(first, """{"cursor":12,"event":{},"call":{"key":{"chat_id":"c","assistant_message_id":2,
                "provider_call_id":"a","request_id":"00000000-0000-4000-8000-000000000001"},
                "tool_id":"builtin:read_file","state":"started","seq":1}}""")
            feed.innerCalls.first { it.messages[2]?.calls?.size == 1 }
            first.listener.onFailure(first, IOException(), null)
            val second = opened.receive()
            assertEquals("12", second.request().url.queryParameter("after"))
            assertEquals(1, asked.size)
            assertFalse(second.cancelled.isCompleted)
            visit.cancelAndJoin()
            second.cancelled.await()
            stream.cancelled.await()
            card.cancelAndJoin()
        }
    }
}
