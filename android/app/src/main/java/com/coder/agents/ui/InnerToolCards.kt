package com.coder.agents.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.delay

private const val shownStep = 100

/** The tools that a command of a `bash` call ran, in the opened card of the call (DECISIONS O17). */
@Composable
internal fun InnerToolCards(messageId: Long, bash: MessageBlock.Tool, result: ToolResult?, running: Boolean,
    view: ConversationView, transcript: Transcript, state: Transcript.Tools, feed: ConversationFeed) {
    val journal by feed.innerCalls.collectAsState()
    val ended = result != null && !running
    val live = journal.live(messageId)
    LaunchedEffect(messageId, bash.id, ended, live, journal.visit) {
        if (ended && !live) feed.openInnerCalls(messageId, bash.id)
    }
    val follows = running || journal.messages[messageId]?.running(bash.id) == true
    LaunchedEffect(messageId, follows) {
        if (follows) feed.followInnerCalls(messageId)
    }
    val entry = journal.messages[messageId] ?: return
    val servers = view.composer.mcp.enabled
    val calls = remember(entry.calls, bash.id, result, servers, transcript) {
        // A question or a plan has its card outside of this one.
        entry.calls.filter { it.bashId == bash.id && !transcript.shows(it.id) }.map { it.tool(result, servers) }
    }
    // One command can stop what another one started.
    val signals = remember(journal.messages, servers, transcript) {
        transcript.signals + innerSignals(journal.messages.values.flatMap { it.calls }.map { it.tool(null, servers) })
    }
    val loading = entry.loading && ended
    if (calls.isEmpty() && !loading && !entry.failed) return
    Column(Modifier.fillMaxWidth().padding(start = 12.dp, end = if (LocalInsideReceipt.current) 0.dp else 12.dp, bottom = 8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp)) {
        if (calls.isNotEmpty()) Group(calls) { call ->
            ConversationTool(call.tool, call.result, call.running, view, transcript, state, feed, depth = 1, signals = signals)
        } else if (loading) Loading()
        if (entry.failed) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            InnerNoteText(stringResource(R.string.inner_load_failed), Modifier.weight(1f))
            TextButton(onClick = { if (ended) feed.openInnerCalls(messageId, bash.id) else feed.retryInnerCalls(messageId) }) { Text(stringResource(R.string.conversation_retry)) }
        }
    }
}

@Composable
private fun Loading() {
    // Most commands run no tool, so a quick answer shows no line that goes at once.
    var late by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        delay(400)
        late = true
    }
    if (late) InnerNoteText(stringResource(R.string.inner_loading))
}

@Composable
private fun Group(calls: List<InnerTool>, card: @Composable (InnerTool) -> Unit) {
    var choice by rememberSaveable { mutableStateOf<Boolean?>(null) }
    var limit by rememberSaveable { mutableIntStateOf(shownStep) }
    val group = remember(calls, choice, limit) { InnerGroup(calls, choice, limit) }
    val count = pluralStringResource(R.plurals.inner_calls, calls.size, calls.size)
    val label = if (group.failures == 0) count else stringResource(R.string.inner_failed, count, group.failures)
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .then(if (group.foldable) Modifier.toggleable(group.open) { choice = it } else Modifier)
        .padding(end = if (LocalInsideReceipt.current) 0.dp else 12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
        if (group.foldable) Chevron(group.open)
    }
    Cards(group.first, card)
    if (group.open && group.hidden > 0) TextButton(onClick = { limit += shownStep }) {
        Text(stringResource(R.string.inner_more, group.hidden))
    }
    Cards(group.pinned, card)
}

@Composable
private fun Cards(calls: List<InnerTool>, card: @Composable (InnerTool) -> Unit) {
    val groups = remember(calls) { calls.grouped() }
    for (group in groups) key(group[0].tool.id) {
        if (group.size == 1) card(group[0])
        else FoldedReads(group.size, reading = false, failed = false) { for (call in group) key(call.tool.id) { card(call) } }
        val notes = group[0].notes
        if (notes.isNotEmpty()) InnerNoteText(notes.map { it.text() }.joinToString(" "))
    }
}

@Composable
private fun InnerNote.text(): String = when (kind) {
    InnerNoteKind.Canceled -> outcome(R.string.inner_canceled, R.string.inner_canceled_reason)
    InnerNoteKind.Denied -> outcome(R.string.inner_denied, R.string.inner_denied_reason)
    InnerNoteKind.Uncertain -> outcome(R.string.inner_uncertain, R.string.inner_uncertain_reason)
    InnerNoteKind.Dropped -> stringResource(R.string.inner_dropped)
    InnerNoteKind.InputOmitted -> stringResource(R.string.inner_input_omitted)
    InnerNoteKind.PolicyPaths -> stringResource(R.string.inner_policy_paths)
    InnerNoteKind.PolicyInput -> stringResource(R.string.inner_policy_input)
    InnerNoteKind.Notice -> text.orEmpty()
}

@Composable
private fun InnerNote.outcome(plain: Int, reasoned: Int): String =
    if (text == null) stringResource(plain) else stringResource(reasoned, text)

@Composable
internal fun InnerNoteText(text: String, modifier: Modifier = Modifier) =
    Text(text, modifier, style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
