package com.coder.agents.conversation

internal enum class PanelTab { Summary, Git, Terminal }

// agents.last-active-tab.{chatId}. A terminal tab saves its own id.
internal fun savedTab(value: String?): PanelTab = when {
    value == "git" -> PanelTab.Git
    value == PanelTerminalTab.builtInId || value?.startsWith("terminal-") == true -> PanelTab.Terminal
    else -> PanelTab.Summary
}
