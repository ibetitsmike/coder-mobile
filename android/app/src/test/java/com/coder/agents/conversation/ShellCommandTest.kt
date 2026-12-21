package com.coder.agents.conversation

import java.time.Instant
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ShellCommandTest {
    private val execute = JSONObject("""{"type":"tool-call","tool_call_id":"e","tool_name":"execute",
        "args":{"command":"git log -3"},"parsed_commands":[["git","log"]],"created_at":"2026-06-01T00:00:01Z"}""")

    @Test fun `call metadata survives both replay and live argument fragments`() {
        val next = JSONObject("""{"type":"tool-call","tool_call_id":"e","args_delta":" "}""")
        val durable = JSONArray().put(execute).content()
        val live = MessageContent().append(execute, true).append(next, true)
        for (body in listOf(durable, live)) {
            val call = body.blocks.single() as MessageBlock.Tool
            assertEquals("git log", call.commandSummary)
            assertEquals(Instant.parse("2026-06-01T00:00:01Z"), call.startedAt)
        }
        val update = next.put("parsed_commands", JSONArray()).put("created_at", "not a date")
        val changed = live.append(update, true).blocks.single() as MessageBlock.Tool
        assertEquals("", changed.commandSummary)
        assertNull(changed.startedAt)
    }

    @Test fun `background evidence suppresses duration but not foreground timeouts`() {
        fun shell(command: String, requested: Boolean = false, pid: Boolean = false, backgrounded: Boolean? = null) = shellCommand(
            JSONObject().put("command", command).put("run_in_background", requested),
            JSONObject().put("wall_duration_ms", "1150").put("duration_ms", 2000)
                .put("background_process_id", if (pid) "child" else null).put("backgrounded", backgrounded))
        for (background in listOf(shell("a & ", pid = true), shell("a", requested = true, pid = true), shell("a", backgrounded = true))) {
            assertTrue(background.backgrounded)
            assertEquals("", background.duration)
        }
        for (foreground in listOf(shell("a &"), shell("a", requested = true), shell("a", pid = true),
            shell("a &&", pid = true), shell("a |&", pid = true), shell("a &", requested = true, pid = true, backgrounded = false))) {
            assertFalse(foreground.backgrounded)
            assertEquals("1.1s", foreground.duration)
        }
        assertEquals("1m", shellCommand(null, JSONObject("""{"wall_duration_ms":"bad","duration_ms":"60000"}""")).duration)
    }

    @Test fun `transcript keeps the full command and separates output from fallback errors`() {
        val args = JSONObject().put("command", "  git log -3  ")
        val result = JSONObject().put("output", "  progress\n").put("error", " ").put("message", " failed ").put("exit_code", "7")
        val shell = shellCommand(args, result)
        assertEquals("  git log -3  ", shell.command)
        assertEquals("progress", shell.output)
        assertEquals("failed", shell.error)
        assertEquals(7, shell.exitCode)
        assertEquals("specific", shellCommand(args, result.put("error", "specific")).error)
    }

    @Test fun `later successful signals match by process ID and canceled commands count as killed`() {
        fun signal(id: String, signal: String, success: Boolean, process: String = "pid") = listOf(
            ChatMessage(1, "assistant", JSONArray("""[{"type":"tool-call","tool_call_id":"$id","tool_name":"process_signal",
                "args":{"process_id":"$process","signal":"$signal"}}]""").content()),
            ChatMessage(2, "tool", JSONArray("""[{"type":"tool-result","tool_call_id":"$id","result":{"success":$success}}]""").content()),
        )
        val history = signal("first", "terminate", true) + signal("second", "kill", false) + signal("other", "kill", true, "other")
        val signs = Transcript(history).signals
        val result = JSONObject("""{"running":true,"process_id":"pid","command":"  server  "}""")
        val args = JSONObject("""{"process_id":"other"}""")
        val poll = shellCommand(args, result, signs, poll = true)
        assertEquals("server", poll.command)
        assertEquals("terminate", poll.signal)
        assertTrue(poll.processRunning)
        val latest = Transcript(history + signal("third", "kill", true)).signals
        assertFalse(shellCommand(args, result, latest, poll = true).processRunning)
        assertEquals("kill", shellCommand(args, null, signs, poll = true).signal)
        assertEquals("kill", shellCommand(null, result.put("canceled", true), signs).signal)
        assertEquals("terminate", shellCommand(null, result, signs, poll = true).signal)
        assertEquals("kill", shellCommand(null, result.put("background_process_id", "other"), signs, poll = true).signal)
    }
}
