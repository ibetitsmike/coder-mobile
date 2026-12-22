package com.coder.agents.conversation

import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TestTimeSource
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

class WorkspaceProxyTest {
    private val origin = "https://coder.example.com:8443".toHttpUrl()
    private val clock = TestTimeSource()
    private val calls = mutableListOf<Request>()
    private var regions = """{"regions":[{"name":"other","wildcard_hostname":"*.other.example.com"},
        {"name":"primary","wildcard_hostname":"*.apps.example.com"}]}"""

    private fun proxy(permission: String = "false", entitlement: String = "{}"): WorkspaceProxy {
        val oauth = OAuth(OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            calls.add(request)
            val response = when (request.url.encodedPath) {
                "/api/v2/authcheck" -> """{"editWorkspaceProxies":$permission}"""
                "/api/v2/entitlements" -> entitlement
                "/api/v2/workspaceproxies", "/api/v2/regions" -> regions
                else -> error("unexpected request")
            }
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(if (response.isEmpty()) 503 else 200)
                .message("").body(response.toResponseBody()).build()
        }.build())
        return WorkspaceProxy(Session(Account(origin, "client", origin, origin, "user", "tester", Tokens("auth", "refresh")), oauth) {}, clock)
    }

    @Test fun `member reads the primary region once across concurrent requests and short revisits`() = runBlocking {
        val proxy = proxy()
        assertEquals(List(3) { "*.apps.example.com" }, List(3) { async { proxy.wildcard() } }.awaitAll())
        clock += 14.seconds
        assertEquals("*.apps.example.com", proxy.wildcard())
        assertEquals(listOf("POST", "GET"), calls.map { it.method })
        assertEquals(listOf("${origin}api/v2/authcheck", "${origin}api/v2/regions"), calls.map { it.url.toString() })
        calls.first().assertBody("""{"checks":{"editWorkspaceProxies":{"object":{"resource_type":"workspace_proxy"},"action":"create"}}}""")
        clock += 1.seconds
        regions = ""
        assertNull(proxy.wildcard())
        assertEquals(4, calls.size)
        regions = """{"regions":[{"name":"primary","wildcard_hostname":"*.changed.example.com"}]}"""
        assertEquals("*.changed.example.com", proxy().wildcard())
        assertNull(proxy.wildcard())
        clock += 15.seconds
        assertEquals("*.changed.example.com", proxy.wildcard())
    }

    @Test fun `only entitled proxy administrators request detailed proxies`() = runBlocking {
        val licensed = """{"has_license":true,"features":{"workspace_proxy":{"enabled":true,"entitlement":"grace_period"}}}"""
        assertEquals("*.apps.example.com", proxy("true", licensed).wildcard())
        assertEquals(listOf("authcheck", "entitlements", "workspaceproxies"), calls.map { it.url.pathSegments.last() })
        for (body in listOf("{}", "", licensed.replace("grace_period", "future"))) {
            assertEquals("*.apps.example.com", proxy("true", body).wildcard())
            assertEquals("/api/v2/regions", calls.last().url.encodedPath)
        }
        assertEquals("*.apps.example.com", proxy("\"true\"", licensed).wildcard())
        assertEquals("/api/v2/regions", calls.last().url.encodedPath)
    }

    @Test fun `absent or malformed primary host does not use another region`() = runBlocking {
        for (data in listOf("invalid", "{}", """{"regions":[{"name":"other","wildcard_hostname":"*.other.example.com"}]}""",
            """{"regions":[{"name":"primary","wildcard_hostname":1}]}""", """{"regions":[{"name":"primary","wildcard_hostname":""}]}""")) {
            regions = data
            assertNull(proxy().wildcard())
        }
    }

    @Test fun `only the exact chat agent and actual workspace owner can receive port links`() {
        val row = JSONObject("""{"name":"lab","owner_name":"owner","latest_build":{"resources":[{"agents":[
            {"id":"a","name":"other"},{"id":"b","name":"bound"}]}]}}""")
        val workspace = BoundWorkspace.decode(row)
        val record = ChatRecord("chat", "waiting", false, "work", null, agent = "b")
        val host = "*.apps.example.com"
        val view = ConversationView(workspace = workspace, record = record, proxyWildcard = host)
        assertEquals(PortForwardHost(host, "bound", "lab", "owner"), view.portForwardHost)
        assertNull(view.copy(proxyWildcard = null).portForwardHost)
        assertNull(view.copy(workspace = workspace.copy(owner = "")).portForwardHost)
        assertNull(view.copy(record = record.copy(agent = "missing")).portForwardHost)
        assertNull(view.copy(record = record.copy(agent = null)).portForwardHost)
        assertNull(view.withWorkspace(record.copy(workspaceId = null), null).portForwardHost)
        assertEquals(PortForwardHost(host, "other", "renamed", "owner"),
            view.withWorkspace(record.copy(agent = "a"), workspace.copy(name = "renamed")).portForwardHost)
    }

    @Test fun `binding eligibility matches the host builder without needing a wildcard`() {
        val row = JSONObject("""{"name":"lab","owner_name":"owner","latest_build":{"resources":[{"agents":[
            {"id":"a","name":""},{"id":"b","name":"bound"}]}]}}""")
        val workspace = BoundWorkspace.decode(row)
        val record = ChatRecord("chat", "waiting", false, "work", null, agent = "b")
        val view = ConversationView(workspace = workspace, record = record)
        assertEquals("bound", view.portForwardAgent?.name)
        assertNull(view.portForwardHost)
        for (incomplete in listOf(
            view.copy(workspace = workspace.copy(name = " ")),
            view.copy(workspace = workspace.copy(owner = "")),
            view.copy(workspace = workspace.copy(agents = emptyMap())),
            view.copy(record = record.copy(agent = "a")),
            view.copy(record = record.copy(agent = null)),
            view.withWorkspace(record.copy(workspaceId = null), null),
        )) {
            assertNull(incomplete.portForwardAgent)
            assertNull(incomplete.copy(proxyWildcard = "*.apps.example.com").portForwardHost)
        }
    }

    @Test fun `ports need a wildcard host and the agent's forwarding app`() {
        val row = JSONObject("""{"name":"lab","owner_name":"owner","status":"running","latest_build":{"resources":[{"agents":[
            {"id":"b","name":"bound","status":"connected","display_apps":["port_forwarding_helper"]},
            {"id":"c","name":"plain","status":"connected","display_apps":["web_terminal"]}]}]}}""")
        val view = ConversationView(workspace = BoundWorkspace.decode(row), proxyWildcard = "*.apps.example.com",
            record = ChatRecord("chat", "waiting", false, "work", null, agent = "b"))
        assertTrue(view.offersPorts)
        assertFalse(view.copy(proxyWildcard = null).offersPorts)
        assertFalse(view.copy(record = view.record!!.copy(agent = "c")).offersPorts)
        assertFalse(view.copy(record = view.record!!.copy(agent = "missing")).offersPorts)
    }

    @Test fun `a stopped workspace starts, or updates when the template requires it`() {
        fun action(status: String, transition: String, outdated: Boolean = false, required: Boolean = false) =
            BoundWorkspace.decode(JSONObject("""{"outdated":$outdated,"template_require_active_version":$required,
                "latest_build":{"status":"$status","transition":"$transition","resources":[]}}""")).startAction()
        assertEquals(StartAction.Start, action("stopped", "stop"))
        assertEquals(StartAction.Start, action("canceled", "start"))
        assertEquals(StartAction.Start, action("stopped", "stop", outdated = true))
        assertEquals(StartAction.Update, action("stopped", "stop", outdated = true, required = true))
        assertEquals(StartAction.Start, action("failed", "start"))
        assertNull(action("failed", "stop"))
        assertNull(action("running", "start"))
        assertNull(action("deleted", "delete"))
    }
}
