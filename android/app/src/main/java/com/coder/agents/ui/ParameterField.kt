package com.coder.agents.ui

import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.*
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.input.*
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.*
import kotlin.math.roundToInt

internal val fieldShape = RoundedCornerShape(12.dp)

// One field of the parameters form: DynamicParameter.tsx's label, its control
// and its diagnostics.
@Composable
internal fun ParameterField(
    form: ParameterValues,
    parameter: FormParameter,
    enabled: Boolean,
    revealed: Boolean,
    modifier: Modifier = Modifier,
    onReveal: () -> Unit,
) {
    val colors = CoderTheme.colors
    val value = form.value(parameter.name)
    fun set(value: String) = form.set(parameter.name, value)
    Column(Modifier.fillMaxWidth().padding(vertical = 12.dp).then(modifier),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp),
                itemVerticalAlignment = Alignment.CenterVertically) {
                Text(buildAnnotatedString {
                    append(parameter.title)
                    if (parameter.required) withStyle(SpanStyle(color = colors.contentDestructive)) { append(" *") }
                }, style = CoderTheme.type.listTitle)
                if (!parameter.mutable) ParameterBadge(R.string.parameters_immutable, colors.contentWarning)
                if (parameter.ephemeral) ParameterBadge(R.string.parameters_ephemeral, colors.contentLink)
                if (form.fixed(parameter.name)) ParameterBadge(R.string.create_preset, colors.contentLink)
                if (form.canUpdate && parameter.missing) ParameterBadge(R.string.parameters_required, colors.contentDestructive)
            }
            if (parameter.description.isNotEmpty()) {
                Text(parameter.description, style = CoderTheme.type.bodySmall, color = colors.contentSecondary)
            }
        }
        val control = if (form.canUpdate) parameter.control else ParameterControl.ReadOnly
        when (control) {
            ParameterControl.Text, ParameterControl.Number, ParameterControl.TextArea ->
                if (!enabled && !parameter.masked) FieldBox(enabled = false) { ValueText(parameter, value) }
                else InputField(parameter, value, enabled, revealed, onReveal, ::set)
            ParameterControl.Dropdown -> ChoiceField(null, parameter.options, parameter.options.firstOrNull { it.value == value },
                { it.name }, Modifier.fillMaxWidth().semantics { contentDescription = parameter.title }, enabled,
                placeholder = parameter.placeholder.ifEmpty { stringResource(R.string.parameters_select) }) { set(it.value) }
            ParameterControl.Radio -> Column(Modifier.selectableGroup()) {
                for (option in parameter.options) OptionRow(option, enabled, Modifier.selectable(option.value == value, enabled,
                    role = Role.RadioButton) { set(option.value) }) { RadioButton(option.value == value, onClick = null, enabled = enabled) }
            }
            ParameterControl.Switch -> Switch(value == "true", { set(it.toString()) },
                Modifier.semantics { contentDescription = parameter.title }, enabled = enabled, colors = coderSwitchColors())
            ParameterControl.Checkbox -> OptionRow(ParameterOption(parameter.label.ifEmpty { parameter.title }, "", ""), enabled,
                Modifier.toggleable(value == "true", enabled, Role.Checkbox) { set(it.toString()) }) {
                Checkbox(value == "true", onCheckedChange = null, enabled = enabled)
            }
            ParameterControl.Slider -> SliderField(parameter, value, enabled, ::set)
            ParameterControl.MultiSelect -> MultiSelectField(form, parameter, enabled)
            ParameterControl.Tags -> TagsField(form, parameter, enabled)
            ParameterControl.Error -> {}
            ParameterControl.ReadOnly -> ValueText(parameter, value)
        }
        if (form.canUpdate) for (diagnostic in parameter.problems) DiagnosticText(diagnostic)
    }
}

@Composable
internal fun ParameterBadge(text: Int, color: Color) {
    val shape = RoundedCornerShape(6.dp)
    Text(stringResource(text), Modifier.border(1.dp, color.copy(alpha = 0.5f), shape).padding(horizontal = 8.dp, vertical = 2.dp),
        style = CoderTheme.type.caption, color = color)
}

