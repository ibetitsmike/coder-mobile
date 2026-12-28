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
): AutomationReportText {
    val loaded = id?.let(loadedNames::get)
    val saved = if (id.isNullOrBlank()) null else savedName?.takeIf { it.isNotBlank() }
    val name = loaded?.takeIf { it.isNotBlank() } ?: saved
    return when {
        !name.isNullOrBlank() -> AutomationReportText(R.string.automations_form_choice_name, listOf(name))
        id.isNullOrBlank() -> AutomationReportText(empty)
        else -> AutomationReportText(R.string.automations_not_available)
    }
}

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
    val editable = online && !editor.saving
    var showProblems by rememberSaveable(editor) { mutableStateOf(false) }
    var confirmDiscard by rememberSaveable(editor) { mutableStateOf(false) }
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

    fun save() {
        if (!editable || !editor.changed) return
        val problems = editor.problems
        if (problems.isNotEmpty()) {
            showProblems = true
            val first = firstAutomationFormProblem(problems, kind)
            if (first != null) scope.launch { fieldRequesters.getValue(first).bringIntoView() }
        } else {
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
    LaunchedEffect(editor, form.organization, kind, online) {
        if (online && kind == AutomationKind.Schedule && form.organization.isNotBlank()) {
            choices.loadTarget(form.organization)
        }
    }

    val canAttemptSave = editable && editor.changed && (!creating ||
        organizationState is Choices.Loaded && allowedOrganizations.isNotEmpty())
    SettingsPage(
        title = if (creating) R.string.automations_form_new_title else R.string.automations_form_edit_title,
        onBack = ::close,
        keyboardPadding = true,
        actions = {
            Button(onClick = ::save, enabled = canAttemptSave, modifier = Modifier.padding(end = 8.dp)) {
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
            creating && organizationState is Choices.Loading -> {
                Box(Modifier.fillMaxWidth().padding(vertical = 32.dp), contentAlignment = Alignment.Center) {
                    CoderSpinner()
                }
            }
            creating && organizationState is Choices.Failed -> {
                AutomationError(stringResource(R.string.automations_form_load_failed)) {
                    organizationAttempt++
                }
            }
            creating && allowedOrganizations.isEmpty() -> {
                Text(stringResource(R.string.automations_form_no_permission), style = CoderTheme.type.body)
            }
            else -> {
                AutomationIdentityFields(editor, allowedOrganizations, creating, editable, showProblems, ::fieldModifier)
                if (kind == AutomationKind.Schedule) {
                    AutomationScheduleFields(editor, editable, showProblems, ::fieldModifier)
                    AutomationTargetFields(editor, choices, automation, online, editable, showProblems, ::fieldModifier)
                } else {
                    AutomationEventDetails(automation)
                }
            }
        }
    }
    if (confirmDiscard) DiscardDialog(onDiscard = onClose) { confirmDiscard = false }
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
    Column(Modifier.fillMaxWidth().then(fieldModifier(FormField.Schedule)),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        ChoiceField(
            label = stringResource(R.string.automations_form_schedule),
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
                label = R.string.automations_form_custom,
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
            AutomationFormValueRow(
                title = R.string.automations_form_time,
                value = timeText(schedule.time),
                enabled = enabled,
                onClick = { pickingTime = true },
            )
        }
        AutomationFormValueRow(
            title = R.string.schedule_zone,
            value = form.zone.ifBlank { stringResource(R.string.automations_form_choose_zone) },
            enabled = enabled,
            selected = form.zone.isNotBlank(),
            onClick = { pickingZone = true },
            modifier = Modifier.then(fieldModifier(FormField.Zone)),
        )
        AutomationFormError(automationFormFieldError(editor, FormField.Zone, showProblems))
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

    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        ChoiceField(
            label = stringResource(R.string.automations_form_target),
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
                val modelText = automationFormChoiceText(form.model, null, modelNames, R.string.automations_form_choose_model)
                AutomationFormValueRow(
                    title = R.string.automations_model,
                    value = automationFormText(modelText),
                    enabled = enabled && modelState is Choices.Loaded,
                    selected = form.model != null,
                    onClick = { modelOpen = true },
                    modifier = Modifier.fillMaxWidth().then(fieldModifier(FormField.Model)),
                )
                when (modelState) {
                    Choices.Loading -> CoderSpinner(size = 16.dp)
                    is Choices.Failed -> AutomationError(stringResource(R.string.automations_form_load_failed)) {
                        scope.launch { choices.loadTarget(form.organization) }
                    }
                    is Choices.Loaded -> Unit
                }
                AutomationFormError(automationFormFieldError(editor, FormField.Model, showProblems))

                val projectState = choices.projects
                val projects = (projectState as? Choices.Loaded)?.items.orEmpty()
                val projectNames = projects.associate { it.id to it.name }
                val projectText = automationFormChoiceText(form.project, null, projectNames, R.string.automations_none)
                AutomationFormValueRow(
                    title = R.string.automations_project,
                    value = automationFormText(projectText),
                    enabled = enabled && projectState is Choices.Loaded,
                    onClick = { projectOpen = true },
                    modifier = Modifier.fillMaxWidth().then(fieldModifier(FormField.Project)),
                )
                when (projectState) {
                    Choices.Loading -> CoderSpinner(size = 16.dp)
                    is Choices.Failed -> AutomationError(stringResource(R.string.automations_form_load_failed)) {
                        scope.launch { choices.loadTarget(form.organization) }
                    }
                    is Choices.Loaded -> Unit
                }
                AutomationFormError(automationFormFieldError(editor, FormField.Project, showProblems))

                if (modelOpen && modelState is Choices.Loaded) {
                    ModelPickerSheet(
                        options = models,
                        selected = selectedModel,
                        onModel = { id ->
                            editor.form = editor.form.copy(model = id)
                            modelOpen = false
                        },
                        onDismiss = { modelOpen = false },
                    )
                }
                if (projectOpen && projectState is Choices.Loaded) {
                    val title = stringResource(R.string.automations_project)
                    AgentSheet(onDismissRequest = { projectOpen = false }, modifier = Modifier.semantics { paneTitle = title }) {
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
                    }
                }
            }
            TargetMode.ExistingChat -> {
                val chatState = choices.chats
                val chats = (chatState as? Choices.Loaded)?.items.orEmpty()
                val chatNames = chats.associate { it.id to it.title }
                val savedChat = (automation?.target as? AutomationTarget.ExistingChat)
                    ?.takeIf { it.id == form.chat }?.title?.ifBlank { null }
                val chatText = automationFormChoiceText(form.chat, savedChat, chatNames, R.string.automations_form_choose_chat)
                AutomationFormValueRow(
                    title = R.string.automations_form_existing_chat,
                    value = automationFormText(chatText),
                    enabled = enabled,
                    selected = form.chat != null,
                    onClick = { chatOpen = true },
                    modifier = Modifier.fillMaxWidth().then(fieldModifier(FormField.Chat)),
                )
                AutomationFormError(automationFormFieldError(editor, FormField.Chat, showProblems))
                Text(stringResource(R.string.automations_form_keeps_target), style = CoderTheme.type.bodySmall,
                    color = CoderTheme.colors.contentSecondary)
                if (chatState is Choices.Failed && !chatOpen) {
                    AutomationError(stringResource(R.string.automations_form_load_failed)) {
                        scope.launch { choices.loadChats(form.organization, chatSearch) }
                    }
                }
                if (chatOpen) {
                    AutomationChatSheet(
                        choices = choices,
                        search = chatSearch,
                        onSearch = { chatSearch = it },
                        selected = form.chat,
                        enabled = enabled,
                        onPick = { id ->
                            editor.form = editor.form.copy(chat = id)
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

@Composable
private fun AutomationChatSheet(
    choices: AutomationChoices,
    search: String,
    onSearch: (String) -> Unit,
    selected: String?,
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
            Choices.Loading -> Box(Modifier.fillMaxWidth().heightIn(min = 96.dp), contentAlignment = Alignment.Center) {
                CoderSpinner()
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
                            if (choices.loadingMore) CoderSpinner(size = 16.dp, label = null)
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
            Text(chat.title, style = CoderTheme.type.listTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(chat.id, style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
        }
        if (selected) Icon(painterResource(R.drawable.ic_check), null)
    }
}

@Composable
private fun AutomationEventDetails(automation: Automation?) {
    if (automation == null) return
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(stringResource(R.string.automations_event), style = CoderTheme.type.listTitle)
        Text(automationScheduleLine(automation), style = CoderTheme.type.body)
        Text(stringResource(R.string.automations_target), style = CoderTheme.type.listTitle)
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
private fun AutomationFormValueRow(
    title: Int,
    value: String,
    enabled: Boolean,
    selected: Boolean = true,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier.fillMaxWidth().selectable(selected, enabled = enabled, role = Role.Button, onClick = onClick)
            .heightIn(min = 56.dp).padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(stringResource(title), style = CoderTheme.type.body)
        Text(value, Modifier.weight(1f), style = CoderTheme.type.body,
            color = if (selected) CoderTheme.colors.contentPrimary else CoderTheme.colors.contentSecondary,
            textAlign = androidx.compose.ui.text.style.TextAlign.End,
            maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
        Icon(painterResource(R.drawable.ic_conversation_chevron), null, Modifier.size(16.dp),
            tint = CoderTheme.colors.contentSecondary)
    }
}

@Composable
private fun automationFormText(message: AutomationReportText): String =
    stringResource(message.resource, *message.args.toTypedArray())

@Composable
private fun AutomationFormReport(result: SaveResult, message: AutomationReportText) {
    val tone = when (result) {
        is SaveResult.NotSaved, SaveResult.Gone, SaveResult.Unavailable -> CoderTheme.colors.contentDestructive
        SaveResult.NotYet, SaveResult.MayExist, SaveResult.Lost -> CoderTheme.colors.contentWarning
        else -> CoderTheme.colors.contentSecondary
    }
    Row(Modifier.fillMaxWidth().background(CoderTheme.colors.surfaceSecondary, RoundedCornerShape(12.dp))
        .padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(painterResource(R.drawable.ic_cross), null, Modifier.size(18.dp), tint = tone)
        Text(automationFormText(message), Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite },
            style = CoderTheme.type.bodySmall, color = tone)
    }
}
