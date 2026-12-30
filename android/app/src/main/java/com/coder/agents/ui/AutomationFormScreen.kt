package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.background
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.automations.*
import com.coder.agents.chats.ChatSummary
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.Organization
import java.time.Instant
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

internal fun automationFormProblemText(problem: FormProblem): Int = when (problem) {
    FormProblem.NameMissing -> R.string.automations_form_name_required
    FormProblem.NameLong -> R.string.automations_form_name_too_long
    FormProblem.PromptMissing -> R.string.automations_form_prompt_required
    FormProblem.PromptLong -> R.string.automations_form_prompt_too_long
    FormProblem.ZeroCharacter -> R.string.automations_form_zero_character
    FormProblem.DaysMissing -> R.string.automations_form_days_required
    FormProblem.FiveFields -> R.string.automations_form_five_fields
    FormProblem.ZoneMissing -> R.string.automations_form_zone_required
    FormProblem.ModelMissing -> R.string.automations_form_model_required
    FormProblem.ChatMissing -> R.string.automations_form_chat_required
    FormProblem.OrganizationMissing -> R.string.automations_form_organization_required
}

internal val automationFormFieldOrder = listOf(
    FormField.Name,
    FormField.Prompt,
    FormField.Organization,
    FormField.Schedule,
    FormField.Zone,
    FormField.Model,
    FormField.Project,
    FormField.Chat,
)

internal fun automationFormFieldLabel(field: FormField): Int = when (field) {
    FormField.Name -> R.string.automations_form_name
    FormField.Prompt -> R.string.automations_form_prompt
    FormField.Organization -> R.string.automations_form_organization
    FormField.Schedule -> R.string.automations_form_schedule
    FormField.Zone -> R.string.schedule_zone
    FormField.Model -> R.string.automations_model
    FormField.Project -> R.string.automations_project
    FormField.Chat -> R.string.automations_form_existing_chat
}

internal fun firstAutomationFormProblem(
    problems: Map<FormField, FormProblem>,
    kind: AutomationKind = AutomationKind.Schedule,
): FormField? {
    val fields = if (kind == AutomationKind.Schedule) automationFormFieldOrder else listOf(FormField.Name, FormField.Prompt)
    return fields.firstOrNull { problems.containsKey(it) }
}

internal fun automationScheduleCustom(entry: ScheduleEntry): ScheduleEntry =
    if (entry.custom) entry else entry.copy(custom = true, text = entry.cron)

internal fun automationScheduleDays(entry: ScheduleEntry): ScheduleEntry {
    if (!entry.custom) return entry
    val parsed = ScheduleEntry.of(entry.text)
    return if (parsed.custom) entry.copy(custom = false, text = "") else parsed
}

internal fun automationFormChoiceText(
    id: String?,
    savedName: String?,
    loadedNames: Map<String, String>,
    empty: Int,
    untitled: Int? = null,
): AutomationReportText {
    val selectedId = id?.takeIf { it.isNotBlank() } ?: return AutomationReportText(empty)
    val loaded = if (loadedNames.containsKey(selectedId)) loadedNames.getValue(selectedId) else null
    val name = loaded ?: savedName
    return when {
        name == null -> AutomationReportText(R.string.automations_not_available)
        name.isBlank() && untitled != null -> AutomationReportText(untitled)
        name.isBlank() -> AutomationReportText(R.string.automations_not_available)
        else -> AutomationReportText(R.string.automations_form_choice_name, listOf(name))
    }
}

internal fun automationFormChoiceTextForState(
    id: String?,
    savedName: String?,
    loadedNames: Map<String, String>,
    empty: Int,
    loaded: Boolean,
    failed: Boolean = false,
    untitled: Int? = null,
): AutomationReportText? {
    val selectedId = id?.takeIf { it.isNotBlank() }
    val known = selectedId != null && (loadedNames.containsKey(selectedId) || savedName != null)
    if (failed && !known) return null
    if (selectedId != null && !loaded && !known) return null
    return automationFormChoiceText(id, savedName, loadedNames, empty, untitled)
}

