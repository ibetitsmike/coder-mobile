package com.coder.agents.ui

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.PersistableBundle
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.optional
import com.coder.agents.wire.validResourceId
import org.json.JSONObject

@Composable
internal fun ProposedPlan(id: String, output: JSONObject?, running: Boolean, view: ConversationView, feed: ConversationFeed?) {
    val file = output?.optional("file_id")?.takeIf(::validResourceId)
    val inline = output?.optional("content")?.takeIf { it.isNotBlank() }
    val text = inline ?: view.plans[file]
    val type = CoderTheme.type
    if (file != null && inline == null && feed != null && !view.plans.containsKey(file)) {
        LaunchedEffect(feed, file) { feed.loadPlan(file) }
        Text(stringResource(R.string.plan_loading), style = type.bodySmall)
        return
    }
    if (text.isNullOrBlank()) {
        if (file != null && view.plans.containsKey(file) && text == null) {
            Text(stringResource(R.string.plan_load_failed), color = CoderTheme.colors.contentDestructive, style = type.bodySmall)
            if (feed != null) TextButton(onClick = { feed.loadPlan(file) }) { Text(stringResource(R.string.chat_retry)) }
        } else if (!running) Text(stringResource(R.string.plan_empty), style = type.bodySmall)
        return
    }
    MessageMarkdown(text, copied = text)
    val context = LocalContext.current
    val pending = (view.composer.pending as? ToolReply)?.toolId == id
    FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        val copy = stringResource(R.string.plan_copy)
        TextButton(onClick = {
            context.copyOrTell(copy, text)
        }) { Text(copy) }
        if (!running && feed != null && view.editable && view.composer.connected && (pending || view.composer.pending == null)) {
            val implement = stringResource(R.string.plan_implement_label)
            val message = stringResource(R.string.plan_prompt)
            OutlinedButton(onClick = { feed.submit(ToolReply(id, message, implement = true)) }, enabled = !pending,
                modifier = Modifier.semantics { contentDescription = implement }) {
                Text(stringResource(if (pending) R.string.plan_implementing else R.string.plan_implement))
            }
        }
    }
}

internal fun Context.copySensitive(label: String, text: String) {
    copySensitive(ClipData.newPlainText(label, text))
}

internal fun Context.copySensitive(clip: ClipData) {
    clip.description.extras = PersistableBundle().apply { putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true) }
    getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
}
