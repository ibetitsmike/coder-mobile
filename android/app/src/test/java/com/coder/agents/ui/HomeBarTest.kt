package com.coder.agents.ui

import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class HomeBarTest {
    private fun layout(width: Int, tabs: Int = 4, label: Dp = 20.dp,
        start: Dp = 24.dp, leastStart: Dp = 8.dp) =
        homeBarLayout(width.dp, tabs, label, start, leastStart)

    @Test fun `wide bars start at the requested inset and divide the room evenly`() {
        val four = layout(400)
        val three = layout(400, tabs = 3)
        assertEquals(24.dp, four.start)
        assertEquals(92.dp, four.tab)
        assertEquals((400.dp - 8.dp - 24.dp) / 3, three.tab)
        assertEquals(1f, four.scale)
        assertEquals(1f, three.scale)
    }

    @Test fun `a narrow bar gives the start inset way before scaling labels`() {
        val result = layout(120)
        assertEquals(16.dp, result.start)
        assertEquals(24.dp, result.tab)
        assertEquals(1f, result.scale)
    }

    @Test fun `a very narrow bar scales every label to fit its tab`() {
        val result = layout(72)
        assertEquals(8.dp, result.start)
        assertEquals(14.dp, result.tab)
        assertTrue(result.scale < 1f)
        assertTrue(20.dp * result.scale + 4.dp <= result.tab)
    }

    @Test fun `a wider label produces a smaller scale without exceeding full size`() {
        val normal = layout(120)
        val grown = layout(120, label = 40.dp)
        assertTrue(grown.scale < normal.scale)
        assertTrue(grown.scale <= 1f)
    }

    @Test fun `tab looks grow from Chats to Workspaces and stay between zero and one`() {
        val looks = HomeTab.entries.map { it.look }
        assertEquals(listOf(0.4f, 0.6f, 0.8f, 1f), looks)
        assertTrue(looks.zipWithNext().all { (previous, next) -> previous < next })
        assertTrue(looks.all { it in 0f..1f })
    }
}
