package com.coder.agents.ui

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.git.DiffFile
import com.coder.agents.git.DiffLine
import com.coder.agents.git.HiddenLines
import com.coder.agents.git.OpenedLines
import com.coder.agents.git.SplitRow
import com.coder.agents.git.WorkspaceText
import com.coder.agents.git.expandedAtOnce
import com.coder.agents.git.matches
import com.coder.agents.ui.theme.CoderTheme
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONException

/** The unchanged lines a user opened in one file. New changes start over. */
internal class LineOpener(private val file: DiffFile) {
    var text by mutableStateOf<WorkspaceText?>(null)
        private set
    var opened by mutableStateOf(emptyMap<Int, OpenedLines>())
        private set
    /** The stretch that waits for the file. */
    var loading by mutableStateOf<HiddenLines?>(null)
        private set
    /** Why the last tap opened nothing. */
    var failure by mutableStateOf<LineFailure?>(null)
        private set

    suspend fun open(context: Context, read: (suspend (String) -> WorkspaceText)?, hidden: HiddenLines, start: Boolean, end: Boolean) {
        if (loading != null) return
        failure = null
        if (text == null) {
            if (read == null) return
            loading = hidden
            try {
                val loaded = read(file.path)
                if (!withContext(Dispatchers.Default) { file.matches(loaded) }) {
                    failure = LineFailure(hidden, context.getString(R.string.git_file_changed), context.getString(R.string.git_file_changed_detail))
                    return
                }
                text = loaded
            } catch (error: IOException) {
                val http = error as? HttpFailure
                failure = LineFailure(hidden, http?.apiMessage?.ifBlank { null } ?: context.getString(R.string.git_file_failed),
                    http?.detail?.ifBlank { null })
                return
            } catch (_: JSONException) {
                failure = LineFailure(hidden, context.getString(R.string.git_file_failed), null)
                return
            } finally {
                loading = null
            }
        }
        val before = opened[hidden.hunk] ?: OpenedLines()
        val step = if (start && end) hidden.count ?: expandedAtOnce else expandedAtOnce
        opened = opened + (hidden.hunk to OpenedLines(
            fromStart = before.fromStart + if (start) step else 0,
            fromEnd = before.fromEnd + if (end) step else 0,
        ))
    }
}

internal data class LineFailure(val at: HiddenLines, val message: String, val detail: String?)

/** A diff with its opened lines, and all that the rows need from it. [rows] is null until it is worked out. */
internal class ShownDiff(val file: DiffFile, val hidden: Map<Int, HiddenLines> = emptyMap(), val rows: List<SplitRow>? = null,
    val words: Map<DiffLine, List<IntRange>> = emptyMap())

/** @pierre/diffs' separator: one tap opens a short stretch, a long one opens in steps from either end. */
@Composable
internal fun HiddenLinesRow(lines: HiddenLines, modifier: Modifier, loading: Boolean, failure: LineFailure?, onOpen: (start: Boolean, end: Boolean) -> Unit) {
    val colors = CoderTheme.colors
    val style = CoderTheme.type.bodySmall
    val step = expandedAtOnce
    val open = { onOpen(!lines.first, !lines.last) }
    val label = lines.count?.let { pluralStringResource(R.plurals.git_unmodified_lines, it, it) } ?: stringResource(R.string.git_more_context)
    Row(modifier.background(colors.surfaceSecondary)
        .then(if (lines.inSteps) Modifier else Modifier.clickable(enabled = !loading, onClickLabel = stringResource(R.string.git_expand), role = Role.Button, onClick = open))
        .heightIn(min = 48.dp).padding(start = if (lines.inSteps) 0.dp else 12.dp, end = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        @Composable
        fun icon(id: Int, label: String? = null) = Icon(painterResource(id), label, Modifier.size(18.dp), tint = colors.contentSecondary)
        when {
            loading -> Box(Modifier.size(if (lines.inSteps) 48.dp else 18.dp), contentAlignment = Alignment.Center) { CoderSpinner(18.dp) }
            lines.inSteps -> Row {
                if (!lines.first) IconButton(onClick = { onOpen(true, false) }) {
                    icon(R.drawable.ic_down, stringResource(R.string.git_expand_after, step))
                }
                if (!lines.last) IconButton(onClick = { onOpen(false, true) }) {
                    icon(R.drawable.ic_up, stringResource(R.string.git_expand_before, step))
                }
            }
            lines.first -> icon(R.drawable.ic_up)
            lines.last -> icon(R.drawable.ic_down)
            else -> icon(R.drawable.ic_chevrons_up_down)
        }
        Column(Modifier.weight(1f, fill = false).padding(vertical = 6.dp)) {
            Text(label, style = style, color = colors.contentSecondary)
            if (failure != null) Text(listOfNotNull(failure.message, failure.detail).joinToString(" "),
                Modifier.semantics { liveRegion = LiveRegionMode.Polite }, style = style, color = colors.contentDestructive)
        }
        if (lines.inSteps && !loading) TextButton(onClick = { onOpen(true, true) }) {
            Text(stringResource(R.string.git_expand_all), style = style)
        }
    }
}
