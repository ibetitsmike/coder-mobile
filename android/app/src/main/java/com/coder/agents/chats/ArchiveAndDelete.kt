package com.coder.agents.chats

import com.coder.agents.auth.HttpFailure
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceBuilds
import java.time.Instant
import kotlinx.coroutines.CancellationException

// PrebuildsSystemUserID (typesGenerated.ts).
private const val prebuildsUser = "c42fdf75-3097-471c-8c33-fb52454d81c0"

/** A null workspace is already gone, which leaves the chat to archive. */
internal data class ArchivePlan(val workspace: Workspace?, val confirm: Boolean)

/** The chat is archived, but its workspace is not deleted. */
internal class WorkspaceDeleteFailure(override val cause: Exception) : Exception(cause)

private val HttpFailure.gone get() = status == 404 || status == 410

// resolveArchiveAndDeleteAction (agentWorkspaceUtils.ts). Only a workspace that
// came with the chat goes without a question.
internal suspend fun WorkspaceBuilds.archivePlan(workspaceId: String, chatCreated: Instant?): ArchivePlan {
    try {
        val row = workspace(workspaceId)
        if (chatCreated == null) return ArchivePlan(row, confirm = true)
        val builds = history(workspaceId, offset = null).map { it.build }
        // A claimed prebuild is older than its owner's use of it.
        val acquired = if (builds.firstOrNull { it.number == 1L }?.initiator != prebuildsUser) row.created
            else builds.firstOrNull { it.number == 2L }?.created
        return ArchivePlan(row, confirm = acquired == null || acquired.toEpochMilli() < chatCreated.toEpochMilli())
    } catch (e: HttpFailure) {
        if (e.gone) return ArchivePlan(null, confirm = false)
        throw e
    }
}

// True when no provisioner can run the delete.
internal suspend fun WorkspaceBuilds.deleteArchived(row: Workspace): Boolean {
    try {
        return delete(row, orphan = false).provisioners == 0
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        if ((e as? HttpFailure)?.gone != true) throw WorkspaceDeleteFailure(e)
        return false
    }
}
