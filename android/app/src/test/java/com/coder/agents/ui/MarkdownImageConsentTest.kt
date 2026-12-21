package com.coder.agents.ui

import com.coder.agents.conversation.PortForwardHost
import com.coder.agents.conversation.remoteImageSource
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test

class MarkdownImageConsentTest {
    private val origin = "https://coder.example.com:9443/".toHttpUrl()

    private val source = "https://img.example.net/pic.png"
    private val remote = remoteImageSource(source, origin)!!

    @Test fun `only external images in durable messages get a visit key`() {
        assertEquals(MarkdownImageConsent(7L, source, origin, remote.url), imageConsent(7L, source, origin, remote))
        assertNull(imageConsent(null, source, origin, remote))
        assertNull(imageConsent(7L, source, null, remote))
        assertNull(imageConsent(7L, source, origin, null))
        assertNull(imageConsent(7L, "/local", origin, remoteImageSource("/local", origin)))
    }

    @Test fun `another message, raw source or origin needs its own approval`() {
        val approval = imageConsent(7L, source, origin, remote)!!
        val relative = "//img.example.net/pic.png"
        val other = "https://coder.example.com/".toHttpUrl()
        assertEquals(remote, remoteImageSource(relative, origin))
        assertNotEquals(approval, imageConsent(7L, relative, origin, remote))
        assertNotEquals(approval, imageConsent(7L, source, other, remote))
        assertNotEquals(approval, imageConsent(8L, source, origin, remote))
    }

    @Test fun `a new proxy destination needs approval even for the same source`() {
        val local = "http://localhost:8080/pic.png"
        fun via(wildcard: String): MarkdownImageConsent {
            val proxy = PortForwardHost(wildcard, "agent", "workspace", "owner")
            return imageConsent(7L, local, origin, remoteImageSource(local, origin, proxy))!!
        }
        assertNotEquals(via("*.one.example.org"), via("*.two.example.org"))
    }
}
