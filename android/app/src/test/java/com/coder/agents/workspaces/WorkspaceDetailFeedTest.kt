package com.coder.agents.workspaces

import com.coder.agents.TestSocket
import com.coder.agents.answer
import com.coder.agents.openSocket
import com.coder.agents.socketFactory
import com.coder.agents.testSession
import java.io.IOException
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class WorkspaceDetailFeedTest {
    private val origin = "https://coder.example.com/".toHttpUrl()

    private fun workspaceJson(status: String = "running", ports: Boolean = false, connected: Boolean = true) = JSONObject()
        .put("id", "w").put("owner_id", "me").put("owner_name", "demo").put("name", "dev")
        .put("template_id", "t").put("template_name", "linux").put("outdated", false)
        .put("latest_build", JSONObject()
            .put("workspace_id", "w").put("id", "b").put("status", status).put("transition", "start")
            .put("resources", JSONArray().put(JSONObject().put("agents", JSONArray().put(JSONObject()
                .put("id", "a1").put("name", "main").put("status", if (connected) "connected" else "connecting")
                .put("lifecycle_state", "ready")
                .apply { if (ports) put("display_apps", JSONArray().put("port_forwarding_helper")) })))))

    private fun metadataJson() = JSONArray().put(JSONObject()
        .put("result", JSONObject().put("value", "8").put("age", 1)
            .put("collected_at", "2026-12-01T00:00:00Z"))
        .put("description", JSONObject().put("key", "cpu").put("display_name", "CPU usage")
            .put("interval", 60).put("timeout", 2)))

    private fun body(code: Int, text: String) = answer(Request.Builder().url(origin).build(), code, text.trimIndent())

    private val region = Region("p", "primary", "Primary", null, true, null, "*.apps.example.com")

    private fun TestScope.detailFeed(routing: (Request) -> Response, sockets: WebSocket.Factory,
        region: Region? = null) = WorkspaceDetailFeed(testSession(ownThread = true, routing = routing),
        BuildRequests(origin), sockets, flowOf(region), decoding = StandardTestDispatcher(testScheduler))

    @Test fun `initial fetch decodes the workspace and ssh config`() = runTest {
        val workspaceGets = AtomicInteger()
        val routing: (Request) -> Response = { request ->
            when (request.url.encodedPath) {
                "/api/v2/workspaces/w" -> {
                    workspaceGets.incrementAndGet()
                    body(200, workspaceJson().toString())
                }
                "/api/v2/deployment/ssh" -> body(200, """{"hostname_prefix":"coder.","hostname_suffix":"coder"}""")
                else -> body(404, "{}")
            }
        }
        val feed = detailFeed(routing, socketFactory(mapOf(
            "/api/v2/workspaces/w/watch-ws" to { listener -> openSocket(listener) },
            "/api/v2/workspaceagents/a1/watch-metadata-ws" to { listener -> openSocket(listener) })))
        val job = launch { feed.run("w") }
        withTimeout(3000) {
            while (feed.workspace == null || feed.ssh == null) delay(10)
        }
        assertEquals("dev", feed.workspace!!.name)
        assertEquals("coder", feed.ssh!!.suffix)
        assertEquals("coder.", feed.ssh!!.prefix)
        withTimeout(3000) { while (feed.loading) delay(10) }
        assertFalse(feed.loading)
        assertNull(feed.failure)
        job.cancelAndJoin()
    }

    @Test fun `watch frames replace the workspace without refetching`() = runTest {
        val workspaceGets = AtomicInteger()
        val routing: (Request) -> Response = { request ->
            when (request.url.encodedPath) {
                "/api/v2/workspaces/w" -> {
                    workspaceGets.incrementAndGet()
                    body(200, workspaceJson().toString())
                }
                "/api/v2/deployment/ssh" -> body(200, "{}")
                else -> body(404, "{}")
            }
        }
        val feed = detailFeed(routing, socketFactory(mapOf(
            "/api/v2/workspaces/w/watch-ws" to { listener ->
                openSocket(listener, JSONObject().put("type", "data")
                    .put("data", workspaceJson("stopped")).toString())
            },
            "/api/v2/workspaceagents/a1/watch-metadata-ws" to { listener -> openSocket(listener) })))
        val job = launch { feed.run("w") }
        withTimeout(3000) {
            while (feed.workspace?.build?.status != BuildStatus.Stopped) delay(10)
        }
        assertEquals(BuildStatus.Stopped, feed.workspace!!.build.status)
        // The initial fetch and the socket open both refresh, frames never do.
        assertEquals(2, workspaceGets.get())
        job.cancelAndJoin()
    }

    @Test fun `following an unlisted workspace survives errors and ends when it is deleted`() = runTest {
        val answers = ArrayDeque(listOf(200 to "stopping", 500 to "", 200 to "stopped", 410 to ""))
        val times = mutableListOf<Long>()
        val shown = mutableListOf<BuildStatus?>()
        val routing: (Request) -> Response = {
            times += testScheduler.currentTime
            val (code, status) = answers.removeFirst()
            body(code, if (code == 200) workspaceJson(status).toString() else "{}")
        }
        detailFeed(routing, socketFactory(emptyMap())).follow("w") { shown += it?.build?.status }
        assertEquals(listOf(BuildStatus.Stopping, BuildStatus.Stopped, null), shown)
        assertEquals(listOf(0L, 5_000L, 35_000L, 65_000L), times)
        answers += 200 to "deleted"
        detailFeed(routing, socketFactory(emptyMap())).follow("w") { shown += it?.build?.status }
        assertNull(shown.last())
        assertEquals(4, shown.size)
    }

    @Test fun `a frame makes up for a failed fetch when the socket opens`() = runTest {
        val routing: (Request) -> Response = { body(500, "{}") }
        val feed = detailFeed(routing, socketFactory(mapOf(
            "/api/v2/workspaces/w/watch-ws" to { listener ->
                openSocket(listener, JSONObject().put("type", "data").put("data", workspaceJson("stopped", connected = false)).toString())
            })))
        val listed = decodeWorkspace(workspaceJson("running"))
        val job = launch { feed.run("w") }
        withTimeout(3000) { while (feed.current(listed).build.status != BuildStatus.Stopped) delay(10) }
        assertNull(feed.failure)
        job.cancelAndJoin()
    }

    @Test fun `connected agents open metadata sockets and fill the map`() = runTest {
        val routing: (Request) -> Response = { request ->
            when (request.url.encodedPath) {
                "/api/v2/workspaces/w" -> body(200, workspaceJson().toString())
                "/api/v2/deployment/ssh" -> body(200, "{}")
                else -> body(404, "{}")
            }
        }
        val feed = detailFeed(routing, socketFactory(mapOf(
            "/api/v2/workspaces/w/watch-ws" to { listener -> openSocket(listener) },
            "/api/v2/workspaceagents/a1/watch-metadata-ws" to { listener ->
                openSocket(listener, JSONObject().put("type", "data")
                    .put("data", metadataJson()).toString())
            })))
        val job = launch { feed.run("w") }
        withTimeout(3000) {
            while (feed.metadata["a1"].orEmpty().isEmpty()) delay(10)
        }
        val row = feed.metadata.getValue("a1").single()
        assertEquals("cpu", row.key)
        assertEquals("CPU usage", row.label)
        assertEquals("8", row.value)
        assertFalse(row.loading || row.stale || row.failed)
        job.cancelAndJoin()
    }

    @Test fun `a workspace socket failure reconnects and refetches`() = runTest {
        val workspaceGets = AtomicInteger()
        var broken = true
        val routing: (Request) -> Response = { request ->
            when (request.url.encodedPath) {
                "/api/v2/workspaces/w" -> {
                    workspaceGets.incrementAndGet()
                    body(200, workspaceJson().toString())
                }
                "/api/v2/deployment/ssh" -> body(200, "{}")
                else -> body(404, "{}")
            }
        }
        val feed = detailFeed(routing, socketFactory(mapOf(
            "/api/v2/workspaces/w/watch-ws" to { listener ->
                val socket = TestSocket(Request.Builder().url(origin).build())
                listener.onOpen(socket, answer(Request.Builder().url(origin).build(), 101, ""))
                if (broken) {
                    broken = false
                    listener.onFailure(socket, IOException(), null)
                }
            },
            "/api/v2/workspaceagents/a1/watch-metadata-ws" to { listener -> openSocket(listener) })))
        val job = launch { feed.run("w") }
        withTimeout(8000) {
            while (workspaceGets.get() < 2) delay(25)
        }
        assertEquals("dev", feed.workspace!!.name)
        assertNull(feed.failure)
        job.cancelAndJoin()
    }

    @Test fun `an expired session stops the requests without a failure`() = runTest {
        val requests = AtomicInteger()
        val routing: (Request) -> Response = { requests.incrementAndGet(); body(401, """{"message":"expired"}""") }
        val feed = detailFeed(routing, socketFactory(emptyMap()))
        val job = launch { feed.run("w") }
        advanceTimeBy(10_000)
        val sent = requests.get()
        assertTrue(sent > 0)
        advanceTimeBy(600_000)
        assertEquals(sent, requests.get())
        assertNull(feed.failure)
        assertFalse(feed.loading)
        job.cancelAndJoin()
    }

    @Test fun `another workspace never sees the previous one`() = runTest {
        val routing: (Request) -> Response = { request ->
            when (request.url.encodedPath) {
                "/api/v2/workspaces/w" -> body(200, workspaceJson().toString())
                "/api/v2/deployment/ssh" -> body(200, "{}")
                else -> throw IOException()
            }
        }
        val metadata = JSONObject().put("type", "data").put("data", metadataJson()).toString()
        val feed = detailFeed(routing, socketFactory(mapOf(
            "/api/v2/workspaces/w/watch-ws" to { listener -> openSocket(listener) },
            "/api/v2/workspaceagents/a1/watch-metadata-ws" to { listener -> openSocket(listener, metadata) })))
        val first = launch { feed.run("w") }
        withTimeout(3000) { while (feed.metadata.isEmpty()) delay(10) }
        first.cancelAndJoin()
        val other = decodeWorkspace(workspaceJson().put("id", "x").put("name", "other")
            .apply { getJSONObject("latest_build").put("workspace_id", "x") })
        assertEquals("other", feed.current(other).name)
        val second = launch { feed.run("x") }
        withTimeout(3000) { while (feed.failure == null) delay(10) }
        assertNull(feed.workspace)
        assertTrue(feed.metadata.isEmpty())
        second.cancelAndJoin()
    }

    @Test fun `the live row keeps the chat and yields to a newer listed build`() = runTest {
        fun row(created: String) = workspaceJson().apply { getJSONObject("latest_build").put("created_at", created) }
        val routing: (Request) -> Response = { request ->
            if (request.url.encodedPath == "/api/v2/workspaces/w") body(200, row("2026-12-01T10:00:00Z").toString())
            else body(404, "{}")
        }
        val feed = detailFeed(routing, socketFactory(mapOf(
            "/api/v2/workspaces/w/watch-ws" to { listener -> openSocket(listener) })))
        val job = launch { feed.run("w") }
        val row = decodeWorkspace(row("2026-12-01T10:00:00Z")).copy(name = "listed")
        withTimeout(3000) { while (feed.current(row) === row) delay(10) }
        val listed = decodeWorkspace(row("2026-12-01T10:00:00Z")).copy(chatId = "chat", name = "listed")
        assertEquals("dev", feed.current(listed).name)
        assertEquals("chat", feed.current(listed).chatId)
        val started = decodeWorkspace(row("2026-12-01T10:05:00Z")).copy(name = "listed")
        assertEquals("listed", feed.current(started).name)
        job.cancelAndJoin()
    }

    @Test fun `the list stays in charge until the workspace watch connects`() = runTest {
        val routing: (Request) -> Response = { request ->
            if (request.url.encodedPath == "/api/v2/workspaces/w") body(200, workspaceJson("starting").toString())
            else body(404, "{}")
        }
        val feed = detailFeed(routing, socketFactory(emptyMap()))
        val job = launch { feed.run("w") }
        withTimeout(3000) { while (feed.workspace == null) delay(10) }
        assertEquals(BuildStatus.Running, feed.current(decodeWorkspace(workspaceJson("running"))).build.status)
        job.cancelAndJoin()
    }

    @Test fun `metadata clears when its socket drops`() = runTest {
        val routing: (Request) -> Response = { request ->
            if (request.url.encodedPath == "/api/v2/workspaces/w") body(200, workspaceJson().toString()) else body(404, "{}")
        }
        var metadataSocket: WebSocketListener? = null
        val frame = JSONObject().put("type", "data").put("data", metadataJson()).toString()
        val feed = detailFeed(routing, socketFactory(mapOf(
            "/api/v2/workspaces/w/watch-ws" to { listener -> openSocket(listener) },
            "/api/v2/workspaceagents/a1/watch-metadata-ws" to { listener ->
                if (metadataSocket == null) { metadataSocket = listener; openSocket(listener, frame) }
            })))
        val job = launch { feed.run("w") }
        withTimeout(3000) { while (feed.metadata.isEmpty()) delay(10) }
        metadataSocket!!.onFailure(TestSocket(Request.Builder().url(origin).build()), IOException(), null)
        withTimeout(3000) { while (feed.metadata.isNotEmpty()) delay(10) }
        job.cancelAndJoin()
    }
    @Test fun `listening ports poll while the agent offers port forwarding`() = runTest {
        val gets = AtomicInteger()
        val routing: (Request) -> Response = { request ->
            when (request.url.encodedPath) {
                "/api/v2/workspaces/w" -> body(200, workspaceJson(ports = true).toString())
                "/api/v2/deployment/ssh" -> body(200, "{}")
                "/api/v2/workspaceagents/a1/listening-ports" -> {
                    gets.incrementAndGet()
                    body(200, """{"ports":[{"process_name":"storefront","network":"tcp","port":8080}]}""")
                }
                else -> body(404, "{}")
            }
        }
        val feed = detailFeed(routing, socketFactory(mapOf(
            "/api/v2/workspaces/w/watch-ws" to { listener -> openSocket(listener) },
            "/api/v2/workspaceagents/a1/watch-metadata-ws" to { listener -> openSocket(listener) })),
            region = region)
        val job = launch { feed.run("w") }
        withTimeout(5000) { while (feed.ports["a1"].orEmpty().isEmpty()) delay(10) }
        val row = feed.workspace!!
        val agent = row.agents.single()
        assertEquals(listOf(ListeningPort("storefront", 8080)), feed.ports.getValue("a1"))
        assertTrue(agent.showsPorts(feed.appHost))
        assertEquals("https://8080--main--dev--demo.apps.example.com/",
            feed.portUrl(row, agent, 8080).toString())
        // The answer keeps polling every 5 seconds.
        val first = gets.get()
        withTimeout(15000) { while (gets.get() <= first) delay(50) }
        job.cancelAndJoin()
    }

    @Test fun `ports stay unpolled without the forwarding app or a wildcard host`() = runTest {
        val unpolled = AtomicInteger()
        val routing: (Request) -> Response = { request ->
            when (request.url.encodedPath) {
                "/api/v2/workspaces/w" -> body(200, workspaceJson().toString())
                "/api/v2/deployment/ssh" -> body(200, "{}")
                "/api/v2/workspaceagents/a1/listening-ports" -> {
                    unpolled.incrementAndGet()
                    body(200, """{"ports":[]}""")
                }
                else -> body(404, "{}")
            }
        }
        // No display app on the agent.
        val feed = detailFeed(routing, socketFactory(mapOf(
            "/api/v2/workspaces/w/watch-ws" to { listener -> openSocket(listener) },
            "/api/v2/workspaceagents/a1/watch-metadata-ws" to { listener -> openSocket(listener) })),
            region = region)
        val job = launch { feed.run("w") }
        withTimeout(7000) { while (feed.workspace == null || feed.appHost == null) delay(10) }
        delay(6000)
        assertEquals(0, unpolled.get())
        job.cancelAndJoin()
    }

    @Test fun `ports clear when the agent disconnects`() = runTest {
        val routing: (Request) -> Response = { request ->
            when (request.url.encodedPath) {
                "/api/v2/workspaces/w" -> body(200, workspaceJson(ports = true).toString())
                "/api/v2/deployment/ssh" -> body(200, "{}")
                "/api/v2/workspaceagents/a1/listening-ports" -> body(200,
                    """{"ports":[{"process_name":"storefront","network":"tcp","port":8080}]}""")
                else -> body(404, "{}")
            }
        }
        val frame = JSONObject().put("type", "data")
            .put("data", workspaceJson(ports = true, connected = false)).toString()
        var watch: WebSocketListener? = null
        val feed = detailFeed(routing, socketFactory(mapOf(
            "/api/v2/workspaces/w/watch-ws" to { listener -> watch = listener; openSocket(listener) },
            "/api/v2/workspaceagents/a1/watch-metadata-ws" to { listener -> openSocket(listener) })),
            region = region)
        val job = launch { feed.run("w") }
        withTimeout(5000) { while (feed.ports["a1"].orEmpty().isEmpty()) delay(10) }
        // The watch reports the agent no longer connected, so the poll stops
        // and its answer goes away.
        watch!!.onMessage(TestSocket(Request.Builder().url(origin).build()), frame)
        withTimeout(5000) { while (feed.ports.isNotEmpty()) delay(10) }
        job.cancelAndJoin()
    }

    @Test fun `ports clear when another workspace opens`() = runTest {
        val routing: (Request) -> Response = { request ->
            when (request.url.encodedPath) {
                "/api/v2/workspaces/w" -> body(200, workspaceJson(ports = true).toString())
                "/api/v2/workspaces/x" -> throw IOException()
                "/api/v2/workspaceagents/a1/listening-ports" -> body(200,
                    """{"ports":[{"process_name":"storefront","network":"tcp","port":8080}]}""")
                else -> body(404, "{}")
            }
        }
        val feed = detailFeed(routing, socketFactory(mapOf(
            "/api/v2/workspaces/w/watch-ws" to { listener -> openSocket(listener) },
            "/api/v2/workspaces/x/watch-ws" to { listener -> openSocket(listener) },
            "/api/v2/workspaceagents/a1/watch-metadata-ws" to { listener -> openSocket(listener) })),
            region = region)
        val job = launch { feed.run("w") }
        withTimeout(5000) { while (feed.ports["a1"].orEmpty().isEmpty()) delay(10) }
        val other = launch { feed.run("x") }
        withTimeout(3000) { while (feed.failure == null) delay(10) }
        assertTrue(feed.ports.isEmpty())
        other.cancelAndJoin()
        job.cancelAndJoin()
    }

}
