package com.coder.agents.ui

import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.input.OffsetMapping
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.input.TransformedText
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.countInvisibleCharacters
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch

private data class Suggestion(val alias: String, val description: String, val option: SkillOption? = null)

@Suppress("DEPRECATION")
internal fun skillStyles(draft: ComposerDraft, background: Color, foreground: Color) = VisualTransformation { input ->
    if (input.text != draft.text || draft.skills.isEmpty()) TransformedText(input, OffsetMapping.Identity)
    else TransformedText(buildAnnotatedString {
        append(input)
        val style = SpanStyle(color = foreground, background = background)
        for (token in draft.skills) addStyle(style, token.start, token.end)
    }, OffsetMapping.Identity)
}

@Composable
internal fun SkillEditor(
    draft: ComposerDraft,
    menu: SkillMenu?,
    commands: Boolean,
    enabled: Boolean,
    focus: FocusRequester,
    modifierEnter: Boolean,
    busy: Boolean = false,
    edit: ((ComposerDraft) -> ComposerDraft) -> Unit,
    projectAction: MutableState<SkillOption?>? = null,
    muted: Boolean = false,
    reload: () -> Unit,
    prompts: List<String>? = null,
    loadPrompts: (suspend () -> List<String>?)? = null,
    sending: Boolean = false,
    onEscape: () -> Boolean = { false },
    minHeight: Dp = editorHeight,
    onSend: (Boolean) -> Unit,
) {
    val context = LocalContext.current
    var input by remember { mutableStateOf(TextFieldValue(draft.text, TextRange(draft.text.length))) }
    val field = if (input.text == draft.text) input else TextFieldValue(draft.text, TextRange(draft.text.length))
    var cycle by remember(enabled, prompts != null, draft.files, draft.skills, draft.comments) {
        mutableStateOf(PromptCycle.idle)
    }
    var focused by remember { mutableStateOf(false) }
    var dismissed by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    var loadingPrompts by remember { mutableStateOf(false) }
    var promptAnswer by remember { mutableStateOf<List<String>?>(null) }
    val caret = field.selection.end
    val trigger = if (!focused || !enabled || dismissed == draft.text || !field.selection.collapsed) null else draft.trigger(caret)
    LaunchedEffect(trigger != null) { if (trigger != null) reload() }
    val open = trigger != null && (menu == null || menu.failed.isNotEmpty() || menu.options.isNotEmpty() || commands && menu.commands.isNotEmpty())
    val query = trigger?.query.orEmpty()
    val compact = stringResource(R.string.command_compact)
    val clear = stringResource(R.string.command_clear)
    val suggestions = remember(open, menu, commands, query, compact, clear) {
        if (open && menu != null) menu.suggestions(commands, query, compact, clear) else emptyList()
    }
    var selected by remember(suggestions) { mutableIntStateOf(0) }
    fun apply(next: ComposerDraft, position: Int) {
        input = TextFieldValue(next.text, TextRange(position.coerceIn(0, next.text.length)))
        edit { it.copy(text = next.text, skills = next.skills, comments = next.comments) }
    }
    fun cyclePrompt(key: Key, history: List<String>? = prompts): Boolean {
        if (history == null || !enabled) return false
        val current = cycle.takeIf { it.value == draft.text } ?: PromptCycle.idle
        val loader = loadPrompts
        if (key == Key.DirectionUp && history.isEmpty() && loader != null &&
            current == PromptCycle.idle && draft.canCyclePrompt) {
            if (!loadingPrompts) {
                loadingPrompts = true
                scope.launch(start = CoroutineStart.UNDISPATCHED) {
                    try {
                        promptAnswer = loader()
                    } finally {
                        loadingPrompts = false
                    }
                }
            }
            return true
        }
        val next = when (key) {
            Key.DirectionUp -> current.up(history, draft)
            Key.DirectionDown -> current.down()
            Key.Escape -> current.escape()
            else -> return false
        }
        val text = next.value ?: next.restore ?: return false
        cycle = if (next.value != null) next else PromptCycle.idle
        dismissed = text
        apply(draft.changed(text), text.length)
        return true
    }
    LaunchedEffect(promptAnswer) {
        val texts = promptAnswer ?: return@LaunchedEffect
        promptAnswer = null
        if (texts.isEmpty() || !focused || !enabled || prompts == null || !draft.canCyclePrompt) {
            return@LaunchedEffect
        }
        cyclePrompt(Key.DirectionUp, texts)
    }
    fun atLimit() = Toast.makeText(context, R.string.skills_limit, Toast.LENGTH_SHORT).show()
    fun insertSkill(from: Int, to: Int, option: SkillOption) {
        val result = draft.insertSkill(from, to, option)
        if (result.atLimit) atLimit()
        apply(result.draft, result.caret)
    }
    fun choose(item: Suggestion) {
        if (trigger == null) return
        if (item.option == null) {
            apply(draft.changed(draft.text.replaceRange(trigger.start, trigger.end, item.alias)), trigger.start + item.alias.length)
        } else insertSkill(trigger.start, trigger.end, item.option)
        dismissed = input.text
    }
    BackHandler(enabled = open) { dismissed = draft.text }
    if (open) {
        SkillList(menu, suggestions, selected, ::choose)
    }
    LaunchedEffect(projectAction?.value) {
        val option = projectAction?.value ?: return@LaunchedEffect
        projectAction.value = null
        if (enabled) {
            insertSkill(field.selection.min, field.selection.max, option)
            focus.requestFocus()
        }
    }
    ChatEditor(field, draft, enabled, focus, modifierEnter, busy, muted, minHeight,
        focusChanged = { focused = it },
        attach = { files ->
            if (sending) Toast.makeText(context, R.string.attach_pending, Toast.LENGTH_SHORT).show()
            else edit { it.copy(files = it.files + files) }
        },
        insert = { text ->
            cycle = PromptCycle.idle
            dismissed = null
            val pasted = field.insertAtSelection(text)
            apply(draft.changed(pasted.text), pasted.selection.end)
        },
        onChange = { value ->
            if (value.text != draft.text) {
                dismissed = null
                cycle = PromptCycle.idle
            }
            val next = draft.changed(value.text)
            val typed = if (value.selection.collapsed) next.closedAlias(draft.text, value.selection.end) else null
            val option = typed?.let { menu?.exact("/${it.query}") }
            if (option != null && !draft.includes(option.skill) && draft.skills.size < maxSkills) {
                val inserted = next.insert(typed, option)
                apply(inserted, typed.start + option.alias.length + 1)
            } else {
                if (option != null && draft.skills.size >= maxSkills && !draft.includes(option.skill)) atLimit()
                input = value
                if (value.text != draft.text) edit { it.changed(value.text) }
            }
        },
        menuKey = { event ->
            when {
                !open -> cyclePrompt(event.key)
                event.key == Key.Escape -> { dismissed = draft.text; true }
                suggestions.isEmpty() -> false
                event.key == Key.DirectionDown -> { selected = (selected + 1) % suggestions.size; true }
                event.key == Key.DirectionUp -> { selected = (selected + suggestions.lastIndex) % suggestions.size; true }
                (event.key == Key.Tab || event.key == Key.Enter) && !event.isShiftPressed && !event.isCtrlPressed && !event.isMetaPressed -> {
                    choose(suggestions[selected]); true
                }
                else -> false
            }
        }, onEscape = onEscape, onSend = onSend)
    val invisible = remember(draft.text) { countInvisibleCharacters(draft.text, file = false) }
    val warning = when {
        invisible > 0 -> pluralStringResource(R.plurals.composer_invisible, invisible, invisible)
        draft.sharedTextRemoved -> stringResource(R.string.composer_shared_text_removed)
        else -> null
    }
    if (warning != null) Text(
        warning,
        style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentWarning,
        modifier = Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite },
    )
}

