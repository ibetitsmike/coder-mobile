package com.coder.agents.ui

import android.content.ActivityNotFoundException
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.OpenDocument
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.retain.retain
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.SignedIn
import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.SKILL_MAX_SIZE_BYTES
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.Organization
import kotlinx.coroutines.*

@Composable
internal fun SkillSettings(account: SignedIn, onBack: () -> Unit) {
    val session = account.session
    val personal = retain(session) { SkillList(session, account.skills) }
    // Kept here, because the organizations load again after a rotation.
    var shared by retain(session) { mutableStateOf<Map<Organization, SkillList?>?>(null) }
    SettingsPage(R.string.pinned_skills, onBack) {
        Text(stringResource(R.string.skills_personal), style = CoderTheme.type.heading)
        SkillSection(personal)
        SettingsOrganizations(session) { organizations ->
            var retry by remember { mutableIntStateOf(0) }
            LaunchedEffect(organizations, retry) {
                if (shared?.containsValue(null) != false) shared = session.organizationSkills(account.skills, organizations)
            }
            val rows = shared
            if (rows == null) CoderSpinner() else if (rows.isNotEmpty()) {
                HorizontalDivider(color = CoderTheme.colors.borderDefault)
                Text(stringResource(R.string.skills_org), style = CoderTheme.type.heading)
                OrganizationChoice(rows.keys.toList()) { org ->
                    val list = rows[org]
                    if (list == null) SettingsLoadError { retry++ } else key(list) { SkillSection(list) }
                }
            }
        }
    }
}

@Composable
private fun SkillSection(list: SkillList) {
    val scope = rememberCoroutineScope()
    val download = LocalAttachmentDownload.current
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(list, attempt) { list.load() }
    if (list.failed) SettingsLoadError { attempt++ }
    val skills = list.skills
    if (skills == null) {
        if (!list.failed) CoderSpinner()
        return
    }
    val busy = list.busy
    val error = list.failure?.let { (it as? HttpFailure)?.apiMessage ?: stringResource(R.string.chat_load_failed) }
    val prefs = list.preferences?.takeIf { it.editable }
    FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (!list.shared) Button(enabled = !busy && !list.full, onClick = list::create) { Text(stringResource(R.string.skills_add)) }
        if (skills.isNotEmpty()) OutlinedButton(enabled = !busy && download != null, onClick = {
            scope.launch {
                list.run {
                    val bytes = withContext(Dispatchers.IO) { skillArchive(skills, list::content) }
                    download?.invoke(if (list.shared) "organization-skills.zip" else "personal-skills.zip", bytes)
                }
            }
        }) { Text(stringResource(R.string.skills_export)) }
    }
    if (!list.shared && skills.isEmpty()) Text(stringResource(R.string.skills_none))
    if (!list.shared && list.full) Text(stringResource(R.string.skills_max))
    if (prefs != null) Row(Modifier.heightIn(min = 48.dp).toggleable(!prefs.disabled,
        enabled = !busy, role = Role.Switch, onValueChange = { scope.launch { list.useAll(it) } }),
        verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.skills_use_all), Modifier.weight(1f), style = CoderTheme.type.body)
        Switch(!prefs.disabled, onCheckedChange = null, enabled = !busy, colors = coderSwitchColors())
    }
    if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
    if (list.editor == null && list.removing == null) error?.let { Text(it, color = CoderTheme.colors.contentDestructive) }
    for (skill in skills) key(skill.id) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f).heightIn(min = 48.dp).clickable(enabled = !busy, role = Role.Button) {
                scope.launch { list.open(skill.name) }
            }) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), itemVerticalAlignment = Alignment.CenterVertically) {
                    Text(skill.name, style = CoderTheme.type.listTitle)
                    if (!skill.modelInvocable) SkillBadge(stringResource(R.string.project_skills_row_manual_only))
                }
                Text(skill.description, style = CoderTheme.type.listSupporting, color = CoderTheme.colors.contentSecondary,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (!list.shared || prefs != null) {
                val label = stringResource(if (list.shared) R.string.skills_use else R.string.skills_enable, skill.name)
                Switch(if (prefs == null) skill.enabled else skill.id !in prefs.excluded,
                    { scope.launch { list.enable(skill, it) } },
                    Modifier.semantics { contentDescription = label }, enabled = !busy && prefs?.disabled != true, colors = coderSwitchColors())
            }
            var menu by remember { mutableStateOf(false) }
            Box {
                IconButton(onClick = { menu = true }, enabled = !busy) {
                    Icon(painterResource(R.drawable.ic_more), stringResource(R.string.action_more))
                }
                AgentMenu(menu, { menu = false }) {
                    DropdownMenuItem(text = { Text(stringResource(R.string.skills_download)) }, enabled = download != null,
                        onClick = {
                            menu = false
                            scope.launch { list.run { download?.invoke("${skill.name}.md", list.content(skill.name).toByteArray()) } }
                        })
                    if (!list.shared) DropdownMenuItem(text = { Text(stringResource(R.string.skills_delete),
                        color = CoderTheme.colors.contentDestructive) }, onClick = {
                        menu = false
                        list.askToRemove(skill.name)
                    })
                }
            }
        }
    }
    list.editor?.let { initial ->
        SkillFile(initial, list.shared, busy, error, list::close) { scope.launch { list.save(it) } }
    }
    list.removing?.let { name ->
        AlertDialog(onDismissRequest = list::close, title = { Text(stringResource(R.string.skills_delete)) },
            text = { Text(error ?: stringResource(R.string.skills_confirm_delete, name)) },
            confirmButton = { TextButton(enabled = !busy, onClick = { scope.launch { list.remove() } }) {
                Text(stringResource(R.string.skills_delete), color = CoderTheme.colors.contentDestructive)
            } }, dismissButton = { TextButton(enabled = !busy, onClick = list::close) { Text(stringResource(android.R.string.cancel)) } })
    }
}

