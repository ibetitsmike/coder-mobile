package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.conversation.ChatModel
import com.coder.agents.conversation.ModelCatalog
import com.coder.agents.conversation.models
import com.coder.agents.conversation.ModelOverridesRequests
import com.coder.agents.conversation.Organization
import com.coder.agents.conversation.PersonalOverride
import com.coder.agents.conversation.PersonalOverrides
import com.coder.agents.conversation.ProviderKeyWrites
import com.coder.agents.conversation.OverrideValues
import com.coder.agents.conversation.defaultOverrideModes
import com.coder.agents.conversation.overrideContexts
import com.coder.agents.conversation.overrideGeneral
import com.coder.agents.conversation.overrideExplore
import com.coder.agents.conversation.overrideModeChatDefault
import com.coder.agents.conversation.overrideModeDeploymentDefault
import com.coder.agents.conversation.overrideModeModel
import com.coder.agents.conversation.overrideRoot
import com.coder.agents.conversation.parsePersonalOverrides
import com.coder.agents.conversation.savedOverrideValues
import com.coder.agents.ui.theme.CoderTheme
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONException

// The Agents settings screen (docs/06 section 9.2) as iOS's
// ModelOverridesModel and the web's AgentSettingsUserAgentsPage.tsx and
// PersonalModelOverrideRow.tsx. Drafts live only here; choosing another
// organization rebuilds the model and drops them, like the web's remount.
internal class ModelOverridesModel(
    private val session: Session,
    val organization: Organization,
    val organizations: List<Organization>,
    private val onExpired: () -> Unit,
    drafts: Map<String, OverrideValues> = emptyMap(),
    // Tells an open New chat form to load the changed defaults.
    private val onSaved: () -> Unit = {},
) {
    internal sealed interface DefaultDescription {
        data class Model(val label: String) : DefaultDescription
        data class Unavailable(val id: String) : DefaultDescription
        data object Loading : DefaultDescription
        data object ChatDefaultFallback : DefaultDescription
        data object CurrentChatModel : DefaultDescription
        data object ModelDefinitionDefault : DefaultDescription
    }

    internal data class DefaultOption(val mode: String, val organization: Boolean, val description: DefaultDescription)

    internal sealed interface Placeholder {
        data object Select : Placeholder
        data object InvalidOrganizationDefault : Placeholder
        data class Unavailable(val id: String, val label: String?) : Placeholder
    }

    var overrides by mutableStateOf<PersonalOverrides?>(null)
        private set
    var overridesFailed by mutableStateOf(false)
        private set
    var catalog by mutableStateOf<ModelCatalog?>(null)
        private set
    var modelsFailed by mutableStateOf(false)
        private set
    var saving by mutableStateOf(false)
        private set
    // Rows changed and not saved. The others follow the server.
    var drafts by mutableStateOf(drafts)
        private set
    // The row saved successfully, for its saved notice.
    var savedContext by mutableStateOf<String?>(null)
        private set
    // The row whose save failed, with the server's message or null.
    var saveFailure by mutableStateOf<Pair<String, String?>?>(null)
        private set

    private val requests = ModelOverridesRequests(session.account.origin)
    private var overridesAttempt = 0
    private var modelsAttempt = 0

    suspend fun load() = coroutineScope {
        val overridesRow = async { fetchOverrides() }
        val modelsRow = async { fetchModels() }
        overridesRow.await()
        modelsRow.await()
    }

    suspend fun retry() = coroutineScope {
        if (overridesFailed) launch { fetchOverrides() }
        if (modelsFailed) launch { fetchModels() }
    }

    private suspend fun fetchOverrides() {
        val attempt = ++overridesAttempt
        overridesFailed = false
        try {
            val parsed = withContext(Dispatchers.Default) {
                parsePersonalOverrides(session.get(requests.overrides(organization.id)))
            }
            // A save's confirmed values win over a stale refetch.
            if (attempt == overridesAttempt && !saving) overrides = parsed
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            onExpired()
        } catch (e: IOException) {
            if (overrides == null) overridesFailed = true
        } catch (_: JSONException) {
            if (overrides == null) overridesFailed = true
        }
    }

    private suspend fun fetchModels() {
        val attempt = ++modelsAttempt
        modelsFailed = false
        try {
            val decoded = withContext(Dispatchers.Default) {
                ModelCatalog.decode(session.get(session.account.origin.models(organization.id)),
                    organization.id, includeUnavailable = true)
            }
            if (attempt == modelsAttempt) catalog = decoded
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            onExpired()
        } catch (e: IOException) {
            if (catalog == null) modelsFailed = true
        } catch (_: JSONException) {
            if (catalog == null) modelsFailed = true
        }
    }

    // MARK Data

    val overridesEnabled get() = overrides?.enabled ?: true
    val isLoading get() = (overrides == null && !overridesFailed) || (catalog == null && !modelsFailed)
    // Choices use available models only; descriptions may name unavailable ones.
    val modelOptions: List<ChatModel>
        get() {
            val current = catalog ?: return emptyList()
            return current.options.filter { it.providerId in current.availableProviderIds }
        }
    val showsNoModelsNotice get() = !isLoading && !modelsFailed && modelOptions.isEmpty()

    private val models: List<ChatModel>
        get() = catalog?.options.orEmpty()

    private fun modelLabel(id: String): String? = models.firstOrNull { it.id == id }?.label

    // MARK Rows

    fun savedValues(context: String) = savedOverrideValues(overrides?.get(context), context)

    fun values(context: String) = drafts[context] ?: savedValues(context)

    fun select(context: String, value: String) {
        if (isDisabled(context)) return
        val next = when (value) {
            overrideModeChatDefault, overrideModeDeploymentDefault -> OverrideValues(value, "", "")
            else -> {
                val option = modelOptions.firstOrNull { it.id == value } ?: return
                OverrideValues(overrideModeModel, value, option.effort(null).orEmpty())
            }
        }
        change(context, next)
    }

    fun selectEffort(context: String, effort: String) {
        if (isDisabled(context)) return
        val current = values(context)
        if (current.mode != overrideModeModel) return
        change(context, current.copy(reasoningEffort = effort))
    }

    private fun change(context: String, values: OverrideValues) {
        savedContext = null
        saveFailure = null
        drafts = if (values == savedValues(context)) drafts - context else drafts + (context to values)
    }

    fun reasoningEffort(context: String): String? {
        val values = values(context)
        if (values.mode != overrideModeModel) return null
        val option = modelOptions.firstOrNull { it.id == values.modelConfigID } ?: return null
        return option.effort(values.reasoningEffort.takeIf { it.isNotBlank() })
    }

    fun reasoningEfforts(context: String): List<String> {
        val values = values(context)
        if (values.mode != overrideModeModel) return emptyList()
        return modelOptions.firstOrNull { it.id == values.modelConfigID }?.efforts ?: emptyList()
    }

    fun selection(context: String): String {
        val values = values(context)
        return if (values.mode == overrideModeModel) values.modelConfigID else values.mode
    }

    fun defaultOptions(context: String): List<DefaultOption> = defaultOverrideModes(context).map { mode ->
        val organization = mode == overrideModeDeploymentDefault
        DefaultOption(mode, organization,
            if (organization) deploymentDefaultDescription(context) else chatDefaultDescription(context))
    }

    private fun chatDefaultDescription(context: String): DefaultDescription {
        if (context != overrideRoot) return DefaultDescription.CurrentChatModel
        val current = catalog
        val default = current?.options?.firstOrNull { it.id == current.defaultId }
        return default?.label?.let(DefaultDescription::Model) ?: DefaultDescription.ModelDefinitionDefault
    }

    private fun deploymentDefaultDescription(context: String): DefaultDescription {
        val id = overrides?.deploymentDefaults?.get(context) ?: return DefaultDescription.Loading
        val trimmed = id.trim()
        if (trimmed.isEmpty()) return DefaultDescription.ChatDefaultFallback
        return modelLabel(trimmed)?.let(DefaultDescription::Model) ?: DefaultDescription.Unavailable(trimmed)
    }

    // isFormDisabled: the page gates every row while loading, when overrides
    // are off, or while a save runs; a row without a saved value stays off
    // until its response arrives.
    fun isDisabled(context: String) =
        isLoading || !overridesEnabled || saving || overrides?.get(context) == null

    // canSaveSelection: changed, and in model mode a model that is still an
    // option.
    fun canSave(context: String): Boolean {
        if (isDisabled(context) || drafts[context] == null) return false
        val values = values(context)
        if (values.mode != overrideModeModel) return true
        return values.modelConfigID.isNotBlank() && !isUnavailableSelection(context)
    }

    private fun isUnavailableSelection(context: String): Boolean {
        val values = values(context)
        if (values.mode != overrideModeModel) return false
        val id = values.modelConfigID.trim()
        return id.isNotEmpty() && modelOptions.none { it.id == values.modelConfigID }
    }

    fun placeholder(context: String): Placeholder = when {
        showsInvalidRootDeploymentDefault(context) -> Placeholder.InvalidOrganizationDefault
        catalog != null && isUnavailableSelection(context) -> {
            val id = values(context).modelConfigID
            Placeholder.Unavailable(id, modelLabel(id))
        }
        else -> Placeholder.Select
    }

    fun showsInvalidRootDeploymentDefault(context: String) =
        context == overrideRoot && overrides?.get(context)?.mode == overrideModeDeploymentDefault

    fun showsUnavailableSavedModel(context: String): Boolean {
        val saved = overrides?.get(context)?.takeIf { catalog != null } ?: return false
        if (saved.mode != overrideModeModel || !saved.isSet) return false
        if (saved.modelConfigID.trim().isEmpty()) return false
        return modelOptions.none { it.id == saved.modelConfigID }
    }

    fun showsLoadingModels(context: String) = isLoading && modelOptions.isEmpty()

    // MARK Save

    suspend fun save(context: String) {
        if (saving || !canSave(context)) return
        val values = values(context)
        saving = true
        savedContext = null
        saveFailure = null
        var confirmed = false
        var failed = false
        var failure: String? = null
        try {
            session.request(requests.update(organization.id, context, values))
            confirmed = true
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            onExpired()
        } catch (e: IOException) {
            // Even without a message the row shows its generic failed notice.
            failed = true
            failure = (e as? HttpFailure)?.apiMessage
        } finally {
            saving = false
        }
        when {
            confirmed -> {
                // The confirmed save wins even when the refetch fails.
                overrides = overrides?.saved(context, PersonalOverride(values.mode,
                    if (values.mode == overrideModeModel) values.modelConfigID else "",
                    values.reasoningEffort.takeIf { values.mode == overrideModeModel && it.isNotBlank() },
                    true))
                drafts = drafts - context
                savedContext = context
                onSaved()
                fetchOverrides()
            }
            failed -> saveFailure = context to failure
        }
    }

    private fun PersonalOverrides.saved(context: String, row: PersonalOverride) = when (context) {
        overrideRoot -> copy(root = row)
        overrideGeneral -> copy(general = row)
        overrideExplore -> copy(explore = row)
        else -> this
    }
}

