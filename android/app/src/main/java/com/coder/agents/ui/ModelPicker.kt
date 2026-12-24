package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.ChatModel
import com.coder.agents.conversation.ModelCatalog
import com.coder.agents.conversation.recent
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun ModelPlaceholder(catalog: ModelCatalog?) {
    val label = stringResource(when {
        catalog == null -> R.string.composer_model_loading
        !catalog.hasConfiguredModels -> R.string.agent_setup_no_configured
        catalog.needsKey -> R.string.agent_setup_keys
        else -> R.string.agent_setup_no_available
    })
    PickerTrigger(label, enabled = false, onClick = {}) {
        Text(label, style = CoderTheme.type.bodySmall, fontWeight = FontWeight.Medium, color = CoderTheme.colors.contentSecondary,
            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
    }
}

@Composable
internal fun ModelPicker(
    options: List<ChatModel>,
    recent: List<String>,
    selected: ChatModel,
    effort: String?,
    enabled: Boolean,
    onModel: (String) -> Unit,
    onEffort: (String) -> Unit,
    initiallyOpen: Boolean = false,
) {
    val colors = CoderTheme.colors
    var open by remember(enabled) { mutableStateOf(initiallyOpen) }
    val level = effort?.takeIf { it in selected.efforts }
    val label = if (level == null) stringResource(R.string.picker_model_trigger, selected.label)
        else stringResource(R.string.picker_effort_trigger, selected.label, level.replaceFirstChar(Char::uppercase))
    RestoreComposerKeyboard(open)
    PickerTrigger(description = label, enabled = enabled, onClick = { open = true }) {
        Text(selected.label, Modifier.weight(1f, fill = false), style = CoderTheme.type.listSupporting,
            fontWeight = FontWeight.Medium, color = colors.contentPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (level != null) EffortBars(effortBars(level, selected.efforts))
        Icon(painterResource(R.drawable.ic_conversation_chevron), null, Modifier.size(16.dp).disclosure(expanded = true),
            tint = colors.contentSecondary)
    }
    if (open) ModelPickerSheet(options, selected, onModel, onDismiss = { open = false }, recent = recent) {
        HorizontalDivider(Modifier.padding(vertical = 8.dp), color = colors.borderDefault)
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            if (selected.efforts.isNotEmpty()) {
                key(selected.id) {
                    ChoiceField(stringResource(R.string.picker_effort), selected.efforts, effort,
                        { it.replaceFirstChar(Char::uppercase) }, Modifier.weight(1f), onSelect = onEffort)
                }
            } else Spacer(Modifier.weight(1f))
            FilledIconButton(onClick = { open = false }, modifier = Modifier.size(52.dp),
                colors = IconButtonDefaults.filledIconButtonColors(containerColor = colors.surfaceInvert,
                    contentColor = colors.contentInvert)) {
                Icon(painterResource(R.drawable.ic_check), stringResource(R.string.picker_done))
            }
        }
    }
}

@Composable
internal fun ModelPickerSheet(
    options: List<ChatModel>,
    selected: ChatModel,
    onModel: (String) -> Unit,
    onDismiss: () -> Unit,
    recent: List<String> = emptyList(),
    footer: (@Composable () -> Unit)? = null,
) {
    val title = stringResource(R.string.picker_title)
    AgentSheet(onDismissRequest = onDismiss, modifier = Modifier.semantics { paneTitle = title }) {
        PickerContent(options, recent, selected, onModel, footer)
    }
}

@Composable
private fun PickerContent(
    options: List<ChatModel>,
    recent: List<String>,
    selected: ChatModel,
    onModel: (String) -> Unit,
    footer: (@Composable () -> Unit)?,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    var search by remember { mutableStateOf("") }
    val groups = remember(options, search) { options.filter { it.matches(search) }.groupBy { it.providerId } }
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 16.dp)) {
        SearchField(search, { search = it }, stringResource(R.string.picker_search), Modifier.padding(top = 8.dp)) {
            if (search.isNotEmpty()) IconButton(onClick = { search = "" }) {
                Icon(painterResource(R.drawable.ic_queue_remove), stringResource(R.string.personal_instructions_clear))
            }
        }
        val scroll = key(search) { rememberScrollState() }
        Column(Modifier.weight(1f, fill = false).heightIn(max = 520.dp).verticalScroll(scroll).selectableGroup()) {
            val recents = if (search.isBlank()) options.recent(recent) else emptyList()
            if (recents.isNotEmpty()) ModelGroup(stringResource(R.string.picker_recent), recents, selected, onModel, showsProvider = true)
            for (models in groups.values) ModelGroup(models.first().provider, models, selected, onModel)
            if (groups.isEmpty()) Text(stringResource(R.string.picker_empty), style = type.caption,
                color = colors.contentSecondary, textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().padding(12.dp))
            Text(stringResource(R.string.picker_note), style = type.caption, color = colors.contentSecondary,
                modifier = Modifier.padding(horizontal = 16.dp).padding(top = 10.dp))
        }
        footer?.invoke()
    }
}

@Composable
private fun ModelGroup(title: String, models: List<ChatModel>, selected: ChatModel, onModel: (String) -> Unit, showsProvider: Boolean = false) {
    val colors = CoderTheme.colors
    Text(title, style = CoderTheme.type.listSupporting.copy(fontWeight = FontWeight.Medium),
        color = colors.contentSecondary, modifier = Modifier.semantics { heading() }
            .padding(start = 4.dp, top = 18.dp, bottom = 6.dp))
    val shape = RoundedCornerShape(8.dp)
    Column(Modifier.fillMaxWidth().clip(shape).border(1.dp, colors.borderDefault, shape)) {
        models.forEachIndexed { index, model ->
            if (index > 0) HorizontalDivider(color = colors.borderDefault)
            ModelRow(model, if (showsProvider) model.provider else null, model.id == selected.id) { onModel(model.id) }
        }
    }
}

@Composable
private fun ModelRow(model: ChatModel, provider: String?, isSelected: Boolean, onSelect: () -> Unit) {
    val colors = CoderTheme.colors
    Row(
        Modifier.fillMaxWidth()
            .background(if (isSelected) colors.surfaceSelected else Color.Transparent)
            .selectable(isSelected, role = Role.RadioButton, onClick = onSelect)
            .heightIn(min = 64.dp)
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(model.label, style = CoderTheme.type.listTitle, color = colors.contentPrimary)
            if (provider != null) Text(provider, style = CoderTheme.type.listSupporting, color = colors.contentSecondary)
        }
        if (isSelected) {
            Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp), tint = colors.contentPrimary)
        }
    }
}

@Composable
private fun PickerTrigger(
    description: String,
    enabled: Boolean,
    onClick: () -> Unit,
    content: @Composable RowScope.() -> Unit,
) {
    Row(
        Modifier.heightIn(min = 48.dp).widthIn(min = 48.dp)
            .clip(RoundedCornerShape(50))
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .clearAndSetSemantics { contentDescription = description }
            .padding(horizontal = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        content()
    }
}
