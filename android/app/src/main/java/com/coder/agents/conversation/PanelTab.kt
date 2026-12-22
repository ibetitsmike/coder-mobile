package com.coder.agents.conversation

internal enum class PanelTab { Summary, Git, Terminal, Preview }

// agents.last-active-tab.{chatId}. A terminal or preview tab saves its own id.
internal fun savedTab(value: String?): PanelTab = when {
    value == "git" -> PanelTab.Git
    value == PanelTerminalTab.builtInId || value?.startsWith("terminal-") == true -> PanelTab.Terminal
    value == "preview" || value?.startsWith("preview-") == true -> PanelTab.Preview
    else -> PanelTab.Summary
}