internal fun automationCreateConfirmation(
    unsureCreate: Boolean,
    problems: Map<FormField, FormProblem>,
): Boolean = unsureCreate && problems.isEmpty()

internal fun automationFormResultText(
    result: SaveResult?,
    creating: Boolean,
    name: String,
): AutomationReportText? = when (result) {
    null, is SaveResult.Saved -> null
    is SaveResult.NotSaved -> {
        val server = listOfNotNull(result.message?.ifBlank { null }, result.detail?.ifBlank { null })
            .joinToString(" ")
        if (server.isNotEmpty()) AutomationReportText(R.string.automations_report_server_message, listOf(server))
        else AutomationReportText(if (creating) R.string.automations_form_create_failed else R.string.automations_form_save_failed)
    }
    SaveResult.CannotEdit -> AutomationReportText(R.string.automations_form_cannot_edit)
    SaveResult.NotYet -> AutomationReportText(R.string.automations_form_not_yet)
    SaveResult.MayExist -> AutomationReportText(R.string.automations_form_may_exist)
    SaveResult.Lost -> AutomationReportText(R.string.automations_form_lost)
    SaveResult.Gone -> AutomationReportText(R.string.automations_report_gone, listOf(name))
    SaveResult.Unavailable -> AutomationReportText(R.string.automations_unavailable)
}

