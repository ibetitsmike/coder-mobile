package com.coder.agents.ui

import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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

    @Test fun `tab looks follow their even places`() {
        assertEquals(0.4f, lookAt(0, 4), 0.0001f)
        assertEquals(0.6f, lookAt(1, 4), 0.0001f)
        assertEquals(0.8f, lookAt(2, 4), 0.0001f)
        assertEquals(1f, lookAt(3, 4), 0.0001f)
        assertEquals(0.4f, lookAt(0, 3), 0.0001f)
        assertEquals(0.7f, lookAt(1, 3), 0.0001f)
        assertEquals(1f, lookAt(2, 3), 0.0001f)
    }

    @Test fun `the figure inset gives way before the labels shrink`() {
        val wide = layout(380, label = 62.dp, start = 96.dp, leastStart = 76.dp)
        assertEquals(96.dp, wide.start)
        assertEquals(1f, wide.scale)

        val narrow = layout(328, label = 62.dp, start = 96.dp, leastStart = 76.dp)
        assertTrue(narrow.start < wide.start)
        assertTrue(narrow.start >= 76.dp)
    }

    @Test fun `all four names fit at 360 dp`() {
        // The bar has a margin of 16 dp on each side. Automations measures 6.09 em in Geist SemiBold.
        val automations = 11.dp * 6.09f
        for (font in listOf(1f, 2f)) {
            val result = layout(328, label = automations * font, start = 96.dp, leastStart = 76.dp)
            assertEquals(76.dp, result.start)
            assertTrue(automations * font * result.scale + 4.dp <= result.tab + 0.01.dp)
        }
        assertTrue(layout(328, label = automations, start = 96.dp, leastStart = 76.dp).scale > 0.84f)
    }

    @Test fun `the figure leaves a rail that is too low for everything`() {
        assertTrue(railShowsFigure(526.dp, places = 4, labelHeight = 16.dp, search = true))
        assertFalse(railShowsFigure(525.dp, places = 4, labelHeight = 16.dp, search = true))
        assertTrue(railShowsFigure(464.dp, places = 4, labelHeight = 16.dp, search = false))
        assertTrue(railShowsFigure(460.dp, places = 3, labelHeight = 16.dp, search = true))
        assertFalse(railShowsFigure(526.dp, places = 4, labelHeight = 20.dp, search = true))
    }
}
