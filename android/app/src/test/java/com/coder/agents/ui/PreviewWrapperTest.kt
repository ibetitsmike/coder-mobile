package com.coder.agents.ui

import com.coder.agents.conversation.AppPreviewSignInResponse
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PreviewWrapperTest {
    @Test fun `the wrapper confines the frame and escapes what it is given`() {
        val html = previewWrapperHTML(AppPreviewSignInResponse("https://p.example.com/?a=\"&b='", "https://p.example.com", "allow-scripts"),
            "\"><script>alert(1)</script>")
        assertTrue("default-src &#39;none&#39;; style-src &#39;unsafe-inline&#39;; frame-src https://p.example.com\">" in html)
        assertTrue("src=\"https://p.example.com/?a=&quot;&amp;b=&#39;\"" in html)
        assertTrue("sandbox=\"allow-scripts\"" in html)
        assertTrue("referrerpolicy=\"no-referrer\"" in html)
        assertTrue("<script" !in html)
        assertEquals(1, Regex("<iframe").findAll(html).count())
    }
}
