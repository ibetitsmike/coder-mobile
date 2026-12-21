package com.coder.agents.ui

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.AssistChip
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.RichTooltip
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
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.Skill
import com.coder.agents.conversation.SkillOption
import com.coder.agents.ui.theme.CoderTheme

private const val maxInlineActions = 3

@Composable
internal fun ProjectSkillActions(actions: List<SkillOption>, onInvoke: (SkillOption) -> Unit) {
    val group = stringResource(R.string.project_actions)
    // Close the popup before requesting editor focus, or focus returns to More.
    var pending by remember(actions) { mutableStateOf<SkillOption?>(null) }
    Row(
        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())
            .semantics { contentDescription = group },
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        actions.take(maxInlineActions).forEach { option -> ActionChip(option, onInvoke) }
        val remaining = actions.drop(maxInlineActions)
        if (remaining.isNotEmpty()) {
            var expanded by remember(actions) { mutableStateOf(false) }
            Box {
                val moreLabel = stringResource(R.string.project_actions_more_label)
                AssistChip(
                    onClick = { expanded = true },
                    modifier = Modifier.semantics { contentDescription = moreLabel },
                    label = { Text(stringResource(R.string.project_actions_more), style = CoderTheme.type.label) },
                    trailingIcon = {
                        Icon(painterResource(R.drawable.ic_conversation_chevron), null, Modifier.size(16.dp).disclosure(expanded = true))
                    },
                )
                if (expanded) {
                    AgentMenu(expanded = true, onDismissRequest = { expanded = false }) {
                        remaining.forEach { option ->
                            DropdownMenuItem(
                                text = { ActionDetails(option.skill, inline = false) },
                                onClick = { pending = option; expanded = false },
                            )
                        }
                    }
                }
            }
        }
    }
    LaunchedEffect(pending) {
        pending?.let { option ->
            pending = null
            onInvoke(option)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ActionChip(option: SkillOption, onInvoke: (SkillOption) -> Unit) {
    val skill = option.skill
    val label = skill.actionLabel
    TooltipBox(
        positionProvider = TooltipDefaults.rememberTooltipPositionProvider(TooltipAnchorPosition.Above),
        tooltip = { RichTooltip { ActionDetails(skill, inline = true) } },
        state = rememberTooltipState(),
    ) {
        AssistChip(
            onClick = { onInvoke(option) },
            modifier = Modifier.widthIn(max = 280.dp).semantics {
                contentDescription = skill.actionCommand?.let { "$label, $it" } ?: label
            },
            label = { Text(label, style = CoderTheme.type.label, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        )
    }
}

@Composable
private fun ActionDetails(skill: Skill, inline: Boolean) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Column(Modifier.padding(vertical = 4.dp)) {
        Text(skill.actionLabel, style = type.listTitle, color = colors.contentPrimary,
            maxLines = if (inline) Int.MAX_VALUE else 1, overflow = TextOverflow.Ellipsis)
        skill.actionCommand?.let { Text(it, style = type.mono, color = colors.contentSecondary) }
        if (skill.description.isNotEmpty()) {
            Text(skill.description, style = type.caption, color = colors.contentSecondary,
                maxLines = if (inline) Int.MAX_VALUE else 2, overflow = TextOverflow.Ellipsis)
        }
    }
}
