package com.coder.agents.conversation

import org.junit.Assert.assertEquals
import org.junit.Test

class PanelTabTest {
    @Test fun `saved tab values map to tabs with terminal ids and unknown values falling back`() {
        assertEquals(PanelTab.Summary, savedTab(null))
        assertEquals(PanelTab.Summary, savedTab(""))
        assertEquals(PanelTab.Summary, savedTab("summary"))
        assertEquals(PanelTab.Git, savedTab("git"))
        assertEquals(PanelTab.Terminal, savedTab("terminal"))
        assertEquals(PanelTab.Terminal, savedTab("terminal-1f3e2a90-1e60-4d3f-9a2b-7c4a1f2b3c4d"))
        assertEquals(PanelTab.Preview, savedTab("preview"))
        assertEquals(PanelTab.Preview, savedTab("preview-1f3e2a90-1e60-4d3f-9a2b-7c4a1f2b3c4d"))
        assertEquals(PanelTab.Summary, savedTab("workspace_app"))
    }
}
