package com.coder.agents.workspaces

import java.io.IOException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class BuildTimingsTest {
    private fun timeline(reported: Int, drawable: Boolean = true) = BuildTimeline(emptyList(), null, drawable, 1, reported)
    private suspend fun BuildTimings.load(scripts: Int, starting: Boolean = false) = load(ExpectedTimings(starting, 1, scripts))

    @Test fun `the shared cases drop other stages and say when to read again`() {
        val data = JSONObject(javaClass.getResourceAsStream("/contracts/build-timings.json")!!.reader().readText())
        val timelines = data.getJSONArray("timelines")
        for (i in 0 until timelines.length()) {
            val case = timelines.getJSONObject(i)
            val name = case.getString("name")
            val timeline = decodeBuildTimeline(case.getJSONObject("timings").toString())
            assertEquals(name, case.getLong("total_ms"), timeline.total?.millis)
            assertEquals(name, timeline.total, timeline.range)
            val start = timeline.stages.single { it.stage == TimingStage.Start }
            assertEquals(name, case.getJSONArray("scripts").strings(), start.scripts.map { it.name })
            assertEquals(name, case.getBoolean("failed"), start.failed)
        }
        val reads = data.getJSONArray("reads")
        for (i in 0 until reads.length()) {
            val case = reads.getJSONObject(i)
            val rows = case.getJSONArray("agents")
            for (j in 0 until rows.length()) rows.getJSONObject(j).put("id", "a$j").put("name", "main").getJSONArray("scripts").let { scripts ->
                for (k in 0 until scripts.length()) scripts.getJSONObject(k).put("log_source_id", "s$k")
            }
            val agents = decodeWorkspaceAgents(JSONObject().put("resources", JSONArray().put(JSONObject().put("agents", rows))))
            val expected = agents.expectedTimings(latest = true)
            val answer = BuildTimeline(emptyList(), null, true, case.getInt("connections"), case.getInt("scripts"))
            assertEquals(case.getString("name"), case.getBoolean("again"), expected.starting || expected.missing(answer))
        }
    }

    @Test fun `reads each second while an agent is starting, then until the finished script reported`() = runTest {
        var reads = 0
        val timings = BuildTimings { timeline(if (++reads > 100) 1 else 0) }
        val starting = launch { timings.load(scripts = 0, starting = true) }
        advanceTimeBy(90_500)
        assertEquals("No limit while it is starting", 91, reads)
        starting.cancelAndJoin()
        timings.load(scripts = 1)
        assertEquals(101, reads)
    }

    @Test fun `a script that finishes later is read once more, and nothing is read without news`() = runTest {
        var reads = 0
        val timings = BuildTimings { timeline(minOf(reads++, 1)) }
        timings.load(scripts = 0)
        assertEquals(1, reads)
        timings.load(scripts = 1)
        assertEquals(2, reads)
        timings.load(scripts = 0)
        assertEquals(2, reads)
    }

    @Test fun `reads each second until every finished script reported`() = runTest {
        var reads = 0
        val timings = BuildTimings { timeline(reads++) }
        timings.load(scripts = 2)
        assertEquals(3, reads)
        assertEquals(2_000, currentTime)
        assertEquals(2, timings.timeline?.reported)
        timings.load(scripts = 2)
        assertEquals(3, reads)
    }

    @Test fun `stops after a minute of missing scripts`() = runTest {
        var reads = 0
        val timings = BuildTimings { reads++; timeline(0, drawable = false) }
        val load = launch { timings.load(scripts = 1) }
        runCurrent()
        assertFalse(timings.empty)
        load.join()
        assertEquals(maxTimingReads, reads)
        assertTrue(timings.empty)
    }

    @Test fun `a build without startup scripts reads once`() = runTest {
        var reads = 0
        val timings = BuildTimings { reads++; timeline(0) }
        timings.load(scripts = 0)
        assertEquals(1, reads)
        assertFalse(timings.empty)
    }

    @Test fun `a failed first read can be retried and a failed later read keeps the timeline`() = runTest {
        var reads = 0
        val timings = BuildTimings {
            reads++
            if (reads == 2) timeline(0) else throw IOException()
        }
        timings.load(scripts = 1)
        assertTrue(timings.failed)
        assertFalse(timings.empty)
        timings.load(scripts = 1)
        assertFalse(timings.failed)
        assertNotNull(timings.timeline)
        assertEquals(3, reads)
        timings.load(scripts = 1)
        assertEquals(3, reads)
    }

    @Test fun `a screen that left before the reads ended reads again when it returns`() = runTest {
        var reads = 0
        val timings = BuildTimings { reads++; timeline(if (reads < 3) 0 else 1) }
        val load = launch { timings.load(scripts = 1) }
        runCurrent()
        load.cancelAndJoin()
        assertEquals(1, reads)
        timings.load(scripts = 1)
        assertEquals(3, reads)
    }
}
