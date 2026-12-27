package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.*
import kotlinx.coroutines.launch

@Composable
internal fun CreateWorkspacePage(creator: WorkspaceCreator, openLink: (String) -> Unit, onCreated: (Workspace) -> Unit) {
    BackHandler { creator.back() }
    val form = creator.form
    if (form == null) TemplateList(creator)
    else key(form) { CreateForm(creator, form, openLink, onCreated) }
}

@Composable
private fun TemplateList(creator: WorkspaceCreator) {
    val templates = creator.templates
    val failure = templates.failure
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val scope = rememberCoroutineScope()
    var query by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(lifecycle) { lifecycle.repeatOnStart { templates.refresh() } }
    SettingsPage(R.string.create_choose, onBack = creator::back) {
        SearchField(query, { query = it }, stringResource(R.string.create_search), Modifier)
        val rows = templates.of(creator.organization)
        when {
            rows == null && failure != null -> WorkspaceError(failure, retry = { scope.launch { templates.refresh() } })
            rows == null -> CoderSpinner()
            rows.isEmpty() -> Text(stringResource(R.string.create_none), style = CoderTheme.type.body, color = CoderTheme.colors.contentSecondary)
            rows.none { it.matches(query) } -> Text(stringResource(R.string.create_no_match), style = CoderTheme.type.body, color = CoderTheme.colors.contentSecondary)
            else -> SettingsGroup {
                rows.filter { it.matches(query) }.forEachIndexed { index, template ->
                    if (index > 0) HorizontalDivider(color = CoderTheme.colors.borderDefault)
                    TemplateRow(template, creator::choose)
                }
            }
        }
    }
}

@Composable
private fun TemplateRow(template: CreatableTemplate, choose: (CreatableTemplate) -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Row(Modifier.clickable(role = Role.Button, onClick = { choose(template) }).fillMaxWidth().heightIn(min = 64.dp)
        .padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        IconTile(template.title, template.icon, size = 40.dp)
        Column(Modifier.weight(1f)) {
            if (template.deprecated) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp), itemVerticalAlignment = Alignment.CenterVertically) {
                Text(template.title, style = type.listTitle)
                ParameterBadge(R.string.create_deprecated, colors.contentWarning)
            } else Text(template.title, style = type.listTitle)
            val developers = if (template.developers <= 0) stringResource(R.string.create_no_developers)
                else pluralStringResource(R.plurals.create_developers, template.developers, template.developers)
            Text(developers, style = type.bodySmall, color = colors.contentSecondary)
        }
    }
}

