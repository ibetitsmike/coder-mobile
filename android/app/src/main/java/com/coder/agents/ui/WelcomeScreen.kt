package com.coder.agents.ui

import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.ui.theme.largeTextScale

@Composable
internal fun WelcomeScreen(onConnect: () -> Unit, onDocs: () -> Unit, onSwitch: (() -> Unit)? = null, onDemo: () -> Unit = {}) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    OnboardingPage {
        FlowRow(
            modifier = Modifier.fillMaxWidth().padding(top = 20.dp, bottom = 48.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalArrangement = Arrangement.spacedBy(8.dp),
            itemVerticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(painterResource(R.drawable.coder_wordmark), stringResource(R.string.wordmark))
            Text(stringResource(R.string.agents_android), style = type.caption, color = colors.contentSecondary)
        }
        Text(stringResource(R.string.welcome_title), style = type.display, modifier = Modifier.semantics { heading() })
        Text(
            stringResource(R.string.welcome_body), style = type.body, color = colors.contentSecondary,
            modifier = Modifier.padding(top = 16.dp, bottom = 32.dp),
        )
        Column(Modifier.border(1.dp, colors.borderDefault, RoundedCornerShape(8.dp))) {
            SampleRow(R.string.sample_provisioner, R.string.working, leading = { CoderSpinner() }) {
                LineCounts(42, 7)
            }
            HorizontalDivider(color = colors.borderDefault)
            SampleRow(R.string.sample_dashboard, R.string.error, leading = {
                Icon(painterResource(R.drawable.ic_error), null, tint = colors.contentDestructive)
            }) {
                Text(stringResource(R.string.sample_time), style = type.caption, color = colors.contentSecondary)
            }
            HorizontalDivider(color = colors.borderDefault)
            SampleRow(R.string.sample_quota, R.string.pull_request_open, leading = {
                Icon(painterResource(R.drawable.ic_check), null, tint = colors.contentSecondary)
            }) {
                LineCounts(318, 24)
            }
        }
        Spacer(Modifier.height(24.dp))
        Spacer(Modifier.weight(1f))
        OnboardingNote(R.drawable.ic_lock, stringResource(R.string.client_note))
        CoderButton(stringResource(R.string.connect), onConnect)
        Spacer(Modifier.height(12.dp))
        if (onSwitch != null) {
            CoderButton(stringResource(R.string.switch_deployment), onSwitch, outlined = true)
            Spacer(Modifier.height(12.dp))
        }
        CoderButton(stringResource(R.string.what_is_coder), onDocs, outlined = true)
        Spacer(Modifier.height(12.dp))
        CoderButton(stringResource(R.string.demo_try), onDemo, outlined = true)
    }
}

@Composable
private fun SampleRow(title: Int, status: Int, leading: @Composable () -> Unit, trailing: @Composable () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val largeText = LocalDensity.current.fontScale > largeTextScale
    Row(
        Modifier.fillMaxWidth().heightIn(min = 64.dp).padding(horizontal = 16.dp, vertical = 10.dp)
            .semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(24.dp).clearAndSetSemantics {}, contentAlignment = Alignment.Center) { leading() }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(stringResource(title), style = type.listTitle, maxLines = if (largeText) 2 else 1, overflow = TextOverflow.Ellipsis)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                if (status == R.string.pull_request_open) {
                    Icon(painterResource(R.drawable.ic_pull_request), null, Modifier.size(14.dp), colors.contentSuccess)
                }
                Text(
                    stringResource(status), style = type.listSupporting,
                    color = if (status == R.string.error) colors.contentDestructive else colors.contentSecondary,
                )
            }
            if (largeText) trailing()
        }
        if (!largeText) trailing()
    }
}

@Composable
internal fun LineCounts(added: Int, deleted: Int) {
    Text(lineCountsText(added, deleted), style = CoderTheme.type.mono)
}

@Composable
internal fun lineCountsText(added: Int, deleted: Int): AnnotatedString {
    val colors = CoderTheme.colors
    return buildAnnotatedString {
        withStyle(SpanStyle(color = colors.gitAdded)) { append("+$added") }
        append(" ")
        withStyle(SpanStyle(color = colors.gitDeleted)) { append("−$deleted") }
    }
}
