package com.coder.agents.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.ChatSource
import com.coder.agents.chats.ProjectAccessModel
import com.coder.agents.chats.ProjectInstructionsModel
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.launch

internal enum class SetupScreen { Instructions, Skills, Access }

internal class ProjectSetupModels(
    val instructions: ProjectInstructionsModel,
    val skills: ProjectSkillsModel,
    val access: ProjectAccessModel,
)

@Composable
internal fun rememberProjectSetup(
    source: ChatSource,
    project: ChatProject,
    onSkillsChanged: suspend () -> Unit,
    refreshProjects: () -> Unit,
    onExpired: () -> Unit,
): ProjectSetupModels {
    // Keyed by what each model reads: another change to the project must not
    // reload it or drop an open draft.
    val instructions = remember(source, project.id, project.update) { ProjectInstructionsModel(source, project, onExpired) }
    val skills = remember(source, project.id, project.update) { ProjectSkillsModel(source, project, onExpired, onSkillsChanged) }
    val access = remember(source, project.id, project.share) { ProjectAccessModel(source, project, onExpired, refreshProjects) }
    // Returning to the app shows what others changed meanwhile, also on the
    // screens these rows open.
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle, instructions) { lifecycle.repeatOnStart(onExpired) { instructions.load() } }
    LaunchedEffect(lifecycle, skills) { lifecycle.repeatOnStart(onExpired) { skills.load() } }
    LaunchedEffect(lifecycle, access) { lifecycle.repeatOnStart(onExpired) { access.load() } }
    return ProjectSetupModels(instructions, skills, access)
}

@Composable
internal fun ProjectSetupScreen(screen: SetupScreen, setup: ProjectSetupModels, onBack: () -> Unit) = when (screen) {
    SetupScreen.Instructions -> ProjectInstructionsScreen(setup.instructions, onBack)
    SetupScreen.Skills -> ProjectSkillsScreen(setup.skills, onBack)
    SetupScreen.Access -> ProjectAccessScreen(setup.access, onBack)
}

// The project page's rows (iOS ProjectPageView setupBlock).
@Composable
internal fun ProjectSetupCard(setup: ProjectSetupModels, onOpen: (SetupScreen) -> Unit) {
    val colors = CoderTheme.colors
    val scope = rememberCoroutineScope()
    SettingsGroup {
        val instructions = setup.instructions
        val text = instructions.saved
        val canUpdate = instructions.project.update
        SetupRow(
            icon = R.drawable.ic_receipt_file_text,
            title = stringResource(R.string.project_instructions),
            subtitle = when {
                text == null -> null
                text.isNotEmpty() -> text.trimEnd()
                canUpdate -> stringResource(R.string.project_instructions_empty_editor)
                else -> stringResource(R.string.project_instructions_empty_reader)
            },
            // Readers see the whole text, as on iOS.
            subtitleLines = if (canUpdate) 3 else Int.MAX_VALUE,
            loading = text == null && !instructions.failed,
            enabled = text != null && (canUpdate || text.isNotEmpty()),
        ) { onOpen(SetupScreen.Instructions) }
        if (instructions.failed) SettingsLoadError { scope.launch { instructions.load() } }
        HorizontalDivider(color = colors.borderDefault)
        val skills = skillsSummary(setup.skills)
        SetupRow(R.drawable.ic_sparkle, stringResource(R.string.project_skills_title), value = skills,
            loading = skills == null) { onOpen(SetupScreen.Skills) }
        val access = setup.access
        if (!access.sharingDisabled) {
            HorizontalDivider(color = colors.borderDefault)
            val value = accessSummary(access)
            SetupRow(R.drawable.ic_shared,
                stringResource(if (access.canManage) R.string.project_access_manage else R.string.project_access_view),
                value = value, loading = value == null) { onOpen(SetupScreen.Access) }
        }
    }
}

@Composable
private fun SetupRow(
    icon: Int,
    title: String,
    subtitle: String? = null,
    subtitleLines: Int = 1,
    value: String? = null,
    loading: Boolean = false,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(enabled = enabled, role = Role.Button, onClick = onClick)
        .padding(vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(painterResource(icon), null, Modifier.size(20.dp), tint = colors.contentSecondary)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            // The value moves under the title when both do not fit.
            FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween,
                itemVerticalAlignment = Alignment.CenterVertically) {
                Text(title, Modifier.padding(end = 12.dp), style = type.listTitle)
                if (value != null) Text(value, style = type.bodySmall, color = colors.contentSecondary)
            }
            if (subtitle != null) Text(subtitle, style = type.bodySmall, color = colors.contentSecondary,
                maxLines = subtitleLines, overflow = TextOverflow.Ellipsis)
        }
        if (loading) CoderSpinner(size = 16.dp)
        if (enabled) Icon(painterResource(R.drawable.ic_conversation_chevron), null, Modifier.size(20.dp),
            tint = colors.contentSecondary)
    }
}

// "None", or the count and how many are disabled. Null while the list loads.
@Composable
private fun skillsSummary(model: ProjectSkillsModel): String? {
    val skills = model.skills ?: return if (model.failed) stringResource(R.string.project_setup_unknown) else null
    if (skills.isEmpty()) return stringResource(R.string.project_skills_summary_none)
    val count = pluralStringResource(R.plurals.project_skills_summary, skills.size, skills.size)
    val disabled = skills.count { !it.enabled }
    return if (disabled > 0) stringResource(R.string.project_skills_summary_disabled, count, disabled) else count
}

@Composable
private fun accessSummary(model: ProjectAccessModel): String? {
    val entries = model.entries ?: return if (model.failure != null) stringResource(R.string.project_setup_unknown) else null
    val groups = entries.filter { it.group != null }
    return membersText(entries.size - groups.size, groups.size, groups.any { it.isEveryone })
}