@Composable
private fun CreateForm(creator: WorkspaceCreator, form: CreateWorkspaceForm, openLink: (String) -> Unit, onCreated: (Workspace) -> Unit) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val scope = rememberCoroutineScope()
    val topPosition = remember { BringIntoViewRequester() }
    val namePosition = remember { BringIntoViewRequester() }
    val nameFocus = remember { FocusRequester() }
    val signInPosition = remember { BringIntoViewRequester() }
    val parameterPosition = remember { BringIntoViewRequester() }
    form.created?.let { created -> LaunchedEffect(created) { onCreated(created) } }
    LaunchedEffect(lifecycle, form) { lifecycle.repeatOnStart { form.refreshSignIns() } }
    SettingsPage(R.string.create_title, onBack = creator::back) {
        val failure = form.failure
        if (failure != null) {
            WorkspaceError(failure, retry = form::load)
            InDashboard(form, openLink)
            return@SettingsPage
        }
        if (!form.loaded) {
            CoderSpinner()
            return@SettingsPage
        }
        val blocker = form.blocker
        val template = form.template
        TemplateHeader(template)
        if (template.classic) Text(stringResource(R.string.create_classic), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentWarning)
        val evaluationFailure = form.evaluationFailure
        if (evaluationFailure != null || form.diagnostics.isNotEmpty()) {
            Column(Modifier.fillMaxWidth().bringIntoViewRequester(topPosition),
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (evaluationFailure != null) FailureNote(evaluationFailure, stringResource(R.string.parameters_evaluate_failed))
                for (diagnostic in form.diagnostics) NoteCard(diagnosticColor(diagnostic)) { DiagnosticText(diagnostic) }
            }
        }
        NameField(form, namePosition, nameFocus)
        val signInId = (blocker as? Blocker.SignIn)?.id
        if (form.signIns.isNotEmpty()) SignIns(form, openLink, signInId, signInPosition)
        if (form.presets.isNotEmpty()) Presets(form)
        val parameterName = when (blocker) {
            is Blocker.Missing -> blocker.name
            is Blocker.Invalid -> blocker.name
            else -> null
        }
        if (form.rows.isNotEmpty()) {
            FormHeading(stringResource(R.string.create_parameters))
            Text(stringResource(R.string.create_parameters_detail), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
            ParameterFields(form, form.rows, enabled = !form.submitting, target = parameterName, position = parameterPosition)
        }
        val submitFailure = form.submitFailure
        if (submitFailure != null) FailureNote(submitFailure, stringResource(R.string.create_failed))
        Button(onClick = { form.submit() }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp), enabled = form.canSubmit) {
            if (form.submitting) {
                CoderSpinner(size = 16.dp)
                Spacer(Modifier.width(8.dp))
            }
            Text(stringResource(if (form.submitting) R.string.create_submitting else R.string.create_submit), style = CoderTheme.type.button)
        }
        CreateBlockerLine(blocker, form.slow) { current ->
            scope.launch {
                when (current) {
                    Blocker.Check, Blocker.Form -> topPosition.bringIntoView()
                    Blocker.NoName, Blocker.BadName -> {
                        namePosition.bringIntoView()
                        nameFocus.requestFocus()
                    }
                    is Blocker.SignIn -> signInPosition.bringIntoView()
                    is Blocker.Missing, is Blocker.Invalid -> parameterPosition.bringIntoView()
                }
            }
        }
        InDashboard(form, openLink)
    }
}

@Composable
private fun CreateBlockerLine(blocker: Blocker?, slow: Boolean, onClick: (Blocker) -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val current = blocker
    val format = noticeFormat(LocalContext.current)
    val clickable = if (!slow && current != null) Modifier.clickable(role = Role.Button) { onClick(current) } else Modifier
    Box(Modifier.fillMaxWidth().heightIn(min = 48.dp).then(clickable), contentAlignment = Alignment.Center) {
        if (slow) {
            Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
                horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                CoderSpinner(size = 16.dp)
                Spacer(Modifier.width(8.dp))
                Text(stringResource(R.string.create_checking), style = type.bodySmall, color = colors.contentSecondary,
                    textAlign = TextAlign.Center, maxLines = 1)
            }
        } else if (current != null) {
            Text(blockerText(current, format),
                Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite },
                style = type.bodySmall, color = colors.contentSecondary, textAlign = TextAlign.Center, maxLines = 1)
        }
    }
}

@Composable
private fun TemplateHeader(template: CreatableTemplate) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        IconTile(template.title, template.icon, size = 40.dp)
        Column(Modifier.weight(1f)) {
            Text(template.title, style = CoderTheme.type.listTitle)
            if (template.description.isNotEmpty()) Text(template.description, style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
        }
    }
}

@Composable
private fun NameField(
    form: CreateWorkspaceForm,
    position: BringIntoViewRequester? = null,
    focus: FocusRequester? = null,
) {
    val problem = nameProblem(form.name)
    val message = problem?.let { stringResource(when (it) {
        NameProblem.Characters -> R.string.create_name_characters
        NameProblem.TooLong -> R.string.create_name_long
    }) }
    val modifier = Modifier.fillMaxWidth()
        .then(position?.let { Modifier.bringIntoViewRequester(it) } ?: Modifier)
        .then(focus?.let { Modifier.focusRequester(it) } ?: Modifier)
    OutlinedTextField(form.name, { form.name = it.trim() }, modifier, enabled = !form.submitting,
        singleLine = true, label = { Text(stringResource(R.string.create_name)) }, textStyle = CoderTheme.type.body,
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, capitalization = KeyboardCapitalization.None),
        shape = fieldShape, colors = fieldColors(), isError = problem != null,
        supportingText = if (message == null) null else ({ Text(message) }))
    TextButton(onClick = form::useSuggestion, enabled = !form.submitting) {
        Text(stringResource(R.string.create_name_suggestion, form.suggestion))
    }
}

