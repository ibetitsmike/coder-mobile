package com.coder.agents.workspaces

import com.coder.agents.alerts.ActionResult
import com.coder.agents.alerts.retryBuildClaimed
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SessionExpired
import java.io.IOException
import java.net.SocketException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okio.Buffer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class PendingStartsTest {
    private val dispatcher = StandardTestDispatcher()
    private val saved = mutableMapOf<String, String?>()
    private val latest = JSONObject()
    private val workspace = JSONObject("""{"id":"w","name":"dev","owner_id":"u","owner_name":"user","template_id":"t",
        "template_name":"Linux","template_active_version_id":"v2"}""").put("latest_build", latest)
    private val sent = mutableListOf<String>()
    private var onRead: suspend () -> Unit = {}
    private var onStop: suspend () -> Unit = {}
    private var onStart: suspend () -> Unit = {}
    private var stopJob = "succeeded"

    init {
        build("b", 7, "start", "running")
    }

    @After fun clearClaims() {
        pendingStartClaims.remove(PendingStartClaim("u", "w"))
    }

    private fun build(id: String, number: Int, transition: String, status: String, job: String = "succeeded") {
        latest.put("id", id).put("build_number", number).put("transition", transition).put("status", status).put("workspace_id", "w")
            .put("template_version_id", "v1").put("initiator_id", "u").put("reason", "initiator").put("job", JSONObject().put("status", job))
    }

    private suspend fun answer(request: Request): String = when (request.url.encodedPath) {
        "/api/v2/workspaces/w" -> { onRead(); workspace.toString() }
        "/api/v2/authcheck" -> """{"update":true,"start":true,"stop":true}"""
        "/api/v2/workspaces/w/builds" -> {
            val transition = JSONObject(Buffer().also { request.body!!.writeTo(it) }.readUtf8()).getString("transition")
            sent.add(transition)
            if (transition == "stop") {
                onStop()
                stopped()
            } else {
                onStart()
                started()
            }
            """{"id":"${latest.getString("id")}","workspace_id":"w","transition":"$transition"}"""
        }
        else -> throw HttpFailure(404)
    }

    private fun stopped() = build("stop", 8, "stop", "stopped", stopJob)
    private fun started() = build("start", 9, "start", "running")

    // Each call is a new process of the app that finds what the last one saved.
    private fun TestScope.open(user: String = "u"): WorkspaceController {
        val starts = PendingStarts(user, saved::get) { key, value -> saved[key] = value }
        val builds = WorkspaceBuilds("https://coder.example.com".toHttpUrl(), dispatcher, starts, ::answer)
        return WorkspaceController(user, builds, backgroundScope, feedFor = { WorkspaceFeed { WorkspacePage(emptyList(), 0) } })
    }

    private fun entries() = PendingStarts("u", saved::get) { _, _ -> }.all()

    @Test fun `instances share the saved pending starts`() {
        val store = mutableMapOf<String, String?>()
        val first = PendingStarts("u", store::get) { key, value -> store[key] = value }
        val second = PendingStarts("u", store::get) { key, value -> store[key] = value }
        val firstStart = PendingStart("first", WorkspaceAction.Restart, "v1", 1)
        val secondStart = PendingStart("second", WorkspaceAction.Retry, "v2", 2)

        first.put(firstStart)
        assertEquals(listOf(firstStart), second.all())
        second.put(secondStart)
        assertEquals(listOf(firstStart, secondStart), first.all())
        first.remove(firstStart.workspace)
        assertEquals(listOf(secondStart), second.all())
        val third = PendingStarts("u", store::get) { key, value -> store[key] = value }
        assertEquals(listOf(secondStart), third.all())
    }

    @Test fun `claims distinguish accounts with the same workspace`() {
        val first = PendingStartClaim("u", "w")
        val second = PendingStartClaim("other", "w")
        assertTrue(pendingStartClaims.add(first))
        try {
            assertTrue(pendingStartClaims.add(second))
        } finally {
            pendingStartClaims.remove(first)
            pendingStartClaims.remove(second)
        }
    }

    private suspend fun TestScope.closeDuring(action: WorkspaceAction) {
        val controller = open()
        val job = requireNotNull(controller.submit(decodeWorkspace(workspace), action, asked = true))
        testScheduler.advanceTimeBy(2_000)
        controller.cancel()
        job.join()
    }

    private fun TestScope.resume(user: String = "u") = open(user).also {
        it.resume()
        testScheduler.advanceTimeBy(20_000)
    }

    @Test fun `a restart that the app left after its stop starts once when the app opens again`() = runTest(dispatcher) {
        for (action in listOf(WorkspaceAction.Restart, WorkspaceAction.Retry)) {
            build("b", 7, "start", if (action == WorkspaceAction.Retry) "failed" else "running")
            stopJob = "running"
            closeDuring(action)
            assertEquals(PendingStart("w", action, "v1", 7, "stop"), entries().single())
            assertEquals(listOf("stop"), sent)
            stopJob = "succeeded"
            stopped()
            val controller = resume()
            assertEquals(listOf("stop", "start"), sent)
            assertNull(controller.failure)
            assertFalse(controller.busy("w"))
            assertFalse(pendingStartClaims.contains(PendingStartClaim("u", "w")))
            assertTrue(entries().isEmpty())
            resume()
            assertEquals(2, sent.size)
            sent.clear()
        }
    }

    @Test fun `a worker retry is left running when the app opens`() = runTest(dispatcher) {
        build("b", 7, "start", "failed")
        stopJob = "running"
        closeDuring(WorkspaceAction.Retry)
        val claim = PendingStartClaim("u", "w")
        assertTrue(pendingStartClaims.add(claim))
        try {
            val controller = open()
            controller.resume()
            testScheduler.advanceTimeBy(20_000)
            assertEquals(listOf("stop"), sent)
            assertEquals(1, entries().size)
            assertFalse(controller.busy("w"))
        } finally {
            pendingStartClaims.remove(claim)
        }
        stopJob = "succeeded"
        stopped()
        val controller = open()
        controller.resume()
        testScheduler.advanceTimeBy(20_000)
        assertEquals(listOf("stop", "start"), sent)
        assertFalse(pendingStartClaims.contains(claim))
    }

    @Test fun `the workspace is busy while the stop goes on`() = runTest(dispatcher) {
        stopJob = "running"
        closeDuring(WorkspaceAction.Restart)
        val controller = resume()
        assertTrue(controller.busy("w"))
        assertEquals(listOf("stop"), sent)
        stopJob = "succeeded"
        stopped()
        testScheduler.advanceTimeBy(5_000)
        assertFalse(controller.busy("w"))
        assertEquals(listOf("stop", "start"), sent)
    }

    @Test fun `a stop without an answer counts only when it is this user's own`() = runTest(dispatcher) {
        onStop = { stopped(); awaitCancellation() }
        fun change(edit: () -> Unit) { stopped(); edit() }
        for ((own, edit) in listOf<Pair<Boolean, () -> Unit>>(true to {}, false to { latest.put("initiator_id", "other") },
            false to { latest.put("reason", "autostop") }, false to { build("b", 7, "start", "running") }, false to ::started)) {
            build("b", 7, "start", "running")
            closeDuring(WorkspaceAction.Restart)
            assertNull(entries().single().stop)
            change(edit)
            sent.clear()
            val controller = resume()
            assertEquals(if (own) listOf("start") else emptyList<String>(), sent)
            assertNull(controller.failure)
            assertTrue(entries().isEmpty())
        }
    }

    @Test fun `someone else's build ends the restart without a word`() = runTest(dispatcher) {
        stopJob = "running"
        closeDuring(WorkspaceAction.Restart)
        started()
        val controller = resume()
        assertEquals(listOf("stop"), sent)
        assertNull(controller.failure)
        assertTrue(entries().isEmpty())
    }

    @Test fun `a refused start shows as for a restart that was not interrupted`() = runTest(dispatcher) {
        stopJob = "running"
        closeDuring(WorkspaceAction.Restart)
        stopJob = "succeeded"
        stopped()
        onStart = { throw HttpFailure(403, "Denied") }
        val controller = resume()
        assertEquals("dev", controller.failure?.row?.name)
        assertEquals(403, (controller.failure?.error as HttpFailure).status)
        assertFalse(pendingStartClaims.contains(PendingStartClaim("u", "w")))
        assertTrue(entries().isEmpty())
    }

    @Test fun `a deleted workspace is dropped in silence`() = runTest(dispatcher) {
        stopJob = "running"
        closeDuring(WorkspaceAction.Restart)
        onRead = { throw HttpFailure(404) }
        val controller = resume()
        assertNull(controller.failure)
        assertTrue(entries().isEmpty())
    }

    @Test fun `lost connections do not end a restart and never start twice`() = runTest(dispatcher) {
        var lost = 0
        onRead = { if (sent.isNotEmpty() && lost++ % 2 == 0) throw SocketException() }
        onStop = { stopped(); throw SocketException() }
        var starts = 0
        onStart = {
            if (starts++ == 0) throw IOException("The request never left")
            started()
            throw HttpFailure(504)
        }
        val controller = open()
        val job = requireNotNull(controller.submit(decodeWorkspace(workspace), WorkspaceAction.Restart, asked = true))
        testScheduler.advanceTimeBy(60_000)
        assertTrue(job.isCompleted)
        assertNull(controller.failure)
        assertEquals(listOf("stop", "start", "start"), sent)
        assertTrue(entries().isEmpty())
    }

    @Test fun `a stop that never arrived fails and leaves the workspace alone`() = runTest(dispatcher) {
        onStop = { throw SocketException() }
        val controller = open()
        controller.submit(decodeWorkspace(workspace), WorkspaceAction.Restart, asked = true)
        testScheduler.advanceTimeBy(20_000)
        assertTrue(controller.failure?.error is SocketException)
        assertEquals(listOf("stop"), sent)
        assertTrue(entries().isEmpty())
    }

    @Test fun `an expired session keeps the start for the next sign in`() = runTest(dispatcher) {
        stopJob = "running"
        onRead = { if (sent.isNotEmpty()) throw SessionExpired() }
        val controller = open()
        controller.submit(decodeWorkspace(workspace), WorkspaceAction.Restart, asked = true)
        testScheduler.advanceTimeBy(5_000)
        assertEquals("stop", entries().single().stop)
    }

    @Test fun `cancelling a resume before its write runs releases the claim`() = runTest(dispatcher) {
        val claim = PendingStartClaim("u", "w")
        try {
            build("b", 7, "start", "failed")
            stopJob = "running"
            closeDuring(WorkspaceAction.Retry)
            stopJob = "succeeded"
            stopped()
            sent.clear()
            val controller = open()
            controller.resume()
            assertTrue(pendingStartClaims.contains(claim))
            controller.cancel()
            testScheduler.advanceTimeBy(20_000)
            assertFalse(pendingStartClaims.contains(claim))
            assertTrue(sent.isEmpty())
            assertTrue(pendingStartClaims.add(claim))
            pendingStartClaims.remove(claim)
        } finally {
            pendingStartClaims.remove(claim)
        }
    }

    @Test fun `cancelling a running resume releases the claim`() = runTest(dispatcher) {
        val claim = PendingStartClaim("u", "w")
        try {
            build("b", 7, "start", "failed")
            stopJob = "running"
            closeDuring(WorkspaceAction.Retry)
            stopped()
            onRead = { awaitCancellation() }
            val controller = open()
            controller.resume()
            testScheduler.advanceTimeBy(1_000)
            assertTrue(pendingStartClaims.contains(claim))
            controller.cancel()
            testScheduler.advanceTimeBy(20_000)
            assertFalse(pendingStartClaims.contains(claim))
        } finally {
            pendingStartClaims.remove(claim)
        }
    }

    @Test fun `an app retry holds its claim until success`() = runTest(dispatcher) {
        build("b", 7, "start", "failed")
        val gate = CompletableDeferred<Unit>()
        onStop = { gate.await() }
        val controller = open()
        val job = requireNotNull(controller.submit(decodeWorkspace(workspace), WorkspaceAction.Retry))
        val claim = PendingStartClaim("u", "w")
        testScheduler.runCurrent()
        assertTrue(pendingStartClaims.contains(claim))
        assertEquals(listOf("stop"), sent)
        gate.complete(Unit)
        testScheduler.advanceTimeBy(20_000)
        job.join()
        assertTrue(job.isCompleted)
        assertFalse(pendingStartClaims.contains(claim))
        assertEquals(listOf("stop", "start"), sent)
    }

    @Test fun `an app retry releases its claim after failure`() = runTest(dispatcher) {
        build("b", 7, "start", "failed")
        onStart = { throw HttpFailure(403, "Denied") }
        val controller = open()
        val job = requireNotNull(controller.submit(decodeWorkspace(workspace), WorkspaceAction.Retry))
        testScheduler.advanceTimeBy(20_000)
        job.join()
        assertTrue(job.isCompleted)
        assertFalse(pendingStartClaims.contains(PendingStartClaim("u", "w")))
        assertEquals(listOf("stop", "start"), sent)
        assertEquals(403, (controller.failure?.error as HttpFailure).status)
    }

    @Test fun `cancelling an app retry releases its claim`() = runTest(dispatcher) {
        build("b", 7, "start", "failed")
        onStop = { awaitCancellation() }
        val controller = open()
        val job = requireNotNull(controller.submit(decodeWorkspace(workspace), WorkspaceAction.Retry))
        testScheduler.runCurrent()
        assertTrue(pendingStartClaims.contains(PendingStartClaim("u", "w")))
        controller.cancel()
        job.join()
        assertFalse(pendingStartClaims.contains(PendingStartClaim("u", "w")))
    }

    @Test fun `cancelling an app retry before it runs releases its claim`() = runTest(dispatcher) {
        build("b", 7, "start", "failed")
        val controller = open()
        val job = requireNotNull(controller.submit(decodeWorkspace(workspace), WorkspaceAction.Retry))
        controller.cancel()
        job.join()
        assertFalse(pendingStartClaims.contains(PendingStartClaim("u", "w")))
        assertTrue(sent.isEmpty())
    }

    @Test fun `a claimed retry rejects only a retry`() = runTest(dispatcher) {
        val claim = PendingStartClaim("u", "w")
        assertTrue(pendingStartClaims.add(claim))
        try {
            build("b", 7, "start", "failed")
            val controller = open()
            assertNull(controller.submit(decodeWorkspace(workspace), WorkspaceAction.Retry))
            assertTrue(sent.isEmpty())
            build("b", 7, "start", "running")
            val stop = requireNotNull(controller.submit(decodeWorkspace(workspace), WorkspaceAction.Stop))
            testScheduler.advanceTimeBy(20_000)
            stop.join()
            assertEquals(listOf("stop"), sent)
            assertTrue(pendingStartClaims.contains(claim))
        } finally {
            pendingStartClaims.remove(claim)
        }
    }

    @Test fun `a worker waiting for an app retry sends nothing after it finishes`() = runTest(dispatcher) {
        build("b", 7, "start", "failed")
        val gate = CompletableDeferred<Unit>()
        onStop = { gate.await() }
        val controller = open()
        val appJob = requireNotNull(controller.submit(decodeWorkspace(workspace), WorkspaceAction.Retry))
        testScheduler.runCurrent()
        var result: ActionResult? = null
        val workerJob = launch { result = retryBuildClaimed(controller.builds, "u", "w", "b") }
        try {
            testScheduler.runCurrent()
            testScheduler.advanceTimeBy(1_000)
            testScheduler.runCurrent()
            assertTrue(workerJob.isActive)
            assertEquals(listOf("stop"), sent)
            gate.complete(Unit)
            testScheduler.advanceTimeBy(20_000)
            appJob.join()
            workerJob.join()
            assertTrue(appJob.isCompleted)
            assertTrue(workerJob.isCompleted)
            assertNull(result)
            assertEquals(listOf("stop", "start"), sent)
        } finally {
            gate.complete(Unit)
            workerJob.cancelAndJoin()
            controller.cancel()
        }
    }

    @Test fun `plain starts and unreadable entries leave nothing behind`() = runTest(dispatcher) {
        build("b", 7, "stop", "stopped")
        onStart = { awaitCancellation() }
        closeDuring(WorkspaceAction.Start)
        assertTrue(entries().isEmpty())
        for (bad in listOf("{", "[{}]", """[{"workspace":"w","action":"Explode","version":"v","after":1}]""")) {
            assertTrue(PendingStarts("u", { bad }) { _, _ -> }.all().isEmpty())
        }
    }
}
