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
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SessionExpired
import com.coder.agents.auth.SignedIn
import com.coder.agents.chats.SKILLS_MAX_PER_OWNER
import com.coder.agents.chats.SKILL_MAX_SIZE_BYTES
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.*
import okhttp3.Request
import org.json.JSONObject

@Composable
internal fun SkillSettings(account: SignedIn, onExpired: () -> Unit, onBack: () -> Unit) {
    val session = account.session
    val origin = session.account.origin
    SettingsPage(R.string.pinned_skills, onBack) {
        var personal by remember { mutableStateOf<List<ManagedSkill>?>(null) }
        var attempt by remember { mutableIntStateOf(0) }
        var failed by remember { mutableStateOf(false) }
        LaunchedEffect(attempt) {
            failed = false
            try {
                personal = optionalRequest { managedSkills(session.get(origin.personalSkills)) }
                failed = personal == null
            } catch (_: SessionExpired) { onExpired() }
        }
        Text(stringResource(R.string.skills_personal), style = CoderTheme.type.heading)
        when {
            failed -> SettingsLoadError { attempt++ }
            personal == null -> CoderSpinner()
            else -> SkillSection(account, personal.orEmpty(), null, onExpired) { attempt++ }
        }
        SettingsOrganizations(session, onExpired) { organizations ->
            var lists by remember { mutableStateOf<Map<Organization, List<ManagedSkill>?>?>(null) }
            var retry by remember { mutableIntStateOf(0) }
            LaunchedEffect(organizations, retry) {
                try {
                    // A failed child of the effect itself would escape this catch.
                    lists = coroutineScope {
                        organizations.map { org -> async {
                            val url = SkillRequests(origin, SkillScope(org.id)).skills
                            org to optionalRequest { managedSkills(session.get(url)).filter { it.enabled } }
                        } }.awaitAll()
                    }.toMap().filterValues { it == null || it.isNotEmpty() }
                } catch (_: SessionExpired) { onExpired() }
            }
            val rows = lists
            if (rows == null) CoderSpinner() else if (rows.isNotEmpty()) {
                HorizontalDivider(color = CoderTheme.colors.borderDefault)
                Text(stringResource(R.string.skills_org), style = CoderTheme.type.heading)
                OrganizationChoice(rows.keys.toList()) { org ->
                    val enabled = rows[org]
                    if (enabled == null) SettingsLoadError { retry++ }
                    else SkillSection(account, enabled, SkillRequests(origin, SkillScope(org.id)), onExpired) { retry++ }
                }
            }
        }
    }
}

private data class SkillEditor(val name: String?, val content: String)