private fun SkillMenu.suggestions(includeCommands: Boolean, query: String, compact: String, clear: String): List<Suggestion> {
    val builtIns = if (includeCommands) commands.map { command ->
        Suggestion(command.trigger, if (command == ChatCommand.Compact) compact else clear)
    }.filter { it.alias.contains(query, true) || it.description.contains(query, true) }
        .sortedWith(compareBy({ !it.alias.drop(1).startsWith(query, true) }, { !it.alias.contains(query, true) }, { it.alias }))
    else emptyList()
    return builtIns + matches(query).map { Suggestion(it.alias, it.skill.description, it) }
}

@Composable
private fun SkillList(menu: SkillMenu?, suggestions: List<Suggestion>, selected: Int, choose: (Suggestion) -> Unit) {
    val state = rememberLazyListState()
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    LaunchedEffect(selected, suggestions) { if (suggestions.isNotEmpty()) state.scrollToItem(selected) }
    LazyColumn(Modifier.fillMaxWidth().heightIn(max = 180.dp), state = state) {
        itemsIndexed(suggestions) { index, item ->
            val source = item.option?.skill?.source
            if (index == 0 || suggestions[index - 1].option?.skill?.source != source) {
                Text(stringResource(when (source) {
                    null -> R.string.skills_commands
                    SkillSource.Personal -> R.string.skills_personal
                    SkillSource.Organization -> R.string.skills_org
                    SkillSource.Project -> R.string.skills_project
                    SkillSource.Workspace -> R.string.skills_workspace
                }), style = type.label, color = colors.contentSecondary, modifier = Modifier.padding(vertical = 4.dp))
            }
            Column(Modifier.fillMaxWidth().heightIn(min = 48.dp)
                .background(if (index == selected) colors.surfaceSelected else Color.Transparent)
                .clickable(role = Role.Button) { choose(item) }.padding(6.dp)) {
                Text(item.alias, style = type.mono)
                Text(item.description, style = type.caption, color = colors.contentSecondary, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
        if (menu == null) item { Text(stringResource(R.string.skills_loading), style = type.bodySmall) }
        else if (menu.failed.isEmpty() && suggestions.isEmpty()) item { Text(stringResource(R.string.skills_empty), style = type.bodySmall) }
        else for (source in menu.failed) item {
            Text(stringResource(when (source) {
                SkillSource.Personal -> R.string.skills_personal_error
                SkillSource.Organization -> R.string.skills_org_error
                SkillSource.Project -> R.string.skills_project_error
                SkillSource.Workspace -> R.string.skills_workspace_loading
            }), style = type.bodySmall, color = colors.contentDestructive)
        }
    }
}
