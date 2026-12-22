package com.coder.agents.conversation

// The tabs of the chat panel (site/src/pages/AgentChatPageView.tsx rightPanelTabs).
internal enum class PanelTab { Summary, Git, Terminal }

// agents.last-active-tab.{id} holds the tab id, a terminal tab its terminal-<uuid> id
// (site/src/utils/sidebarTabStorage.ts).
internal fun savedTab(value: String?): PanelTab = when {
    value == "git" -> PanelTab.Git
    value == "terminal" || value?.startsWith("terminal-") == true -> PanelTab.Terminal
    else -> PanelTab.Summary
}
