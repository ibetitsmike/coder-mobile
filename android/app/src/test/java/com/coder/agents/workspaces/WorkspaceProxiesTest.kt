package com.coder.agents.workspaces

import com.coder.agents.answer
import com.coder.agents.testSession
import java.net.InetAddress
import java.net.ServerSocket
import kotlin.concurrent.thread
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TestTimeSource
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class WorkspaceProxiesTest {
    private val clock = TestTimeSource()
    private val stored = mutableMapOf<String, String?>()
    private val requests = mutableListOf<String>()
    private val probed = mutableListOf<String>()
    private val latencies = mutableMapOf<String, Double?>("primary" to 120.0, "sydney" to 38.0, "tokyo" to 90.0)
    private var body = regions()

    private fun row(name: String, healthy: Boolean = true) =
        """{"id":"id-$name","name":"$name","display_name":"${name.uppercase()}","icon_url":"","healthy":$healthy,
            "path_app_url":"https://$name.example.com","wildcard_hostname":"*.$name.example.com"}"""

    private fun regions(sydney: Boolean = true) =
        """{"regions":[${row("primary")},${row("sydney", sydney)},${row("tokyo")},{"name":"no id"}]}"""

    private fun proxies(probe: suspend (Region) -> Double? = { probed.add(it.name); latencies[it.name] }) =
        WorkspaceProxies(testSession(ownThread = true) { request ->
            requests.add(request.url.encodedPath)
            answer(request, if (body.isEmpty()) 503 else 200, body)
        }, stored::get, stored::set, clock, probe)

    private fun WorkspaceProxies.pick(name: String) = select(state.value.regions.first { it.name == name })
    private val WorkspaceProxies.used get() = state.value.region?.name

    @Test fun `the first load picks the fastest healthy region once and saves it as the app's pick`() = runTest {
        val proxies = proxies()
        assertNull(proxies.state.value.region)
        proxies.refetchIfStale()
        assertEquals("sydney", proxies.used)
        assertTrue(proxies.state.value.autoSelected)
        val saved = JSONObject(stored.getValue("user-selected-proxy")!!)
        assertEquals("id-sydney" to true, saved.getString("id") to saved.getBoolean("auto"))
        latencies["tokyo"] = 1.0
        clock += 31.seconds
        proxies.refetchIfStale()
        proxies.refreshLatencies()
        assertEquals("sydney", proxies.used)
        assertEquals(listOf("tokyo", "sydney", "primary"), proxies.state.value.sorted.map { it.name })
    }

    @Test fun `without an answer from any region the primary is picked`() = runTest {
        latencies.clear()
        val proxies = proxies()
        proxies.refetchIfStale()
        assertEquals("primary", proxies.used)
        assertTrue(proxies.state.value.autoSelected)
    }

    @Test fun `a deployment without proxies measures and saves nothing`() = runTest {
        body = """{"regions":[${row("primary")}]}"""
        val proxies = proxies()
        proxies.refetchIfStale()
        assertEquals("primary", proxies.used)
        assertFalse(proxies.state.value.offersChoice)
        assertTrue(probed.isEmpty() && stored.isEmpty())
    }

    @Test fun `the saved choice survives a restart and steps aside while its region is unhealthy`() = runTest {
        proxies().apply { refetchIfStale(); pick("tokyo") }
        val proxies = proxies()
        body = regions(sydney = false)
        proxies.refetchIfStale()
        assertEquals("tokyo", proxies.used)
        assertFalse(proxies.state.value.autoSelected)
        proxies.pick("sydney")
        assertEquals("an unhealthy region is refused", "tokyo", proxies.used)
        body = regions()
        clock += 15.seconds
        proxies.refetchIfStale()
        proxies.pick("sydney")
        body = regions(sydney = false)
        clock += 15.seconds
        proxies.refetchIfStale()
        assertEquals("primary", proxies.used)
        assertEquals("sydney", proxies.state.value.unhealthyChoice?.name)
        body = regions()
        clock += 15.seconds
        proxies.refetchIfStale()
        assertEquals("sydney", proxies.used)
    }

    @Test fun `regions are asked for at most every 15 seconds and a failure keeps the last ones`() = runTest {
        val proxies = proxies()
        proxies.refetchIfStale()
        clock += 14.seconds
        proxies.refetchIfStale()
        assertEquals(listOf("/api/v2/regions"), requests)
        clock += 1.seconds
        body = ""
        proxies.refetchIfStale()
        assertEquals(2, requests.size)
        assertEquals(3, proxies.state.value.regions.size)
        assertEquals("sydney", proxies.used)
    }

    @Test fun `latencies are checked again after 30 seconds or on request`() = runTest {
        val proxies = proxies()
        body = regions(sydney = false)
        latencies["tokyo"] = null
        proxies.refetchIfStale()
        assertEquals(listOf("primary", "tokyo"), probed)
        probed.clear()
        proxies.refreshLatencies()
        assertEquals("a failed check is due at once", listOf("tokyo"), probed)
        probed.clear()
        proxies.refreshLatencies(force = true)
        assertEquals(listOf("primary", "tokyo"), probed)
        probed.clear()
        clock += 30.seconds
        latencies["primary"] = null
        proxies.refreshLatencies()
        assertEquals(listOf("primary", "tokyo"), probed)
        assertTrue(proxies.state.value.latencies.isEmpty())
    }

    @Test fun `an interrupted first check picks again later`() = runTest {
        var hang = true
        val proxies = proxies { if (hang) awaitCancellation() else latencies[it.name] }
        val job = launch { proxies.refetchIfStale() }
        runCurrent()
        assertTrue(proxies.state.value.refreshing)
        assertEquals("the primary serves meanwhile", "primary", proxies.used)
        job.cancelAndJoin()
        assertFalse(proxies.state.value.refreshing)
        assertTrue(stored.isEmpty())
        hang = false
        proxies.refetchIfStale()
        assertEquals("sydney", proxies.used)
        assertEquals(1, requests.size)
    }

    @Test fun `a choice made during the first check stands`() = runTest {
        val gate = CompletableDeferred<Unit>()
        val proxies = proxies { gate.await(); latencies[it.name] }
        val job = launch { proxies.refetchIfStale() }
        runCurrent()
        proxies.pick("tokyo")
        gate.complete(Unit)
        job.join()
        assertEquals("tokyo", proxies.used)
        assertFalse(proxies.state.value.autoSelected)
    }

    @Test fun `the region flow waits for the regions and follows the choice`() = runTest {
        stored["user-selected-proxy"] = """{"id":"id-tokyo","auto":false}"""
        val proxies = proxies()
        val seen = mutableListOf<Region?>()
        val job = launch(UnconfinedTestDispatcher(testScheduler)) { proxies.region.toList(seen) }
        runCurrent()
        proxies.pick("primary")
        runCurrent()
        assertEquals(listOf("tokyo", "primary"), seen.map { it?.name })
        job.cancelAndJoin()
        body = ""
        assertNull(proxies().region.first())
    }

    @Test fun `only a proxy has its own address`() {
        val rows = decodeRegions(JSONObject(body))
        assertEquals(listOf("PRIMARY", "SYDNEY", "TOKYO"), rows.map { it.label })
        assertNull(rows.first().proxyUrl)
        assertEquals("https://sydney.example.com/", rows[1].proxyUrl.toString())
        assertNull(rows[1].copy(pathAppUrl = "").proxyUrl)
    }

    @Test fun `latency levels match the web`() {
        assertEquals(listOf(LatencyLevel.Unknown, LatencyLevel.Unknown, LatencyLevel.Good, LatencyLevel.Warning, LatencyLevel.Critical),
            listOf(null, 0.0, 149.9, 150.0, 300.0).map(::latencyLevel))
    }

    @Test fun `a check times the answer and carries no session token`() = runBlocking {
        ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { server ->
            val received = mutableListOf<String>()
            val serving = thread {
                server.accept().use { socket ->
                    val reader = socket.getInputStream().bufferedReader()
                    while (true) received.add(reader.readLine().ifEmpty { break })
                    Thread.sleep(50)
                    socket.getOutputStream().write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nOK".toByteArray())
                }
            }
            val region = decodeRegions(JSONObject(body)).first().copy(pathAppUrl = "http://127.0.0.1:${server.localPort}/base")
            val latency = measureLatency(region)!!
            serving.join()
            assertTrue("$latency", latency in 50.0..4000.0)
            assertTrue(received.first(), received.first().startsWith("GET /latency-check?cache_bust="))
            assertTrue(received.contains("X-LATENCY-CHECK: true"))
            assertFalse(received.any { it.startsWith("Authorization", ignoreCase = true) || it.startsWith("Cookie", ignoreCase = true) })
        }
        assertNull(measureLatency(decodeRegions(JSONObject(body)).first().copy(pathAppUrl = "broken")))
    }
}
