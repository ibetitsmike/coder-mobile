package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import com.coder.agents.ui.escapeHTML
import com.coder.agents.ui.previewOriginRule
import com.coder.agents.ui.previewWrapperHTML
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

// AppPreviewSignInResponse.decode and the pieces the web view trusts.
@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class PreviewResponseTest {
    private val deployment = "https://coder.example.com/".toHttpUrl()

    private fun response(url: String = "https://app.example.com/", origin: String = "https://app.example.com",
        sandbox: String = "allow-scripts allow-same-origin") =
        JSONObject().put("url", url).put("origin", origin).put("sandbox", sandbox)

    @Test fun `a well formed response decodes`() {
        val decoded = AppPreviewSignInResponse.decode(response(), deployment)!!
        assertEquals("https://app.example.com/", decoded.url)
        assertEquals("https://app.example.com", decoded.origin)
        assertEquals("allow-scripts allow-same-origin", decoded.sandbox)
    }

    @Test fun `the origin must be a bare https origin`() {
        assertNull(AppPreviewSignInResponse.decode(response(origin = "http://app.example.com"), deployment))
        assertNull(AppPreviewSignInResponse.decode(response(origin = "https://app.example.com/preview"), deployment))
        assertNull(AppPreviewSignInResponse.decode(response(origin = "https://app.example.com?x=1"), deployment))
        assertNull(AppPreviewSignInResponse.decode(response(origin = "https://user@app.example.com"), deployment))
        assertNull(AppPreviewSignInResponse.decode(response(origin = "app.example.com"), deployment))
        assertNull(AppPreviewSignInResponse.decode(response(origin = ""), deployment))
    }

    @Test fun `the url must stay on the origin and the origin off the deployment`() {
        assertNull(AppPreviewSignInResponse.decode(response(url = "https://other.example.com/"), deployment))
        assertNull(AppPreviewSignInResponse.decode(response(url = "https://app.example.com:8443/"), deployment))
        assertNull(AppPreviewSignInResponse.decode(response(url = "not a url"), deployment))
        assertNull(AppPreviewSignInResponse.decode(response(origin = "https://coder.example.com"), deployment))
    }

    @Test fun `the sandbox allows only the framing tokens`() {
        assertNull(AppPreviewSignInResponse.decode(response(sandbox = "allow-scripts allow-top-navigation"), deployment))
        assertNull(AppPreviewSignInResponse.decode(response(sandbox = "allow-scripts  allow-downloads"), deployment))
        assertEquals("allow-scripts", AppPreviewSignInResponse.decode(response(sandbox = "allow-scripts"), deployment)!!.sandbox)
        assertEquals("", AppPreviewSignInResponse.decode(response(sandbox = ""), deployment)!!.sandbox)
    }

    @Test fun `the wrapper escapes the address and the title`() {
        val address = AppPreviewSignInResponse("https://app.example.com/a?b=1&c=<2>", "https://app.example.com",
            "allow-scripts")
        val html = previewWrapperHTML(address, "Sto\"re'<&>")
        assertTrue(html.startsWith("<!doctype html>"))
        assertTrue(html.contains("name=\"viewport\""))
        assertTrue(html.contains("Content-Security-Policy\" content=\"default-src &#39;none&#39;; style-src &#39;unsafe-inline&#39;; frame-src https://app.example.com\""))
        assertTrue(html.contains("src=\"https://app.example.com/a?b=1&amp;c=&lt;2&gt;\""))
        assertTrue(html.contains("title=\"Sto&quot;re&#39;&lt;&amp;&gt;\""))
        assertTrue(html.contains("sandbox=\"allow-scripts\""))
        assertTrue(html.contains("referrerpolicy=\"no-referrer\""))
        assertTrue(html.contains("style=\"position:fixed;inset:0;width:100%;height:100%;border:0;background:#fff\""))
        assertFalse(html.contains("<2>"))
        assertEquals("&lt;script&gt;", escapeHTML("<script>"))
    }

    @Test fun `the origin rule is the bare host with an explicit port only off the default`() {
        assertEquals("https://coder.example.com", previewOriginRule(deployment))
        assertEquals("https://coder.example.com:8443", previewOriginRule("https://coder.example.com:8443/".toHttpUrl()))
    }

    @Test fun `the profile name is an rfc 9562 version 8 uuid`() {
        val name = previewProfileName(deployment, "user")
        assertTrue(Regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}").matches(name))
        assertEquals('8', name[14])
        assertTrue(name[19] in "89ab")
        // The name binds the origin and the account, not the preview.
        assertEquals(name, previewProfileName(deployment, "user"))
        assertFalse(name == previewProfileName("https://other.example.com/".toHttpUrl(), "user"))
        assertFalse(name == previewProfileName(deployment, "someone-else"))
    }

    @Test fun `a mount signs in once and ignores later messages`() = runTest {
        val address = AppPreviewSignInResponse("https://app.example.com/", "https://app.example.com", "allow-scripts")
        var signIns = 0
        val model = PreviewModel(target(), deployment, "user", { address }, { signIns++; address }, this)
        model.load()
        model.signInNeeded("https://app.example.com", 0)
        runCurrent()
        assertEquals(1, signIns)
        model.signInNeeded("https://app.example.com", 0)
        model.signInNeeded("https://other.example.com", 0)
        model.signInNeeded("https://app.example.com", 1)
        runCurrent()
        assertEquals(1, signIns)
    }

    @Test fun `a sign-in answer for an older mount is dropped`() = runTest {
        val address = AppPreviewSignInResponse("https://app.example.com/", "https://app.example.com", "allow-scripts")
        val signed = AppPreviewSignInResponse("https://app.example.com/signed", "https://app.example.com", "allow-scripts")
        val gate = kotlinx.coroutines.CompletableDeferred<Unit>()
        val model = PreviewModel(target(), deployment, "user", { address }, { gate.join(); signed }, this)
        model.load()
        model.signInNeeded("https://app.example.com", 0)
        runCurrent()
        model.reload()
        gate.complete(Unit)
        runCurrent()
        assertEquals(PreviewPhase.Frame(address), model.phase)
    }

    @Test fun `reload refetches only after an address error`() = runTest {
        val address = AppPreviewSignInResponse("https://app.example.com/", "https://app.example.com", "allow-scripts")
        var addresses = 0
        val model = PreviewModel(target(), deployment, "user", {
            addresses++
            if (addresses == 1) throw HttpFailure(500, "the preview host is down")
            address
        }, { address }, this)
        model.load()
        assertEquals(PreviewPhase.Failed("the preview host is down"), model.phase)
        model.reload()
        runCurrent()
        assertEquals(2, addresses)
        model.reload()
        runCurrent()
        assertEquals(2, addresses)
        assertEquals(PreviewPhase.Frame(address), model.phase)
    }

    @Test fun `a plain network error keeps refetching off until reload`() = runTest {
        val address = AppPreviewSignInResponse("https://app.example.com/", "https://app.example.com", "allow-scripts")
        var addresses = 0
        val model = PreviewModel(target(), deployment, "user", {
            addresses++
            if (addresses == 1) throw java.io.IOException("down")
            address
        }, { address }, this)
        model.load()
        assertEquals(PreviewPhase.Loading, model.phase)
        model.reload()
        runCurrent()
        assertEquals(2, addresses)
        assertEquals(PreviewPhase.Frame(address), model.phase)
    }

    private fun target() = AppPreviewTarget("tool-1", "Storefront", "w1", "main", "preview--site")
}