// MARK Screen

@Composable
internal fun ModelOverridesScreen(session: Session, writes: ProviderKeyWrites, onExpired: () -> Unit, onBack: () -> Unit) {
    SettingsPage(R.string.agents_title, onBack) {
        Text(stringResource(R.string.agents_description), style = CoderTheme.type.bodySmall,
            color = CoderTheme.colors.contentSecondary)
        SettingsOrganizations(session, onExpired) { organizations ->
            if (organizations.isEmpty()) {
                Notice(R.drawable.ic_info, CoderTheme.colors.contentSecondary, R.string.agents_notice_no_organization)
            } else {
                // The default organization leads, like the web's picker.
                OrganizationChoice(organizations.sortedByDescending { it.default }) { organization ->
                    ModelOverridesContent(session, writes, organization, organizations, onExpired)
                }
            }
        }
    }
}

@Composable
private fun ModelOverridesContent(session: Session, writes: ProviderKeyWrites, organization: Organization,
    organizations: List<Organization>, onExpired: () -> Unit) {
    fun model(drafts: Map<String, OverrideValues> = emptyMap()) =
        ModelOverridesModel(session, organization, organizations, onExpired, drafts) { writes.version++ }
    val model = rememberSaveable(organization.id, saver = draftSaver(::model)) { model() }
    val scope = rememberCoroutineScope()
    val colors = CoderTheme.colors
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle, model) { lifecycle.repeatOnStart(onExpired) { model.load() } }
    if (model.overridesFailed || model.modelsFailed) SettingsLoadError { scope.launch { model.retry() } }
    if (!model.overridesEnabled) Notice(R.drawable.ic_info, colors.contentSecondary, R.string.agents_notice_disabled)
    if (model.showsNoModelsNotice) Notice(R.drawable.ic_info, colors.contentSecondary, R.string.agents_notice_no_models)
    for (context in overrideContexts) OverrideSection(model, context) { writes.launch { model.save(context) } }
}