@Composable
private fun SkillSection(account: SignedIn, skills: List<ManagedSkill>, org: SkillRequests?,
    onExpired: () -> Unit, refresh: () -> Unit) {
    val session = account.session
    val personal = remember(session) { PersonalSkillRequests(session.account.origin) }
    val scope = rememberCoroutineScope()
    val download = LocalAttachmentDownload.current
    val fallback = stringResource(R.string.chat_load_failed)
    var editor by retain(session) { mutableStateOf<SkillEditor?>(null) }
    var removing by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var preferences by remember { mutableStateOf<SkillPreferences?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    var prefsFailed by remember { mutableStateOf(false) }
    if (org != null) LaunchedEffect(org.preferences, attempt) {
        prefsFailed = false
        try {
            preferences = optionalRequest { SkillPreferences.decode(session.get(org.preferences)) }
            prefsFailed = preferences == null
        } catch (_: SessionExpired) { onExpired() }
    }
    suspend fun content(name: String) = JSONObject(session.get((org?.skills ?: personal.list).skillDetail(name))).getString("content")
    fun runAction(block: suspend () -> Unit) {
        if (busy) return
        busy = true
        error = null
        scope.launch {
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (_: SessionExpired) {
                onExpired()
            } catch (e: Exception) {
                error = (e as? HttpFailure)?.apiMessage ?: fallback
            } finally { busy = false }
        }
    }
    fun update(request: Request) = runAction {
        val result = session.request(request)
        account.skills.invalidate()
        editor = null
        removing = null
        if (org == null) refresh() else preferences = SkillPreferences.decode(result)
    }
    val prefs = preferences?.takeIf { it.editable }
    FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (org == null) Button(enabled = !busy && skills.size < SKILLS_MAX_PER_OWNER, onClick = {
            error = null
            editor = SkillEditor(null, "")
        }) { Text(stringResource(R.string.skills_add)) }
        if (skills.isNotEmpty()) OutlinedButton(enabled = !busy && download != null, onClick = {
            runAction {
                val bytes = withContext(Dispatchers.IO) { skillArchive(skills, ::content) }
                download?.invoke(if (org == null) "personal-skills.zip" else "organization-skills.zip", bytes)
            }
        }) { Text(stringResource(R.string.skills_export)) }
    }
    if (org == null && skills.isEmpty()) Text(stringResource(R.string.skills_none))
    if (org == null && skills.size >= SKILLS_MAX_PER_OWNER) Text(stringResource(R.string.skills_max))
    if (prefsFailed) SettingsLoadError { attempt++ }
    if (org != null && prefs != null) Row(Modifier.heightIn(min = 48.dp).toggleable(!prefs.disabled,
        enabled = !busy, role = Role.Switch, onValueChange = { update(org.useInChats(null, it)) }),
        verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.skills_use_all), Modifier.weight(1f), style = CoderTheme.type.body)
        Switch(!prefs.disabled, onCheckedChange = null, enabled = !busy, colors = coderSwitchColors())
    }
    if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
    if (editor == null && removing == null) error?.let { Text(it, color = CoderTheme.colors.contentDestructive) }
    for (skill in skills) key(skill.id) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f).heightIn(min = 48.dp).clickable(enabled = !busy, role = Role.Button) {
                runAction { editor = SkillEditor(skill.name, content(skill.name)) }
            }) {
                Text(skill.name, style = CoderTheme.type.listTitle)
                Text(skill.description, style = CoderTheme.type.listSupporting, color = CoderTheme.colors.contentSecondary,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (org == null || prefs != null) {
                val label = stringResource(if (org == null) R.string.skills_enable else R.string.skills_use, skill.name)
                Switch(if (prefs == null) skill.enabled else skill.id !in prefs.excluded,
                    { update(org?.useInChats(skill.id, it) ?: personal.enable(skill.name, it)) },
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
                            runAction { download?.invoke("${skill.name}.md", content(skill.name).toByteArray()) }
                        })
                    if (org == null) DropdownMenuItem(text = { Text(stringResource(R.string.skills_delete),
                        color = CoderTheme.colors.contentDestructive) }, onClick = {
                        menu = false
                        error = null
                        removing = skill.name
                    })
                }
            }
        }
    }
    fun close() {
        if (busy) return
        error = null
        removing = null
        editor = null
    }
    editor?.let { initial ->
        SkillFile(initial, org != null, busy, error, ::close) { update(personal.save(initial.name, it)) }
    }
    removing?.let { name ->
        AlertDialog(onDismissRequest = ::close, title = { Text(stringResource(R.string.skills_delete)) },
            text = { Text(error ?: stringResource(R.string.skills_confirm_delete, name)) },
            confirmButton = { TextButton(enabled = !busy, onClick = { update(personal.delete(name)) }) {
                Text(stringResource(R.string.skills_delete), color = CoderTheme.colors.contentDestructive)
            } }, dismissButton = { TextButton(enabled = !busy, onClick = ::close) { Text(stringResource(android.R.string.cancel)) } })
    }
}

@Composable
private fun SkillFile(initial: SkillEditor, readOnly: Boolean, busy: Boolean, error: String?, close: () -> Unit, save: (String) -> Unit) {
    var value by retain(initial) { mutableStateOf(initial.content) }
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
                    else -> { value = content; null }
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
            if (!readOnly && value == initial.content) OutlinedButton(enabled = !busy && !reading, onClick = {
                try {
                    picker.launch(arrayOf("text/*", "application/octet-stream"))
                } catch (_: ActivityNotFoundException) {
                    importError = R.string.skills_file_error
                }
            }) { Text(stringResource(R.string.skills_import)) }
            OutlinedTextField(value, { value = it; importError = null }, readOnly = readOnly || busy || reading, textStyle = CoderTheme.type.code,
                modifier = Modifier.fillMaxWidth(), minLines = 8, maxLines = 16, isError = tooLarge,
                label = { Text(stringResource(R.string.skills_file)) }, placeholder = { Text(stringResource(R.string.skills_hint)) })
            val message = if (tooLarge) stringResource(R.string.skills_size) else importError?.let { stringResource(it) } ?: error
            if (message != null) Text(message, color = CoderTheme.colors.contentDestructive)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                TextButton(onClick = close, enabled = !busy) { Text(stringResource(if (readOnly) android.R.string.ok else android.R.string.cancel)) }
                if (!readOnly) Button(onClick = { save(value) }, enabled = !busy && !reading && !tooLarge && value.isNotBlank() && value != initial.content) {
                    Text(stringResource(if (initial.name == null) R.string.skills_create else R.string.skills_save))
                }
            }
        }
    }
}