@Composable
internal fun AutomationFormScreen(
    editor: AutomationEditor,
    choices: AutomationChoices,
    organizations: List<Organization>,
    automation: Automation?,
    online: Boolean,
    onClose: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    val form = editor.form
    val kind = editor.edited?.kind ?: AutomationKind.Schedule
    val creating = editor.creating
    val editable = !editor.saving
    val targetKnown = form.targetKnown && (editor.edited?.targetKnown != false)
    var showProblems by rememberSaveable(editor) { mutableStateOf(false) }
    var confirmDiscard by rememberSaveable(editor) { mutableStateOf(false) }
    var confirmCreate by rememberSaveable(editor) { mutableStateOf(false) }
    var organizationAttempt by remember { mutableIntStateOf(0) }
    val fieldRequesters = remember(editor) {
        FormField.entries.associateWith { BringIntoViewRequester() }
    }

    fun fieldModifier(field: FormField): Modifier =
        Modifier.bringIntoViewRequester(fieldRequesters.getValue(field))

    fun close() {
        if (editor.saving) return
        if (editor.changed) confirmDiscard = true else onClose()
    }

    fun save(confirmed: Boolean = false) {
        if (!online || !editable || !editor.changed) return
        val problems = editor.problems
        if (problems.isNotEmpty()) {
            confirmCreate = false
            showProblems = true
            val first = firstAutomationFormProblem(problems, kind)
            if (first != null) scope.launch { fieldRequesters.getValue(first).bringIntoView() }
        } else if (!confirmed && creating &&
            automationCreateConfirmation(editor.unsureCreate, problems)
        ) {
            confirmCreate = true
        } else {
            confirmCreate = false
            editor.save()
        }
    }

    BackHandler(onBack = ::close)
    LaunchedEffect(editor, creating, online, organizationAttempt) {
        if (creating && online) choices.loadOrganizations()
    }

    val organizationState = choices.organizations
    val allowedOrganizations = (organizationState as? Choices.Loaded)?.items?.map { allowed ->
        organizations.firstOrNull { it.id == allowed.id } ?: allowed
    }.orEmpty()
    LaunchedEffect(editor, creating, allowedOrganizations.map { it.id }) {
        if (creating && allowedOrganizations.isNotEmpty() && editor.form.organization !in allowedOrganizations.map { it.id }) {
            editor.form = editor.form.inOrganization(allowedOrganizations.first().id)
        }
    }
    LaunchedEffect(editor, form.organization, kind, online, targetKnown) {
        if (online && kind == AutomationKind.Schedule && targetKnown && form.organization.isNotBlank()) {
            choices.loadTarget(form.organization)
        }
    }

    val canAttemptSave = online && editable && editor.changed && (!creating ||
        organizationState is Choices.Loaded && allowedOrganizations.isNotEmpty())
    SettingsPage(
        title = if (creating) R.string.automations_form_new_title else R.string.automations_form_edit_title,
        onBack = ::close,
        keyboardPadding = true,
        actions = {
            Button(onClick = { save() }, enabled = canAttemptSave, modifier = Modifier.padding(end = 8.dp)) {
                if (editor.saving) CoderSpinner(size = 16.dp, label = null)
                else Text(stringResource(if (creating) R.string.automations_form_create else R.string.automations_form_save))
            }
        },
        outsideContent = {
            if (creating) {
                Text(stringResource(R.string.automations_form_new_detail), style = CoderTheme.type.bodySmall,
                    color = CoderTheme.colors.contentSecondary)
            }
            if (!online) {
                Text(stringResource(R.string.offline_action), style = CoderTheme.type.bodySmall,
                    color = CoderTheme.colors.contentSecondary)
            }
            val result = editor.result
            val message = automationFormResultText(result, creating, automation?.name ?: form.name)
            if (result != null && message != null) {
                AutomationFormReport(result, message)
            }
        },
    ) {
        when {
            creating && online && organizationState is Choices.Loading -> {
                Box(Modifier.fillMaxWidth().padding(vertical = 32.dp), contentAlignment = Alignment.Center) {
                    CoderSpinner()
                }
            }
            creating && online && organizationState is Choices.Failed -> {
                AutomationError(stringResource(R.string.automations_form_load_failed)) {
                    organizationAttempt++
                }
            }
            creating && online && allowedOrganizations.isEmpty() -> {
                Text(stringResource(R.string.automations_form_no_permission), style = CoderTheme.type.body)
            }
            else -> {
                AutomationIdentityFields(editor, allowedOrganizations, creating, editable, showProblems, ::fieldModifier)
                if (kind == AutomationKind.Schedule) {
                    AutomationScheduleFields(editor, editable, showProblems, ::fieldModifier)
                    if (targetKnown) {
                        AutomationTargetFields(editor, choices, automation, online, editable, showProblems, ::fieldModifier)
                    } else {
                        AutomationUnknownTargetFields()
                    }
                } else {
                    AutomationEventDetails(automation)
                }
            }
        }
    }
    if (confirmDiscard) DiscardDialog(onDiscard = onClose) { confirmDiscard = false }
    if (confirmCreate && creating && editor.unsureCreate) {
        AlertDialog(
            onDismissRequest = { confirmCreate = false },
            title = {
                Text(
                    stringResource(R.string.automations_form_create_again, form.name.trim()),
                    style = CoderTheme.type.heading,
                )
            },
            text = {
                Text(stringResource(R.string.automations_form_create_may_exist), style = CoderTheme.type.body)
            },
            confirmButton = {
                TextButton(onClick = {
                    confirmCreate = false
                    save(confirmed = true)
                }) {
                    Text(stringResource(R.string.automations_form_create))
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmCreate = false }) {
                    Text(stringResource(android.R.string.cancel))
                }
            },
        )
    }
}

@Composable
private fun AutomationIdentityFields(
    editor: AutomationEditor,
    organizations: List<Organization>,
    creating: Boolean,
    enabled: Boolean,
    showProblems: Boolean,
    fieldModifier: (FormField) -> Modifier,
) {
    val form = editor.form
    Column(Modifier.fillMaxWidth().then(fieldModifier(FormField.Name)), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        AutomationTextField(
            value = form.name,
            onValueChange = { editor.form = form.copy(name = it) },
            label = R.string.automations_form_name,
            placeholder = R.string.automations_form_name_placeholder,
            enabled = enabled,
            error = automationFormFieldError(editor, FormField.Name, showProblems),
            modifier = Modifier.fillMaxWidth(),
        )
    }
    Column(Modifier.fillMaxWidth().then(fieldModifier(FormField.Prompt)), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        AutomationTextField(
            value = form.prompt,
            onValueChange = { editor.form = form.copy(prompt = it) },
            label = R.string.automations_form_prompt,
            placeholder = R.string.automations_form_prompt_placeholder,
            enabled = enabled,
            error = automationFormFieldError(editor, FormField.Prompt, showProblems),
            minLines = 5,
            singleLine = false,
            modifier = Modifier.fillMaxWidth(),
        )
    }
    if (creating && organizations.size > 1) {
        val current = organizations.firstOrNull { it.id == form.organization } ?: organizations.first()
        Column(Modifier.fillMaxWidth().then(fieldModifier(FormField.Organization))) {
            ChoiceField(
                label = stringResource(R.string.automations_form_organization),
                options = organizations,
                current = current,
                text = { it.name },
                enabled = enabled,
                modifier = Modifier.fillMaxWidth(),
                onSelect = { editor.form = editor.form.inOrganization(it.id) },
            )
            AutomationFormError(automationFormFieldError(editor, FormField.Organization, showProblems))
        }
    }
}

