package com.coder.agents.ui

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import org.junit.Assert.*
import org.junit.Test

class ZoomTest {
    private val view = Size(100f, 200f)

    @Test fun `the point between the fingers stays in place`() {
        val zoom = Zoom().by(2f, Offset(50f, 100f), Offset.Zero, view)
        assertEquals(Zoom(2f, 50f, 100f), zoom)
        assertEquals(Zoom(4f, 175f, 100f), zoom.by(2f, Offset(75f, 0f) , Offset.Zero, view).copy(y = 100f))
    }

    @Test fun `content never leaves the view`() {
        val zoom = Zoom().by(2f, Offset.Zero, Offset.Zero, view)
        assertEquals(Zoom(2f, 0f, 0f), zoom.by(1f, Offset.Zero, Offset(30f, 30f), view))
        assertEquals(Zoom(2f, 100f, 200f), zoom.by(1f, Offset.Zero, Offset(-900f, -900f), view))
        assertEquals(Zoom(), Zoom().by(1f, Offset.Zero, Offset(-900f, -900f), view))
    }

    @Test fun `zoom has limits and a double tap goes in and out`() {
        assertEquals(5f, Zoom().by(50f, Offset.Zero, Offset.Zero, view).scale)
        assertEquals(Zoom(), Zoom(2f, 40f, 40f).by(0.1f, Offset.Zero, Offset.Zero, view))
        val close = Zoom().toggled(Offset(100f, 200f), view)
        assertEquals(Zoom(2.5f, 150f, 300f), close)
        assertEquals(Zoom(), close.toggled(Offset(10f, 10f), view))
    }
}
