package com.coder.agents.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import com.coder.agents.conversation.memberOrganizations
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.Organization

@Composable
internal fun SettingsPage(
    title: Int,
    onBack: () -> Unit,
    help: Int? = null,
    actions: @Composable RowScope.() -> Unit = {},
    outsideContent: (@Composable ColumnScope.() -> Unit)? = null,
    keyboardPadding: Boolean = false,
    content: @Composable ColumnScope.() -> Unit,
) {
    val frame = Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).then(
        if (keyboardPadding) Modifier.imePadding() else Modifier,
    )
    Column(frame) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) {
                Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back))
            }
            Text(stringResource(title), Modifier.weight(1f).semantics { heading() }, style = CoderTheme.type.heading)
            if (help != null) SettingsHelp(title, help)
            actions()
        }
        if (outsideContent != null) {
            Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                outsideContent.invoke(this)
            }
        }
        val fields = if (outsideContent == null) {
            Modifier.verticalScroll(rememberScrollState()).padding(16.dp)
        } else {
            Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState()).padding(16.dp)
        }
        Column(fields, verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
    }
}

@Composable
internal fun SettingsHelp(title: Int, help: Int) {
    var open by remember { mutableStateOf(false) }
    IconButton(onClick = { open = true }) {
        Icon(painterResource(R.drawable.ic_info), stringResource(R.string.settings_details),
            Modifier.size(20.dp), tint = CoderTheme.colors.contentSecondary)
    }
    if (open) AlertDialog(
        onDismissRequest = { open = false },
        title = { Text(stringResource(title), style = CoderTheme.type.heading) },
        text = { Text(stringResource(help), Modifier.verticalScroll(rememberScrollState()), style = CoderTheme.type.body) },
        confirmButton = { TextButton(onClick = { open = false }) { Text(stringResource(android.R.string.ok)) } },
    )
}

@Composable
internal fun SettingsOrganizations(
    session: Session,
    content: @Composable (List<Organization>) -> Unit,
) {
    var organizations by remember(session) { mutableStateOf<List<Organization>?>(null) }
    var failed by remember { mutableStateOf(false) }
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(session, attempt) {
        failed = false
        organizations = optionalRequest { session.memberOrganizations() }
        failed = organizations == null
    }
    val rows = organizations
    when {
        failed -> SettingsLoadError { attempt++ }
        rows == null -> CoderSpinner()
        else -> content(rows)
    }
}

@Composable
internal fun OrganizationChoice(organizations: List<Organization>, content: @Composable (Organization) -> Unit) {
    var selected by rememberSaveable { mutableStateOf<String?>(null) }
    val current = organizations.firstOrNull { it.id == selected } ?: organizations.firstOrNull() ?: return
    if (organizations.size > 1) ChoiceField(stringResource(R.string.settings_organization), organizations,
        current, { it.name }) { selected = it.id }
    else Text(current.name, style = CoderTheme.type.listTitle)
    key(current.id) { content(current) }
}