@Composable
private fun AutomationScheduleFields(
    editor: AutomationEditor,
    enabled: Boolean,
    showProblems: Boolean,
    fieldModifier: (FormField) -> Modifier,
) {
    val form = editor.form
    val schedule = form.schedule
    var pickingTime by rememberSaveable(editor) { mutableStateOf(false) }
    var pickingZone by rememberSaveable(editor) { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().then(fieldModifier(FormField.Schedule))) {
        ScheduleSection(R.string.automations_form_schedule, null) {
            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                ChoiceField(
                    label = null,
                    options = listOf(ScheduleChoice.Days, ScheduleChoice.Custom),
                    current = if (schedule.custom) ScheduleChoice.Custom else ScheduleChoice.Days,
                    text = { stringResource(if (it == ScheduleChoice.Custom) R.string.automations_form_custom else R.string.automations_form_days_and_time) },
                    enabled = enabled,
                    modifier = Modifier.fillMaxWidth(),
                    onSelect = { choice ->
                        val next = if (choice == ScheduleChoice.Custom) automationScheduleCustom(schedule) else automationScheduleDays(schedule)
                        editor.form = form.copy(schedule = next)
                    },
                )
                if (schedule.custom) {
                    AutomationTextField(
                        value = schedule.text,
                        onValueChange = { editor.form = form.copy(schedule = schedule.copy(text = it)) },
                        label = R.string.automations_form_expression,
                        placeholder = R.string.automations_form_cron_placeholder,
                        enabled = enabled,
                        error = automationFormFieldError(editor, FormField.Schedule, showProblems),
                        supporting = R.string.automations_form_cron_help,
                        modifier = Modifier.fillMaxWidth(),
                    )
                } else {
                    ScheduleDayChips(schedule.days, enabled = enabled) { days ->
                        editor.form = form.copy(schedule = schedule.copy(days = days))
                    }
                    AutomationFormError(automationFormFieldError(editor, FormField.Schedule, showProblems))
                }
                SettingsGroup {
                    if (!schedule.custom) {
                        ValueRow(
                            title = R.string.automations_form_time,
                            value = timeText(schedule.time),
                            enabled = enabled,
                            selected = true,
                            showChevron = true,
                        ) { pickingTime = true }
                        HorizontalDivider(color = CoderTheme.colors.borderDefault)
                    }
                    ValueRow(
                        title = R.string.schedule_zone,
                        value = form.zone.ifBlank { stringResource(R.string.automations_form_choose_zone) },
                        enabled = enabled,
                        selected = form.zone.isNotBlank(),
                        showChevron = true,
                        modifier = Modifier.then(fieldModifier(FormField.Zone)),
                    ) { pickingZone = true }
                    AutomationFormError(automationFormFieldError(editor, FormField.Zone, showProblems))
                }
            }
        }
    }
    if (pickingTime && enabled) {
        TimeDialog(schedule.time, { pickingTime = false }) { time ->
            pickingTime = false
            editor.form = form.copy(schedule = schedule.copy(time = time))
        }
    }
    if (pickingZone && enabled) {
        ZonePicker(form.zone, { pickingZone = false }) { zone ->
            pickingZone = false
            editor.form = form.copy(zone = zone)
        }
    }
}

