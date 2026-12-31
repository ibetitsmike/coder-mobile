package com.coder.agents.conversation

import com.coder.agents.chats.ChatStatus
import com.coder.agents.workspaces.Region
import java.time.Instant
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class PortForwardHostTest {
    private val host = PortForwardHost("*.proxy-host.tld", "my-agent", "my-workspace", "my-username")
    private fun rewrite(link: String): HttpUrl? = host.rewrite(link.toHttpUrl())

    @Test fun `http and https links pin exact default and explicit ports`() {
        assertEquals("https://80--my-agent--my-workspace--my-username.proxy-host.tld/path",
            rewrite("http://localhost/path")!!.toString())
        assertEquals("https://443s--my-agent--my-workspace--my-username.proxy-host.tld/path",
            rewrite("https://localhost/path")!!.toString())
        assertEquals("https://3000--my-agent--my-workspace--my-username.proxy-host.tld/path",
            rewrite("http://localhost:3000/path")!!.toString())
        assertEquals("https://8443s--my-agent--my-workspace--my-username.proxy-host.tld/path",
            rewrite("https://localhost:8443/path")!!.toString())
    }

    @Test fun `loopback ip addresses rewrite like localhost`() {
        assertEquals("https://5000--my-agent--my-workspace--my-username.proxy-host.tld/api",
            rewrite("http://127.0.0.1:5000/api")!!.toString())
        assertEquals("https://8080--my-agent--my-workspace--my-username.proxy-host.tld/",
            rewrite("http://0.0.0.0:8080/")!!.toString())
    }

    @Test fun `encoded paths and queries survive and fragments drop`() {
        assertEquals("https://3000--my-agent--my-workspace--my-username.proxy-host.tld/a%20b?key=value",
            rewrite("http://localhost:3000/a%20b?key=value#frag")!!.toString())
        assertEquals("https://3000--my-agent--my-workspace--my-username.proxy-host.tld/path",
            rewrite("http://localhost:3000/path?")!!.toString())
    }

    @Test fun `names pass through the canonical lowercased host`() {
        val mixed = PortForwardHost("*.Proxy-Host.TLD", "My-Agent", "my_workspace", "My.User")
        assertEquals("https://3000--my-agent--my_workspace--my.user.proxy-host.tld/",
            mixed.rewrite("http://localhost:3000/".toHttpUrl())!!.toString())
    }

    @Test fun `optional numeric proxy ports survive and non numeric ones reject`() {
        val ported = PortForwardHost("*.proxy-host.tld:8080", "a", "w", "o")
        assertEquals("https://3000--a--w--o.proxy-host.tld:8080/p",
            ported.rewrite("http://localhost:3000/p".toHttpUrl())!!.toString())
        assertNull(PortForwardHost("*.proxy-host.tld:abc", "a", "w", "o").rewrite("http://localhost:3000/".toHttpUrl()))
    }

    @Test fun `other links come back unchanged`() {
        val link = "https://example.com/page?q=1#frag".toHttpUrl()
        assertSame(link, host.rewrite(link))
    }

    @Test fun `wildcard and workspace components cannot add credentials or a path`() {
        val link = "http://localhost:3000/".toHttpUrl()
        for (invalid in listOf("*.apps.example.com@other.example.com", "*.apps.example.com\\example",
            "*.apps.example.com:", "*.apps.example.com:65536", "*.apps.example.com:80:90", "https://*.apps.example.com")) {
            assertNull(host.copy(wildcard = invalid).rewrite(link))
        }
        for (invalid in listOf("", "?name", "name@other", "other%2ename", "a/b", "*")) {
            assertNull(host.copy(owner = invalid).rewrite(link))
        }
    }

    @Test fun `malformed targets reject`() {
        assertNull(rewrite("http://user:pass@localhost:3000/"))
        assertNull(PortForwardHost("proxy-host.tld", "a", "w", "o").rewrite("http://localhost:3000/".toHttpUrl()))
        assertNull(PortForwardHost("*.proxy/host", "a", "w", "o").rewrite("http://localhost:3000/".toHttpUrl()))
        assertNull(PortForwardHost("*.proxy-host.tld", "a:b", "w", "o").rewrite("http://localhost:3000/".toHttpUrl()))
        assertNull(PortForwardHost("*.proxy-host.tld", "a\\b", "w", "o").rewrite("http://localhost:3000/".toHttpUrl()))
        assertNull(PortForwardHost("*\u0000.proxy-host.tld", "a", "w", "o").rewrite("http://localhost:3000/".toHttpUrl()))
        assertNull(PortForwardHost("*.proxy-host.tld", "a/b?c#d@e", "w", "o").rewrite("http://localhost:3000/".toHttpUrl()))
    }

    private fun region(wildcard: String) = Region("p", "primary", "Primary", null, true, null, wildcard)

    @Test fun `only the exact chat agent and actual workspace owner can receive port links`() {
        val row = JSONObject("""{"name":"lab","owner_name":"owner","latest_build":{"resources":[{"agents":[
            {"id":"a","name":"other"},{"id":"b","name":"bound"}]}]}}""")
        val workspace = BoundWorkspace.decode(row)
        val record = ChatRecord("chat", ChatStatus.Waiting, false, "work", null, agent = "b")
        val host = "*.apps.example.com"
        val view = ConversationView(workspace = workspace, record = record, region = region(host))
        assertEquals(PortForwardHost(host, "bound", "lab", "owner"), view.portForwardHost)
        assertNull(view.copy(region = null).portForwardHost)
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
        val record = ChatRecord("chat", ChatStatus.Waiting, false, "work", null, agent = "b")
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
            assertNull(incomplete.copy(region = region("*.apps.example.com")).portForwardHost)
        }
    }

    @Test fun `a deadline outside the web's dates is no deadline`() {
        fun deadline(stamp: String) =
            BoundWorkspace.decode(JSONObject("""{"name":"lab","latest_build":{"deadline":"$stamp"}}""")).deadline
        assertNull(deadline("-300000-01-01T00:00:00Z"))
        assertNull(deadline("soon"))
        assertEquals(Instant.parse("2026-12-30T10:00:00Z"), deadline("2026-12-30T12:00:00+02:00"))
    }

    @Test fun `ports need a wildcard host and the agent's forwarding app`() {
        val row = JSONObject("""{"name":"lab","owner_name":"owner","status":"running","latest_build":{"resources":[{"agents":[
            {"id":"b","name":"bound","status":"connected","display_apps":["port_forwarding_helper"]},
            {"id":"c","name":"plain","status":"connected","display_apps":["web_terminal"]}]}]}}""")
        val view = ConversationView(workspace = BoundWorkspace.decode(row), region = region("*.apps.example.com"),
            record = ChatRecord("chat", ChatStatus.Waiting, false, "work", null, agent = "b"))
        assertTrue(view.offersPorts)
        assertFalse(view.copy(region = null).offersPorts)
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
