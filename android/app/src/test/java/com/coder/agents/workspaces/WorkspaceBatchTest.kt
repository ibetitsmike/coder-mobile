package com.coder.agents.workspaces

import com.coder.agents.auth.HttpFailure
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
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
class WorkspaceBatchTest {
    private val dispatcher = StandardTestDispatcher()
    private val rows = LinkedHashMap<String, JSONObject>()
    private val writes = mutableListOf<String>()
    private var gate: suspend (Request) -> Unit = {}

    private fun workspace(id: String, status: String, owner: String = "u", block: JSONObject.() -> Unit = {}) {
        rows[id] = JSONObject().put("id", id).put("name", id).put("owner_id", owner).put("owner_name", owner)
            .put("template_id", "t").put("template_name", "Linux").put("template_active_version_id", "v2")
            .put("latest_build", JSONObject().put("id", "$id-1").put("workspace_id", id).put("status", status)
                .put("transition", if (status == "stopped") "stop" else "start").put("template_version_id", "v2")
                .put("job", JSONObject().put("status", "succeeded"))
                .put("resources", JSONArray().put(JSONObject().put("id", "r2-$id").put("type", "docker_volume").put("name", "home"))
                    .put(JSONObject().put("id", "r1-$id").put("type", "docker_container").put("name", "dev"))))
            .apply(block)
    }

    private suspend fun answer(request: Request): String {
        val path = request.url.pathSegments.drop(2)
        val id = path.getOrNull(1).orEmpty()
        if (request.method == "GET") return when (path.first()) {
            "workspaces" -> rows.getValue(id).toString()
            else -> """{"id":"t","active_version_id":"v2"}"""
        }
        if (path.first() == "authcheck") return """{"start":true,"stop":true,"update":true}"""
        val body = Buffer().also { request.body?.writeTo(it) }.readUtf8()
        val transition = if (path.last() == "favorite") request.method else JSONObject(body).getString("transition")
        writes.add("$transition $id")
        gate(request)
        if (path.last() == "favorite") return ""
        val status = mapOf("start" to "running", "stop" to "stopped", "delete" to "deleting").getValue(transition)
        val build = JSONObject(rows.getValue(id).getJSONObject("latest_build").toString())
            .put("id", "$id-2").put("transition", transition).put("status", status)
        rows.getValue(id).put("latest_build", build)
        return build.toString()
    }

    private fun TestScope.batch(vararg select: String): WorkspaceBatch {
        val builds = WorkspaceBuilds("https://coder.example.com".toHttpUrl(), dispatcher, send = ::answer)
        val controller = WorkspaceController("u", builds, this, feedFor = {
            WorkspaceFeed { WorkspacePage(rows.values.map(::decodeWorkspace), rows.size) }
        })
        load(controller)
        controller.batch.begin()
        for (row in controller.feed.page!!.rows) if (row.id in select) controller.batch.toggle(row)
        loaded = controller
        return controller.batch
    }

    private lateinit var loaded: WorkspaceController

    private fun TestScope.load(controller: WorkspaceController) {
        backgroundScope.launch { controller.feed.run() }
        runCurrent()
    }

    private fun WorkspaceBatch.names(action: BatchAction) = eligible(action).map { it.id }

    @Test fun `each action takes only the selected workspaces it applies to`() = runTest(dispatcher) {
        workspace("on", "running")
        workspace("off", "stopped")
        workspace("old", "stopped") { put("outdated", true).put("template_require_active_version", true) }
        workspace("asleep", "stopped") { put("outdated", true).put("dormant_at", "2026-01-01T00:00:00Z") }
        workspace("theirs", "running", owner = "x") { put("favorite", true) }
        workspace("mine", "failed") { put("favorite", true) }
        workspace("going", "deleting")
        workspace("queued", "pending")
        workspace("locked", "running") { put("template_loaded", false) }
        val batch = batch(*rows.keys.toTypedArray())
        assertEquals(listOf("on", "off", "old", "asleep", "theirs", "mine"), batch.rows.map { it.id })
        assertTrue(batch.allSelected)
        assertEquals(listOf("off"), batch.names(BatchAction.Start))
        assertEquals(listOf("on", "theirs"), batch.names(BatchAction.Stop))
        assertEquals(listOf("old"), batch.names(BatchAction.Update))
        assertEquals(listOf("on", "off", "old", "asleep"), batch.names(BatchAction.Favorite))
        assertEquals(listOf("mine"), batch.names(BatchAction.Unfavorite))
        assertEquals(listOf("on", "off", "old", "asleep", "theirs", "mine"), batch.names(BatchAction.Delete))
        batch.toggleAll()
        assertTrue(batch.rows.isEmpty())
    }