private enum class ScheduleChoice { Days, Custom }

@Composable
private fun AutomationUnknownTargetFields() {
    ScheduleSection(R.string.automations_form_target, null) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 4.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(stringResource(R.string.automations_unknown_target), style = CoderTheme.type.body)
            Text(
                stringResource(R.string.automations_form_unknown_target_locked),
                style = CoderTheme.type.bodySmall,
                color = CoderTheme.colors.contentSecondary,
            )
        }
    }
}

@Composable
private fun AutomationTargetFields(
    editor: AutomationEditor,
    choices: AutomationChoices,
    automation: Automation?,
    online: Boolean,
    enabled: Boolean,
    showProblems: Boolean,
    fieldModifier: (FormField) -> Modifier,
) {
    val scope = rememberCoroutineScope()
    val form = editor.form
    var modelOpen by rememberSaveable(editor) { mutableStateOf(false) }
    var projectOpen by rememberSaveable(editor) { mutableStateOf(false) }
    var chatOpen by rememberSaveable(editor) { mutableStateOf(false) }
    var chatSearch by rememberSaveable(editor) { mutableStateOf("") }

    LaunchedEffect(chatOpen, chatSearch, form.organization, form.mode, online) {
        if (chatOpen && online && form.mode == TargetMode.ExistingChat) {
            delay(300)
            choices.loadChats(form.organization, chatSearch)
        }
    }
    LaunchedEffect(enabled) {
        if (!enabled) {
            modelOpen = false
            projectOpen = false
            chatOpen = false
        }
    }

    ScheduleSection(R.string.automations_form_target, null) {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            ChoiceField(
                label = null,
                options = TargetMode.entries.toList(),
                current = form.mode,
                text = { stringResource(if (it == TargetMode.NewChat) R.string.automations_form_new_chat else R.string.automations_form_existing_chat) },
                enabled = enabled,
                modifier = Modifier.fillMaxWidth(),
                onSelect = { editor.form = form.copy(mode = it) },
            )
            when (form.mode) {
                TargetMode.NewChat -> {
                    val modelState = choices.models
                    val models = (modelState as? Choices.Loaded)?.items.orEmpty()
                    val selectedModel = models.firstOrNull { it.id == form.model }
                    val modelNames = models.associate { it.id to it.label }
                    val modelText = automationFormChoiceTextForState(
                        form.model, null, modelNames, R.string.automations_form_choose_model,
                        loaded = modelState is Choices.Loaded,
                        failed = modelState is Choices.Failed,
                    )
                    val projectState = choices.projects
                    val projects = (projectState as? Choices.Loaded)?.items.orEmpty()
                    val projectNames = projects.associate { it.id to it.name }
                    val projectText = automationFormChoiceTextForState(
                        form.project, null, projectNames, R.string.automations_none,
                        loaded = projectState is Choices.Loaded,
                        failed = projectState is Choices.Failed,
                    )
                    SettingsGroup {
                        ValueRow(
                            title = R.string.automations_model,
                            value = modelText?.let { automationFormText(it) },
                            enabled = enabled,
                            selected = form.model != null,
                            loading = online && modelState is Choices.Loading,
                            showChevron = true,
                            onClick = { modelOpen = true },
                            modifier = Modifier.fillMaxWidth().then(fieldModifier(FormField.Model)),
                        )
                        when (modelState) {
                            Choices.Loading -> Unit
                            is Choices.Failed -> AutomationError(stringResource(R.string.automations_form_load_failed)) {
                                scope.launch { choices.retryModels() }
                            }
                            is Choices.Loaded -> Unit
                        }
                        AutomationFormError(automationFormFieldError(editor, FormField.Model, showProblems))
                        HorizontalDivider(color = CoderTheme.colors.borderDefault)
                        ValueRow(
                            title = R.string.automations_project,
                            value = projectText?.let { automationFormText(it) },
                            enabled = enabled,
                            selected = true,
                            loading = online && projectState is Choices.Loading,
                            showChevron = true,
                            onClick = { projectOpen = true },
                            modifier = Modifier.fillMaxWidth().then(fieldModifier(FormField.Project)),
                        )
                        when (projectState) {
                            Choices.Loading -> Unit
                            is Choices.Failed -> AutomationError(stringResource(R.string.automations_form_load_failed)) {
                                scope.launch { choices.retryProjects() }
                            }
                            is Choices.Loaded -> Unit
                        }
                        AutomationFormError(automationFormFieldError(editor, FormField.Project, showProblems))
                    }

                    if (modelOpen) {
                        if (modelState is Choices.Loaded) {
                            ModelPickerSheet(
                                options = models,
                                selected = selectedModel,
                                onModel = { id ->
                                    editor.form = editor.form.copy(model = id)
                                    modelOpen = false
                                },
                                onDismiss = { modelOpen = false },
                            )
                        } else {
                            val title = stringResource(R.string.picker_title)
                            AgentSheet(onDismissRequest = { modelOpen = false }, modifier = Modifier.semantics { paneTitle = title }) {
                                Text(title, Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp)
                                    .semantics { heading() }, style = CoderTheme.type.heading)
                                AutomationChoiceState(modelState, online) { scope.launch { choices.retryModels() } }
                            }
                        }
                    }
                    if (projectOpen) {
                        val title = stringResource(R.string.automations_project)
                        AgentSheet(onDismissRequest = { projectOpen = false }, modifier = Modifier.semantics { paneTitle = title }) {
                            Text(title, Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp)
                                .semantics { heading() }, style = CoderTheme.type.heading)
                            if (projectState is Choices.Loaded) {
                                ChoiceList(
                                    items = listOf("" to stringResource(R.string.automations_none)) + projects.map { it.id to it.name },
                                    selected = form.project.orEmpty(),
                                    prompt = R.string.new_chat_project_search,
                                    empty = R.string.new_chat_project_empty,
                                    onPick = { id ->
                                        editor.form = editor.form.copy(project = id.ifEmpty { null })
                                        projectOpen = false
                                    },
                                )
                            } else {
                                AutomationChoiceState(projectState, online) { scope.launch { choices.retryProjects() } }
                            }
                        }
                    }
                }
                TargetMode.ExistingChat -> {
                    val chatState = choices.chats
                    val chats = (chatState as? Choices.Loaded)?.items.orEmpty()
                    val chatNames = chats.associate { it.id to it.title }
                    val savedChat = form.chatTitle ?: (automation?.target as? AutomationTarget.ExistingChat)
                        ?.takeIf { it.id == form.chat && it.readable }?.title
                    val chatText = automationFormChoiceTextForState(
                        form.chat, savedChat, chatNames, R.string.automations_form_choose_chat,
                        loaded = chatState is Choices.Loaded,
                        failed = chatState is Choices.Failed,
                        untitled = R.string.automations_form_untitled_chat,
                    )
                    SettingsGroup {
                        ValueRow(
                            title = R.string.automations_form_existing_chat,
                            value = chatText?.let { automationFormText(it) },
                            enabled = enabled,
                            selected = form.chat != null,
                            loading = online && chatState is Choices.Loading,
                            showChevron = true,
                            onClick = { chatOpen = true },
                            modifier = Modifier.fillMaxWidth().then(fieldModifier(FormField.Chat)),
                        )
                        AutomationFormError(automationFormFieldError(editor, FormField.Chat, showProblems))
                        if (chatState is Choices.Failed && !chatOpen) {
                            AutomationError(stringResource(R.string.automations_form_load_failed)) {
                                scope.launch { choices.loadChats(form.organization, chatSearch) }
                            }
                        }
                    }
                    Text(stringResource(R.string.automations_form_keeps_target), style = CoderTheme.type.bodySmall,
                        color = CoderTheme.colors.contentSecondary)
                    if (chatOpen) {
                        AutomationChatSheet(
                            choices = choices,
                            search = chatSearch,
                            onSearch = { chatSearch = it },
                            selected = form.chat,
                            online = online,
                            enabled = enabled,
                            onPick = { id ->
                                editor.form = editor.form.withChat(id, chats.firstOrNull { it.id == id }?.title)
                                chatOpen = false
                            },
                            onDismiss = { chatOpen = false },
                            onRetry = { scope.launch { choices.loadChats(form.organization, chatSearch) } },
                            onMore = { scope.launch { choices.loadMoreChats() } },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun AutomationChoiceState(state: Choices<*>, online: Boolean = true, onRetry: () -> Unit) {
    when (state) {
        Choices.Loading -> if (online) {
            Box(Modifier.fillMaxWidth().heightIn(min = 96.dp), contentAlignment = Alignment.Center) {
                CoderSpinner()
            }
        } else {
            Text(stringResource(R.string.offline_action), style = CoderTheme.type.bodySmall,
                color = CoderTheme.colors.contentSecondary)
        }
        is Choices.Failed -> AutomationError(stringResource(R.string.automations_form_load_failed), onRetry)
        is Choices.Loaded -> Unit
    }
}

@Composable
private fun AutomationChatSheet(
    choices: AutomationChoices,
    search: String,
    onSearch: (String) -> Unit,
    selected: String?,
    online: Boolean,
    enabled: Boolean,
    onPick: (String) -> Unit,
    onDismiss: () -> Unit,
    onRetry: () -> Unit,
    onMore: () -> Unit,
) {
    val title = stringResource(R.string.automations_form_existing_chat)
    AgentSheet(onDismissRequest = onDismiss, modifier = Modifier.semantics { paneTitle = title }) {
        Text(title, Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp).semantics { heading() },
            style = CoderTheme.type.heading)
        SearchField(search, onSearch, stringResource(R.string.automations_form_search_chats),
            Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
        when (val state = choices.chats) {
            Choices.Loading -> if (online) {
                Box(Modifier.fillMaxWidth().heightIn(min = 96.dp), contentAlignment = Alignment.Center) {
                    CoderSpinner()
                }
            } else {
                Text(stringResource(R.string.offline_action), style = CoderTheme.type.bodySmall,
                    color = CoderTheme.colors.contentSecondary)
            }
            is Choices.Failed -> AutomationError(stringResource(R.string.automations_form_load_failed), onRetry)
            is Choices.Loaded -> {
                val chats = state.items
                LazyColumn(Modifier.fillMaxWidth().weight(1f, fill = false).heightIn(max = 520.dp),
                    contentPadding = PaddingValues(16.dp)) {
                    if (chats.isEmpty()) item {
                        Text(
                            stringResource(if (search.isEmpty()) R.string.automations_form_no_chats else R.string.automations_form_no_search_results),
                            style = CoderTheme.type.bodySmall,
                        )
                    }
                    items(chats, key = { it.id }) { chat ->
                        AutomationChatRow(chat, chat.id == selected, enabled) { onPick(chat.id) }
                    }
                    if (choices.moreFailed) item {
                        AutomationError(stringResource(R.string.automations_form_load_failed), onMore)
                    }
                    if (choices.moreChats) item {
                        TextButton(onClick = onMore, enabled = enabled && !choices.loadingMore,
                            modifier = Modifier.fillMaxWidth()) {
                            if (choices.loadingMore && online) CoderSpinner(size = 16.dp, label = null)
                            else Text(stringResource(R.string.automations_form_more))
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun AutomationChatRow(chat: ChatSummary, selected: Boolean, enabled: Boolean, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().selectable(selected, enabled = enabled, role = Role.RadioButton, onClick = onClick)
            .heightIn(min = 56.dp).padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(chat.title.ifBlank { stringResource(R.string.automations_form_untitled_chat) },
                style = CoderTheme.type.listTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(relativeTime(chat.updatedAt, Instant.now()), style = CoderTheme.type.caption,
                color = CoderTheme.colors.contentSecondary)
        }
        if (selected) Icon(painterResource(R.drawable.ic_check), null)
    }
}

@Composable
private fun AutomationEventDetails(automation: Automation?) {
    if (automation == null) return
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        ScheduleSection(R.string.automations_event, null) {
            Text(automationScheduleLine(automation), Modifier.padding(horizontal = 4.dp), style = CoderTheme.type.body)
        }
        ScheduleSection(R.string.automations_target, null) {
            Column(Modifier.fillMaxWidth().padding(horizontal = 4.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                when (val target = automation.target) {
                    is AutomationTarget.NewChat -> Text(stringResource(R.string.automations_new_chat), style = CoderTheme.type.body)
                    is AutomationTarget.ExistingChat -> Text(
                        if (target.readable) target.title else stringResource(R.string.automations_cannot_see_chat),
                        style = CoderTheme.type.body,
                    )
                    AutomationTarget.Unknown -> Text(stringResource(R.string.automations_unknown_target), style = CoderTheme.type.body)
                }
                Text(stringResource(R.string.automations_form_event_locked), style = CoderTheme.type.bodySmall,
                    color = CoderTheme.colors.contentSecondary)
            }
        }
    }
}

@Composable
private fun AutomationTextField(
    value: String,
    onValueChange: (String) -> Unit,
    label: Int,
    placeholder: Int,
    enabled: Boolean,
    error: String?,
    modifier: Modifier = Modifier,
    minLines: Int = 1,
    singleLine: Boolean = true,
    supporting: Int? = null,
) {
    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        modifier = modifier,
        enabled = enabled,
        singleLine = singleLine,
        minLines = minLines,
        label = { Text(stringResource(label)) },
        placeholder = { Text(stringResource(placeholder)) },
        isError = error != null,
        supportingText = {
            Column {
                if (supporting != null) Text(stringResource(supporting), style = CoderTheme.type.caption,
                    color = CoderTheme.colors.contentSecondary)
                if (error != null) Text(error, Modifier.semantics { liveRegion = LiveRegionMode.Assertive },
                    style = CoderTheme.type.caption, color = CoderTheme.colors.contentDestructive)
            }
        },
        textStyle = CoderTheme.type.body,
        shape = RoundedCornerShape(12.dp),
        colors = OutlinedTextFieldDefaults.colors(
            unfocusedBorderColor = CoderTheme.colors.borderControl,
            focusedBorderColor = CoderTheme.colors.contentLink,
            focusedLabelColor = CoderTheme.colors.contentLink,
        ),
    )
}

@Composable
private fun automationFormFieldError(
    editor: AutomationEditor,
    field: FormField,
    showProblems: Boolean,
): String? {
    editor.fieldErrors[field]?.let { return it }
    val problem = editor.problems[field] ?: return null
    val immediatelyVisible = problem == FormProblem.NameLong || problem == FormProblem.PromptLong
    return if (showProblems || immediatelyVisible) stringResource(automationFormProblemText(problem)) else null
}

@Composable
private fun AutomationFormError(message: String?) {
    if (message != null) {
        Text(message, Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Assertive },
            style = CoderTheme.type.caption, color = CoderTheme.colors.contentDestructive)
    }
}

@Composable
private fun automationFormText(message: AutomationReportText): String =
    stringResource(message.resource, *message.args.toTypedArray())

internal fun automationFormReportIcon(result: SaveResult): Int = when (result) {
    SaveResult.NotYet, SaveResult.MayExist, SaveResult.Lost -> R.drawable.ic_warning
    else -> R.drawable.ic_cross
}

@Composable
private fun AutomationFormReport(result: SaveResult, message: AutomationReportText) {
    val tone = when (result) {
        is SaveResult.NotSaved, SaveResult.CannotEdit, SaveResult.Gone, SaveResult.Unavailable ->
            CoderTheme.colors.contentDestructive
        SaveResult.NotYet, SaveResult.MayExist, SaveResult.Lost -> CoderTheme.colors.contentWarning
        else -> CoderTheme.colors.contentSecondary
    }
    Row(Modifier.fillMaxWidth().background(CoderTheme.colors.surfaceSecondary, RoundedCornerShape(12.dp))
        .padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(painterResource(automationFormReportIcon(result)), null, Modifier.size(18.dp), tint = tone)
        Text(automationFormText(message), Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite },
            style = CoderTheme.type.bodySmall, color = tone)
    }
}
