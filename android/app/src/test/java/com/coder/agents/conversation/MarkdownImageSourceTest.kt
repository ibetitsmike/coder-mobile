package com.coder.agents.conversation

import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

class MarkdownImageSourceTest {
    private val origin = "https://coder.example.com:8443".toHttpUrl()

    private fun source(src: String) = remoteImageSource(src, origin)

    @Test fun `external requests require approval and include no credentials`() {
        val remote = source("//cdn.example.com/a.png")!!
        assertNull(remote.request(consented = false))
        val local = source("/b.png")!!
        for (request in listOf(remote.request(true)!!, local.request(false)!!)) {
            assertEquals("GET", request.method)
            assertEquals(0, request.headers.size)
        }
        assertEquals(remote.url, remote.request(true)?.url)
        assertEquals(local.url, local.request(false)?.url)
    }

    @Test fun `only known base64 rasters are inline sources`() {
        assertEquals("image/png", inlineMarkdownImage("data:image/png;base64,AQI=")?.media)
        assertNull(inlineMarkdownImage("data:image/svg+xml;base64,AQI="))
        assertNull(inlineMarkdownImage("data:text/plain;base64,AQI="))
        assertNull(inlineMarkdownImage("data:image/jpeg,raw"))
        assertNull(inlineMarkdownImage("data:image/gif;base64,"))
    }

    @Test fun `mixed case inline image headers decode without fetching`() = runBlocking {
        val image = inlineMarkdownImage("DATA:Image/PNG;Base64,AQI=")!!
        assertEquals("image/png", image.media)
        assertArrayEquals(byteArrayOf(1, 2), image.bytes { error("unexpected GET") })
    }

    @Test fun `malformed inline payloads fail only when decoded`() {
        val image = inlineMarkdownImage("data:image/png;base64,####")!!
        assertThrows(IllegalArgumentException::class.java) { runBlocking { image.bytes { error("unexpected GET") } } }
    }

    @Test fun `oversized inline payloads are rejected before any decode`() {
        assertNull(inlineMarkdownImage("data:image/png;base64," + "A".repeat(inlineEncodedLimit + 1)))
    }

    @Test fun `the longest encodable inline payload still respects the decoded cap`() {
        val image = inlineMarkdownImage("data:image/webp;base64," + "A".repeat(inlineEncodedLimit))!!
        assertThrows(IllegalArgumentException::class.java) { runBlocking { image.bytes { error("unexpected GET") } } }
    }

    @Test fun `incomplete and extended headers are rejected`() {
        assertNull(inlineMarkdownImage("data:image/png;base64"))
        assertNull(inlineMarkdownImage("data:image/png;base64;x=1,AQI="))
        assertNull(inlineMarkdownImage("data:image/png;base64,"))
        assertNull(source("DATA:image/png;base64,AQI="))
    }

    @Test fun `absolute localhost images are gated by the forwarded origin and relative paths stay local`() {
        val local = "https://localhost:8443".toHttpUrl()
        val forward = PortForwardHost("*.apps.example.com", "agent", "demo", "owner")
        val image = remoteImageSource("http://localhost:3000/image?q=1", local, forward)!!
        assertEquals("https://3000--agent--demo--owner.apps.example.com/image?q=1", image.url.toString())
        assertNull(image.request(false))
        assertEquals(image.url, image.request(true)?.url)
        assertEquals("https://localhost:8443/image", remoteImageSource("/image", local, forward)?.url.toString())
        assertEquals(local, remoteImageSource("//localhost:8443/", local, forward)?.url)
        assertNull(remoteImageSource("https://user@localhost:3000/image", local, forward))
        assertNull(remoteImageSource("https://localhost:3000/a\\b", local, forward))
        assertNull(remoteImageSource("http://remote.example.com/image", local, forward))
        assertNull(remoteImageSource("http://localhost/image", local, forward.copy(wildcard = "bad/*")))
    }

    @Test fun `relative and protocol-relative paths resolve against the origin`() {
        assertEquals(false, source("img.png")!!.external)
        assertEquals("https://coder.example.com:8443/emojis/1f4bb.png", source("/emojis/1f4bb.png")!!.url.toString())
        assertEquals(false, source("./relative/path.png")!!.external)
        assertEquals(false, source("#fragment")!!.external)
        assertEquals("https://attacker.example.net/x.png", source("//attacker.example.net/x.png")!!.url.toString())
        assertEquals(true, source("//attacker.example.net/x.png")!!.external)
    }

    @Test fun `same site needs the exact canonical host and effective port`() {
        assertFalse(source("https://CODER.Example.COM:8443/icon.png")!!.external)
        assertFalse(source("https://coder.example.com:8443/icon.png")!!.external)
        assertEquals(true, source("https://coder.example.com/icon.png")!!.external)
        assertEquals(true, source("https://coder.example.com:8444/icon.png")!!.external)
        assertEquals(true, source("https://coder.example.com.evil.example/img.png")!!.external)
        assertEquals(true, source("https://coder.example.net/img.png")!!.external)
    }

    @Test fun `encoded and lookalike hosts classify by the canonical host`() {
        assertEquals(false, source("https://coder%2Eexample%2Ecom:8443/icon.png")!!.external)
        assertEquals(true, source("https://xn--ttacker-4za.example/icon.png")!!.external)
        assertEquals(true, source("HTTPS://ATTACKER.EXAMPLE.NET/img.png")!!.external)
        assertEquals(true, source("  https://attacker.example.net/img.png  ")!!.external)
    }

    @Test fun `credentials are never classified`() {
        assertNull(source("https://user@attacker.example.net/img.png"))
        assertNull(source("https://user:secret@attacker.example.net/img.png"))
        assertNull(source("https://user@coder.example.com:8443/img.png"))
    }

    @Test fun `blocked shapes return null`() {
        assertNull(source(""))
        assertNull(source("   \n "))
        assertNull(source("/\\attacker.example.net/img.png"))
        assertNull(source("\\\\attacker.example.net\\img.png"))
        assertNull(source("https://attacker.example.net/im\u0000g.png"))
        assertNull(source("https://["))
        assertNull(source("http://attacker.example.net/img.png"))
        assertNull(source("http://coder.example.com:8443/img.png"))
        assertNull(source("ftp://attacker.example.net/img.png"))
        assertNull(source("file:///etc/passwd"))
        assertNull(source("javascript:alert(1)"))
        assertNull(source("blob:https://coder.example.com:8443/1234-5678"))
        assertNull(source("data:image/png;base64,iVBORw0KGgo="))
    }
}
