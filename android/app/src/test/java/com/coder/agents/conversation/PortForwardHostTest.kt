package com.coder.agents.conversation

import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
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
}
