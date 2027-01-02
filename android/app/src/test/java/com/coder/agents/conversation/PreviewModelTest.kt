package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SessionExpired
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class PreviewModelTest {
    private val deployment = "https://coder.example.com/".toHttpUrl()
    private val origin = "https://preview--8080--main--work--me.apps.example.com"
    private val target = AppPreviewTarget("Storefront", "w", "main", "preview--8080", "/cart?x=1")

    private fun answer(url: String = "${this.origin}/", origin: String = this.origin, sandbox: String = "allow-scripts allow-same-origin allow-forms") =
        JSONObject().put("url", url).put("origin", origin).put("sandbox", sandbox)

    private fun decode(answer: JSONObject) = AppPreviewSignInResponse.decode(answer, deployment)

    private fun result(vararg fields: Pair<String, Any?>) = parseOpenPreviewResult(JSONObject().put("title", "Storefront")
        .put("workspace_id", "w").put("agent_name", "main").put("preview_slug", "preview--8080").apply { fields.forEach { put(it.first, it.second) } })

    @Test fun `a result needs strings of the right shape`() {
        assertEquals(target, result("url_path" to "/cart?x=1"))
        assertNull(result()!!.urlPath)
        for (field in listOf("title", "workspace_id", "agent_name", "preview_slug")) {
            assertNull(field, result(field to null))
            assertNull(field, result(field to 7))
        }
        assertNull(result("preview_slug" to "code-server"))
        assertNull(result("url_path" to "cart"))
        assertNull(result("url_path" to JSONObject.NULL))
        assertNull(result("url_path" to 7))
        assertNull(parseOpenPreviewResult(null))
    }

    @Test fun `a title cannot be disguised`() {
        for (title in listOf("", "a".repeat(81), "pay\u202Egnp.exe", "zero\u200Bwidth", "line\u2028break", "para\u2029graph", "new\nline", "\u0007")) {
            assertNull(result("title" to title))
        }
        assertNotNull(result("title" to "\uD83D\uDE00".repeat(80)))
        assertNull(result("title" to "\uD83D\uDE00".repeat(81)))
    }

    @Test fun `only an https origin other than the deployment is framed`() {
        assertNotNull(decode(answer()))
        assertNotNull(decode(answer("https://a.example.com:8443/x", "https://a.example.com:8443")))
        for (bad in listOf("http://a.example.com", "https://a.example.com/", "https://a.example.com?x", "https://a.example.com#x",
            "https://user@a.example.com", "https://a.example.com; script-src *", "https://*.example.com", "https://coder.example.com",
            "https://CODER.example.com:443", "javascript:alert(1)", "")) assertNull(bad, decode(answer("$bad/", bad)))
        assertNull(decode(JSONObject()))
    }

    @Test fun `the url stays on its origin and the sandbox stays strict`() {
        for (url in listOf("https://evil.example.com/", "$origin.evil.com/", "$origin@evil.com/", "$origin:8443/", "http${origin.drop(5)}/",
            "javascript:alert(1)", "data:text/html,x", "")) assertNull(url, decode(answer(url)))
        assertNotNull(decode(answer(sandbox = "")))
        for (token in listOf("allow-top-navigation", "allow-popups", "allow-modals", "allow-downloads", "allow-scripts\tallow-popups")) {
            assertNull(token, decode(answer(sandbox = "allow-scripts $token")))
        }
    }

    private fun TestScope.model(request: suspend (String, JSONObject) -> JSONObject) =
        PreviewModel(target, deployment, "profile", this, request)

    @Test fun `a load signs in once, only for its own origin`() = runTest {
        val asked = mutableListOf<String>()
        val model = model { path, body ->
            asked += path
            assertEquals("""{"agent_name":"main","preview_slug":"preview--8080","url_path":"/cart?x=1"}""", body.toString().replace("\\/", "/"))
            if (path == "sign-in") answer("$origin/?token=t") else answer()
        }
        model.load()
        runCurrent()
        model.signInNeeded("https://evil.example.com", model.mount)
        model.signInNeeded(origin, model.mount + 1)
        runCurrent()
        assertEquals(listOf("address"), asked)
        repeat(3) { model.signInNeeded(origin, model.mount); runCurrent() }
        assertEquals(listOf("address", "sign-in"), asked)
        assertEquals("$origin/?token=t", (model.phase as PreviewPhase.Frame).address.url)
        model.reload()
        assertEquals("$origin/", (model.phase as PreviewPhase.Frame).address.url)
        model.signInNeeded(origin, model.mount)
        runCurrent()
        assertEquals(3, asked.size)
    }

    @Test fun `full size hears of a sign-in before it starts`() = runTest {
        val order = mutableListOf<String>()
        val model = model { path, _ -> order += path; answer() }
        model.onSignIn = { order += "smaller" }
        model.load()
        runCurrent()
        model.signInNeeded("https://evil.example.com", model.mount)
        model.signInNeeded(origin, model.mount)
        runCurrent()
        assertEquals(listOf("address", "smaller", "sign-in"), order)
    }

    @Test fun `a sign-in answer after a reload is ignored`() = runTest {
        val answers = CompletableDeferred<JSONObject>()
        val model = model { path, _ -> if (path == "sign-in") answers.await() else answer() }
        model.load()
        runCurrent()
        model.signInNeeded(origin, model.mount)
        runCurrent()
        assertTrue(model.phase is PreviewPhase.Loading)
        model.reload()
        answers.complete(answer("$origin/?token=old"))
        runCurrent()
        assertEquals("$origin/", (model.phase as PreviewPhase.Frame).address.url)
    }

    @Test fun `every failure shows and Reload recovers`() = runTest {
        val failures = mutableListOf<() -> JSONObject>({ throw IOException() }, { throw HttpFailure(500, "down") }, { JSONObject() },
            { JSONObject("no json") })
        val model = model { _, _ -> failures.removeFirstOrNull()?.invoke() ?: answer() }
        model.load()
        for (message in listOf(null, "down", null, null)) {
            runCurrent()
            assertEquals(message, (model.phase as PreviewPhase.Failed).message)
            model.reload()
        }
        runCurrent()
        assertTrue(model.phase is PreviewPhase.Frame)
    }

    @Test fun `a failed sign-in shows its error, not the signed out page`() = runTest {
        val model = model { path, _ -> if (path == "sign-in") throw IOException() else answer() }
        model.load()
        runCurrent()
        model.signInNeeded(origin, model.mount)
        runCurrent()
        assertTrue(model.phase is PreviewPhase.Failed)
    }

    @Test fun `a crash drops the web view and waits for Reload`() = runTest {
        var released = 0
        val model = model { _, _ -> answer() }
        model.load()
        runCurrent()
        model.slot = object : PreviewWebViewSlot { override fun release() { released++ } }
        model.crashed()
        model.load()
        runCurrent()
        assertTrue(model.phase is PreviewPhase.Failed)
        assertEquals(1, released)
        assertNull(model.slot)
        model.reload()
        assertTrue(model.phase is PreviewPhase.Frame)
    }

    @Test fun `an expired session is not a failed preview`() = runTest {
        val model = model { _, _ -> throw SessionExpired() }
        model.load()
        runCurrent()
        assertEquals(PreviewPhase.Loading, model.phase)
    }

    @Test fun `each account has its own profile`() {
        val name = previewProfileName(deployment, "user")
        assertEquals(name, previewProfileName(deployment, "user"))
        assertNotEquals(name, previewProfileName(deployment, "other"))
        assertNotEquals(name, previewProfileName("https://other.example.com/".toHttpUrl(), "user"))
        assertTrue("user" !in name)
    }

    @Test fun `an MCP server that copies the tool's name is recognized from its call or its result`() {
        val call = """{"type":"tool-call","tool_call_id":"t","tool_name":"open_preview","args":{}"""
        val result = """{"type":"tool-result","tool_call_id":"t","tool_name":"open_preview","result":{}"""
        val server = ""","mcp_server_config_id":"5b1f7a52-6f0e-4a75-9a6e-6c1c3f1f0a11"}"""
        fun mcp(call: String, result: String): Boolean {
            val content = JSONArray("[$call,$result]").content()
            return (content.blocks.single() as MessageBlock.Tool).mcpServerConfigId != null || content.results.getValue("t").mcpServerConfigId != null
        }
        assertTrue(mcp(call + server, "$result}"))
        assertTrue(mcp("$call}", result + server))
        assertFalse(mcp("$call}", "$result}"))
    }
}
