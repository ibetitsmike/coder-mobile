package com.coder.agents.alerts

import com.coder.agents.auth.HttpFailure
import com.coder.agents.workspaces.PendingStarts
import com.coder.agents.workspaces.WorkspaceBuilds
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okio.Buffer
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class RetryWorkerTest {
    private val origin = "https://coder.example.com".toHttpUrl()
    private val latest = JSONObject()
    private val workspace = JSONObject("""{"id":"w","name":"dev","owner_id":"u","owner_name":"user","template_id":"t",
        "template_name":"Linux"}""").put("latest_build", latest)
    private val requests = mutableListOf<Request>()
    private val saved = mutableMapOf<String, String?>()
    private var allowed = true
    private var evaluated = "{}"
    private var readError: Exception? = null
    private var sendError: Exception? = null
    private val builds = WorkspaceBuilds(origin, starts = PendingStarts("u", saved::get) { key, value -> saved[key] = value }) { request ->
        requests += request
        when (request.url.encodedPath) {
            "/api/v2/workspaces/w" -> {
                readError?.let { throw it }
                workspace.toString()
            }
            "/api/v2/authcheck" -> """{"update":$allowed,"start":$allowed,"stop":$allowed}"""
            "/api/v2/templateversions/v1/dynamic-parameters/evaluate" -> evaluated
            "/api/v2/workspaces/w/builds" -> {
                val transition = transition(request)
                sendError?.let { throw it }
                if (transition == "stop") {
                    latest.put("id", "stop").put("build_number", 8).put("transition", "stop").put("status", "stopped")
                        .put("job", JSONObject().put("status", "succeeded"))
                    """{"id":"stop","workspace_id":"w","transition":"stop"}"""
                } else {
                    latest.put("id", "start").put("build_number", 9).put("transition", "start").put("status", "running")
                        .put("job", JSONObject().put("status", "running"))
                    """{"id":"start","workspace_id":"w","transition":"start"}"""
                }
            }
            else -> error(request.url.encodedPath)
        }
    }

    init {
        latest.put("id", "b").put("build_number", 7).put("transition", "start").put("status", "failed")
            .put("workspace_id", "w").put("template_version_id", "v1")
            .put("job", JSONObject().put("status", "failed"))
    }

    private fun transition(request: Request) = JSONObject(
        Buffer().also { request.body!!.writeTo(it) }.readUtf8()
    ).getString("transition")

    private fun buildRequests() = requests.filter { it.url.encodedPath == "/api/v2/workspaces/w/builds" }

    private fun retry(build: String = "b") = runBlocking { retryBuild(builds, "w", build) }

    @Test fun `another build is outdated and sends no build`() {
        assertEquals(ActionResult.Outdated, retry("another"))
        assertTrue(buildRequests().isEmpty())
        assertEquals(listOf("/api/v2/workspaces/w"), requests.map { it.url.encodedPath })
    }

    @Test fun `a build that did not fail is outdated and sends no build`() {
        latest.put("status", "running").put("job", JSONObject().put("status", "running"))
        assertEquals(ActionResult.Outdated, retry())
        assertTrue(buildRequests().isEmpty())
        assertEquals(listOf("/api/v2/workspaces/w"), requests.map { it.url.encodedPath })
    }

    @Test fun `retry without access is outdated and sends no build`() {
        allowed = false
        assertEquals(ActionResult.Outdated, retry())
        assertTrue(buildRequests().isEmpty())
        assertEquals(listOf("/api/v2/workspaces/w", "/api/v2/authcheck"), requests.map { it.url.encodedPath })
    }

    @Test fun `a failed start retry stops and starts the same build`() {
        assertEquals(ActionResult.Sent, retry())
        assertEquals(listOf("stop", "start"), buildRequests().map(::transition))
        assertTrue(saved.values.none { it != null })
    }

    @Test fun `ephemeral parameters are failed without a build`() {
        evaluated = """{"parameters":[{"name":"cache","ephemeral":true}]}"""
        assertEquals(ActionResult.Failed, retry())
        assertTrue(buildRequests().isEmpty())
    }

    @Test fun `a failed workspace read is failed and sends no build`() {
        readError = IllegalStateException("read")
        assertEquals(ActionResult.Failed, retry())
        assertTrue(buildRequests().isEmpty())
        assertEquals(1, requests.size)
    }

    @Test fun `a failed send is failed after the stop request`() {
        sendError = HttpFailure(403, "Denied")
        assertEquals(ActionResult.Failed, retry())
        assertEquals(listOf("stop"), buildRequests().map(::transition))
    }
}