    @Test fun `a run sends at most four at a time and ends selection when all worked`() = runTest(dispatcher) {
        repeat(6) { workspace("w$it", "stopped") }
        val open = CompletableDeferred<Unit>()
        gate = { open.await() }
        val batch = batch(*rows.keys.toTypedArray())
        batch.choose(BatchAction.Start)
        runCurrent()
        assertEquals(4, writes.size)
        assertEquals(BatchProgress(BatchAction.Start, 6), batch.progress)
        assertTrue(loaded.busy("w0"))
        assertFalse(loaded.busy("w5"))
        batch.toggle(batch.rows.first())
        batch.end()
        assertTrue(batch.selecting)
        assertEquals(6, batch.rows.size)
        open.complete(Unit)
        runCurrent()
        assertEquals((0..5).map { "start w$it" }, writes.sorted())
        assertFalse(batch.running)
        assertFalse(batch.selecting)
        assertEquals(BatchSummary(BatchAction.Start, 6), batch.finished)
        assertFalse(loaded.busy("w0"))
    }

    @Test fun `a failure stays selected with its reason and can be retried alone`() = runTest(dispatcher) {
        workspace("a", "running")
        workspace("b", "running")
        var refuse = true
        gate = { if (refuse && "b" in it.url.pathSegments) throw HttpFailure(403, "Denied") }
        val batch = batch("a", "b")
        batch.choose(BatchAction.Stop)
        assertTrue(writes.isEmpty())
        batch.confirm(BatchReview.Stop)
        runCurrent()
        assertEquals(BatchSummary(BatchAction.Stop, 2, failed = 1), batch.summary)
        assertEquals(1, batch.summary?.done)
        assertEquals(listOf("b"), batch.rows.map { it.id })
        assertEquals(BatchOutcome.Done, batch.outcomes["a"])
        assertEquals("Denied", ((batch.outcomes["b"] as BatchOutcome.Failed).error as HttpFailure).apiMessage)
        refuse = false
        batch.retry()
        runCurrent()
        assertEquals(listOf("stop a", "stop b", "stop b"), writes)
        assertFalse(batch.selecting)
        assertNull(batch.summary)
        assertTrue(batch.outcomes.isEmpty())
    }

    @Test fun `canceling the rest lets sent requests finish`() = runTest(dispatcher) {
        repeat(6) { workspace("w$it", "stopped") }
        val open = CompletableDeferred<Unit>()
        gate = { open.await() }
        val batch = batch(*rows.keys.toTypedArray())
        batch.choose(BatchAction.Start)
        runCurrent()
        batch.cancelRest()
        open.complete(Unit)
        runCurrent()
        assertEquals(4, writes.size)
        assertEquals(BatchSummary(BatchAction.Start, 6, notStarted = 2), batch.summary)
        assertEquals(listOf("w4", "w5"), batch.retryable.map { it.id })
    }

    @Test fun `a workspace that changed before its turn is not touched`() = runTest(dispatcher) {
        workspace("a", "stopped")
        val batch = batch("a")
        rows.getValue("a").getJSONObject("latest_build").put("id", "a-9").put("status", "running").put("transition", "start")
        batch.choose(BatchAction.Start)
        runCurrent()
        assertTrue(writes.isEmpty())
        assertTrue((batch.outcomes["a"] as BatchOutcome.Failed).error is IllegalStateException)
    }

