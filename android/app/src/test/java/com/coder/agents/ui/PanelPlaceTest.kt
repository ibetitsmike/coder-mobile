package com.coder.agents.ui

import androidx.compose.runtime.saveable.SaverScope
import com.coder.agents.conversation.OverviewSection
import com.coder.agents.conversation.PanelTab
import com.coder.agents.chats.DiffRef
import com.coder.agents.git.GitPanel
import com.coder.agents.git.GitView
import org.junit.Assert.*
import org.junit.Test

class PanelPlaceTest {
    private val view = GitView.Remote(DiffRef("origin", "branch"))

    private fun PanelPlace.steps(start: GitPanel): List<GitPanel?> {
        var panel: GitPanel? = start
        return generateSequence {
            panel?.let { current -> if (!back(current) { panel = it }) panel = null }
            panel
        }.take(10).toList()
    }

    @Test fun `Back leaves the file, then full size, then the panel`() {
        val place = PanelPlace().apply { full = true }
        assertEquals(listOf(GitPanel(view), GitPanel(view)), place.steps(GitPanel(view, "file")))
        assertFalse(place.full)
    }

    @Test fun `Back leaves a page of the overview before the panel`() {
        val place = PanelPlace().apply { page = OverviewSection.Branches }
        val panel = GitPanel(tab = PanelTab.Summary)
        assertTrue(place.back(panel) {})
        assertNull(place.page)
        assertFalse(place.back(panel) {})
    }

    @Test fun `a file below another tab stays for the way back to Git`() {
        val place = PanelPlace()
        var moved = false
        assertFalse(place.back(GitPanel(view, "file", tab = PanelTab.Terminal)) { moved = true })
        assertFalse(moved)
    }

    @Test fun `only Git and the terminal keep the full size`() {
        for (tab in PanelTab.entries) {
            val place = PanelPlace().apply { full = true; page = OverviewSection.Branches }
            place.select(tab)
            assertEquals(tab == PanelTab.Git || tab == PanelTab.Terminal, place.full)
            assertNull(place.page)
        }
    }

    @Test fun `full size ends with the tab it shows and stays for the same tab`() {
        for (tab in PanelTab.entries + null) {
            val place = PanelPlace().apply { full = true }
            place.shows(tab)
            assertEquals(tab != null && tab != PanelTab.Summary, place.full)
        }
    }

    @Test fun `Back leaves the full size of a preview before the panel`() {
        val place = PanelPlace().apply { full = true }
        val panel = GitPanel(tab = PanelTab.Preview)
        assertTrue(place.back(panel) {})
        assertFalse(place.full)
        assertFalse(place.back(panel) {})
    }

    @Test fun `a commit keeps a panel open beside its field and closes a sheet over it`() {
        var closed = 0
        val place = PanelPlace().apply { full = true }
        place.showField(pane = true) { closed++ }
        assertFalse(place.full)
        assertEquals(0, closed)
        place.showField(pane = false) { closed++ }
        assertEquals(1, closed)
    }

    @Test fun `the place survives a rotation`() {
        val place = PanelPlace().apply { full = true; page = OverviewSection.Attachments }
        val saved = with(PanelPlace.saver) { SaverScope { true }.save(place) }
        val restored = PanelPlace.saver.restore(saved!!)!!
        assertTrue(restored.full)
        assertEquals(OverviewSection.Attachments, restored.page)
    }
}
