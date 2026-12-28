package com.coder.agents.automations

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SlowAnswer
import com.coder.agents.wire.Organization
import java.io.IOException
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancel
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class AutomationActsTest {
    private val origin = "https://coder.example.com".toHttpUrl()
    private val organization = Organization("org", "Organization", false)
    private val base = "/api/experimental/organizations/org/chats/automations"
    private val oldAt = Instant.parse("2026-12-27T08:00:00Z")
    private val newAt = Instant.parse("2026-12-27T09:00:00Z")

    private fun row(
        id: String = "row",
        enabled: Boolean = true,
        lastRun: JSONObject? = null,
    ) = JSONObject()
        .put("id", id).put("organization_id", organization.id).put("owner_id", "owner")
        .put("name", id).put("kind", "schedule").put("enabled", enabled)
        .apply { if (lastRun != null) put("last_run", lastRun) }

    private fun automation(
        id: String = "row",
        enabled: Boolean = true,
        lastRun: AutomationRun? = null,
    ): Automation = requireNotNull(decodeAutomation(row(id, enabled,
        lastRun?.let { run ->
            JSONObject().put("at", run.at.toString()).put("outcome", run.outcome)
                .put("reason", run.reason).put("chat_id", run.chatId)
        })))

    private fun run(
        at: Instant? = null,
        outcome: String = "accepted",
        reason: String? = null,
        chatId: String? = null,
    ) = JSONObject().put("outcome", outcome).apply {
        if (at != null) put("at", at.toString())
        if (reason != null) put("reason", reason)
        if (chatId != null) put("chat_id", chatId)
    }

    private fun feed(send: suspend (Request) -> String) = AutomationFeed(origin, send = send,
        organizations = { listOf(organization) })

    private fun body(request: Request): String = Buffer().also { request.body!!.writeTo(it) }.readUtf8()

    private fun ref(automation: Automation) = AutomationRef(automation.organizationId, automation.id)

    private fun report(acts: AutomationActs, automation: Automation): ActReport? = acts.results[ref(automation)]
    private fun result(acts: AutomationActs, automation: Automation): ActResult? = report(acts, automation)?.result

    @Test fun `action requests have exact methods paths and bodies`() {
        val api = AutomationRequests(origin, organization.id)
        val patch = api.setEnabled("row", true)
        assertEquals("PATCH", patch.method)
        assertEquals("$base/row", patch.url.encodedPath)
        assertEquals("{\"enabled\":true}", body(patch))
        assertEquals("{\"enabled\":false}", body(api.setEnabled("row", false)))
        val run = api.run("row")
        assertEquals("POST", run.method)
        assertEquals("$base/row/runs", run.url.encodedPath)
        assertEquals(0L, run.body?.contentLength())
        assertSame(SlowAnswer, run.tag(SlowAnswer::class.java))
        val delete = api.delete("row")
        assertEquals("DELETE", delete.method)
        assertEquals("$base/row", delete.url.encodedPath)
        assertThrows(IllegalArgumentException::class.java) { api.setEnabled("..", true) }
        assertThrows(IllegalArgumentException::class.java) { api.run("..") }
        assertThrows(IllegalArgumentException::class.java) { api.delete("..") }
    }

    @Test fun `run now answers decode without a timestamp`() {
        val contract = JSONObject(requireNotNull(javaClass.getResourceAsStream("/contracts/automations.json"))
            .bufferedReader().use { it.readText() })
        val cases = contract.getJSONArray("runs")
        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            val response = case.getJSONObject("response")
            val actual = decodeRun(response)
            assertNull(actual.at)
            assertEquals(response.getString("outcome"), actual.outcome)
            assertEquals((response.opt("reason") as? String)?.ifEmpty { null }, actual.reason)
            assertEquals(response.opt("chat_id") as? String, actual.chatId)
        }
    }

    @Test fun `pause and resume leave no report for the returned state`() = runTest {
        val requests = mutableListOf<Request>()
        val send: suspend (Request) -> String = { request ->
            requests += request
            assertEquals("PATCH", request.method)
            val id = request.url.pathSegments.last()
            row(id, enabled = id == "resume").toString()
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val pause = automation("pause", enabled = true)
        val resume = automation("resume", enabled = false)
        acts.start(pause, Act.Pause)
        acts.start(resume, Act.Resume)
        runCurrent()
        assertNull(result(acts, pause))
        assertNull(result(acts, resume))
        assertTrue(acts.results.isEmpty())
        assertEquals(listOf("PATCH", "PATCH"), requests.map { it.method })
        assertTrue(acts.running.isEmpty())
    }

    @Test fun `run now returns the answer and reads the automation once`() = runTest {
        val requests = mutableListOf<Request>()
        val original = automation(lastRun = AutomationRun(oldAt, "accepted"))
        val send: suspend (Request) -> String = { request ->
            requests += request
            when (request.method) {
                "POST" -> run(chatId = "chat").toString()
                "GET" -> row(lastRun = run(newAt)).toString()
                else -> error(request.url.toString())
            }
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        acts.start(original, Act.Run)
        runCurrent()
        val answer = result(acts, original) as ActResult.Ran
        assertNull(answer.run.at)
        assertEquals("accepted", answer.run.outcome)
        assertEquals("chat", answer.run.chatId)
        assertEquals(listOf("POST", "GET"), requests.map { it.method })
    }

    @Test fun `a failed run confirmation keeps the accepted answer`() = runTest {
        val requests = mutableListOf<Request>()
        val send: suspend (Request) -> String = { request ->
            requests += request
            when (request.method) {
                "POST" -> run().toString()
                "GET" -> throw IOException("offline")
                else -> error(request.url.toString())
            }
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val original = automation()
        acts.start(original, Act.Run)
        runCurrent()
        assertTrue(result(acts, original) is ActResult.Ran)
        assertEquals(listOf("POST", "GET"), requests.map { it.method })
    }

    @Test fun `delete reports done without another request`() = runTest {
        val requests = mutableListOf<Request>()
        val send: suspend (Request) -> String = { request ->
            requests += request
            assertEquals("DELETE", request.method)
            ""
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val original = automation()
        acts.start(original, Act.Delete)
        runCurrent()
        assertEquals(ActResult.Did(Act.Delete), result(acts, original))
        assertEquals(original.name, report(acts, original)?.name)
        assertEquals(listOf("DELETE"), requests.map { it.method })
        acts.dismiss(ref(original))
        assertTrue(acts.results.isEmpty())
    }

    @Test fun `the same automation cannot start twice and dismiss clears its result`() = runTest {
        val requests = mutableListOf<Request>()
        val gate = CompletableDeferred<Unit>()
        val send: suspend (Request) -> String = { request ->
            requests += request
            assertEquals("PATCH", request.method)
            gate.await()
            row(enabled = false).toString()
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val original = automation()
        acts.start(original, Act.Pause)
        runCurrent()
        acts.start(original, Act.Resume)
        runCurrent()
        assertEquals(1, requests.size)
        assertEquals(mapOf(ref(original) to Act.Pause), acts.running)
        gate.complete(Unit)
        runCurrent()
        assertNull(result(acts, original))
        acts.dismiss(ref(original))
        assertTrue(acts.results.isEmpty())
    }

    @Test fun `different automations run at the same time`() = runTest {
        val requests = mutableListOf<Request>()
        val gates = mapOf("one" to CompletableDeferred<Unit>(), "two" to CompletableDeferred<Unit>())
        val send: suspend (Request) -> String = { request ->
            requests += request
            assertEquals("PATCH", request.method)
            val id = request.url.pathSegments.last()
            gates.getValue(id).await()
            row(id, enabled = false).toString()
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val one = automation("one")
        val two = automation("two")
        acts.start(one, Act.Pause)
        acts.start(two, Act.Pause)
        runCurrent()
        assertEquals(2, requests.size)
        assertEquals(mapOf(ref(one) to Act.Pause, ref(two) to Act.Pause), acts.running)
        gates.getValue("one").complete(Unit)
        gates.getValue("two").complete(Unit)
        runCurrent()
        assertNull(result(acts, one))
        assertNull(result(acts, two))
        assertTrue(acts.running.isEmpty())
        assertTrue(acts.results.isEmpty())
    }

    @Test fun `cancellation cleans running without publishing a result`() = runTest {
        val gate = CompletableDeferred<Unit>()
        val send: suspend (Request) -> String = { request ->
            assertEquals("PATCH", request.method)
            gate.await()
            row(enabled = false).toString()
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val original = automation()
        acts.start(original, Act.Pause)
        runCurrent()
        assertEquals(mapOf(ref(original) to Act.Pause), acts.running)
        backgroundScope.cancel()
        runCurrent()
        assertTrue(acts.running.isEmpty())
        assertTrue(acts.results.isEmpty())
    }

    @Test fun `not found distinguishes deleted unavailable and a row`() = runTest {
        var mode = "deleted"
        val requests = mutableListOf<Request>()
        val send: suspend (Request) -> String = { request ->
            requests += request
            when {
                request.method == "PATCH" || request.method == "DELETE" -> throw HttpFailure(404, "missing", "detail")
                request.method == "GET" && request.url.encodedPath == "$base/row" -> {
                    if (mode == "row") row(enabled = false).toString() else throw HttpFailure(404)
                }
                request.method == "GET" && request.url.encodedPath == base -> when (mode) {
                    "deleted" -> JSONArray().toString()
                    "unavailable" -> throw HttpFailure(404)
                    else -> error(mode)
                }
                else -> error(request.url.toString())
            }
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val original = automation()
        acts.start(original, Act.Pause)
        runCurrent()
        assertEquals(ActResult.Gone, result(acts, original))
        mode = "unavailable"
        acts.start(original, Act.Resume)
        runCurrent()
        assertEquals(ActResult.Unavailable, result(acts, original))
        mode = "row"
        acts.start(original, Act.Pause)
        runCurrent()
        assertEquals(ActResult.NotDone(Act.Pause, "missing", "detail"), result(acts, original))
        mode = "deleted"
        acts.start(original, Act.Delete)
        runCurrent()
        assertEquals(ActResult.Did(Act.Delete), result(acts, original))
        assertEquals(4, requests.count { it.method == "PATCH" || it.method == "DELETE" })
    }

    @Test fun `a failed not found read is lost`() = runTest {
        val send: suspend (Request) -> String = { request ->
            when (request.method) {
                "PATCH" -> throw HttpFailure(404)
                "GET" -> throw IOException("offline")
                else -> error(request.url.toString())
            }
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val original = automation()
        acts.start(original, Act.Pause)
        runCurrent()
        assertEquals(ActResult.Lost(Act.Pause), result(acts, original))
    }

    @Test fun `other client errors keep the server message and detail`() = runTest {
        val requests = mutableListOf<Request>()
        val send: suspend (Request) -> String = { request ->
            requests += request
            when (request.method) {
                "PATCH" -> throw HttpFailure(409, "conflict", "changed")
                "GET" -> row(enabled = false).toString()
                else -> error(request.url.toString())
            }
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val original = automation()
        acts.start(original, Act.Pause)
        runCurrent()
        assertEquals(ActResult.NotDone(Act.Pause, "conflict", "changed"), result(acts, original))
        assertEquals(listOf("PATCH", "GET"), requests.map { it.method })
    }

    @Test fun `other client errors stay not done when the read fails`() = runTest {
        val send: suspend (Request) -> String = { request ->
            when (request.method) {
                "DELETE" -> throw HttpFailure(409, "conflict", "changed")
                "GET" -> throw IOException("offline")
                else -> error(request.url.toString())
            }
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val original = automation()
        acts.start(original, Act.Delete)
        runCurrent()
        assertEquals(ActResult.NotDone(Act.Delete, "conflict", "changed"), result(acts, original))
    }

    @Test fun `a server failure uses a newer run or may have run`() = runTest {
        var mode = "new"
        val requests = mutableListOf<Request>()
        val original = automation(lastRun = AutomationRun(oldAt, "accepted"))
        val send: suspend (Request) -> String = { request ->
            requests += request
            when (request.method) {
                "POST" -> throw HttpFailure(500)
                "GET" -> when (mode) {
                    "new" -> row(lastRun = run(newAt)).toString()
                    "old" -> row(lastRun = run(oldAt)).toString()
                    "failure" -> throw IOException("offline")
                    else -> error(mode)
                }
                else -> error(request.url.toString())
            }
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        acts.start(original, Act.Run)
        runCurrent()
        assertEquals(ActResult.SeenRun(AutomationRun(newAt, "accepted")), result(acts, original))
        mode = "old"
        acts.start(original, Act.Run)
        runCurrent()
        assertEquals(ActResult.MayHaveRun, result(acts, original))
        mode = "failure"
        acts.start(original, Act.Run)
        runCurrent()
        assertEquals(ActResult.MayHaveRun, result(acts, original))
        assertEquals(3, requests.count { it.method == "POST" })
    }

    @Test fun `any run counts when there was no previous run`() = runTest {
        val send: suspend (Request) -> String = { request ->
            when (request.method) {
                "POST" -> throw IOException("offline")
                "GET" -> row(lastRun = run()).toString()
                else -> error(request.url.toString())
            }
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val original = automation(lastRun = null)
        acts.start(original, Act.Run)
        runCurrent()
        assertEquals(ActResult.SeenRun(AutomationRun(null, "accepted")), result(acts, original))
    }

    @Test fun `server failures reread pause resume and delete`() = runTest {
        var mode = "pause"
        val send: suspend (Request) -> String = { request ->
            when (request.method) {
                "PATCH", "DELETE" -> throw HttpFailure(503)
                "GET" -> when {
                    request.url.encodedPath == "$base/row" && mode == "delete-gone" -> throw HttpFailure(404)
                    request.url.encodedPath == base && mode == "delete-gone" -> JSONArray().toString()
                    mode == "pause" || mode == "resume" -> row(enabled = false).toString()
                    mode == "delete-row" -> row().toString()
                    mode == "failure" -> throw IOException("offline")
                    else -> error(mode)
                }
                else -> error(request.url.toString())
            }
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val original = automation()
        acts.start(original, Act.Pause)
        runCurrent()
        assertNull(result(acts, original))
        mode = "resume"
        acts.start(original, Act.Resume)
        runCurrent()
        assertEquals(ActResult.StillAs(Act.Resume), result(acts, original))
        mode = "delete-gone"
        acts.start(original, Act.Delete)
        runCurrent()
        assertEquals(ActResult.Did(Act.Delete), result(acts, original))
        mode = "delete-row"
        acts.start(original, Act.Delete)
        runCurrent()
        assertEquals(ActResult.StillAs(Act.Delete), result(acts, original))
        mode = "failure"
        acts.start(original, Act.Pause)
        runCurrent()
        assertEquals(ActResult.Lost(Act.Pause), result(acts, original))
    }

    @Test fun `a malformed answer is recovered by reading`() = runTest {
        val send: suspend (Request) -> String = { request ->
            when (request.method) {
                "PATCH" -> "not json"
                "GET" -> row(enabled = false).toString()
                else -> error(request.url.toString())
            }
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val original = automation()
        acts.start(original, Act.Pause)
        runCurrent()
        assertNull(result(acts, original))
    }

    @Test fun `a lost pause or resume read of a deleted automation is gone`() = runTest {
        val requests = mutableListOf<Request>()
        val send: suspend (Request) -> String = { request ->
            requests += request
            when (request.method) {
                "PATCH" -> throw IOException("offline")
                "GET" -> {
                    if (request.url.encodedPath == base) JSONArray().toString()
                    else throw HttpFailure(404)
                }
                else -> error(request.url.toString())
            }
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val pause = automation("pause")
        val resume = automation("resume")
        acts.start(pause, Act.Pause)
        runCurrent()
        assertEquals(ActResult.Gone, result(acts, pause))
        acts.start(resume, Act.Resume)
        runCurrent()
        assertEquals(ActResult.Gone, result(acts, resume))
        assertEquals(listOf("PATCH", "GET", "GET", "PATCH", "GET", "GET"), requests.map { it.method })
    }

    @Test fun `an invalid action id is recovered without sending a request`() = runTest {
        val requests = mutableListOf<Request>()
        val send: suspend (Request) -> String = { request ->
            requests += request
            error("An invalid id must not be sent")
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val original = automation().copy(id = "..")
        acts.start(original, Act.Pause)
        runCurrent()
        assertEquals(ActResult.Lost(Act.Pause), result(acts, original))
        assertTrue(requests.isEmpty())
        assertTrue(acts.running.isEmpty())
    }

    @Test fun `an unexpected action exception is recovered by reading`() = runTest {
        val requests = mutableListOf<Request>()
        val send: suspend (Request) -> String = { request ->
            requests += request
            when (request.method) {
                "DELETE" -> throw IllegalStateException("bad request")
                "GET" -> row().toString()
                else -> error(request.url.toString())
            }
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val original = automation()
        acts.start(original, Act.Delete)
        runCurrent()
        assertEquals(ActResult.StillAs(Act.Delete), result(acts, original))
        assertEquals(listOf("DELETE", "GET"), requests.map { it.method })
    }

    @Test fun `unsure run warning survives dismissal and pause and clears after a run`() = runTest {
        var mode = "maybe"
        val send: suspend (Request) -> String = { request ->
            when (request.method) {
                "POST" -> when (mode) {
                    "maybe", "seen" -> throw IOException("offline")
                    "ran" -> run().toString()
                    else -> error(mode)
                }
                "PATCH" -> row(enabled = false).toString()
                "GET" -> if (mode == "seen") row(lastRun = run(newAt)).toString() else row().toString()
                else -> error(request.url.toString())
            }
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val original = automation()
        acts.start(original, Act.Run)
        runCurrent()
        assertEquals(ActResult.MayHaveRun, result(acts, original))
        assertEquals(setOf(ref(original)), acts.unsureRuns)
        acts.dismiss(ref(original))
        assertTrue(acts.results.isEmpty())
        assertEquals(setOf(ref(original)), acts.unsureRuns)
        mode = "seen"
        acts.start(original, Act.Run)
        runCurrent()
        assertEquals(ActResult.SeenRun(AutomationRun(newAt, "accepted")), result(acts, original))
        assertEquals(setOf(ref(original)), acts.unsureRuns)
        acts.start(original, Act.Pause)
        runCurrent()
        assertEquals(setOf(ref(original)), acts.unsureRuns)
        mode = "ran"
        acts.start(original, Act.Run)
        runCurrent()
        assertTrue(result(acts, original) is ActResult.Ran)
        assertTrue(acts.unsureRuns.isEmpty())
    }

    @Test fun `a lost pause with the old state still on the server is still as`() = runTest {
        val send: suspend (Request) -> String = { request ->
            when (request.method) {
                "PATCH" -> throw IOException("offline")
                "GET" -> row(enabled = true).toString()
                else -> error(request.url.toString())
            }
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val original = automation()
        acts.start(original, Act.Pause)
        runCurrent()
        assertEquals(ActResult.StillAs(Act.Pause), result(acts, original))
    }

    @Test fun `a returned old state remains not done`() = runTest {
        val send: suspend (Request) -> String = { request ->
            when (request.method) {
                "PATCH" -> row(enabled = true).toString()
                else -> error(request.url.toString())
            }
        }
        val acts = AutomationActs(feed(send), send, backgroundScope)
        val original = automation()
        acts.start(original, Act.Pause)
        runCurrent()
        assertEquals(ActResult.NotDone(Act.Pause), result(acts, original))
    }

    @Test fun `a forbidden action forgets access for the next check`() = runTest {
        var accessCalls = 0
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> {
                    accessCalls++
                    JSONObject().put("owner:org:run", true).put("owner:org:update", true)
                        .put("owner:org:delete", true).toString()
                }
                "$base/row/runs" -> throw HttpFailure(403)
                "$base/row" -> row().toString()
                else -> error(request.url.toString())
            }
        }
        val feed = feed(send)
        val original = automation()
        feed.checkAccess(original)
        assertEquals(setOf("owner:org"), feed.access.keys)
        val acts = AutomationActs(feed, send, backgroundScope)
        acts.start(original, Act.Run)
        runCurrent()
        assertEquals(ActResult.NotDone(Act.Run), result(acts, original))
        assertTrue(feed.access.isEmpty())
        feed.checkAccess(original)
        assertEquals(2, accessCalls)
        assertEquals(setOf("owner:org"), feed.access.keys)
    }
}
