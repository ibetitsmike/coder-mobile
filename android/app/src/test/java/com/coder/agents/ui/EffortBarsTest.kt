package com.coder.agents.ui

import org.junit.Assert.assertEquals
import org.junit.Test

class EffortBarsTest {
    private fun bars(vararg efforts: String) = efforts.map { effortBars(it, efforts.toList()) }

    @Test fun `an effort fills the bars up to its place in the model's list`() {
        assertEquals(listOf(1, 2, 3, 4), bars("low", "medium", "high", "xhigh"))
        assertEquals(listOf(2, 3, 4), bars("low", "medium", "high"))
        assertEquals(listOf(1, 2, 3, 4, 4), bars("minimal", "low", "medium", "high", "xhigh"))
        assertEquals(listOf(4), bars("high"))
    }

    @Test fun `none and an unknown effort fill no bar`() {
        assertEquals(listOf(0, 3, 4), bars("none", "low", "high"))
        assertEquals(0, effortBars("max", listOf("low", "high")))
        assertEquals(0, effortBars("low", emptyList()))
    }
}