    @Test fun `delete needs three confirmations and refuses a workspace whose resources changed`() = runTest(dispatcher) {
        workspace("a", "stopped")
        workspace("b", "stopped")
        val batch = batch("a", "b")
        batch.choose(BatchAction.Delete)
        val first = batch.review as BatchReview.Delete
        assertEquals(mapOf("docker_container" to 2, "docker_volume" to 2), first.resources)
        batch.confirm(first)
        batch.confirm(first)
        assertEquals(1, (batch.review as BatchReview.Delete).step)
        batch.confirm(batch.review!!)
        assertTrue(writes.isEmpty())
        rows.getValue("b").getJSONObject("latest_build").getJSONArray("resources").getJSONObject(0).put("name", "other")
        batch.confirm(batch.review!!)
        runCurrent()
        assertEquals(listOf("delete a"), writes)
        assertEquals(BatchSummary(BatchAction.Delete, 2, failed = 1), batch.summary)
        assertEquals(listOf("b"), batch.rows.map { it.id })
    }

    @Test fun `a refreshed list that no longer matches blocks the open delete review`() = runTest(dispatcher) {
        workspace("a", "stopped")
        val batch = batch("a")
        batch.choose(BatchAction.Delete)
        val review = batch.review as BatchReview.Delete
        assertTrue(batch.current(review))
        rows.getValue("a").getJSONObject("latest_build").put("id", "a-9")
        loaded.feed.refresh()
        runCurrent()
        assertFalse(batch.current(review))
        batch.confirm(review)
        assertEquals(review, batch.review)
    }

    @Test fun `updates wait for changing workspaces and group the ones they skip`() = runTest(dispatcher) {
        workspace("current", "running")
        workspace("old", "running") { put("outdated", true) }
        workspace("asleep", "stopped") { put("outdated", true).put("dormant_at", "2026-01-01T00:00:00Z") }
        workspace("moving", "stopping") { put("outdated", true) }
        workspace("agent", "running") { put("outdated", true); getJSONObject("latest_build").put("has_external_agent", true) }
        val batch = batch(*rows.keys.toTypedArray())
        val groups = UpdateGroups(batch.rows)
        fun List<Workspace>.ids() = map { it.id }
        assertEquals(listOf("current"), groups.current.ids())
        assertEquals(listOf("asleep"), groups.dormant.ids())
        assertEquals(listOf("old", "moving"), groups.ready.ids())
        assertEquals(listOf("moving"), groups.changing.ids())
        assertEquals(listOf("agent"), groups.other.ids())
        assertTrue(groups.running)
        batch.choose(BatchAction.Update)
        batch.confirm(BatchReview.Update)
        runCurrent()
        assertTrue(writes.isEmpty())
        assertEquals(BatchReview.Update, batch.review)
    }

    @Test fun `an update stops a running workspace before it starts the new version`() = runTest(dispatcher) {
        workspace("old", "running") { put("outdated", true) }
        val batch = batch("old")
        batch.choose(BatchAction.Update)
        batch.confirm(BatchReview.Update)
        advanceUntilIdle()
        assertEquals(listOf("stop old", "start old"), writes)
        assertEquals(BatchAction.Update, batch.finished?.action)
    }

    @Test fun `a new query clears the checks and a row that left the list or lost its template loses its own`() = runTest(dispatcher) {
        workspace("a", "running")
        workspace("b", "running")
        workspace("c", "running")
        val batch = batch("a", "b", "c")
        rows.remove("a")
        rows.getValue("c").put("template_loaded", false)
        loaded.feed.refresh()
        runCurrent()
        batch.listChanged()
        workspace("a", "running")
        loaded.feed.refresh()
        runCurrent()
        assertEquals(listOf("b"), batch.rows.map { it.id })
        loaded.apply(WorkspaceQuery(search = "x"))
        load(loaded)
        assertTrue(batch.selecting)
        assertTrue(batch.rows.isEmpty())
    }

    @Test fun `favorites flip each row`() = runTest(dispatcher) {
        workspace("a", "running")
        workspace("b", "running", owner = "x")
        val batch = batch("a", "b")
        batch.choose(BatchAction.Favorite)
        runCurrent()
        assertEquals(listOf("PUT a"), writes)
        assertEquals(1, batch.finished?.total)
    }
}
