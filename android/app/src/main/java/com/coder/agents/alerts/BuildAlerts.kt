package com.coder.agents.alerts

import com.coder.agents.workspaces.Workspace

internal val Workspace.alertId get() = "workspace/$id"

internal class BuildAlerts(private val owner: String) {
    private val seen = mutableMapOf<String, Pair<String, String>>()

    fun changes(rows: List<Workspace>): List<Workspace> = rows.filter { row ->
        if (row.ownerId != owner) return@filter seen.remove(row.id) != null
        val current = row.build.id to row.build.status
        val previous = seen.put(row.id, current)
        previous != null && previous != current && (previous.second == "failed" || row.build.status == "failed")
    }
}
