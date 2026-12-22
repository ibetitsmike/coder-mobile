package com.coder.agents.workspaces

import com.coder.agents.auth.Account
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import com.coder.agents.conversation.PortForwardHost
import com.coder.agents.terminal.terminalLink
import java.io.IOException
import java.util.concurrent.CountDownLatch
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class PortsTest {
    private val origin = "https://coder.example.com/".toHttpUrl()
    private val row = Workspace("w", "dev", "me", "demo", "t", "Docker", WorkspaceBuild("b", "running", "start", "v", "succeeded"))
    private val agent = WorkspaceAgent("a", "main", "connected", "ready", displayApps = listOf("port_forwarding_helper"))
    private val host = PortForwardHost("*.apps.example.com", "main", "dev", "demo")

    private var level: String? = "public"
    private var controlled = true
    private var update = true
    private var templateFails = false
    private var entitlementsFail = false
    private var refusal: String? = null
    private var sharesFail = false
    private var onShares = {}
    private val shares = mutableListOf(JSONObject("""{"agent_name":"main","port":8080,"share_level":"authenticated","protocol":"http"}"""),
        JSONObject("""{"agent_name":"other","port":3000,"share_level":"public","protocol":"http"}"""))
    private val changes = mutableListOf<Pair<String, String>>()
    private val saved = mutableMapOf<String, String>()
    private var listening: List<ListeningPort>? = listOf(ListeningPort("storefront", 8080), ListeningPort("vite", 5173))
    private var onChange = {}

    private fun session(): Session {
        val client = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val path = request.url.encodedPath
            val data = when {
                path.endsWith("/authcheck") -> """{"update":$update}"""
                path.endsWith("/entitlements") && !entitlementsFail -> """{"features":{"control_shared_ports":{"enabled":$controlled}}}"""
                path == "/api/v2/templates/t" && !templateFails -> JSONObject().put("max_port_share_level", level ?: JSONObject.NULL).toString()
                path == "/api/v2/workspaces/w/port-share" -> {
                    if (request.method != "GET") {
                        val body = Buffer().also { request.body!!.writeTo(it) }.readUtf8()
                        changes.add(request.method to body)
                        onChange()
                        refusal?.let { throw HttpFailure(400, it) }
                        val change = JSONObject(body)
                        shares.removeAll { it.getInt("port") == change.getInt("port") }
                        if (request.method == "POST") shares.add(change)
                    } else {
                        onShares()
                        if (sharesFail) throw IOException()
                    }
                    JSONObject().put("shares", JSONArray(shares)).toString()
                }
                else -> throw IOException(path)
            }
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(200).message("").body(data.toResponseBody()).build()
        }.build()
        return Session(Account(origin, "client", origin, origin, "me", "demo", Tokens("t", "r")), OAuth(client)) {}
    }

    private fun model() =
        PortsModel(session(), BuildRequests(origin), row, agent, host, PortProtocolPreference(saved::get, saved::set)) { listening }

    @Test fun `ports decode without malformed rows`() {
        assertEquals(listOf(ListeningPort("vite", 5173), ListeningPort("", 9090)),
            decodeListeningPorts("""{"ports":[{"process_name":"vite","port":5173},{"port":"x"},7,{"process_name":null,"port":9090}]}"""))
        assertEquals(listOf(PortShare("main", 1234, "hologram", "")),
            decodePortShares("""{"shares":[{"agent_name":"main","port":1234,"share_level":"hologram"},{"port":2}]}"""))
    }

    @Test fun `a port is a whole number in coderd's range`() {
        assertEquals(listOf(9, 65535, 8080), listOf("9", "65535", " 8080 ").map(::parsePort))
        for (text in listOf("8", "65536", "8080abc", "8080f", "80.5", "-80", "")) assertNull(text, parsePort(text))
    }

    @Test fun `ports show with a wildcard host on a connected agent that offers them`() {
        assertTrue(agent.showsPorts("*.apps.example.com"))
        assertFalse(agent.showsPorts(null))
        assertFalse(agent.showsPorts(""))
        assertFalse(agent.copy(status = "disconnected").showsPorts("*.apps.example.com"))
        assertFalse(agent.copy(displayApps = listOf("web_terminal")).showsPorts("*.apps.example.com"))
    }

    @Test fun `an https port gets the s suffix and local terminal links follow the forwarded port`() {
        assertEquals("https://8080--main--dev--demo.apps.example.com/", host.url(8080, "http").toString())
        assertEquals("https://8080s--main--dev--demo.apps.example.com/", host.url(8080, "https").toString())
        assertEquals("https://5173--main--dev--demo.apps.example.com/app?a=b", terminalLink("http://localhost:5173/app?a=b", host).toString())
        assertEquals("http://localhost:5173/", terminalLink("http://localhost:5173/").toString())
        assertEquals("https://coder.com/", terminalLink("coder.com", host).toString())
    }

    @Test fun `listening ports leave out this agent's shared ones and follow the filter`() = runBlocking {
        val model = model()
        model.load()
        assertEquals(listOf(5173), model.filteredPorts.map { it.port })
        model.query = " 80 "
        assertEquals(emptyList<ListeningPort>(), model.filteredPorts)
        assertEquals(80, model.typedPort)
        listening = null
        assertNull(model.unsharedPorts)
    }

    @Test fun `the protocol is kept per workspace under the web's key`() {
        val model = model()
        assertEquals("http", model.listeningProtocol)
        model.setListeningProtocol("https")
        assertEquals("https", model.listeningProtocol)
        assertEquals(mapOf("listening-ports-protocol-workspace-w" to "https"), saved)
    }

    private fun allowed(level: String?, controlled: Boolean = true): List<String> = runBlocking {
        this@PortsTest.level = level
        this@PortsTest.controlled = controlled
        val model = model()
        model.load()
        shareLevels.filter(model::allows)
    }

    @Test fun `the template limits the levels as on the web`() {
        assertEquals(shareLevels, allowed("public"))
        assertEquals(listOf("organization", "authenticated"), allowed("authenticated"))
        assertEquals(listOf("organization"), allowed("organization"))
        assertEquals(emptyList<String>(), allowed("owner"))
        assertEquals("a level the server does not report is no limit", shareLevels, allowed(null))
        assertEquals("only owner needs the entitlement", listOf("organization"), allowed("organization", controlled = false))
        assertEquals(listOf("organization"), allowed("owner", controlled = false))
    }

    @Test fun `an organization template starts at organization`() = runBlocking {
        level = "organization"
        val model = model()
        model.load()
        assertEquals("organization", model.formLevel)
        assertTrue(model.share(ListeningPort("vite", 5173)))
        assertEquals("organization", JSONObject(changes.single().second).getString("share_level"))
    }

    @Test fun `shared ports show read only without permission`() = runBlocking {
        update = false
        val model = model()
        model.load()
        assertTrue(model.sharesLoaded)
        assertEquals(listOf(8080), model.shares!!.map { it.port })
        assertFalse(model.controls)
        assertFalse(model.remove(model.shares!!.single()))
        assertEquals(0, changes.size)
    }

    @Test fun `only the template and the shares can hold the shared ports back`() = runBlocking {
        entitlementsFail = true
        val partial = model()
        partial.load()
        assertTrue(partial.sharesLoaded && partial.controls)
        templateFails = true
        val model = model()
        model.load()
        assertFalse(model.sharesLoaded)
        assertTrue(model.failure is IOException)
        templateFails = false
        model.load()
        assertTrue(model.sharesLoaded)
        assertNull(model.failure)
    }

    @Test fun `changes send the web's requests and reload the shares`() = runBlocking {
        val model = model()
        model.load()
        model.setListeningProtocol("https")
        assertTrue(model.share(ListeningPort("vite", 5173)))
        assertEquals(PortShare("main", 5173, "authenticated", "https"), model.shares!!.last())
        assertTrue(model.setLevel(model.shares!!.last(), "public"))
        assertTrue(model.setProtocol(model.shares!!.last(), "http"))
        assertEquals(PortShare("main", 5173, "public", "http"), model.shares!!.last())
        assertTrue(model.remove(model.shares!!.last()))
        assertEquals(listOf(8080), model.shares!!.map { it.port })
        assertEquals(listOf("POST", "POST", "POST", "DELETE"), changes.map { it.first })
        assertEquals(setOf("agent_name", "port"), JSONObject(changes.last().second).keys().asSequence().toSet())
        assertNull(model.pendingPort)
    }

    @Test fun `a change shows at once and a failed reload blocks the next one`() = runBlocking {
        val model = model()
        model.load()
        assertTrue(model.setLevel(model.shares!!.single(), "public"))
        sharesFail = true
        assertTrue(model.setLevel(model.shares!!.single(), "authenticated"))
        assertEquals("authenticated", model.shares!!.single().level)
        assertTrue(model.failure is IOException)
        assertFalse(model.setProtocol(model.shares!!.single(), "https"))
        assertEquals(2, changes.size)
        sharesFail = false
        model.load()
        assertNull(model.failure)
        assertTrue(model.setProtocol(model.shares!!.single(), "https"))
        assertEquals(PortShare("main", 8080, "authenticated", "https"), model.shares!!.single())
    }

    @Test fun `nothing can change while the shares load or reload`() = runBlocking {
        val model = model()
        repeat(2) {
            val asked = CountDownLatch(1)
            val answer = CountDownLatch(1)
            onShares = { asked.countDown(); answer.await() }
            val load = launch { model.load() }
            withTimeout(5_000) { while (asked.count > 0 || !model.controls) yield() }
            assertFalse(model.canChange)
            assertFalse(model.share(ListeningPort("storefront", 8080)))
            answer.countDown()
            load.join()
            onShares = {}
            assertTrue(model.canChange)
        }
        assertEquals(0, changes.size)
    }

    @Test fun `a refused form keeps its values`() = runBlocking {
        val model = model()
        model.load()
        model.formPort = "4000"
        model.formProtocol = "https"
        model.chosenLevel = "public"
        refusal = "Not today"
        assertFalse(model.submitForm())
        assertEquals("Not today", (model.changeError as HttpFailure).apiMessage)
        assertEquals(listOf("4000", "https", "public"), listOf(model.formPort, model.formProtocol, model.formLevel))
        assertTrue(model.canSubmitForm)
        refusal = null
        assertTrue(model.submitForm())
        assertNull(model.changeError)
        assertEquals(listOf("", "http", "authenticated"), listOf(model.formPort, model.formProtocol, model.formLevel))
    }

    @Test fun `a sheet closed during a change shows the result when it opens again`() = runBlocking {
        val feed = WorkspaceDetailFeed(session(), BuildRequests(origin))
        val model = feed.openPorts(row, agent, host)
        model.load()
        val sent = CountDownLatch(1)
        val finish = CountDownLatch(1)
        onChange = { sent.countDown(); finish.await() }
        val sheet = launch { model.share(ListeningPort("vite", 5173)) }
        withTimeout(5_000) { while (sent.count > 0) yield() }
        feed.closePorts(agent.id)
        val closing = launch { sheet.cancelAndJoin() }
        yield()
        assertSame(model, feed.openPorts(row, agent, host))
        assertEquals(5173, model.pendingPort)
        finish.countDown()
        closing.join()
        assertTrue(model.shares!!.any { it.port == 5173 })
        assertNull(model.pendingPort)
        feed.closePorts(agent.id)
        assertNotSame(model, feed.openPorts(row, agent, host))
    }
}
