package com.coder.agents.ui

import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.conversation.receiptDuration
import com.coder.agents.conversation.workedDuration
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.delay

@Composable
internal fun receiptNow(): Long {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val time by produceState(System.currentTimeMillis(), lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                value = System.currentTimeMillis()
                delay(1000)
            }
        }
    }
    return time
}

@Composable
internal fun CommandElapsed(start: Long, modifier: Modifier = Modifier) {
    val ms = receiptNow() - start
    val label = if (LocalInsideReceipt.current) receiptDuration(ms) ?: return else workedDuration(ms)
    Text(label, modifier, style = CoderTheme.type.diff, color = CoderTheme.colors.contentSecondary)
}
