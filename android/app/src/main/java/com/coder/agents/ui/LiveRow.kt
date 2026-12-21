package com.coder.agents.ui

import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.clearAndSetSemantics

// Keep clicks and merged accessibility actions on the stable container, not on either layer.
@Composable
internal fun <T> LiveRow(target: T, modifier: Modifier = Modifier, content: @Composable (T) -> Unit) {
    Crossfade(targetState = target, modifier = modifier, animationSpec = tween(150), label = "liveRow") { row ->
        Box(if (row == target) Modifier else Modifier.clearAndSetSemantics {}) { content(row) }
    }
}
