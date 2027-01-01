package com.coder.agents.ui

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.PointerEvent
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerId
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.unit.IntSize
import org.junit.Assert.*
import org.junit.Test

class PinchLayerTest {
    private val calls = mutableListOf<String>()
    private var accepts = true
    private val node = PinchNode(object : PinchListener {
        override fun start() = accepts.also { calls += "start" }
        override fun zoom(factor: Float) { calls += "zoom $factor" }
        override fun end() { calls += "end" }
    })
    private val last = mutableMapOf<Long, Float>()

    // The x of each finger that is down. A finger that is missing goes up. Returns whether the touch was consumed.
    private fun touch(vararg fingers: Pair<Long, Float>): Boolean {
        val now = fingers.toMap()
        val changes = (last.keys + now.keys).map { id ->
            PointerInputChange(PointerId(id), 1, Offset(now[id] ?: last.getValue(id), 0f), id in now,
                0, Offset(last[id] ?: now.getValue(id), 0f), id in last, false)
        }
        last.clear()
        last += now
        node.onPointerEvent(PointerEvent(changes), PointerEventPass.Initial, IntSize(100, 100))
        return changes.all { it.isConsumed }
    }

    @Test fun `one finger goes through and a second one zooms until all are up`() {
        assertTrue(node.sharePointerInputWithSiblings())
        assertFalse(touch(1L to 40f))
        assertFalse(touch(1L to 45f))
        assertFalse(node.sharePointerInputWithSiblings())
        assertTrue(touch(1L to 40f, 2L to 60f))
        assertTrue(touch(1L to 30f, 2L to 70f))
        assertTrue(touch(1L to 30f))
        assertTrue(touch())
        assertEquals(listOf("start", "zoom 2.0", "end"), calls)
        assertTrue(node.sharePointerInputWithSiblings())
        assertFalse(touch(3L to 10f))
    }

    @Test fun `a refused pinch leaves the first finger alone, and a cancelled one ends`() {
        accepts = false
        touch(1L to 40f)
        assertFalse(touch(1L to 40f, 2L to 60f))
        assertFalse(touch(1L to 30f, 2L to 70f))
        touch()
        accepts = true
        touch(1L to 40f)
        touch(1L to 40f, 2L to 60f)
        node.onCancelPointerInput()
        assertEquals(listOf("start", "start", "end"), calls)
        assertTrue(node.sharePointerInputWithSiblings())
    }
}
