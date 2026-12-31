package com.coder.agents.alerts

import com.coder.agents.auth.HttpFailure
import com.coder.agents.workspaces.PendingStart
import com.coder.agents.workspaces.PendingStartClaim
import com.coder.agents.workspaces.PendingStarts
import com.coder.agents.workspaces.WorkspaceAction
import com.coder.agents.workspaces.WorkspaceBuilds
import com.coder.agents.workspaces.pendingStartClaims
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okio.Buffer
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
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
    private val starts = PendingStarts("u", saved::get) { key, value -> saved[key] = value }
    private fun builds(decoding: CoroutineDispatcher = Dispatchers.Default) = WorkspaceBuilds(origin, decoding, starts) { request ->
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
        latestBuild("b", 7, "start", "failed", "failed")
    }

    private fun latestBuild(id: String, number: Int, transition: String, status: String, job: String) {
        latest.put("id", id).put("build_number", number).put("transition", transition).put("status", status)
            .put("workspace_id", "w").put("template_version_id", "v1")
            .put("initiator_id", "u").put("reason", "initiator")
            .put("job", JSONObject().put("status", job))
    }

    private fun transition(request: Request) = JSONObject(
        Buffer().also { request.body!!.writeTo(it) }.readUtf8()
    ).getString("transition")

    private fun buildRequests() = requests.filter { it.url.encodedPath == "/api/v2/workspaces/w/builds" }

    private fun retry(build: String = "b") = runBlocking { retryBuild(builds(), "w", build) }
    private fun retryClaimed(build: String = "b") = runBlocking {
        retryBuildClaimed(builds(), "u", "w", build)
    }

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

    @Test fun `a saved retry whose stop is latest sends only the start`() {
        starts.put(PendingStart("w", WorkspaceAction.Retry, "v1", 7, "stop"))
        latestBuild("stop", 8, "stop", "stopped", "succeeded")
        assertEquals(ActionResult.Sent, retry())
        assertEquals(listOf("start"), buildRequests().map(::transition))
        assertTrue(starts.all().isEmpty())
    }

    @Test fun `a stale saved retry retries the notification build`() {
        starts.put(PendingStart("w", WorkspaceAction.Retry, "v1", 7, "stop"))
        assertEquals(ActionResult.Sent, retry())
        assertEquals(listOf("stop", "start"), buildRequests().map(::transition))
        assertTrue(starts.all().isEmpty())
    }

    @Test fun `a saved retry overtaken by another build sends no build`() {
        starts.put(PendingStart("w", WorkspaceAction.Retry, "v1", 7, "stop"))
        latestBuild("other", 9, "start", "running", "running")
        assertEquals(ActionResult.Outdated, retry())
        assertTrue(buildRequests().isEmpty())
    }

    @Test fun `a saved retry for another workspace does not change this retry`() {
        starts.put(PendingStart("other", WorkspaceAction.Retry, "v1", 7, "stop"))
        assertEquals(ActionResult.Sent, retry())
        assertEquals(listOf("stop", "start"), buildRequests().map(::transition))
    }

    @Test fun `a saved start of another action does not change this retry`() {
        starts.put(PendingStart("w", WorkspaceAction.Restart, "v1", 7, "stop"))
        assertEquals(ActionResult.Sent, retry())
        assertEquals(listOf("stop", "start"), buildRequests().map(::transition))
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

    @Test fun `a waiting worker resumes a retry the app left behind`() = runTest {
        val claim = PendingStartClaim(origin, "u", "w")
        assertTrue(pendingStartClaims.add(claim))
        starts.put(PendingStart("w", WorkspaceAction.Retry, "v1", 7, "stop"))
        latestBuild("stop", 8, "stop", "stopped", "succeeded")
        var result: ActionResult? = null
        val job = launch {
            result = retryBuildClaimed(builds(StandardTestDispatcher(testScheduler)), "u", "w", "b")
        }
        try {
            runCurrent()
            advanceTimeBy(1_000)
            runCurrent()
            assertTrue(job.isActive)
            assertTrue(requests.isEmpty())
            pendingStartClaims.remove(claim)
            advanceUntilIdle()
            assertEquals(ActionResult.Sent, result)
            assertEquals(listOf("start"), buildRequests().map(::transition))
            assertFalse(pendingStartClaims.contains(claim))
        } finally {
            pendingStartClaims.remove(claim)
            job.cancelAndJoin()
        }
    }

    @Test fun `a retry on a copy of the deployment does not hold the worker back`() {
        val claim = PendingStartClaim("https://copy.example.com".toHttpUrl(), "u", "w")
        assertTrue(pendingStartClaims.add(claim))
        try {
            assertEquals(ActionResult.Sent, retryClaimed())
        } finally {
            pendingStartClaims.remove(claim)
        }
    }

    @Test fun `a waiting worker does nothing when the app finished its retry`() = runTest {
        val claim = PendingStartClaim(origin, "u", "w")
        assertTrue(pendingStartClaims.add(claim))
        var result: ActionResult? = null
        val job = launch {
            result = retryBuildClaimed(builds(StandardTestDispatcher(testScheduler)), "u", "w", "b")
        }
        try {
            runCurrent()
            assertTrue(job.isActive)
            pendingStartClaims.remove(claim)
            advanceUntilIdle()
            assertTrue(job.isCompleted)
            assertNull(result)
            assertTrue(requests.isEmpty())
        } finally {
            pendingStartClaims.remove(claim)
            job.cancelAndJoin()
        }
    }

    @Test fun `cancelling a wait leaves the app claim in place`() = runTest {
        val claim = PendingStartClaim(origin, "u", "w")
        assertTrue(pendingStartClaims.add(claim))
        val job = launch {
            retryBuildClaimed(builds(StandardTestDispatcher(testScheduler)), "u", "w", "b")
        }
        try {
            runCurrent()
            assertTrue(job.isActive)
            job.cancelAndJoin()
            assertTrue(pendingStartClaims.contains(claim))
            assertTrue(requests.isEmpty())
        } finally {
            pendingStartClaims.remove(claim)
            job.cancelAndJoin()
        }
    }

    @Test fun `a claimed retry releases its claim after failure`() {
        sendError = HttpFailure(403, "Denied")
        val claim = PendingStartClaim(origin, "u", "w")
        try {
            assertEquals(ActionResult.Failed, retryClaimed())
            assertFalse(pendingStartClaims.contains(claim))
        } finally {
            pendingStartClaims.remove(claim)
        }
    }

    @Test fun `a claimed retry releases its claim after cancellation`() {
        readError = CancellationException()
        val claim = PendingStartClaim(origin, "u", "w")
        try {
            assertThrows(CancellationException::class.java) { retryClaimed() }
            assertFalse(pendingStartClaims.contains(claim))
        } finally {
            pendingStartClaims.remove(claim)
        }
    }
}
