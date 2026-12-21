package com.coder.agents.ui

import com.coder.agents.R

internal data class BuildAttribution(
    val byCoder: Boolean,
    val reasonLabel: Int? = null,
)

private val reasonLabels = mapOf(
    "initiator" to R.string.ws_reason_api,
    "dashboard" to R.string.ws_reason_dashboard,
    "cli" to R.string.ws_reason_cli,
    "ssh_connection" to R.string.ws_reason_ssh_connection,
    "vscode_connection" to R.string.ws_reason_vscode_connection,
    "jetbrains_connection" to R.string.ws_reason_jetbrains_connection,
    "task_resume" to R.string.ws_reason_task_resume,
)

// task_auto_pause is a legacy system reason; task_manual_pause and task_resume
// are legacy user reasons and keep initiator attribution.
private val systemReasons = setOf("autostart", "autostop", "dormancy", "autodelete", "task_auto_pause")
private val userReasons = reasonLabels.keys + "task_manual_pause"

internal fun buildAttribution(reason: String, transition: String): BuildAttribution? = when {
    reason in systemReasons -> BuildAttribution(byCoder = true)
    reason in userReasons -> BuildAttribution(
        byCoder = false,
        reasonLabel = if (transition == "start") reasonLabels[reason] else null,
    )
    else -> null
}