@Composable
private fun ValueText(parameter: FormParameter, value: String) {
    val hidden = stringResource(R.string.parameters_hidden_value)
    val shown = parameter.display(value)
    when {
        parameter.masked -> Text("\u2022".repeat(8), Modifier.clearAndSetSemantics { contentDescription = hidden }, style = CoderTheme.type.body)
        shown.isEmpty() -> Text(stringResource(R.string.parameters_no_value), style = CoderTheme.type.body,
            color = CoderTheme.colors.contentSecondary)
        else -> Text(shown, style = CoderTheme.type.body)
    }
}

@Composable
private fun FieldBox(enabled: Boolean, modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Box(Modifier.fillMaxWidth().alpha(if (enabled) 1f else 0.6f).clip(fieldShape)
        .border(1.dp, CoderTheme.colors.borderControl, fieldShape).then(modifier).heightIn(min = 56.dp)
        .padding(horizontal = 16.dp, vertical = 8.dp), contentAlignment = Alignment.CenterStart) { content() }
}

@Composable
internal fun fieldColors() = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = CoderTheme.colors.borderControl,
    focusedBorderColor = CoderTheme.colors.contentLink)

@Suppress("DEPRECATION")
@Composable
private fun InputField(parameter: FormParameter, value: String, enabled: Boolean, revealed: Boolean, onReveal: () -> Unit,
    onChange: (String) -> Unit) {
    val area = parameter.control == ParameterControl.TextArea
    val hidden = parameter.masked && !revealed
    OutlinedTextField(value, onChange, Modifier.fillMaxWidth().semantics { contentDescription = parameter.title }, enabled = enabled,
        placeholder = if (parameter.placeholder.isEmpty()) null else ({ Text(parameter.placeholder) }),
        textStyle = CoderTheme.type.body, singleLine = !area, minLines = if (area) 3 else 1,
        visualTransformation = if (hidden) PasswordVisualTransformation() else VisualTransformation.None,
        // A number keyboard may have no minus sign.
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = when {
            parameter.masked -> KeyboardType.Password
            parameter.control == ParameterControl.Number && (parameter.min ?: -1) >= 0 -> KeyboardType.Decimal
            else -> KeyboardType.Text
        }),
        trailingIcon = if (!parameter.masked) null else ({
            IconToggleButton(revealed, onCheckedChange = { onReveal() }) {
                Icon(painterResource(R.drawable.ic_eye),
                    stringResource(if (revealed) R.string.parameters_hide_value else R.string.parameters_show_value))
            }
        }),
        shape = fieldShape, colors = fieldColors())
}

@Composable
private fun OptionRow(option: ParameterOption, enabled: Boolean, modifier: Modifier, control: @Composable () -> Unit) {
    Row(modifier.fillMaxWidth().heightIn(min = 48.dp).alpha(if (enabled) 1f else 0.6f),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        control()
        Column {
            Text(option.name, style = CoderTheme.type.body)
            if (option.description.isNotEmpty()) {
                Text(option.description, style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
            }
        }
    }
}

@Composable
private fun SliderField(parameter: FormParameter, value: String, enabled: Boolean, onChange: (String) -> Unit) {
    val min = parameter.min ?: 0
    val max = maxOf(parameter.max ?: 100, min + 1)
    val current = (value.toFloatOrNull() ?: min.toFloat()).coerceIn(min.toFloat(), max.toFloat())
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        val slider = remember(min, max) { SliderState(current, trackRange = min.toFloat()..max.toFloat()) }
        slider.value = current
        Slider(slider, { onChange(it.roundToInt().toString()) }, Modifier.weight(1f).sliderName(parameter.title), enabled)
        Text(value.ifEmpty { min.toString() }, style = CoderTheme.type.listTitle)
    }
}

