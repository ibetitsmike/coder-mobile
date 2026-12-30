package com.coder.agents.workspaces

import com.coder.agents.R
import com.coder.agents.answer
import com.coder.agents.testSession
import java.time.DayOfWeek
import java.time.LocalTime
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class DefaultScheduleTest {
    private val contract = JSONObject(javaClass.getResourceAsStream("/contracts/account-schedule.json")!!.reader().readText())
    private val zone = contract.getString("device_timezone")
    private fun cases(key: String) = contract.getJSONArray(key).let { rows -> List(rows.length()) { rows.getJSONObject(it) } }
    private fun JSONArray.strings() = List(length(), ::getString)
    private fun JSONArray.days() = strings().map { DayOfWeek.valueOf(it.uppercase()) }.toSet()
    private fun JSONObject.values() = mutableMapOf<String, String>().also { values ->
        val keys = keys()
        while (keys.hasNext()) {
            val key = keys.next()
            values[key] = get(key).toString()
        }
    }

    private var stored = """{"autostart_schedule":""}"""
    private var status = 200
    private var putStatus = 200
    private var owned = listOf<String>()
    private val gets = mutableListOf<String>()
    private val workspaceReads = mutableListOf<Int>()
    private val puts = mutableListOf<String>()
    private val announced = mutableListOf<Int>()

    private fun CoroutineScope.model(
        writes: CoroutineScope = this,
        ownThread: Boolean = true,
        readGate: () -> CompletableDeferred<Unit>? = { null },
        readStarted: () -> CompletableDeferred<Unit>? = { null },
        putGate: () -> CompletableDeferred<Unit>? = { null },
        putStarted: () -> CompletableDeferred<Unit>? = { null },
    ) = DefaultScheduleModel(testSession(ownThread = ownThread) { request ->
        when {
            status != 200 -> answer(request, status, "{}")
            request.url.encodedPath == "/api/v2/workspaces" -> {
                assertEquals("owner:me", request.url.queryParameter("q"))
                val offset = request.url.queryParameter("offset")!!.toInt()
                workspaceReads += offset
                val rows = owned.drop(offset).take(25).map { """{"id":"$it","name":"$it","owner_id":"u","owner_name":"user","template_id":"t",
                    "template_name":"Linux","latest_build":{"id":"b","workspace_id":"$it","status":"running","transition":"start","template_version_id":"v","job":{"status":"succeeded"}}}""" }
                answer(request, 200, """{"count":${owned.size},"workspaces":[${rows.joinToString()}]}""")
            }
            else -> {
                assertEquals("/api/v2/users/me/workspace-schedule", request.url.encodedPath)
                if (request.method == "PUT") {
                    stored = Buffer().also { request.body!!.writeTo(it) }.readUtf8()
                    puts += stored
                    putStarted()?.complete(Unit)
                    putGate()?.let { gate -> runBlocking { gate.await() } }
                    answer(request, putStatus, stored)
                } else {
                    gets += stored
                    readStarted()?.complete(Unit)
                    readGate()?.let { gate -> runBlocking { gate.await() } }
                    answer(request, 200, stored)
                }
            }
        }
    }, writes, zone) { announced += it }

    @Test fun `the form follows the contract`() {
        for (case in cases("schedules")) {
            val name = case.getString("name")
            val form = decodeDefaultSchedule(case.getJSONObject("response").toString(), zone).form
            val expected = case.getJSONObject("form")
            val start = expected.getJSONObject("autostart")
            assertEquals(name, AutostartForm(start.getBoolean("on"), start.getJSONArray("days").days(),
                LocalTime.parse(start.getString("time")), start.getString("timezone")), form.autostart)
            val stop = expected.getJSONObject("autostop")
            assertEquals(name, AutostopForm(stop.getBoolean("on"), stop.getString("hours")), form.autostop)
            assertEquals(name, expected.getBoolean("apply_to_existing_workspaces"), form.appliesToExisting)
            assertEquals(name, expected.getJSONArray("excluded_workspace_ids").strings(), form.excluded)
        }
    }

    @Test fun `an edit sends the whole schedule`() = runTest {
        for (case in cases("edits")) {
            val name = case.getString("name")
            stored = case.getJSONObject("response").toString()
            owned = case.optJSONArray("workspaces")?.strings().orEmpty()
            puts.clear()
            val model = model()
            model.load()
            model.loadWorkspaces()
            val edit = case.getJSONObject("edit")
            model.edit { form ->
                val start = edit.optJSONObject("autostart")
                val stop = edit.optJSONObject("autostop")
                form.copy(
                    autostart = if (start == null) form.autostart else form.autostart.copy(on = start.optBoolean("on", true),
                        days = start.optJSONArray("days")?.days() ?: form.autostart.days),
                    autostop = if (stop == null) form.autostop else form.autostop.copy(on = stop.optBoolean("on", true),
                        hours = stop.optString("hours", form.autostop.hours)),
                    excluded = edit.optJSONArray("excluded_workspace_ids")?.strings() ?: form.excluded)
            }
            advanceUntilIdle()
            val expected = case.optJSONObject("request")
            assertEquals(name, listOfNotNull(expected?.values()), puts.map { JSONObject(it).values() })
        }
    }

    @Test fun `workspace loading stops after forty pages`() = runTest {
        owned = List(2_000) { "w$it" }
        val model = model()
        model.loadWorkspaces()
        assertEquals(List(40) { it * 25 }, workspaceReads)
        assertEquals(1_000, model.workspaces!!.size)
    }

    @Test fun `the days and hours follow the contract`() {
        for (case in cases("days")) {
            val runs = case.getJSONArray("runs")
            assertEquals(List(runs.length()) { runs.getJSONArray(it).days().let { days -> days.first()..days.last() } },
                dayRuns(case.getJSONArray("days").days()))
        }
        for (case in cases("stop_after"))
            assertEquals(case.getJSONArray("options").strings(), stopAfterOptions(case.getString("current")))
    }

    private fun DefaultScheduleModel.stopAfter(hours: String) = edit { it.copy(autostop = AutostopForm(true, hours)) }

    @Test fun `quick edits are saved once`() = runTest {
        val model = model()
        model.load()
        model.stopAfter("4")
        advanceTimeBy(900)
        model.stopAfter("5")
        advanceTimeBy(900)
        assertEquals(emptyList<String>(), puts)
        advanceUntilIdle()
        assertEquals(1, puts.size)
        assertEquals("5", model.saved!!.form.autostop.hours)
        assertEquals(listOf(R.string.default_schedule_saved), announced)
    }

    @Test fun `an edit taken back is not saved`() = runTest {
        val model = model()
        model.load()
        model.edit { it.copy(appliesToExisting = true) }
        model.edit { it.copy(appliesToExisting = false) }
        advanceUntilIdle()
        assertEquals(emptyList<String>(), puts)
    }

    @Test fun `closing the page saves at once and the next load sees it`() = runTest {
        val model = model()
        model.load()
        model.stopAfter("4")
        runCurrent()
        model.flush()
        model.load()
        assertEquals(1, puts.size)
        assertEquals("4", model.form!!.autostop.hours)
        model.flush()
        advanceUntilIdle()
        assertEquals("nothing waits any more", 1, puts.size)
    }

    @Test fun `a failed save can be tried again`() = runTest {
        val model = model()
        model.load()
        model.shown = true
        status = 500
        model.stopAfter("4")
        advanceUntilIdle()
        assertNotNull(model.saveError)
        assertEquals("4", model.form!!.autostop.hours)
        assertEquals("the page shows it", emptyList<Int>(), announced)
        status = 200
        model.save()
        advanceUntilIdle()
        assertNull(model.saveError)
        assertEquals(1, puts.size)
        status = 500
        model.shown = false
        model.stopAfter("5")
        advanceUntilIdle()
        assertEquals(listOf(R.string.default_schedule_saved, R.string.default_schedule_failed), announced)
    }

    @Test fun `reopening settings keeps a failed schedule edit`() = runTest {
        stored = """{"autostart_schedule":"","ttl_ms":28800000}"""
        putStatus = 500
        val model = model()
        model.load()
        model.stopAfter("4")
        runCurrent()
        model.flush()
        advanceUntilIdle()
        assertNotNull(model.saveError)
        assertEquals(1, puts.size)
        stored = """{"autostart_schedule":"","ttl_ms":28800000}"""

        // This is the call SettingsScreen makes when it opens again.
        val reads = gets.size
        model.loadOrRefresh()
        advanceUntilIdle()

        assertEquals(reads + 1, gets.size)
        assertEquals("4", model.form!!.autostop.hours)
        assertNotNull(model.saveError)
        putStatus = 200
        model.save()
        advanceUntilIdle()
        assertEquals(2, puts.size)
        assertEquals(14_400_000L, JSONObject(puts.last()).getLong("ttl_ms"))
        assertNull(model.saveError)
    }

    @Test fun `opening after a failed first load can retry`() = runTest {
        status = 500
        val model = model()
        model.loadOrRefresh()
        assertNotNull(model.failure)
        status = 200
        model.loadOrRefresh()
        assertNull(model.failure)
        assertEquals(true, model.offered)
        assertNotNull(model.form)
    }

    @Test fun `an older deployment does not offer it`() = runTest {
        val model = model()
        status = 500
        model.load()
        assertNull(model.offered)
        assertTrue(model.answered)
        status = 404
        model.load()
        assertEquals(false, model.offered)
        status = 200
        model.load()
        assertEquals(true, model.offered)
    }

    @Test fun `all pages of workspaces count`() = runTest {
        owned = List(30) { "w$it" }
        val model = model()
        model.load()
        model.loadWorkspaces()
        assertEquals(owned, model.workspaces!!.map { it.id })
        model.edit { it.copy(appliesToExisting = true, excluded = owned.take(25)) }
        assertFalse(model.allExcluded)
        model.edit { it.copy(excluded = owned) }
        assertTrue(model.allExcluded)
        advanceUntilIdle()
        assertEquals(emptyList<String>(), puts)
    }

    @Test fun `a change elsewhere blocks the put and the next edit saves`() = runTest {
        stored = """{"autostart_schedule":"","ttl_ms":28800000}"""
        val model = model()
        model.load()
        model.shown = true
        stored = """{"ttl_ms":43200000,"autostart_schedule":""}"""
        model.stopAfter("4")
        advanceUntilIdle()
        assertEquals(emptyList<String>(), puts)
        assertTrue(model.changedElsewhere)
        assertEquals("12", model.form!!.autostop.hours)
        model.stopAfter("6")
        advanceUntilIdle()
        assertEquals(1, puts.size)
        assertEquals(21_600_000L, JSONObject(puts.single()).getLong("ttl_ms"))
        assertFalse(model.changedElsewhere)
    }

    @Test fun `a closed page announces a change elsewhere as a toast`() = runTest {
        val model = model()
        model.load()
        stored = """{"autostart_schedule":"","ttl_ms":43200000}"""
        model.stopAfter("4")
        advanceUntilIdle()
        assertEquals(emptyList<String>(), puts)
        assertFalse(model.changedElsewhere)
        assertEquals(listOf(R.string.default_schedule_changed_elsewhere), announced)
    }

    @Test fun `a lost put answer is recovered without a second put`() = runTest {
        stored = """{"autostart_schedule":"","ttl_ms":28800000}"""
        putStatus = 500
        val model = model()
        model.load()
        model.shown = true
        model.stopAfter("4")
        advanceUntilIdle()
        assertNotNull(model.saveError)
        assertEquals(1, puts.size)
        putStatus = 200
        model.save()
        advanceUntilIdle()
        assertNull(model.saveError)
        assertEquals(1, puts.size)
        assertEquals("4", model.form!!.autostop.hours)
        assertEquals(listOf(R.string.default_schedule_saved), announced)
    }

    @Test fun `a newer edit after a lost put is saved on top`() = runTest {
        stored = """{"autostart_schedule":"","ttl_ms":28800000}"""
        putStatus = 500
        val model = model()
        model.load()
        model.shown = true
        model.stopAfter("4")
        advanceUntilIdle()
        assertNotNull(model.saveError)
        putStatus = 200
        model.stopAfter("6")
        advanceUntilIdle()
        assertEquals(2, puts.size)
        assertEquals(21_600_000L, JSONObject(puts.last()).getLong("ttl_ms"))
        assertNull(model.saveError)
    }

    @Test fun `foreground refresh leaves a failed save alone`() = runTest {
        stored = """{"autostart_schedule":"","ttl_ms":28800000}"""
        putStatus = 500
        val model = model()
        model.load()
        model.shown = true
        model.stopAfter("4")
        advanceUntilIdle()
        assertNotNull(model.saveError)
        stored = """{"autostart_schedule":"","ttl_ms":43200000}"""
        model.refresh()
        advanceUntilIdle()
        assertEquals("4", model.form!!.autostop.hours)
        assertNotNull(model.saveError)
    }

    @Test fun `key order does not look like a change elsewhere`() = runTest {
        stored = """{"autostart_schedule":"","ttl_ms":28800000}"""
        val model = model()
        model.load()
        stored = """{"ttl_ms":28800000,"autostart_schedule":""}"""
        model.stopAfter("4")
        advanceUntilIdle()
        assertEquals(1, puts.size)
        assertFalse(model.changedElsewhere)
    }

    @Test fun `foreground refresh shows new values without hiding the form`() = runTest {
        stored = """{"autostart_schedule":"","ttl_ms":28800000}"""
        val model = model()
        model.load()
        stored = """{"autostart_schedule":"","ttl_ms":43200000}"""
        model.refresh()
        advanceUntilIdle()
        assertEquals("12", model.form!!.autostop.hours)
        assertFalse(model.changedElsewhere)
    }

    @Test fun `foreground refresh keeps an unsaved invalid edit`() = runTest {
        stored = """{"autostart_schedule":"CRON_TZ=UTC 0 9 * * 1"}"""
        val model = model()
        model.load()
        model.edit { it.copy(autostart = it.autostart.copy(on = true, days = emptySet())) }
        advanceUntilIdle()
        assertNotNull(model.startProblem)
        stored = """{"autostart_schedule":"CRON_TZ=UTC 0 9 * * 1","ttl_ms":43200000}"""
        model.refresh()
        advanceUntilIdle()
        assertEquals(emptySet<DayOfWeek>(), model.form!!.autostart.days)
        assertNotNull(model.startProblem)
    }

    @Test fun `a preloaded page refreshes on start`() = runTest {
        val model = model()
        model.load()
        val reads = gets.size
        model.refresh()
        advanceUntilIdle()
        assertEquals(reads + 1, gets.size)
    }

    @Test fun `a queued save does not overwrite a foreground refresh`() = runBlocking {
        val writes = CoroutineScope(Dispatchers.Default)
        var gate: CompletableDeferred<Unit>? = null
        var started: CompletableDeferred<Unit>? = null
        stored = """{"autostart_schedule":"","ttl_ms":28800000}"""
        try {
            val model = writes.model(ownThread = false, readGate = { gate }, readStarted = { started })
            model.load()
            model.edit { it.copy(autostop = AutostopForm(true, "4")) }
            stored = """{"autostart_schedule":"","ttl_ms":43200000}"""
            gate = CompletableDeferred()
            started = CompletableDeferred()
            val refreshing = model.refresh()
            withTimeout(5_000) { started!!.await() }
            model.flush()
            gate!!.complete(Unit)
            withTimeout(5_000) { refreshing.join() }
            val drained = model.refresh()
            withTimeout(5_000) { drained.join() }
            assertEquals(emptyList<String>(), puts)
            assertEquals("12", model.form!!.autostop.hours)
        } finally {
            writes.cancel()
        }
    }

    @Test fun `an edit during a foreground read is not lost`() = runBlocking {
        val writes = CoroutineScope(Dispatchers.Default)
        var gate: CompletableDeferred<Unit>? = null
        var started: CompletableDeferred<Unit>? = null
        stored = """{"autostart_schedule":"","ttl_ms":28800000}"""
        try {
            val model = writes.model(ownThread = false, readGate = { gate }, readStarted = { started })
            model.load()
            stored = """{"autostart_schedule":"","ttl_ms":43200000}"""
            gate = CompletableDeferred()
            started = CompletableDeferred()
            val refreshing = model.refresh()
            withTimeout(5_000) { started!!.await() }
            model.edit { it.copy(autostop = AutostopForm(true, "6")) }
            val edited = model.form
            gate!!.complete(Unit)
            withTimeout(5_000) { refreshing.join() }
            assertEquals(edited, model.form)
            assertEquals("6", model.form!!.autostop.hours)
        } finally {
            writes.cancel()
        }
    }

    private fun assertEditDuringPutIsSaved(secondHours: String) = runBlocking {
        val writes = CoroutineScope(Dispatchers.Default)
        var gate: CompletableDeferred<Unit>? = null
        var started: CompletableDeferred<Unit>? = null
        stored = """{"autostart_schedule":"","ttl_ms":28800000}"""
        try {
            val model = writes.model(ownThread = false, putGate = { gate }, putStarted = { started })
            model.load()
            gate = CompletableDeferred()
            started = CompletableDeferred()
            model.stopAfter("5")
            writes.launch { model.flush() }
            withTimeout(5_000) { started!!.await() }
            model.stopAfter(secondHours)
            model.flush()
            gate!!.complete(Unit)
            val drained = model.refresh()
            withTimeout(5_000) { drained.join() }
            val expected = listOf(18_000_000L, secondHours.toLong() * 3_600_000L)
            assertEquals(expected, puts.map { JSONObject(it).getLong("ttl_ms") })
            assertEquals(expected.last(), JSONObject(stored).getLong("ttl_ms"))
            assertEquals(secondHours, model.form!!.autostop.hours)
            assertEquals(secondHours, model.saved!!.form.autostop.hours)
        } finally {
            gate?.complete(Unit)
            writes.cancel()
        }
    }

    @Test fun `an edit during a put is saved after the answer`() = assertEditDuringPutIsSaved("6")

    @Test fun `an edit during a put back to the original value is saved`() = assertEditDuringPutIsSaved("8")
}
