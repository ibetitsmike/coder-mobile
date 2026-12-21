package com.coder.agents.workspaces

import java.time.Instant
import org.junit.Assert.*
import org.junit.Test

class ToolLogLinesTest {
    private fun line(id: Long, stage: String = "", level: String = "info", output: String = "out",
        created: Instant? = null) = BuildLogLine(id, stage, level, output, created)

    @Test fun `logStages groups stages by first-seen order and merges repeated stages`() {
        val lines = listOf(
            line(1, "Planning infrastructure", created = Instant.ofEpochMilli(1_000)),
            line(2, "Destroying workspace", created = Instant.ofEpochMilli(2_000)),
            line(3, "Planning infrastructure", created = Instant.ofEpochMilli(3_500)),
        )
        val stages = lines.logStages()
        assertEquals(listOf("Planning infrastructure", "Destroying workspace"), stages.map { it.name })
        assertEquals(listOf(1L, 3L), stages.first().lines.map { it.id })
        assertEquals(2L, stages.first().seconds)
        assertEquals(1, stages.last().lines.size)
        assertNull(stages.last().seconds)
    }

    @Test fun `logStages omits lines when every output is empty but keeps the stage header`() {
        val stages = listOf(
            line(1, "Waiting for provisioner", output = ""),
            line(2, "Waiting for provisioner", output = ""),
        ).logStages()
        assertEquals(listOf("Waiting for provisioner"), stages.map { it.name })
        assertTrue(stages.single().lines.isEmpty())
        val mixed = listOf(line(1, "Stage", output = ""), line(2, "Stage", output = "text")).logStages()
        assertEquals(listOf(1L, 2L), mixed.single().lines.map { it.id })
    }

    @Test fun `logStages leaves duration null for one line or missing timestamps and truncates toward zero`() {
        assertNull(listOf(line(1, "Stage", created = Instant.ofEpochMilli(1_000))).logStages().single().seconds)
        assertNull(listOf(line(1, "Stage"), line(2, "Stage", created = Instant.ofEpochMilli(2_000)))
            .logStages().single().seconds)
        val negative = listOf(
            line(1, "Stage", created = Instant.ofEpochMilli(3_000)),
            line(2, "Stage", created = Instant.ofEpochMilli(1_500)),
        ).logStages().single()
        assertEquals(-1L, negative.seconds)
    }

    @Test fun `live stages match each prefix and keep earlier snapshots immutable`() {
        val input = listOf(
            line(1, "Prepare", output = "", created = Instant.ofEpochMilli(1_000)),
            line(2, "Build"),
            line(3, "Prepare", output = "", created = Instant.ofEpochMilli(3_500)),
            line(4, "Prepare", output = "ready", created = Instant.ofEpochMilli(4_000)),
            line(5, "Build", output = "", created = Instant.ofEpochMilli(2_000)),
        )
        val live = LiveBuildLog()
        val frames = input.map { line ->
            live.append(line)
            live.stages
        }
        live.clear()
        assertTrue(live.stages.isEmpty())
        live.append(input[1])
        assertEquals(listOf(input[1]).logStages(), live.stages)
        frames.forEachIndexed { index, frame -> assertEquals(input.take(index + 1).logStages(), frame) }
        assertSame(frames[1][1], frames[3][1])
        assertSame(frames[3][0], frames[4][0])
    }

    @Test fun `appendStartupLogs maps startup fields, sorts stably and keeps duplicates`() {
        val prior = listOf(line(10, "Planning infrastructure", created = Instant.parse("2026-06-01T00:00:03Z")))
        val frame = """
            [
              {"id":2,"created_at":"2026-06-01T00:00:02Z","output":"starting agent","level":"info"},
              {"id":1,"created_at":"2026-06-01T00:00:01Z","output":"boot","level":"debug"},
              {"id":3,"created_at":"2026-06-01T00:00:02Z","output":"ready","level":"org.coder.custom"},
              {"id":2,"created_at":"2026-06-01T00:00:02.500Z","output":"again","level":"info"}
            ]
        """.trimIndent()
        val result = prior.appendStartupLogs(frame)
        assertEquals(listOf(1L, 2L, 3L, 2L, 10L), result.map { it.id })
        assertTrue(result.dropLast(1).all { it.stage.isEmpty() })
        assertEquals(listOf("debug", "info", "org.coder.custom", "info", "info"), result.map { it.level })
        assertEquals("boot", result.first().output)
        assertEquals(Instant.parse("2026-06-01T00:00:01Z"), result.first().created)
    }

    @Test fun `startup log frames preserve duplicates and prior order at millisecond ties`() {
        val first = emptyList<BuildLogLine>().appendStartupLogs("""
            [{"id":2,"created_at":"2026-06-01T00:00:02.0009Z","output":"first"}]
        """)
        val appended = first.appendStartupLogs("""
            [{"id":4,"created_at":"2026-06-01T00:00:04Z","output":"last"},
             {"id":2,"created_at":"2026-06-01T00:00:02Z","output":"second"}]
        """)
        val merged = appended.appendStartupLogs("""
            [{"id":2,"created_at":"2026-06-01T00:00:02Z","output":"third"},
             {"id":1,"created_at":"2026-06-01T00:00:01Z","output":"early"},
             {"id":3,"created_at":"2026-06-01T00:00:02Z","output":"fourth"}]
        """)
        assertEquals(listOf("first"), first.map { it.output })
        assertEquals(listOf("first", "second", "last"), appended.map { it.output })
        assertEquals(listOf("early", "first", "second", "third", "fourth", "last"), merged.map { it.output })
    }

    @Test fun `startup logs with missing or unparseable times remain last across frames`() {
        val prior = listOf(line(5, created = Instant.parse("2026-06-01T00:00:05Z")))
        val missing = prior.appendStartupLogs("""
            [{"id":6,"created_at":"not-a-date","output":"unparseable"}, {"id":7,"output":"missing"}]
        """)
        val result = missing.appendStartupLogs("""
            [{"id":8,"output":"unknown"}, {"id":1,"created_at":"2026-06-01T00:00:01Z","output":"timed"}]
        """)
        assertEquals(listOf(1L, 5L, 6L, 7L, 8L), result.map { it.id })
    }

    @Test fun `appendStartupLogs returns the original list for malformed or empty frames`() {
        val prior = listOf(line(1, "Stage", created = Instant.ofEpochMilli(1_000)))
        assertSame(prior, prior.appendStartupLogs(""))
        assertSame(prior, prior.appendStartupLogs("not json"))
        assertSame(prior, prior.appendStartupLogs("[]"))
        assertSame(prior, prior.appendStartupLogs("""[{"id":0,"output":"x"}]"""))
        assertSame(prior, prior.appendStartupLogs("""[{"id":"bad","output":"x"}]"""))
        assertSame(prior, prior.appendStartupLogs("""[{"id":1}]"""))
        assertSame(prior, prior.appendStartupLogs("""[{"output":"x"}]"""))
        assertEquals(prior, prior.appendStartupLogs("""[{"id":1,"output":"x"},"nope"]"""))
    }
}