@Composable
private fun SignIns(
    form: CreateWorkspaceForm,
    openLink: (String) -> Unit,
    target: String? = null,
    position: BringIntoViewRequester? = null,
) {
    FormHeading(stringResource(R.string.create_sign_ins))
    Text(stringResource(R.string.create_sign_ins_detail), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
    SettingsGroup {
        form.signIns.forEachIndexed { index, signIn ->
            if (index > 0) HorizontalDivider(color = CoderTheme.colors.borderDefault)
            SignInRow(form, signIn, openLink, if (signIn.id == target) position else null)
        }
    }
}

@Composable
private fun SignInRow(
    form: CreateWorkspaceForm,
    signIn: TemplateSignIn,
    openLink: (String) -> Unit,
    position: BringIntoViewRequester? = null,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val signInDescription = stringResource(R.string.create_sign_in_with, signIn.name)
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .then(position?.let { Modifier.bringIntoViewRequester(it) } ?: Modifier),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        IconTile(signIn.name, signIn.icon, size = 24.dp)
        FlowRow(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp), itemVerticalAlignment = Alignment.CenterVertically) {
            Text(signIn.name, style = type.listTitle)
            if (!signIn.done && !signIn.optional) ParameterBadge(R.string.parameters_required, colors.contentWarning)
        }
        if (signIn.done) Text(stringResource(R.string.create_signed_in), style = type.bodySmall, color = colors.contentSecondary)
        else {
            when (form.waits[signIn.id]) {
                SignInWait.Waiting -> CoderSpinner(size = 16.dp, label = stringResource(R.string.create_sign_in_waiting))
                SignInWait.Abandoned -> IconButton(onClick = { form.awaitSignIn(signIn.id) }) {
                    Icon(painterResource(R.drawable.ic_git_refresh), stringResource(R.string.create_sign_in_check, signIn.name))
                }
                null -> {}
            }
            OutlinedButton(onClick = {
                openLink(signIn.url)
                form.awaitSignIn(signIn.id)
            }, enabled = !form.submitting, modifier = Modifier.semantics {
                contentDescription = signInDescription
            }) { Text(stringResource(R.string.create_sign_in)) }
        }
    }
}

@Composable
private fun Presets(form: CreateWorkspaceForm) {
    val selected = form.presets.firstOrNull { it.id == form.presetId }
    ChoiceField(stringResource(R.string.create_preset), listOf(null) + form.presets, selected, text = { preset ->
        if (preset == null) stringResource(R.string.create_preset_none)
        else if (preset.default) stringResource(R.string.create_preset_default, preset.name) else preset.name
    }, enabled = !form.submitting, placeholder = stringResource(R.string.create_preset_none)) { form.choosePreset(it?.id) }
    if (selected != null && selected.description.isNotEmpty()) Text(selected.description,
        style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
    if (form.parameters.any { form.fixed(it.name) }) {
        SwitchRow(stringResource(R.string.create_preset_show), form.showsPreset) { form.showsPreset = it }
    }
}

@Composable
private fun FormHeading(text: String) {
    Text(text, Modifier.semantics { heading() }, style = CoderTheme.type.listTitle)
}

@Composable
private fun ColumnScope.InDashboard(form: CreateWorkspaceForm, openLink: (String) -> Unit) {
    SettingsGroup {
        DetailLink(stringResource(R.string.create_dashboard), { openLink(form.dashboard.toString()) },
            icon = { DetailIcon(R.drawable.ic_external) }) {}
    }
    val control = form.parameters.any { it.control == ParameterControl.ReadOnly }
    Text(stringResource(if (control) R.string.create_dashboard_control else R.string.create_dashboard_detail),
        style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
}
