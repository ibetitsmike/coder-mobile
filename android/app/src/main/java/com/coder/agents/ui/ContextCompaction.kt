package com.coder.agents.ui

import androidx.compose.foundation.layout.*
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.text
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.Compaction
import com.coder.agents.conversation.CompactionSave
import com.coder.agents.conversation.CompactionSetting
import com.coder.agents.ui.theme.CoderTheme
import kotlin.math.roundToInt
import kotlinx.coroutines.launch

// iOS ContextCompactionSection: the threshold of the chat's model, saved when the finger lifts.
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ContextCompaction(setting: CompactionSetting, save: CompactionSave, onSave: suspend (Int?) -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val scope = rememberCoroutineScope()
    var draft by remember(setting.model.id) { mutableStateOf<Int?>(null) }
    // The slider stays enabled while a value is sent, or it would lose the focus of the keyboard. The last change is sent next.
    var sending by remember { mutableStateOf(false) }
    var changed by remember { mutableStateOf(false) }
    val percent = draft ?: setting.percent
    val value = if (percent >= 100) stringResource(R.string.threshold_off) else "$percent%"
    val organization = setting.organizationApplies(percent)
    val shown = setting.organizationPercent.takeIf { organization }
    val name = stringResource(R.string.compaction_threshold)
    Column(Modifier.fillMaxWidth().padding(top = 16.dp)) {
        Text(stringResource(R.string.settings_compaction), Modifier.semantics { heading() }, style = type.label, color = colors.contentSecondary)
        Column(Modifier.padding(top = 4.dp).semantics(mergeDescendants = true) {}) {
            Text(if (shown == null && percent >= 100) stringResource(R.string.compaction_off) else compactionLabel(Compaction(shown ?: percent.toDouble())), style = type.bodySmall)
            Text(when {
                organization -> stringResource(R.string.compaction_organization)
                setting.saved || percent != setting.percent -> stringResource(R.string.compaction_saved, setting.model.label)
                else -> stringResource(R.string.compaction_default)
            }, style = type.caption, color = colors.contentSecondary)
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("0%", Modifier.clearAndSetSemantics {}, style = type.caption, color = colors.contentSecondary)
            Slider(percent.toFloat(), { draft = it.roundToInt() },
                Modifier.weight(1f).semantics {
                    // A content description would be a second stop for TalkBack, because the slider has children.
                    text = AnnotatedString(name)
                    stateDescription = value
                },
                valueRange = 0f..100f, steps = 19, onValueChangeFinished = {
                    if (sending) changed = true
                    else if (draft == setting.percent) draft = null
                    else scope.launch {
                        sending = true
                        do {
                            changed = false
                            val next = draft
                            if (next != null) onSave(next)
                            if (draft == next) draft = null
                        } while (changed)
                        sending = false
                    }
                },
                // Without the mark for each of the 21 stops.
                track = { SliderDefaults.Track(it, drawTick = { _, _ -> }) })
            Text(stringResource(R.string.threshold_off), Modifier.clearAndSetSemantics {}, style = type.caption, color = colors.contentSecondary)
        }
        if (organization) Text(
            if (percent >= 100) stringResource(R.string.compaction_organization_off) else stringResource(R.string.compaction_organization_caption, value),
            style = type.caption, color = colors.contentSecondary)
        when (save) {
            CompactionSave.SaveFailed -> R.string.threshold_save_failed
            CompactionSave.ResetFailed -> R.string.threshold_reset_failed
            else -> null
        }?.let { Text(stringResource(it), style = type.caption, color = colors.contentDestructive) }
        if (setting.saved) TextButton(onClick = { scope.launch { onSave(null) } }, enabled = save != CompactionSave.Saving,
            contentPadding = PaddingValues(0.dp)) { Text(stringResource(R.string.compaction_reset), style = type.bodySmall) }
        Text(stringResource(R.string.compaction_footer), style = type.caption, color = colors.contentSecondary)
    }
}
