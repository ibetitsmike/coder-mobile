package com.coder.agents.workspaces

import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.yield
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class WorkspaceControllerTest {
    private val dispatcher = StandardTestDispatcher()
    private val origin = "https://coder.example.com".toHttpUrl()
    private val workspace = """{"id":"w","name":"dev","owner_id":"u","owner_name":"user","template_id":"t",
        "template_name":"Linux","latest_build":{"id":"b","transition":"start","status":"running","workspace_id":"w"}}"""
    private val row = decodeWorkspace(JSONObject(workspace))

    private fun scheduled(id: String = "w", buildId: String = "b", deadline: String = "2026-06-01T16:00:00Z") =
        decodeWorkspace(JSONObject(workspace).put("id", id).apply {
            getJSONObject("latest_build").put("workspace_id", id).put("id", buildId)
                .put("job", JSONObject().put("status", "succeeded"))
                .put("deadline", deadline).put("updated_at", "2026-06-01T12:00:00Z")
        })

    @Test fun `duplicate actions coalesce and late failures refresh the current query`() = runTest(dispatcher) {
        val block = CompletableDeferred<Unit>()
        var writes = 0
        val builds = WorkspaceBuilds(origin, dispatcher) { request ->
            when (request.url.encodedPath) {
                "/api/v2/workspaces/w" -> workspace
                "/api/v2/authcheck" -> """{"stop":true}"""
                else -> {
                    writes++
                    block.await()
                    throw HttpFailure(403, "Denied")
                }
            }
        }
        val queries = mutableListOf<WorkspaceQuery>()
        val controller = WorkspaceController("u", builds, this, feedFor = { query ->
            WorkspaceFeed {
                queries.add(query)
                WorkspacePage(listOf(row), 1)
            }
        })
        val request = requireNotNull(controller.submit(row, WorkspaceAction.Stop))
        assertNull(controller.submit(row, WorkspaceAction.Stop))
        assertTrue(controller.busy(row.id))
        assertFalse(controller.busy(row.id, WorkspaceAction.Cancel))
        val query = WorkspaceQuery(search = "linux")
        controller.apply(query)
        val feed = controller.feed
        controller.apply(query)
        assertSame(feed, controller.feed)
        val list = launch { feed.run() }
        yield()
        block.complete(Unit)
        request.join()
        yield()
        assertEquals(1, writes)
        assertFalse(controller.busy(row.id))
        assertEquals(listOf(query, query), queries)
        val problem = controller.failure!!
        assertEquals(403, (problem.error as HttpFailure).status)
        controller.dismiss(problem)
        assertNull(controller.failure)
        list.cancelAndJoin()
    }

    @Test fun `favorite flips the row at once, rolls back on failure and ignores a second tap`() = runTest(dispatcher) {
        var gate = CompletableDeferred<Unit>()
        val sent = mutableListOf<String>()
        val builds = WorkspaceBuilds(origin, dispatcher) { request ->
            sent.add(request.method)
            gate.await()
            ""
        }
        var source = row
        val feed = WorkspaceFeed { WorkspacePage(listOf(source), 1) }
        val controller = WorkspaceController("u", builds, this, feedFor = { feed })
        val polling = launch { feed.run() }
        yield()
        val failed = requireNotNull(controller.submitFavorite(row))
        assertTrue(feed.page!!.rows.single().favorite)
        assertNull(controller.submitFavorite(feed.page!!.rows.single()))
        gate.completeExceptionally(HttpFailure(500))
        failed.join()
        assertFalse(feed.page!!.rows.single().favorite)
        controller.dismiss(controller.failure!!)

        gate = CompletableDeferred()
        val saved = requireNotNull(controller.submitFavorite(row))
        source = row.copy(favorite = true)
        gate.complete(Unit)
        saved.join()
        yield()
        assertNull(controller.failure)
        assertTrue(feed.page!!.rows.single().favorite)
        assertEquals(listOf("PUT", "PUT"), sent)
        polling.cancelAndJoin()
    }

    private class ExtendCase(scope: TestScope, var server: List<Workspace>, answer: suspend () -> Unit = {}) {
        val sent = mutableListOf<Pair<String, String>>()
        val feed = WorkspaceFeed { WorkspacePage(server, server.size) }
        private val builds = WorkspaceBuilds("https://coder.example.com/".toHttpUrl(), StandardTestDispatcher(scope.testScheduler)) { request ->
            val body = okio.Buffer().also { request.body!!.writeTo(it) }.readUtf8()
            sent.add(request.url.pathSegments[3] to JSONObject(body).getString("deadline"))
            answer()
            ""
        }
        val controller = WorkspaceController("u", builds, scope, feedFor = { feed })
        val polling = scope.launch { feed.run() }
        fun shown(index: Int = 0) = controller.withPendingDeadline(feed.page!!.rows[index]).build.deadline
    }

    @Test fun `quick presses show at once and send one request with the last deadline`() = runTest(dispatcher) {
        val row = scheduled()
        val base = row.build.deadline!!
        val case = ExtendCase(this, listOf(row))
        yield()
        case.controller.submitExtend(row, 1)
        case.controller.submitExtend(row, 1)
        val last = case.controller.submitExtend(row, -1)!!
        assertEquals(base.plusSeconds(3600), case.shown())
        case.server = listOf(row.withDeadline(base.plusSeconds(3600)))
        last.join()
        yield()
        assertEquals(listOf("w" to base.plusSeconds(3600).toString()), case.sent)
        assertEquals(base.plusSeconds(3600), case.feed.page!!.rows.single().build.deadline)
        assertEquals("w", case.controller.extended!!.id)
        case.polling.cancelAndJoin()
    }

    @Test fun `an old server value cannot undo a press in either direction and later changes show`() = runTest(dispatcher) {
        val row = scheduled()
        val base = row.build.deadline!!
        for (hours in listOf(1L, -1L)) {
            val gate = CompletableDeferred<Unit>()
            val case = ExtendCase(this, listOf(row)) { gate.await() }
            yield()
            val job = case.controller.submitExtend(row, hours)!!
            while (case.sent.isEmpty()) delay(10)
            case.feed.refresh()
            yield()
            assertEquals(base, case.feed.page!!.rows.single().build.deadline)
            assertEquals(base.plusSeconds(hours * 3600), case.shown())
            // Someone else moves the deadline after this change was saved.
            case.server = listOf(row.withDeadline(base.minusSeconds(7200)))
            gate.complete(Unit)
            job.join()
            yield()
            assertEquals(base.minusSeconds(7200), case.shown())
            case.polling.cancelAndJoin()
        }
    }

    @Test fun `a refused change shows the server's deadline again with its own message`() = runTest(dispatcher) {
        val row = scheduled()
        val case = ExtendCase(this, listOf(row)) { throw HttpFailure(500) }
        yield()
        case.controller.submitExtend(row, 1)!!.join()
        assertEquals(row.build.deadline, case.shown())
        assertEquals(R.string.ws_extend_failed, case.controller.failure!!.message)
        assertNull(case.controller.extended)
        case.polling.cancelAndJoin()
    }

    @Test fun `changes to two workspaces stay apart and a new build drops a pending one`() = runTest(dispatcher) {
        val first = scheduled()
        val second = scheduled(id = "x", buildId = "bx")
        val base = first.build.deadline!!
        val case = ExtendCase(this, listOf(first, second))
        yield()
        val jobs = listOf(case.controller.submitExtend(first, 1)!!, case.controller.submitExtend(second, -1)!!)
        assertEquals(base.plusSeconds(3600), case.shown(0))
        assertEquals(base.minusSeconds(3600), case.shown(1))
        assertEquals(base, case.controller.withPendingDeadline(scheduled(buildId = "newer")).build.deadline)
        jobs.forEach { it.join() }
        assertEquals(mapOf("w" to base.plusSeconds(3600).toString(), "x" to base.minusSeconds(3600).toString()), case.sent.toMap())
        case.polling.cancelAndJoin()
    }

    @Test fun `delete shows its build at once and a refusal keeps the workspace with its own message`() = runTest(dispatcher) {
        val answer = CompletableDeferred<String>()
        var refuse = false
        var sent = 0
        val builds = WorkspaceBuilds(origin, dispatcher) {
            sent++
            if (refuse) throw HttpFailure(409, "Busy")
            answer.await()
        }
        val controller = WorkspaceController("u", builds, this, feedFor = { WorkspaceFeed { WorkspacePage(listOf(row), 1) } })
        val list = launch { controller.feed.run() }
        yield()
        fun shown() = controller.feed.page!!.rows.single().build

        refuse = true
        controller.submitDelete(row, false)!!.join()
        assertEquals(row.build, shown())
        assertEquals(R.string.ws_delete_failed, controller.failure!!.message)
        assertFalse(controller.busy(row.id))
        list.cancelAndJoin()

        refuse = false
        val job = controller.submitDelete(row, true)!!
        yield()
        assertNull(controller.submitDelete(row, true))
        assertNull(controller.submit(row, WorkspaceAction.Stop))
        answer.complete("""{"id":"d","workspace_id":"w","transition":"delete","status":"deleting","job":{"status":"running"}}""")
        job.join()
        assertEquals(BuildStatus.Deleting, shown().status)
        assertEquals(2, sent)
    }

    @Test fun `a closed window ends once what it started is done`() = runTest(dispatcher) {
        val block = CompletableDeferred<Unit>()
        val controller = WorkspaceController("u", WorkspaceBuilds(origin, dispatcher) {
            block.await()
            throw HttpFailure(403, "Denied")
        }, this, feedFor = { WorkspaceFeed { error("not visible") } })
        controller.finish()
        val request = requireNotNull(controller.submit(row, WorkspaceAction.Stop))
        val finish = launch { controller.finish() }
        yield()
        assertTrue(request.isActive)
        assertTrue(finish.isActive)
        block.complete(Unit)
        finish.join()
        assertTrue(request.isCompleted)
        assertFalse(controller.busy(row.id))
    }

    @Test fun `cancelling the controller cancels in-flight preflight before any write`() = runTest(dispatcher) {
        val waiting = CompletableDeferred<Unit>()
        var calls = 0
        val builds = WorkspaceBuilds(origin, dispatcher) {
            calls++
            waiting.complete(Unit)
            kotlinx.coroutines.awaitCancellation()
        }
        val controller = WorkspaceController("u", builds, this, feedFor = { WorkspaceFeed { error("not visible") } })
        val request = requireNotNull(controller.submit(row, WorkspaceAction.Stop))
        waiting.await()
        controller.cancel()
        request.join()
        assertEquals(1, calls)
        assertNull(controller.failure)
        assertFalse(controller.busy(row.id))
    }

    private fun countController(scope: CoroutineScope, page: WorkspacePage) =
        WorkspaceController("u", WorkspaceBuilds(origin, dispatcher) { "" }, scope, feedFor = { WorkspaceFeed { page } })

    private suspend fun CoroutineScope.start(controller: WorkspaceController): Job {
        val polling = launch { controller.feed.run() }
        yield()
        return polling
    }

    @Test fun `chips count from a full unfiltered page or the response count`() = runTest(dispatcher) {
        val running = row
        val stopped = row.copy(id = "x", build = row.build.copy(status = BuildStatus.Stopped))
        val pending = row.copy(id = "y", build = row.build.copy(status = BuildStatus.Pending))
        val controller = countController(this, WorkspacePage(listOf(running, stopped, pending), 4))
        val polling = start(controller)
        controller.recordTally(controller.feed.page)
        // A partial page must not serve per status counts, only the response's total.
        assertEquals(4, controller.chipCount(WorkspaceFilter.All))
        assertNull(controller.chipCount(WorkspaceFilter.Running))
        val full = WorkspacePage(listOf(running, running, stopped, pending), 4)
        controller.recordTally(full)
        assertEquals(4, controller.chipCount(WorkspaceFilter.All))
        assertEquals(2, controller.chipCount(WorkspaceFilter.Running))
        assertEquals(1, controller.chipCount(WorkspaceFilter.Stopped))
        // A complete list counts zero for a status no row has.
        assertEquals(0, controller.chipCount(WorkspaceFilter.Failed))
        polling.cancelAndJoin()
    }

    @Test fun `a status chip counts the status query itself and drops stale tallies`() = runTest(dispatcher) {
        val controller = countController(this, WorkspacePage(listOf(row), 4))
        val polling = start(controller)
        controller.recordTally(controller.feed.page)
        controller.apply(WorkspaceQuery(status = BuildStatus.Running))
        val statusPolling = start(controller)
        // The running chip shows what the running query returned, the rest wait
        // for an unfiltered load of the same scope.
        assertEquals(4, controller.chipCount(WorkspaceFilter.Running))
        assertEquals(4, controller.chipCount(WorkspaceFilter.All))
        controller.apply(WorkspaceQuery(search = "dev"))
        assertNull(controller.chipCount(WorkspaceFilter.All))
        // A page of the status query never feeds the chips: recordTally skips it.
        controller.recordTally(controller.feed.page)
        assertNull(controller.tally?.byStatus)
        polling.cancelAndJoin()
        statusPolling.cancelAndJoin()
    }

    @Test fun `a changed status count hides the counts it proves stale`() = runTest(dispatcher) {
        var total = 1
        val controller = WorkspaceController("u", WorkspaceBuilds(origin, dispatcher) { "" }, this) {
            WorkspaceFeed { WorkspacePage(List(total) { row.copy(id = "w$it") }, total) }
        }
        controller.recordTally(WorkspacePage(listOf(row, row.copy(id = "x", build = row.build.copy(status = BuildStatus.Stopped))), 2))
        controller.apply(WorkspaceQuery(status = BuildStatus.Running))
        val polling = start(controller)
        assertEquals(listOf(2, 1, 1, 0), WorkspaceFilter.entries.map(controller::chipCount))
        total = 0
        controller.feed.refresh()
        yield()
        yield()
        assertEquals(listOf(null, 0, null, null), WorkspaceFilter.entries.map(controller::chipCount))
        polling.cancelAndJoin()
    }

    @Test fun `an action under a status filter drops the other counts`() = runTest(dispatcher) {
        val controller = countController(this, WorkspacePage(listOf(row), 1))
        controller.recordTally(WorkspacePage(listOf(row), 1))
        controller.apply(WorkspaceQuery(status = BuildStatus.Stopped))
        assertEquals(1, controller.chipCount(WorkspaceFilter.Running))
        controller.submit(row, WorkspaceAction.Stop)!!.join()
        assertNull(controller.chipCount(WorkspaceFilter.Running))
    }

    @Test fun `a late answer of a replaced query does not leak into the list or the counts`() = runTest(dispatcher) {
        val gates = mutableMapOf<String, CompletableDeferred<WorkspacePage>>()
        val controller = WorkspaceController("u", WorkspaceBuilds(origin, dispatcher) { "" }, this, feedFor = { query ->
            WorkspaceFeed { gates.getOrPut(query.value) { CompletableDeferred() }.await() }
        })
        val stale = controller.feed
        val stalePolling = launch { stale.run() }
        yield()
        controller.apply(WorkspaceQuery(status = BuildStatus.Running))
        assertNotSame(stale, controller.feed)
        val freshPolling = launch { controller.feed.run() }
        yield()
        gates.getValue(WorkspaceQuery().value).complete(WorkspacePage(listOf(row), 1))
        yield()
        assertNull(controller.feed.page)
        // The stale tally does not serve the new query either.
        assertNull(controller.chipCount(WorkspaceFilter.All))
        stalePolling.cancelAndJoin()
        freshPolling.cancelAndJoin()
    }

    @Test fun `loaded choices stay and only a missing one is asked for again`() = runTest(dispatcher) {
        val template = WorkspaceFilterTemplate("go", "Go", "acme", "Acme")
        val answers = ArrayDeque(listOf(
            WorkspaceFilterChoices(templates = listOf(template), everyone = true),
            WorkspaceFilterChoices(dormant = true, everyone = false)))
        val controller = WorkspaceController("u", WorkspaceBuilds(origin, dispatcher) { "" }, this,
            choicesFor = { answers.removeFirst() }) { WorkspaceFeed { WorkspacePage(emptyList(), 0) } }
        controller.loadChoices()
        assertEquals(WorkspaceFilterChoices(listOf(template), null, true), controller.choices)
        controller.loadChoices()
        assertEquals(WorkspaceFilterChoices(listOf(template), true, false), controller.choices)
        controller.loadChoices()
        assertTrue(answers.isEmpty())
    }
}
