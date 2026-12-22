package com.coder.agents.terminal

// The web's alert row under the terminal (WorkspaceTerminalAlerts.tsx).
internal sealed interface TerminalAlert {
    data class Exited(val code: Int?) : TerminalAlert
    data object Disconnected : TerminalAlert
    data object StartError : TerminalAlert
    data object Starting : TerminalAlert
    data object Loaded : TerminalAlert

    val dismissible get() = this !is Exited && this != Disconnected
}

// A dropped connection first, then the agent's startup scripts
// (WorkspaceTerminalAlerts.tsx:53-67). Loaded shows only right after the
// scripts went from starting to ready.
internal fun terminalAlert(status: TerminalStatus, lifecycle: String?, loaded: Boolean): TerminalAlert? = when {
    status is TerminalStatus.Exited -> TerminalAlert.Exited(status.code)
    status == TerminalStatus.Disconnected -> TerminalAlert.Disconnected
    lifecycle == "start_error" -> TerminalAlert.StartError
    lifecycle == "starting" -> TerminalAlert.Starting
    lifecycle == "ready" && loaded -> TerminalAlert.Loaded
    else -> null
}
