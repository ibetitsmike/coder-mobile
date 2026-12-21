package com.coder.agents

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AgentWidgetTest {
    private val heights = listOf(100f, 130f, 160f, 210f, 239f, 240f, 272f)
    private val scales = listOf(1f, 1.3f, 2f)

    @Test fun `every shown row and the new chat button keep 48dp at tested heights and scales`() {
        for (scale in scales) for (height in heights) {
            val budget = widgetBudget(height, scale)
            assertTrue(budget.slots in 1..3)
            assertTrue(budget.padding >= 0f)
            val reserved = if (budget.compact) 48f else maxOf(24f, 22f * scale) + 48f * scale
            val middle = height - 2 * budget.padding - reserved
            assertTrue("height $height scale $scale middle $middle", middle / budget.slots >= 48f)
        }
    }

    @Test fun `launcher height keeps two priority rows at double text size and three otherwise`() {
        assertEquals(WidgetBudget(16f, 3, false), widgetBudget(272f, 1f))
        assertEquals(WidgetBudget(16f, 3, false), widgetBudget(272f, 1.3f))
        assertEquals(WidgetBudget(16f, 2, false), widgetBudget(272f, 2f))
    }

    @Test fun `the padding breakpoint does not hide a row when the host grows`() {
        assertEquals(WidgetBudget(12f, 3, false), widgetBudget(240f, 1f))
        assertEquals(WidgetBudget(8f, 3, false), widgetBudget(239f, 1f))
        assertEquals(WidgetBudget(8f, 2, false), widgetBudget(210f, 1.3f))
        assertEquals(WidgetBudget(5f, 1, false), widgetBudget(130f, 1f))
        assertEquals(WidgetBudget(8f, 1, false), widgetBudget(210f, 2f))
    }

    @Test fun `heights that cannot fit the full layout collapse to one row and compact footer`() {
        assertEquals(WidgetBudget(2f, 1, true), widgetBudget(100f, 1f))
        assertEquals(WidgetBudget(2f, 1, true), widgetBudget(100f, 1.3f))
        assertEquals(WidgetBudget(2f, 1, true), widgetBudget(100f, 2f))
        assertEquals(WidgetBudget(8f, 1, true), widgetBudget(130f, 1.3f))
        assertEquals(WidgetBudget(8f, 1, true), widgetBudget(160f, 2f))
    }
}
