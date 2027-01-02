package com.coder.agents.ui

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

class StartFigureTest {
    @Test fun `the lines are those of the demo`() {
        val frames = JSONObject(javaClass.getResourceAsStream("/contracts/onboarding-figure.json")!!.reader().readText()).getJSONArray("frames")
        assertEquals(12, frames.length())
        for (index in 0 until frames.length()) {
            val frame = frames.getJSONObject(index)
            val lines = StartFigure.edges(frame.getDouble("pull"), frame.getDouble("swing"), frame.getDouble("eyes"))
            val expected = frame.getJSONArray("edges")
            assertEquals(StartFigure.edges, expected.length())
            for (edge in 0 until StartFigure.edges) for (value in 0 until StartFigure.edgeSize) assertEquals(
                "frame $index, edge $edge, value $value",
                expected.getJSONArray(edge).getDouble(value), lines[edge * StartFigure.edgeSize + value].toDouble(), 0.01,
            )
        }
    }
}
