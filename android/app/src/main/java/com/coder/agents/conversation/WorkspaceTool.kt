package com.coder.agents.conversation

import com.coder.agents.wire.validResourceId
import com.coder.agents.workspaces.BuildRequests
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.validWorkspaceId
import org.json.JSONObject

internal fun String.isWorkspaceTool() = this == "create_workspace" || this == "start_workspace" || this == "stop_workspace"

internal data class CreatedWorkspace(val owner: String, val name: String)

internal fun createdWorkspace(tool: String, output: JSONObject?, running: Boolean): CreatedWorkspace? {
    if (running || tool != "create_workspace") return null
    return CreatedWorkspace(output.string("owner_name").takeIf(::validResourceId) ?: return null,
        output.string("workspace_name").takeIf(::validResourceId) ?: return null)
}

internal enum class Overflow { None, Truncated, Lookup, Unknown }

internal data class WorkspaceLogTarget(
    val buildId: String?,
    val overflow: Overflow = Overflow.None,
    val startup: Boolean = false,
    val agent: BoundAgent? = null,
)

internal fun ConversationView.logTarget(name: String, output: JSONObject?, running: Boolean): WorkspaceLogTarget? {
    if (name != "create_workspace" && output?.opt("no_build") == true) return null
    val callId = if (running) record?.buildId else output.string("build_id").takeIf(::validWorkspaceId)
    val effective = callId ?: if (running && workspace?.status?.changing == true) workspace?.build else null
    if (effective == null) return if (running) WorkspaceLogTarget(null) else null
    val latest = workspace?.takeIf { it.build == effective }
    val overflow = when {
        latest != null -> if (latest.logsOverflowed) Overflow.Truncated else Overflow.None
        running -> if (workspaceFailed) Overflow.Unknown else Overflow.None
        record?.workspaceId == null || workspace != null || workspaceFailed -> Overflow.Lookup
        else -> Overflow.None
    }
    val startup = name != "stop_workspace" && callId != null && latest?.status == BuildStatus.Running
    val agent = if (startup) latest?.agents?.get(record?.agent)?.takeIf { validWorkspaceId(it.id) } else null
    return WorkspaceLogTarget(effective, overflow, startup, agent)
}
