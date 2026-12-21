package com.coder.agents.conversation

import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Test

class ShellSummaryTest {
    @Test fun `multi verb tools render program and verb while other programs render alone`() {
        val parsed = JSONArray("""[["git","status"],["ls","-la"],["go","test"],["npm","run","build"]]""")
        assertEquals("git status, ls, go test, npm run", summarizeParsedCommands(parsed))
        assertEquals("git", summarizeParsedCommands(JSONArray("""[["git"]]""")))
        assertEquals("git", summarizeParsedCommands(JSONArray("""[["git",""]]""")))
    }

    @Test fun `only consecutive duplicates are dropped and separated programs stay`() {
        assertEquals("git status, git log",
            summarizeParsedCommands(JSONArray("""[["git","status"],["git","status"],["git","log"]]""")))
        assertEquals("go test, ls, go test",
            summarizeParsedCommands(JSONArray("""[["go","test"],["ls"],["go","test"]]""")))
    }

    @Test fun `blank or malformed arrays reject invalid entries without throwing`() {
        assertEquals("", summarizeParsedCommands(null))
        assertEquals("", summarizeParsedCommands(JSONArray("[]")))
        assertEquals("git status", summarizeParsedCommands(
            JSONArray("""["git status",5,null,[],[[1,2]],["",[]],["git","status"]]""")))
        assertEquals("", summarizeParsedCommands(JSONArray("[[5]]")))
    }

    @Test fun `durations format as milliseconds below one second`() {
        assertEquals("0ms", formatShellDurationMs(0.0))
        assertEquals("999ms", formatShellDurationMs(999.4))
        assertEquals("1000ms", formatShellDurationMs(999.5))
        assertEquals("1000ms", formatShellDurationMs(999.9))
    }

    @Test fun `durations round to one decimal across second minute and hour boundaries`() {
        assertEquals("1s", formatShellDurationMs(1000.0))
        assertEquals("1.5s", formatShellDurationMs(1500.0))
        assertEquals("59.9s", formatShellDurationMs(59_949.0))
        assertEquals("1m", formatShellDurationMs(59_950.0))
        assertEquals("1m", formatShellDurationMs(60_000.0))
        assertEquals("1.5m", formatShellDurationMs(90_000.0))
        assertEquals("1h", formatShellDurationMs(3_599_950.0))
        assertEquals("1h", formatShellDurationMs(3_600_000.0))
        assertEquals("1.5h", formatShellDurationMs(5_400_000.0))
    }

    @Test fun `rounding matches toFixed on binary fractions either side of a decimal tie`() {
        assertEquals("1.1s", formatShellDurationMs(1150.0))
        assertEquals("1.3s", formatShellDurationMs(1250.0))
        assertEquals("1.1m", formatShellDurationMs(69_000.0))
        assertEquals("1.1h", formatShellDurationMs(4_140_000.0))
    }

    @Test fun `missing negative and nonfinite durations are omitted`() {
        assertEquals("", formatShellDurationMs(null))
        assertEquals("", formatShellDurationMs(-0.1))
        assertEquals("", formatShellDurationMs(Double.NaN))
        assertEquals("", formatShellDurationMs(Double.POSITIVE_INFINITY))
        assertEquals("", formatShellDurationMs(Double.NEGATIVE_INFINITY))
    }
}
