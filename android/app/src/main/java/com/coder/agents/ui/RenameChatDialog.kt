package com.coder.agents.ui

import android.icu.text.BreakIterator
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SessionExpired
import com.coder.agents.chats.maxChatTitle
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

internal class RenameDraft(val id: String) {
    var value by mutableStateOf<TextFieldValue?>(null)
    var error by mutableStateOf<String?>(null)
}

@Composable
internal fun RenameChatDialog(
    title: String,
    saving: Boolean,
    draft: RenameDraft,
    onSave: (String) -> Unit,
    onPropose: suspend () -> String,
    onExpired: () -> Unit,
    onDismiss: () -> Unit,
) {
    val fieldLabel = stringResource(R.string.rename_chat_field)
    val value = draft.value ?: remember { TextFieldValue(title, TextRange(0, title.length)) }
    val focus = remember { FocusRequester() }
    val scope = rememberCoroutineScope()
    val proposalFailed = stringResource(R.string.rename_chat_proposal_failed)
    var generating by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    var preview by remember { mutableStateOf<TextFieldValue?>(null) }
    val busy = saving || generating
    AlertDialog(
        onDismissRequest = { if (!saving) onDismiss() },
        title = { Text(stringResource(R.string.rename_chat_title), style = CoderTheme.type.heading) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                LaunchedEffect(Unit) { focus.requestFocus() }
                OutlinedTextField(
                    preview ?: value,
                    onValueChange = { next ->
                        if (next.text.codePointCount(0, next.text.length) <= maxChatTitle) {
                            if (next.text != value.text) failure = null
                            draft.value = next
                        }
                    },
                    modifier = Modifier.fillMaxWidth().focusRequester(focus)
                        .semantics { contentDescription = fieldLabel },
                    enabled = !busy,
                    singleLine = true,
                    textStyle = CoderTheme.type.body,
                )
                TextButton(enabled = !busy, onClick = {
                    generating = true
                    failure = null
                    scope.launch {
                        try {
                            val proposal = onPropose()
                            draft.value = TextFieldValue(proposal, TextRange(0, proposal.length))
                            if (coroutineContext[MotionDurationScale]?.scaleFactor != 0f) {
                                val breaks = BreakIterator.getCharacterInstance().apply { setText(proposal) }
                                var end = breaks.next()
                                while (end != BreakIterator.DONE && end < proposal.length) {
                                    preview = TextFieldValue(proposal.substring(0, end), TextRange(end))
                                    delay(12)
                                    end = breaks.next()
                                }
                            }
                        } catch (e: CancellationException) {
                            throw e
                        } catch (_: SessionExpired) {
                            onExpired()
                        } catch (e: Exception) {
                            val api = e as? HttpFailure
                            failure = listOfNotNull(api?.apiMessage ?: proposalFailed,
                                api?.detail).joinToString("\n")
                        } finally {
                            preview = null
                            generating = false
                        }
                    }
                }) {
                    if (generating) CoderSpinner()
                    Text(stringResource(R.string.rename_chat_generate))
                }
                (failure ?: draft.error)?.let { message ->
                    Text(
                        message,
                        style = CoderTheme.type.bodySmall,
                        color = CoderTheme.colors.contentDestructive,
                        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                    )
                }
            }
        },
        confirmButton = {
            val trimmed = value.text.trim()
            TextButton(
                onClick = { onSave(trimmed) },
                modifier = Modifier.heightIn(min = 48.dp),
                enabled = !busy && trimmed.isNotEmpty() && trimmed != title,
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (saving) CoderSpinner()
                    Text(stringResource(R.string.rename_chat_save))
                }
            }
        },
        dismissButton = {
            TextButton(onDismiss, Modifier.heightIn(min = 48.dp), enabled = !saving) {
                Text(stringResource(android.R.string.cancel))
            }
        },
    )
}
