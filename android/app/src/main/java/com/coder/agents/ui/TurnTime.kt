package com.coder.agents.ui

import android.content.Context
import android.text.format.DateFormat
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.PlainTooltip
import androidx.compose.material3.Text
import androidx.compose.material3.TooltipAnchorPosition
import androidx.compose.material3.TooltipBox
import androidx.compose.material3.TooltipDefaults
import androidx.compose.material3.rememberTooltipState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.conversation.turnTimeLabel
import com.coder.agents.ui.theme.CoderTheme
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Date
import kotlinx.coroutines.delay

/** When the newest turn finished. The label moves on at midnight and when the app returns. */
@Composable
internal fun TurnTime(finished: Instant, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val locale = LocalConfiguration.current.locales[0]
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var now by remember { mutableStateOf(Instant.now()) }
    LaunchedEffect(lifecycle) {
        lifecycle.repeatOnStart {
            while (true) {
                now = Instant.now()
                val zone = ZoneId.systemDefault()
                delay(LocalDate.ofInstant(now, zone).plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli() - now.toEpochMilli() + 1)
            }
        }
    }
    val label = turnTimeLabel(finished, now, ZoneId.systemDefault(), locale, DateFormat.is24HourFormat(context)) {
        DateFormat.getBestDateTimePattern(locale, it)
    }
    val full = context.finishedText(finished)
    Text(label, modifier.semantics { contentDescription = full }.padding(horizontal = 6.dp),
        style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
}

/** Hold the buttons under a user message to see when its turn finished. The web shows it on hover. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun FinishedTooltip(finished: Instant?, content: @Composable () -> Unit) {
    if (finished == null) return content()
    val context = LocalContext.current
    TooltipBox(TooltipDefaults.rememberTooltipPositionProvider(TooltipAnchorPosition.Above),
        tooltip = { PlainTooltip { Text(context.finishedText(finished), style = CoderTheme.type.bodySmall) } },
        state = rememberTooltipState(), content = content)
}

private fun Context.finishedText(at: Instant): String {
    val date = Date.from(at)
    return getString(R.string.turn_finished, "${DateFormat.getLongDateFormat(this).format(date)}, ${DateFormat.getTimeFormat(this).format(date)}")
}
