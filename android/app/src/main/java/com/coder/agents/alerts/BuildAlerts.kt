package com.coder.agents.alerts

import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceBuild

internal val Workspace.alertId get() = "workspace/$id"

internal class BuildAlerts(private val owner: String) {
    private val seen = mutableMapOf<String, WorkspaceBuild>()

    fun changes(rows: List<Workspace>): List<Workspace> = rows.filter { row ->
        if (row.ownerId != owner) return@filter seen.remove(row.id) != null
        val current = row.build
        val previous = seen[row.id]
        // Windows poll on their own, so an older answer can come last. A failed build stays failed.
        val same = previous?.id == current.id
        if (previous != null && (current.number < previous.number || same && previous.status == BuildStatus.Failed)) return@filter false
        seen[row.id] = current
        previous != null && !(same && previous.status == current.status) &&
            (previous.status == BuildStatus.Failed || current.status == BuildStatus.Failed)
    }
}
