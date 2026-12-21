package com.coder.agents.ui

import com.coder.agents.R
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class BuildAttributionTest {
    @Test fun `system reasons attribute to coder without a label`() {
        assertEquals(BuildAttribution(byCoder = true), buildAttribution("autostart", "start"))
        assertEquals(BuildAttribution(byCoder = true), buildAttribution("autostop", "stop"))
        assertEquals(BuildAttribution(byCoder = true), buildAttribution("dormancy", "start"))
        assertEquals(BuildAttribution(byCoder = true), buildAttribution("autodelete", "stop"))
        assertEquals(BuildAttribution(byCoder = true), buildAttribution("task_auto_pause", "start"))
        assertEquals(BuildAttribution(byCoder = true), buildAttribution("task_auto_pause", "stop"))
    }

    @Test fun `user starts use the corresponding reason label`() {
        assertEquals(BuildAttribution(false, R.string.ws_reason_api), buildAttribution("initiator", "start"))
        assertEquals(BuildAttribution(false, R.string.ws_reason_dashboard), buildAttribution("dashboard", "start"))
        assertEquals(BuildAttribution(false, R.string.ws_reason_cli), buildAttribution("cli", "start"))
        assertEquals(BuildAttribution(false, R.string.ws_reason_ssh_connection), buildAttribution("ssh_connection", "start"))
        assertEquals(BuildAttribution(false, R.string.ws_reason_vscode_connection), buildAttribution("vscode_connection", "start"))
        assertEquals(BuildAttribution(false, R.string.ws_reason_jetbrains_connection), buildAttribution("jetbrains_connection", "start"))
    }

    @Test fun `labels drop for non start transitions`() {
        assertEquals(BuildAttribution(byCoder = false), buildAttribution("initiator", "stop"))
        assertEquals(BuildAttribution(byCoder = false), buildAttribution("dashboard", "delete"))
    }

    @Test fun `legacy task_resume labels starts and task_manual_pause never labels`() {
        assertEquals(BuildAttribution(false, R.string.ws_reason_task_resume), buildAttribution("task_resume", "start"))
        assertEquals(BuildAttribution(byCoder = false), buildAttribution("task_resume", "stop"))
        assertEquals(BuildAttribution(byCoder = false), buildAttribution("task_manual_pause", "start"))
        assertEquals(BuildAttribution(byCoder = false), buildAttribution("task_manual_pause", "stop"))
    }

    @Test fun `unknown reasons resolve to nothing without exceptions`() {
        assertNull(buildAttribution("kick", "start"))
        assertNull(buildAttribution("", "stop"))
    }
}
