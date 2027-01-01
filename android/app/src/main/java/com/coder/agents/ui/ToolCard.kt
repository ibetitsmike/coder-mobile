package com.coder.agents.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconToggleButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.git.DiffFile
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun Modifier.disclosure(expanded: Boolean): Modifier {
    if (!expanded) return this
    return rotate(if (LocalLayoutDirection.current == LayoutDirection.Rtl) -90f else 90f)
}

@Composable
internal fun ToolCard(
    label: String,
    detail: String?,
    running: Boolean,
    failed: Boolean,
    exitCode: Int? = null,
    initiallyExpanded: Boolean,
    leadingIcon: (@Composable () -> Unit)? = null,
    actions: (@Composable () -> Unit)? = null,
    copy: Pair<String, String>? = null,
    file: DiffFile? = null,
    open: (() -> Unit)? = null,
    secondaryLabel: String? = null,
    proseHeader: Boolean = false,
    origin: ToolOrigin? = null,
    content: (@Composable () -> Unit)? = null,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    var expanded by rememberSaveable { mutableStateOf(initiallyExpanded) }
    val diff = file?.takeIf { it.lines.isNotEmpty() }
    val showButton = diff?.large == true && !expanded && open != null
    val showChevron = diff != null && open != null && !showButton
    val toggles = diff != null || !detail.isNullOrBlank() || content != null
    val recessed = LocalInsideReceipt.current
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = if (recessed) RectangleShape else RoundedCornerShape(8.dp),
        color = if (recessed) colors.surfaceSecondary else colors.surfacePrimary,
        contentColor = colors.contentPrimary,
        border = if (recessed) null else BorderStroke(1.dp, colors.borderDefault),
    ) {
        Column(Modifier.receiptRule()) {
            Row(
                Modifier
                    .fillMaxWidth()
                    .heightIn(min = if (recessed) 44.dp else 48.dp)
                    .then(when {
                        open != null -> Modifier.clickable(onClick = open)
                        toggles -> Modifier.toggleable(expanded) { expanded = it }
                        else -> Modifier
                    })
                    .padding(start = if (recessed) 0.dp else 12.dp, end = if (showChevron || recessed) 0.dp else 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(if (recessed) 8.dp else 10.dp),
            ) {
                if (leadingIcon != null) leadingIcon()
                else if (file != null) Icon(painterResource(R.drawable.ic_queue_edit), null,
                    Modifier.size(16.dp), tint = colors.contentSecondary)
                Text(
                    label, style = if (recessed) type.bodySmall.copy(fontSize = 13.5.sp) else if (proseHeader) type.bodySmall else type.code,
                    color = if (recessed || running) colors.contentSecondary else colors.contentPrimary,
                    maxLines = if (proseHeader) Int.MAX_VALUE else 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f).padding(vertical = if (proseHeader) 8.dp else 0.dp)
                        .wrapContentWidth(Alignment.Start).shimmer(running),
                )
                if (!recessed && secondaryLabel != null) Text(secondaryLabel, style = type.caption, color = colors.contentSecondary)
                if (diff != null && !running && !failed) {
                    LineCounts(diff.additions, diff.deletions)
                    if (showChevron) {
                        IconToggleButton(checked = expanded, onCheckedChange = { expanded = it }) {
                            Icon(painterResource(R.drawable.ic_conversation_chevron), stringResource(R.string.tool_file_diff, diff.path),
                                Modifier.size(16.dp).disclosure(expanded), tint = colors.contentSecondary)
                        }
                    }
                } else Trailing(running, failed, exitCode)
                if (recessed && secondaryLabel != null) Text(secondaryLabel, style = type.diff, color = colors.contentSecondary)
                actions?.invoke()
                if (copy != null && (expanded || !recessed)) CopyButton(copy.first, copy.second)
                if (toggles && open == null && (proseHeader || recessed)) Chevron(expanded)
                else if (recessed && !showChevron) Spacer(Modifier.width(14.dp))
            }
            if (showButton) {
                OutlinedButton(onClick = { expanded = true }, modifier = Modifier.align(Alignment.CenterHorizontally)) {
                    Text(stringResource(R.string.git_show_diff))
                }
            }
            if (toggles && expanded) {
                HorizontalDivider(thickness = 1.dp, color = colors.borderDefault)
                // Unlike the other contents a diff has no padding of its own.
                if (origin != null) Text(origin.text(),
                    Modifier.padding(start = 12.dp, top = 8.dp, end = 12.dp, bottom = if (diff != null) 8.dp else 0.dp),
                    style = type.caption, color = colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                when {
                    diff != null -> InlineFileDiff(diff)
                    content != null -> content()
                    else -> ToolDetail(AnnotatedString(detail.orEmpty()))
                }
            }
        }
    }
}

@Composable
internal fun ToolDetail(whole: AnnotatedString) {
    val text = remember(whole) { shownLength(whole, codeLimit).let { if (it < whole.length) whole.subSequence(0, it) else whole } }
    val bodyCap = with(LocalDensity.current) { 120.sp.toDp() }
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Box(
            Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .padding(horizontal = 12.dp, vertical = 10.dp)
                .heightIn(max = bodyCap).verticalScroll(rememberScrollState()),
        ) {
            SelectionContainer {
                Text(text, style = CoderTheme.type.diff.copy(lineHeight = 20.sp),
                    color = CoderTheme.colors.contentSecondary, softWrap = false)
            }
        }
        if (hidesText(whole, text.length)) RestTooLong(null, Modifier.padding(start = 12.dp, end = 12.dp, bottom = 10.dp))
    }
}

@Composable
private fun Trailing(running: Boolean, failed: Boolean, exitCode: Int?) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    when {
        running -> {
            val label = stringResource(R.string.tool_call_running)
            Box(Modifier.clearAndSetSemantics { contentDescription = label }) { CoderSpinner() }
        }
        LocalInsideReceipt.current && exitCode != null && exitCode != 0 -> ExitCode(exitCode)
        exitCode != null && exitCode != 0 -> Text(
            stringResource(R.string.tool_exit_code, exitCode),
            style = type.caption,
            color = colors.badgeRedContent,
            modifier = Modifier
                .background(colors.badgeRedSurface, RoundedCornerShape(6.dp))
                .border(1.dp, colors.badgeRedBorder, RoundedCornerShape(6.dp))
                .heightIn(min = 24.dp)
                .padding(horizontal = 6.dp, vertical = 4.dp),
        )
        failed -> Icon(
            painterResource(R.drawable.ic_error),
            stringResource(R.string.tool_call_failed),
            Modifier.size(16.dp),
            tint = colors.contentDestructive,
        )
    }
}