@Composable
private fun SkillFile(initial: SkillEditor, readOnly: Boolean, busy: Boolean, error: String?, close: () -> Unit, save: (SkillEditor) -> Unit) {
    var skill by retain(initial) { mutableStateOf(initial) }
    val value = skill.content
    val tooLarge = value.toByteArray().size > SKILL_MAX_SIZE_BYTES
    var importError by remember { mutableStateOf<Int?>(null) }
    var reading by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val resolver = LocalContext.current.applicationContext.contentResolver
    val picker = rememberLauncherForActivityResult(OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            reading = true
            try {
                val content = withContext(Dispatchers.IO) {
                    AttachmentFile(resolver, uri).readBounded(SKILL_MAX_SIZE_BYTES)?.decodeToString(throwOnInvalidSequence = true)
                }
                importError = when {
                    content == null -> R.string.skills_size
                    content.isBlank() -> R.string.skills_file_empty
                    else -> { skill = skill.imported(content); null }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                importError = R.string.skills_file_error
            } finally { reading = false }
        }
    }
    AgentSheet(close, canHide = { !busy }) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(initial.name ?: stringResource(R.string.skills_add), style = CoderTheme.type.heading)
            if (readOnly) Text(stringResource(R.string.skills_readonly), style = CoderTheme.type.caption)
            // Stays in place, or the line that is typed would leave the view.
            if (!readOnly) OutlinedButton(enabled = !busy && !reading && value == initial.content, onClick = {
                try {
                    picker.launch(arrayOf("text/*", "application/octet-stream"))
                } catch (_: ActivityNotFoundException) {
                    importError = R.string.skills_file_error
                }
            }) { Text(stringResource(R.string.skills_import)) }
            OutlinedTextField(value, { skill = skill.edited(it); importError = null }, readOnly = readOnly || busy || reading, textStyle = CoderTheme.type.code,
                modifier = Modifier.fillMaxWidth(), minLines = 8, maxLines = 16, isError = tooLarge,
                label = { Text(stringResource(R.string.skills_file)) }, placeholder = { Text(stringResource(R.string.skills_hint)) })
            SkillSwitch(R.string.project_skills_editor_invocable, R.string.project_skills_editor_invocable_help,
                skill.modelInvocable, !readOnly && !busy && !reading) { skill = skill.copy(modelInvocable = it) }
            val message = if (tooLarge) stringResource(R.string.skills_size) else importError?.let { stringResource(it) } ?: error
            if (message != null) Text(message, color = CoderTheme.colors.contentDestructive)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                TextButton(onClick = close, enabled = !busy) { Text(stringResource(if (readOnly) android.R.string.ok else android.R.string.cancel)) }
                if (!readOnly) Button(onClick = { save(skill) }, enabled = !busy && !reading && !tooLarge && value.isNotBlank() && skill != initial) {
                    Text(stringResource(if (initial.name == null) R.string.skills_create else R.string.skills_save))
                }
            }
        }
    }
}
