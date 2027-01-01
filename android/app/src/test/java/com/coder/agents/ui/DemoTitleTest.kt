package com.coder.agents.ui

import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DemoTitleTest {
    // The room beside search, filter and the account at 360 dp.
    private val narrow = 181.dp
    private val badge = 65.dp
    private val workspaces = 142.dp

    private fun DemoTitleLayout.width(badge: Dp, title: Dp) = if (beside) badge + 8.dp + title * scale else title * scale

    @Test fun `a title with enough room keeps its size beside the badge`() {
        assertEquals(DemoTitleLayout(true, 1f), demoTitleLayout(233.dp, badge, workspaces))
    }

    @Test fun `the longest title of a narrow phone gets smaller beside the badge`() {
        val layout = demoTitleLayout(narrow, badge, workspaces)
        assertTrue(layout.beside)
        assertTrue(layout.scale in 0.7f..0.99f)
        assertTrue(layout.width(badge, workspaces) <= narrow + 0.01.dp)
    }

    @Test fun `large text puts the title below the badge`() {
        val layout = demoTitleLayout(narrow, 98.dp, 240.dp)
        assertFalse(layout.beside)
        assertTrue(layout.width(98.dp, 240.dp) <= narrow + 0.01.dp)
    }

    @Test fun `a title below the badge never gets larger than its size`() {
        assertEquals(DemoTitleLayout(false, 1f), demoTitleLayout(120.dp, badge, 110.dp))
    }
}