@Composable
private fun ValueChip(name: String, enabled: Boolean, onRemove: () -> Unit) {
    val remove = stringResource(R.string.parameters_remove, name)
    // The chip is 32 dp high inside a 48 dp target.
    Box(Modifier.heightIn(min = 48.dp).then(if (enabled) Modifier.clickable(onClickLabel = remove, role = Role.Button, onClick = onRemove)
        else Modifier), contentAlignment = Alignment.Center) {
        Surface(shape = RoundedCornerShape(8.dp), color = CoderTheme.colors.surfaceTertiary) {
            Row(Modifier.heightIn(min = 32.dp).padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(name, Modifier.weight(1f, fill = false), style = CoderTheme.type.bodySmall)
                if (enabled) Icon(painterResource(R.drawable.ic_cross), remove, Modifier.size(16.dp), tint = CoderTheme.colors.contentSecondary)
            }
        }
    }
}

// MultiSelectCombobox (DynamicParameter.tsx:347-395). A value that is no option
// keeps a chip with the value itself.
@Composable
private fun MultiSelectField(form: ParameterValues, parameter: FormParameter, enabled: Boolean) {
    var picking by remember { mutableStateOf(false) }
    val chosen = form.list(parameter.name)
    FieldBox(enabled, if (enabled) Modifier.clickable(onClickLabel = stringResource(R.string.parameters_select), role = Role.DropdownList) { picking = true }
        else Modifier) {
        if (chosen.isEmpty()) Text(parameter.placeholder.ifEmpty { stringResource(R.string.parameters_select) },
            style = CoderTheme.type.body, color = CoderTheme.colors.contentSecondary)
        else FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (value in chosen) ValueChip(parameter.optionName(value), enabled) { form.toggle(parameter.name, value) }
        }
    }
    if (picking && enabled) AgentSheet(onDismissRequest = { picking = false },
        modifier = Modifier.semantics { paneTitle = parameter.title }) {
        var search by remember { mutableStateOf("") }
        val options = parameter.options.filter { it.name.contains(search.trim(), ignoreCase = true) }
        Text(parameter.title, Modifier.padding(horizontal = 16.dp).semantics { heading() }, style = CoderTheme.type.heading)
        SearchField(search, { search = it }, stringResource(R.string.parameters_search), Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
        LazyColumn(contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 16.dp)) {
            if (options.isEmpty()) item { Text(stringResource(R.string.parameters_no_results), style = CoderTheme.type.bodySmall) }
            items(options, key = { it.value }) { option ->
                val checked = option.value in chosen
                OptionRow(option, enabled = true, Modifier.toggleable(checked, role = Role.Checkbox) { form.toggle(parameter.name, option.value) }) {
                    Checkbox(checked, onCheckedChange = null)
                }
            }
        }
    }
}

// TagInput.tsx: "," and Done add the typed tag, and so does leaving the field.
// Backspace in the empty field takes the last tag back to edit it.
@Composable
private fun TagsField(form: ParameterValues, parameter: FormParameter, enabled: Boolean) {
    val name = parameter.name
    val tags = form.list(name)
    val draft = form.drafts[name].orEmpty()
    if (tags.isNotEmpty()) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (tag in tags) ValueChip(tag, enabled) { form.toggle(name, tag) }
    } else if (!enabled) ValueText(parameter, "")
    if (!enabled) return
    OutlinedTextField(draft, { form.draft(name, it) },
        Modifier.fillMaxWidth().semantics { contentDescription = parameter.title }
            .onFocusChanged { if (!it.isFocused) form.commitDraft(name) }
            .onPreviewKeyEvent {
                if (it.key != Key.Backspace || it.type != KeyEventType.KeyDown || draft.isNotEmpty() || tags.isEmpty()) false
                else { form.toggle(name, tags.last()); form.draft(name, tags.last()); true }
            },
        singleLine = true, textStyle = CoderTheme.type.body, supportingText = { Text(stringResource(R.string.parameters_tags_hint)) },
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Done),
        keyboardActions = KeyboardActions(onDone = { form.commitDraft(name) }), shape = fieldShape, colors = fieldColors())
}