private fun draftSaver(create: (Map<String, OverrideValues>) -> ModelOverridesModel) = Saver<ModelOverridesModel, Any>(
    save = { model ->
        ArrayList(model.drafts.flatMap { (context, draft) ->
            listOf(context, draft.mode, draft.modelConfigID, draft.reasoningEffort)
        })
    },
    restore = { saved ->
        create((saved as List<*>).map { it as String }.chunked(4)
            .associate { (context, mode, model, effort) -> context to OverrideValues(mode, model, effort) })
    },
)

@Composable
private fun OverrideSection(model: ModelOverridesModel, context: String, onSave: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val title = stringResource(contextTitle(context))
    var open by remember { mutableStateOf(false) }
    val enabled = !model.isDisabled(context)
    val value = triggerValue(model, context)
    val description = stringResource(R.string.agents_behavior, title) + ", " + value
    SettingsGroup {
        Column(Modifier.fillMaxWidth().padding(vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(title, Modifier.semantics { heading() }, style = type.label, color = colors.contentSecondary)
            Text(stringResource(contextDescription(context)), style = type.bodySmall, color = colors.contentSecondary)
            OutlinedCard(
                onClick = { open = true },
                modifier = Modifier.semantics { contentDescription = description },
                enabled = enabled,
                shape = RoundedCornerShape(12.dp),
                colors = CardDefaults.outlinedCardColors(containerColor = colors.surfacePrimary),
            ) {
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(value, Modifier.weight(1f), style = type.listTitle, color = colors.contentPrimary,
                        maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Icon(painterResource(R.drawable.ic_conversation_chevron), stringResource(R.string.picker_title),
                        Modifier.size(20.dp).disclosure(expanded = true), tint = colors.contentSecondary)
                }
            }
            if (model.showsLoadingModels(context)) {
                Text(stringResource(R.string.composer_model_loading), style = type.caption, color = colors.contentSecondary)
            }
            if (model.showsUnavailableSavedModel(context)) {
                Notice(R.drawable.ic_error, colors.contentWarning, R.string.agents_notice_unavailable_saved)
            }
            if (model.showsInvalidRootDeploymentDefault(context)) {
                Notice(R.drawable.ic_error, colors.contentWarning, R.string.agents_notice_invalid_root)
            }
            if (model.modelsFailed) {
                Text(stringResource(R.string.agents_models_failed), style = type.bodySmall, color = colors.contentDestructive)
            }
            val saved = model.savedContext == context
            if (saved) {
                Text(savedText(model, title), style = type.bodySmall, color = colors.contentSuccess)
            }
            val failed = model.saveFailure?.takeIf { it.first == context }
            if (failed != null) {
                Text(failed.second?.takeIf { it.isNotBlank() } ?: failedText(model, title),
                    style = type.bodySmall, color = colors.contentDestructive)
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
                Button(onSave, enabled = model.canSave(context)) {
                    Text(stringResource(R.string.personal_instructions_save))
                }
            }
        }
    }
    if (open) OverridePickerSheet(model, context, onDismiss = { open = false })
}

// The trigger's text: the chosen option, else the placeholder.
@Composable
private fun triggerValue(model: ModelOverridesModel, context: String): String {
    val selection = model.selection(context)
    val chosenDefault = model.defaultOptions(context).firstOrNull { it.mode == selection }
    val chosenModel = model.modelOptions.firstOrNull { it.id == selection }
    val effort = model.reasoningEffort(context)?.replaceFirstChar(Char::uppercase)
    val name = when {
        chosenDefault != null -> defaultText(chosenDefault)
        chosenModel != null -> chosenModel.label
        else -> placeholderText(model.placeholder(context))
    }
    return effort?.let { stringResource(R.string.agents_model_effort, name, it) } ?: name
}

@Composable
private fun defaultText(option: ModelOverridesModel.DefaultOption): String {
    val detail = when (val description = option.description) {
        is ModelOverridesModel.DefaultDescription.Model -> description.label
        is ModelOverridesModel.DefaultDescription.Unavailable ->
            stringResource(R.string.agents_unavailable_model, description.id)
        ModelOverridesModel.DefaultDescription.Loading ->
            stringResource(R.string.agents_option_loading_organization_default)
        ModelOverridesModel.DefaultDescription.ChatDefaultFallback ->
            stringResource(R.string.agents_option_chat_default_fallback)
        ModelOverridesModel.DefaultDescription.CurrentChatModel ->
            stringResource(R.string.agents_option_current_chat_model)
        ModelOverridesModel.DefaultDescription.ModelDefinitionDefault ->
            stringResource(R.string.agents_option_model_definition_default)
    }
    return stringResource(if (option.organization) R.string.agents_option_organization_default
        else R.string.agents_option_chat_default, detail)
}

@Composable
private fun placeholderText(placeholder: ModelOverridesModel.Placeholder): String = when (placeholder) {
    ModelOverridesModel.Placeholder.Select -> stringResource(R.string.agents_select)
    ModelOverridesModel.Placeholder.InvalidOrganizationDefault ->
        stringResource(R.string.agents_invalid_organization_default)
    is ModelOverridesModel.Placeholder.Unavailable -> placeholder.label
        ?.let { stringResource(R.string.agents_unavailable_label, it) }
        ?: stringResource(R.string.agents_unavailable_model, placeholder.id)
}

@Composable
private fun savedText(model: ModelOverridesModel, title: String): String =
    if (model.organizations.size > 1) stringResource(R.string.agents_saved_in_organization, title, model.organization.name)
    else stringResource(R.string.agents_saved, title)

@Composable
private fun failedText(model: ModelOverridesModel, title: String): String =
    if (model.organizations.size > 1) stringResource(R.string.agents_save_failed_in_organization, title, model.organization.name)
    else stringResource(R.string.agents_save_failed, title)

private fun contextTitle(context: String) = when (context) {
    overrideRoot -> R.string.agents_root_title
    overrideGeneral -> R.string.agents_general_title
    else -> R.string.agents_explore_title
}

private fun contextDescription(context: String) = when (context) {
    overrideRoot -> R.string.agents_root_description
    overrideGeneral -> R.string.agents_general_description
    else -> R.string.agents_explore_description
}

// An inline info or warning note.
@Composable
private fun Notice(icon: Int, tint: Color, text: Int) {
    val colors = CoderTheme.colors
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(painterResource(icon), null, Modifier.size(16.dp), tint = tint)
        Text(stringResource(text), style = CoderTheme.type.bodySmall, color = colors.contentPrimary)
    }
}

