package com.coder.agents.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.WindowHolder
import com.coder.agents.ui.theme.CoderTheme

/** Shows [content] in the window that opened it last. The others offer to take it back. */
@Composable
internal fun OneWindow(holder: WindowHolder, content: @Composable () -> Unit) {
    val window = remember(holder) { Any() }
    DisposableEffect(holder) {
        holder.window = window
        onDispose { if (holder.window === window) holder.window = null }
    }
    val current = holder.window
    if (current == null) LaunchedEffect(holder) { holder.window = window }
    if (current == null || current === window) return content()
    Column(Modifier.fillMaxSize().padding(24.dp), Arrangement.Center, Alignment.CenterHorizontally) {
        Text(stringResource(R.string.window_elsewhere), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
        TextButton(onClick = { holder.window = window }) { Text(stringResource(R.string.window_show_here)) }
    }
}
