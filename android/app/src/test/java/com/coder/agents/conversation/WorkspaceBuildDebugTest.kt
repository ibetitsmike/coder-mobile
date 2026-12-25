package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

internal fun failedBuild(job: JSONObject.() -> Unit = {}) = JSONObject().put("workspace_owner_name", "dfraley")
    .put("workspace_name", "my-workspace").put("template_version_name", "v1.2.3").put("build_number", 7)
    .put("transition", "start").put("reason", "initiator").put("status", "failed")
    .put("job", JSONObject().put("status", "failed").put("error", "terraform plan: exit status 1")
        .put("error_code", "REQUIRED_TEMPLATE_VARIABLES").put("logs_overflowed", false).apply(job))

internal fun buildLog(id: Int, stage: String, output: String, level: String = "info", second: Int = 0) = JSONObject().put("id", id)
    .put("created_at", "2024-01-01T00:00:0$second.000Z").put("log_level", level).put("stage", stage).put("output", output)

/** The cases of workspaceBuildDebug.test.ts. */
class WorkspaceBuildDebugTest {
    private val logs = JSONArray(listOf(buildLog(1, "Setting up", ""),
        buildLog(2, "Planning infrastructure", "Initializing the backend...", "debug", second = 1),
        buildLog(3, "Planning infrastructure", "Error: Invalid value for variable", "error", second = 2)))

    private fun String.bytes() = toByteArray().size

    @Test fun `the prompt names the workspace and the failed transition`() {
        assertEquals("Workspace dfraley/my-workspace failed to stop. Review the attached log information, determine why the " +
            "workspace failed to stop, and what resolving action the user can take. Respond with a 2-3 sentence summary of what " +
            "the problem is and the action the user can take. Be concise, and keep it at a 15-year-old level. " +
            "Do not start a new workspace.", buildDebugPrompt(failedBuild().put("transition", "stop")))
    }

    @Test fun `the draft waits with the logs in a text file`() {
        val draft = buildDebugDraft(failedBuild(), logs)
        val file = draft.files.single()
        assertEquals("workspace-build-logs-dfraley-my-workspace-7.txt", file.info?.name)
        assertEquals("text/plain", file.info?.media)
        assertTrue(file.staged)
        assertEquals(buildDebugLogs(failedBuild(), logs), file.source!!.open().reader().readText())
    }

    @Test fun `the text has the summary, the job error and the logs by stage`() {
        assertEquals("""
            Workspace: dfraley/my-workspace
            Template version: v1.2.3
            Build: #7 (start, reason: initiator)
            Build status: failed
            Job error code: REQUIRED_TEMPLATE_VARIABLES
            Job error: terraform plan: exit status 1

            Build logs:

            === Setting up (2024-01-01T00:00:00.000Z) ===
            [info] 

            === Planning infrastructure (2024-01-01T00:00:01.000Z) ===
            [debug] Initializing the backend...
            [error] Error: Invalid value for variable

        """.trimIndent(), buildDebugLogs(failedBuild(), logs))
    }

    @Test fun `missing facts are left out and an overflowed log says so`() {
        val build = failedBuild { put("error", JSONObject.NULL); remove("error_code"); put("logs_overflowed", true) }
        assertEquals("""
            Workspace: dfraley/my-workspace
            Template version: v1.2.3
            Build: #7 (start, reason: initiator)
            Build status: failed
            Note: the build hit the provisioner log limit, so the end of the log is missing.

            Build logs:
            (no build logs were recorded)

        """.trimIndent(), buildDebugLogs(build, JSONArray()))
    }

    @Test fun `the newest logs fit the limit`() {
        // Three-byte characters, so the cut can land inside one.
        val wide = "│".repeat(32)
        val text = buildDebugLogs(failedBuild(), JSONArray(List(3000) { buildLog(it, "Starting workspace", "$it $wide") }))
        assertTrue(text.bytes() <= debugLogsBytes)
        assertTrue("Job error: terraform plan: exit status 1" in text)
        assertTrue("[earlier output omitted to fit the attachment size limit]" in text)
        assertFalse('\uFFFD' in text)
        assertFalse("[info] 0 │" in text)
        assertTrue("[info] 2999 $wide" in text)
    }

    @Test fun `a long job error is cut in the header`() {
        val build = failedBuild { put("error", "a" + "│".repeat(debugLogsBytes)) }
        val text = buildDebugLogs(build, logs)
        assertTrue(text.bytes() <= debugLogsBytes)
        // 8,191 bytes after the "a" end one byte into the 2,731st character.
        assertTrue("Job error: a${"│".repeat(2730)} (error truncated)\n" in text)
        assertTrue("[error] Error: Invalid value for variable" in text)
    }

    @Test fun `a cut inside a character drops all of it`() {
        assertEquals("a", "a│b".utf8Head(2))
        assertEquals("a│", "a│b".utf8Head(4))
        assertEquals("b", "a│b".utf8Tail(2))
        assertEquals("│b", "a│b".utf8Tail(4))
        assertEquals("", "🙂".utf8Tail(3))
    }

    @Test fun `only a failed job has something to debug`() {
        assertNull(buildNotFailed(failedBuild()))
        assertEquals(BuildDebug.NotFailed(7, "dfraley/my-workspace", "canceled"), buildNotFailed(failedBuild { put("status", "canceled") }))
    }
}
