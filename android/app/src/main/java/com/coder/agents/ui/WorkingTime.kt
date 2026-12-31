package com.coder.agents.ui

import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.conversation.receiptDuration
import com.coder.agents.conversation.workedDuration
import com.coder.agents.ui.theme.CoderTheme
import java.time.Instant
import kotlinx.coroutines.delay

@Composable
internal fun receiptNow(): Long {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val time by produceState(System.currentTimeMillis(), lifecycle) {
        lifecycle.repeatOnStart {
            while (true) {
                value = System.currentTimeMillis()
                delay(1000)
            }
        }
    }
    return time
}

/** The time for ages and countdowns. It stands still while the screen is away and is right again when it returns. */
@Composable
internal fun rememberNow(everyMillis: Long = 60_000): Instant {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val now by produceState(Instant.now(), lifecycle) {
        lifecycle.repeatOnStart {
            while (true) {
                value = Instant.now()
                delay(everyMillis)
            }
        }
    }
    return now
}

@Composable
internal fun CommandElapsed(start: Long, modifier: Modifier = Modifier) {
    val ms = receiptNow() - start
    val label = if (LocalInsideReceipt.current) receiptDuration(ms) ?: return else workedDuration(ms)
    Text(label, modifier, style = CoderTheme.type.diff, color = CoderTheme.colors.contentSecondary)
}
