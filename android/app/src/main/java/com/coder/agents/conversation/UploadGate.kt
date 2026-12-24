package com.coder.agents.conversation

import com.coder.agents.workspaces.BuildStatus

/** Whether files can go into a workspace now, and if not, what they wait for. */
internal enum class UploadGate { Connected, Starting, Stopped, Closed }

private val lostAgents = setOf("disconnected", "timeout")

/** `starting`: this app has asked for a start that the workspace does not show yet. */
internal fun BoundWorkspace.uploadGate(agent: String?, starting: Boolean): UploadGate = when {
    uploads(agent) -> UploadGate.Connected
    starting || transition == "start" && (status == BuildStatus.Pending || status == BuildStatus.Starting) -> UploadGate.Starting
    status == BuildStatus.Running -> {
        val states = agents[agent]?.let { listOf(it.status) } ?: agents.values.map { it.status }
        if (states.isNotEmpty() && states.all { it in lostAgents }) UploadGate.Closed else UploadGate.Starting
    }
    startAction() != null -> UploadGate.Stopped
    else -> UploadGate.Closed
}

private val DraftFile.waits get() = source != null && result == null && info?.media?.routesToWorkspace == true &&
    (deferred || issue == UploadIssue.NoWorkspace)

/** Whether a file waits for the workspace, so that the composer explains it. */
internal fun ComposerDraft.waitsFor(gate: UploadGate) = gate != UploadGate.Connected && files.any { it.waits }

/** Moves the waiting files on after the workspace changed. `open` is what a file does once it can go. */
internal fun ComposerDraft.passed(gate: UploadGate, open: (DraftFile) -> DraftFile): ComposerDraft {
    if (files.none { it.waits }) return this
    return copy(files = files.map { file ->
        when {
            !file.waits -> file
            gate == UploadGate.Connected -> open(file)
            // A file that waits for a start keeps the message back. One that needs a decision does not.
            gate == UploadGate.Starting -> file.copy(deferred = true, issue = null)
            else -> file.copy(deferred = false, issue = UploadIssue.NoWorkspace)
        }
    })
}
