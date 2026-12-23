package com.coder.agents.ui

import androidx.compose.runtime.saveable.SaverScope
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WorkspaceSelectionTest {
    @Test fun `another page or action sheet closes what the last workspace had open`() {
        val changes = listOf<(WorkspaceSelection) -> Unit>({ it.page = "b" }, { it.page = null }, { it.actions = "b" })
        for (change in changes) {
            val selection = WorkspaceSelection(page = "a", deleting = true, logs = "agent", ports = "agent", filtering = true)
            change(selection)
            assertFalse(selection.deleting)
            assertNull(selection.logs)
            assertNull(selection.ports)
            assertTrue(selection.filtering)
        }
    }

    @Test fun `opening the page that shows keeps its logs`() {
        val selection = WorkspaceSelection(page = "a", logs = "agent")
        selection.page = "a"
        assertEquals("agent", selection.logs)
    }

    @Test fun `selection restores every field across rotation`() {
        val scope = SaverScope { true }
        fun fields(it: WorkspaceSelection) = listOf(it.actions, it.page, it.deleting, it.logs, it.ports, it.filtering)
        for (selection in listOf(WorkspaceSelection(), WorkspaceSelection("a", "b", true, "logs", "ports", true))) {
            val saved = with(WorkspaceSelection.saver) { scope.save(selection) }
            assertEquals(fields(selection), fields(WorkspaceSelection.saver.restore(saved!!)!!))
        }
    }
}
