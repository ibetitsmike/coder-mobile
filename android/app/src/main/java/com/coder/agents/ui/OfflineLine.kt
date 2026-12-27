package com.coder.agents.ui

import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.timeLeft
import java.time.Instant
import kotlinx.coroutines.delay

/** What is on screen can be old. [savedAt] is when the server last confirmed it. */
@Composable
internal fun OfflineLine(savedAt: Instant?, modifier: Modifier = Modifier) {
    var now by remember { mutableStateOf(Instant.now()) }
    LaunchedEffect(savedAt) {
        while (true) {
            now = Instant.now()
            delay(60_000)
        }
    }
    val text = if (savedAt == null) stringResource(R.string.offline) else {
        val span = timeLeft(savedAt, now)
        stringResource(R.string.offline_saved, noticeFormat(LocalContext.current).text(span.span.plain, span.count))
    }
    Text(text, modifier, style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
}
