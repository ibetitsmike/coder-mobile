package com.coder.agents.conversation

import com.coder.agents.chats.ChatStatus
import com.coder.agents.workspaces.BuildRequests
import com.coder.agents.workspaces.BuildStatus
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class WorkspaceToolTest {
    private val record = ChatRecord("Chat", ChatStatus.Running, false, "w", null, agent = "bound", buildId = "current")
    private val workspace = BoundWorkspace.decode(JSONObject("""{"name":"dev","latest_build":{
        "id":"current","status":"running","job":{"logs_overflowed":true},"resources":[
        {"agents":[{"id":"root","status":"connected"}]},
        {"agents":[{"id":"bound","name":"worker","status":"connecting","logs_overflowed":true}]}]}}"""))
    private val view = ConversationView(record = record, workspace = workspace)
    private val output = JSONObject("""{"workspace_name":"dev","owner_name":"team","build_id":"old"}""")

    @Test fun `only completed create links use the result owner and workspace`() {
        val requests = BuildRequests("https://coder.example.com".toHttpUrl())
        assertNull(createdWorkspace("create_workspace", output, true))
        assertNull(createdWorkspace("start_workspace", output, false))
        assertEquals(CreatedWorkspace("team", "dev"), createdWorkspace("create_workspace", output, false))
        assertEquals("https://coder.example.com/api/v2/users/team/workspace/dev", requests.workspace("team", "dev").toString())
        for (bad in listOf("", "..", "../escape", "a?b", JSONObject.NULL, 21)) {
            assertNull(createdWorkspace("create_workspace", output.put("owner_name", bad), false))
        }
    }

    @Test fun `startup follows only the exact bound agent of the running latest build and never a stop`() {
        val expected = WorkspaceLogTarget("current", Overflow.Truncated, true, BoundAgent("bound", "worker", false, true, "connecting"))
        for (name in listOf("create_workspace", "start_workspace")) {
            assertEquals(expected, view.logTarget(name, null, true))
            assertEquals(expected, view.logTarget(name, output.put("build_id", "current"), false))
            assertEquals(expected.copy(agent = null), view.copy(record = record.copy(agent = "missing")).logTarget(name, null, true))
        }
        assertEquals(WorkspaceLogTarget("current", Overflow.Truncated), view.logTarget("stop_workspace", output, false))
        assertNull(view.logTarget("stop_workspace", output.put("no_build", true), false))
        assertNull(view.logTarget("start_workspace", output, true))
        assertEquals(expected, view.logTarget("create_workspace", output, true))
    }

    @Test fun `active build fallback never overrides the chat or a completed call`() {
        val starting = view.copy(workspace = workspace.copy(status = BuildStatus.Starting))
        val unbound = starting.copy(record = record.copy(buildId = null))
        assertEquals(WorkspaceLogTarget("current", Overflow.Truncated), unbound.logTarget("start_workspace", output, true))
        assertEquals(WorkspaceLogTarget(null), unbound.copy(workspace = workspace).logTarget("start_workspace", output, true))
        assertEquals(WorkspaceLogTarget("bound"), starting.copy(record = record.copy(buildId = "bound")).logTarget("start_workspace", output, true))
        assertEquals(WorkspaceLogTarget("old", Overflow.Lookup), starting.logTarget("start_workspace", output, false))
        assertNull(starting.logTarget("start_workspace", output.put("build_id", ".."), false))
    }

    @Test fun `wait for the workspace before requesting historical metadata and never request it while streaming`() {
        val loading = view.copy(workspace = null)
        val failed = loading.copy(workspaceFailed = true)
        assertEquals(WorkspaceLogTarget("old"), loading.logTarget("start_workspace", output, false))
        assertEquals(WorkspaceLogTarget("old", Overflow.Lookup), failed.logTarget("start_workspace", output, false))
        assertEquals(WorkspaceLogTarget("current", Overflow.Unknown), failed.logTarget("start_workspace", output, true))
        assertEquals(WorkspaceLogTarget("old", Overflow.Lookup), ConversationView().logTarget("stop_workspace", output, false))
    }

    @Test fun `only final live mutations invalidate once per call id even with a repeated result`() {
        val result = JSONObject("""{"type":"tool-result","tool_name":"create_workspace","tool_call_id":"id","result_delta":"{"}""")
        val live = MessageContent().append(result, true)
        assertTrue(live.workspaceChanges.isEmpty())
        result.put("result", output)
        assertTrue(live.append(result, false).workspaceChanges.isEmpty())
        val first = live.append(result, true)
        assertEquals(mapOf("id" to "create_workspace"), first.workspaceChanges)
        assertSame(first.workspaceChanges, first.append(result, true).workspaceChanges)
        result.put("tool_call_id", "second").put("tool_name", "stop_workspace")
        assertEquals("stop_workspace", first.append(result, true).workspaceChanges["second"])
        result.put("tool_name", "read_file")
        assertSame(first.workspaceChanges, first.append(result, true).workspaceChanges)
    }
}
