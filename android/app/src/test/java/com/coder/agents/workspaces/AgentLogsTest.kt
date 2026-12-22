package com.coder.agents.workspaces

import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import java.time.Instant
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AgentLogsTest {
    private val origin = "https://coder.example.com/".toHttpUrl()
    private val account = Account(origin, "client", origin.resolve("token")!!, origin.resolve("revoke")!!,
        "user", "tester", Tokens("first", "refresh"))
    private val session = Session(account, OAuth(OkHttpClient())) {}

    private val script = "src-script"
    private val dotfiles = "src-dotfiles"
    private val codeServer = "src-code-server"
    private val silent = "src-silent"
    private val sources = listOf(
        script to "Startup Script", codeServer to "code-server",
        dotfiles to "Install dotfiles", silent to "Personalize")

    // The captured agent with four sources; `failing` and `running` name them.
    private fun agent(failing: Set<String> = emptySet(), lifecycle: String = "ready",
        running: Set<String> = emptySet()) = WorkspaceAgent(
        id = "agent-1", name = "main", status = "connected", lifecycle = lifecycle,
        logSources = sources.map { AgentLogSource(it.first, it.second) },
        scripts = sources.map { (id, _) ->
            AgentScript(
                logSourceId = id,
                runOnStart = true,
                exitCode = when {
                    id in failing -> 1
                    id in running -> null
                    else -> 0
                },
                status = when {
                    id in failing -> "exit_failure"
                    id in running -> null
                    else -> "ok"
                })
        })

    private fun line(id: Long, source: String, output: String, second: Int = id.toInt()) = JSONObject()
        .put("id", id).put("created_at", "2026-01-01T12:00:%02dZ".format(second)).put("output", output)
        .put("level", "info").put("source_id", source).toString()

    private fun frame(vararg lines: String) = "[" + lines.joinToString(",") + "]"

    private fun model(vararg frames: String): AgentLogsModel {
        val model = AgentLogsModel("agent-1", session, BuildRequests(origin), OkHttpClient(), expired = {})
        runBlocking { frames.forEach { model.merge(it) } }
        return model
    }

    private fun entry(id: Long, source: String, output: String, second: Int = id.toInt()) = AgentLogEntry(
        id, source, "info", output.substringAfterLast('\r'),
        plainLog(output.substringAfterLast('\r')), Instant.parse("2026-01-01T12:00:%02dZ".format(second)))

    @Test fun `decode ignores a malformed frame and malformed rows`() {
        assertTrue(decodeAgentLogEntries("not json").isEmpty())
        assertTrue(decodeAgentLogEntries(frame("""{"output":"no id"}""")).isEmpty())
        assertTrue(decodeAgentLogEntries(frame("""{"id":"x","output":"bad"}""")).isEmpty())
        val entries = decodeAgentLogEntries(frame(line(1, script, "+ make gen"), """{"id":2}"""))
        assertEquals(listOf(1L), entries.map { it.id })
    }

    @Test fun `a line shows the output after its last carriage return without ANSI codes`() {
        val entries = decodeAgentLogEntries(frame(
            line(1, script, "Downloading 10%\rDownloading 100%"),
            line(2, script, "\u001B[1mdone\u001B[0m")))
        assertEquals("Downloading 100%", entries[0].output)
        assertEquals("Downloading 100%", entries[0].plain)
        assertEquals("done", entries[1].plain)
    }

    @Test fun `the badge counts running scripts while starting and warns on failures`() {
        assertEquals(AgentLogsBadge.None, agentLogsBadge(agent()))
        assertEquals(AgentLogsBadge.Running, agentLogsBadge(agent(lifecycle = "starting", running = setOf(script, codeServer))))
        assertEquals(AgentLogsBadge.None, agentLogsBadge(agent(lifecycle = "starting")))
        assertEquals(AgentLogsBadge.Warning, agentLogsBadge(agent(failing = setOf(dotfiles))))
        assertEquals(AgentLogsBadge.Warning, agentLogsBadge(agent(lifecycle = "start_timeout")))
    }

    @Test fun `tabs list the sources with output, failed first, then the startup script, then by name`() {
        val logs = model(frame(line(1, codeServer, "x"), line(2, script, "y"),
            line(3, dotfiles, "z"), line(4, silent, "")))
        assertEquals(listOf("All logs", "Startup Script", "code-server", "Install dotfiles"),
            agentLogTabs(agent(), logs.entries, "All logs").map { it.title })
        assertEquals("all", selectedAgentLogTab(agentLogTabs(agent(), logs.entries, "All logs"), null).id)

        val failing = agent(failing = setOf(dotfiles))
        val tabs = agentLogTabs(failing, logs.entries, "All logs")
        assertEquals(listOf("All logs", "Install dotfiles", "Startup Script", "code-server"), tabs.map { it.title })
        assertEquals(dotfiles, selectedAgentLogTab(tabs, null).id)
        assertEquals(codeServer, selectedAgentLogTab(tabs, codeServer).id)
        assertTrue(tabs.first { it.title == "Install dotfiles" }.failed)
        assertFalse(tabs.first { it.title == "Startup Script" }.failed)
        assertTrue(tabs.first { it.title == "Startup Script" }.startup)
    }

    @Test fun `search keeps the selected tab's lines whose plain text contains it, in any case`() {
        val logs = model(frame(
            line(1, script, "+ make gen"),
            line(2, codeServer, "\u001B[33mHTTP\u001B[0m server listening"),
            line(3, script, "go run ./scripts/dbgen"),
            line(4, codeServer, "Installing code-server")))
        val all = AgentLogTab.All.copy(title = "All logs")
        assertEquals(listOf(2L, 4L), agentLogMatches(logs.entries, all, "SERVER").map { it.id })
        assertTrue(agentLogMatches(logs.entries, all, "33m").isEmpty())
        val scriptTab = agentLogTabs(agent(), logs.entries, "All logs").first { it.id == script }
        assertEquals(listOf(1L, 3L), agentLogMatches(logs.entries, scriptTab, "GEN").map { it.id })
    }

    @Test fun `a run's first line in All logs carries its source marker`() {
        val lines = listOf(entry(1, script, "a"), entry(2, script, "b"), entry(3, codeServer, "c"))
        val sources = listOf(AgentLogSource(script, "Startup Script"), AgentLogSource(codeServer, "code-server"))
        assertEquals(listOf("Startup Script", null, "code-server"),
            agentLogMarkers(lines, all = true, sources = sources))
        assertTrue(agentLogMarkers(lines, all = false, sources = sources).all { it == null })
    }

    @Test fun `copy and share hand over the shown lines as drawn, named after the agent and tab`() {
        val logs = model(frame(
            line(1, script, "Downloading 10%\rDownloading 100%"),
            line(2, script, "\u001B[1mdone\u001B[0m")))
        assertEquals("Downloading 100%\ndone", agentLogsText(logs.entries))
        val tabs = agentLogTabs(agent(), logs.entries, "All logs")
        assertEquals("main-all-logs.txt", agentLogsFileName("main", tabs[0]))
        assertEquals("main-startup-script.txt", agentLogsFileName("main", tabs[1]))
        assertEquals("main-src-9.txt", agentLogsFileName("main", AgentLogTab("src-9", "\u2605\u2605")))
    }

    @Test fun `a source keeps the web's dot color`() {
        mapOf("Install dotfiles" to 9, "code-server" to 5, "Personalize" to 4,
            "a very long display name that overflows int32 hashing for sure ok" to 6)
            .forEach { (name, index) -> assertEquals(index, agentLogColorIndex(name)) }
    }

    @Test fun `merge orders by time without repeats`() = runBlocking {
        val logs = model(frame(line(2, script, "b"), line(1, script, "a")))
        assertEquals(listOf(1L, 2L), logs.entries.map { it.id })
        // A reconnect replays a line and adds one that ran earlier.
        assertTrue(logs.merge(frame(line(2, script, "b"), line(5, dotfiles, "c", second = 0))))
        assertEquals(listOf(5L, 1L, 2L), logs.entries.map { it.id })
        assertFalse(logs.merge(frame(line(2, script, "b"))))
    }

    @Test fun `merge drops the oldest lines past the bound`() = runBlocking {
        val logs = model()
        val flood = (1..maxAgentLogEntries + 1).map { id ->
            JSONObject().put("id", id).put("output", "line").put("source_id", script)
                .put("created_at", "2026-01-01T12:00:00Z").toString()
        }
        assertTrue(logs.merge("[" + flood.joinToString(",") + "]"))
        assertEquals(maxAgentLogEntries, logs.entries.size)
        assertEquals(2L, logs.entries.first().id)
        assertEquals(maxAgentLogEntries + 1L, logs.entries.last().id)
    }

    @Test fun `the watch reads from the start and a reconnect resumes after the last line`() = runBlocking {
        val requests = mutableListOf<Request>()
        val sockets = object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                requests.add(request)
                val socket = TestSocket(request)
                listener.onOpen(socket, response(request))
                val after = request.url.queryParameter("after")?.toLongOrNull() ?: 0
                val lines = listOf(
                    line(1, script, "a"), line(2, script, "b"), line(3, dotfiles, "c", second = 0))
                    .map { JSONObject(it) }.filter { it.getLong("id") > after }
                listener.onMessage(socket, JSONArray(lines).toString())
                listener.onClosing(socket, 1000, "")
                return socket
            }
        }
        val logs = AgentLogsModel("agent-1", session, BuildRequests(origin), sockets, expired = {})
        withTimeout(3000) { logs.watch() }
        assertTrue(logs.failed)
        assertFalse(logs.loading)
        assertEquals(listOf(3L, 1L, 2L), logs.entries.map { it.id })
        assertEquals("/api/v2/workspaceagents/agent-1/logs", requests[0].url.encodedPath)
        assertEquals("true", requests[0].url.queryParameter("follow"))
        assertEquals("0", requests[0].url.queryParameter("after"))
        // The resume replays nothing: no duplicate or missing line.
        withTimeout(3000) { logs.watch() }
        assertEquals(listOf(3L, 1L, 2L), logs.entries.map { it.id })
        assertEquals("3", requests[1].url.queryParameter("after"))
    }

    private fun response(request: Request) = Response.Builder().request(request)
        .protocol(Protocol.HTTP_1_1).code(101).message("").build()

    private class TestSocket(private val request: Request) : WebSocket {
        override fun request() = request
        override fun cancel() {}
        override fun queueSize() = 0L
        override fun send(text: String) = error("read only")
        override fun send(bytes: okio.ByteString) = error("read only")
        override fun close(code: Int, reason: String?) = true
    }
}