// The picker: the Defaults group, then the models by provider
// (ModelSelector.tsx).
@Composable
private fun OverridePickerSheet(model: ModelOverridesModel, context: String, onDismiss: () -> Unit) {
    val title = stringResource(R.string.picker_title)
    val options = overrideOptions(model, context)
    val selection = model.selection(context)
    val efforts = model.reasoningEfforts(context)
    val effort = model.reasoningEffort(context)
    AgentSheet(onDismissRequest = onDismiss, modifier = Modifier.semantics { paneTitle = title }) {
        var search by remember { mutableStateOf("") }
        val visible = remember(options, search) {
            options.filter { it.text.contains(search.trim(), ignoreCase = true) }
        }
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 16.dp)) {
            SearchField(search, { search = it }, stringResource(R.string.picker_search), Modifier.padding(top = 8.dp)) {
                if (search.isNotEmpty()) IconButton(onClick = { search = "" }) {
                    Icon(painterResource(R.drawable.ic_queue_remove), stringResource(R.string.personal_instructions_clear))
                }
            }
            val scroll = key(search) { rememberScrollState() }
            Column(Modifier.weight(1f, fill = false).heightIn(max = 520.dp).verticalScroll(scroll).selectableGroup()) {
                for ((group, rows) in visible.groupBy { it.group }) {
                    Text(group, style = CoderTheme.type.listSupporting.copy(fontWeight = FontWeight.Medium),
                        color = CoderTheme.colors.contentSecondary, modifier = Modifier.semantics { heading() }
                            .padding(start = 4.dp, top = 18.dp, bottom = 6.dp))
                    val shape = RoundedCornerShape(8.dp)
                    Column(Modifier.fillMaxWidth().clip(shape).border(1.dp, CoderTheme.colors.borderDefault, shape)) {
                        rows.forEachIndexed { index, option ->
                            if (index > 0) HorizontalDivider(color = CoderTheme.colors.borderDefault)
                            OverrideRow(option, option.id == selection) { model.select(context, option.id) }
                        }
                    }
                }
                if (visible.isEmpty()) Text(stringResource(R.string.picker_empty), style = CoderTheme.type.caption,
                    color = CoderTheme.colors.contentSecondary, textAlign = TextAlign.Center,
                    modifier = Modifier.fillMaxWidth().padding(12.dp))
            }
            HorizontalDivider(Modifier.padding(vertical = 8.dp), color = CoderTheme.colors.borderDefault)
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                if (efforts.isNotEmpty()) {
                    key(selection) {
                        ChoiceField(stringResource(R.string.picker_effort), efforts, effort,
                            { it.replaceFirstChar(Char::uppercase) }, Modifier.weight(1f),
                            onSelect = { model.selectEffort(context, it) })
                    }
                } else Spacer(Modifier.weight(1f))
                FilledIconButton(onClick = onDismiss, modifier = Modifier.size(52.dp),
                    colors = IconButtonDefaults.filledIconButtonColors(containerColor = CoderTheme.colors.surfaceInvert,
                        contentColor = CoderTheme.colors.contentInvert)) {
                    Icon(painterResource(R.drawable.ic_check), stringResource(R.string.picker_done))
                }
            }
        }
    }
}

private class OverrideOption(val id: String, val group: String, val text: String)

@Composable
private fun overrideOptions(model: ModelOverridesModel, context: String): List<OverrideOption> {
    val defaults = stringResource(R.string.agents_option_defaults)
    return model.defaultOptions(context).map { OverrideOption(it.mode, defaults, defaultText(it)) } +
        model.modelOptions.map { OverrideOption(it.id, it.provider, it.label) }
}

@Composable
private fun OverrideRow(option: OverrideOption, isSelected: Boolean, onSelect: () -> Unit) {
    val colors = CoderTheme.colors
    Row(
        Modifier.fillMaxWidth()
            .background(if (isSelected) colors.surfaceSelected else Color.Transparent)
            .selectable(isSelected, role = Role.RadioButton, onClick = onSelect)
            .heightIn(min = 48.dp)
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(option.text, Modifier.weight(1f), style = CoderTheme.type.listTitle, color = colors.contentPrimary)
        if (isSelected) Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp), tint = colors.contentPrimary)
    }
}
