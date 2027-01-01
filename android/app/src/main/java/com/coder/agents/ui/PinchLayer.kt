package com.coder.agents.ui

import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.layout.Spacer
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.PointerEvent
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.PointerInputModifierNode
import androidx.compose.ui.platform.InspectorInfo
import androidx.compose.ui.unit.IntSize

internal interface PinchListener {
    /** False leaves the first finger to the content below. */
    fun start(): Boolean
    fun zoom(factor: Float)
    fun end()
}

/** Lies over content that has gestures of its own. One finger goes through it. A second finger stays here. */
@Composable
internal fun PinchLayer(listener: PinchListener, modifier: Modifier) = Spacer(modifier.then(PinchElement(listener)))

private data class PinchElement(val listener: PinchListener) : ModifierNodeElement<PinchNode>() {
    override fun create() = PinchNode(listener)
    override fun update(node: PinchNode) { node.listener = listener }
    override fun InspectorInfo.inspectableProperties() { name = "pinch" }
}

internal class PinchNode(var listener: PinchListener) : Modifier.Node(), PointerInputModifierNode {
    private var fingers = 0
    private var pinching = false

    // Asked once for each finger that goes down.
    override fun sharePointerInputWithSiblings() = fingers == 0

    override fun onPointerEvent(pointerEvent: PointerEvent, pass: PointerEventPass, bounds: IntSize) {
        if (pass != PointerEventPass.Initial) return
        val before = fingers
        fingers = pointerEvent.changes.count { it.pressed }
        if (fingers > 1) {
            if (pinching) listener.zoom(pointerEvent.calculateZoom()) else if (before < 2) pinching = listener.start()
        }
        if (pinching) pointerEvent.changes.forEach { it.consume() }
        if (fingers == 0) finish()
    }

    override fun onCancelPointerInput() {
        fingers = 0
        finish()
    }

    override fun onDetach() = onCancelPointerInput()

    private fun finish() {
        if (pinching) listener.end()
        pinching = false
    }
}
