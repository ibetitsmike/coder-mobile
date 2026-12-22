package com.coder.agents.ui

import android.content.Context
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SessionExpired
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.ListeningPort
import com.coder.agents.workspaces.PortsModel
import com.coder.agents.workspaces.PortShare
import com.coder.agents.workspaces.levelLabel
import com.coder.agents.workspaces.maxPort
import com.coder.agents.workspaces.minPort
import com.coder.agents.workspaces.portProtocols
import com.coder.agents.workspaces.protocolLabel
import com.coder.agents.workspaces.shareLevels
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

// One agent's "Open ports" popover (PortForwardButton.tsx:216-656) as a
// sheet: the listening ports with the workspace's protocol, a port field
// that filters them and connects to any port, and the shared ports with
// their protocol, sharing level and Remove (DECISIONS P24). The "Share
// port" form opens inside the sheet.
@Composable
internal fun PortsSheet(model: PortsModel, onExpired: () -> Unit, back: () -> Unit) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var form by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(model) { load(model, scope, onExpired) }
    val title = stringResource(if (form) R.string.ports_form_title else R.string.ports_title)
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    AgentSheet(onDismissRequest = back, skipPartiallyExpanded = false,
        modifier = Modifier.semantics { paneTitle = title }) {
        Column(Modifier.fillMaxWidth()) {
            Row(Modifier.padding(start = 4.dp, end = 16.dp, bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = { if (form) form = false else back() }) {
                    Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back))
                }
                Column {
                    Text(title, style = type.heading)
                    Text(model.agent.name, style = type.mono, color = colors.contentSecondary,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
            HorizontalDivider(color = colors.borderDefault)
            LazyColumn(contentPadding = PaddingValues(vertical = 12.dp)) {
                if (form) {
                    item { ShareForm(model, scope, onExpired) { form = false } }
                } else {
                    item { model.changeError?.let { PortsError(errorText(it)) } }
                    item { ListeningSection(model) }
                    items(model.filteredPorts, key = { it.port }) { port ->
                        ListeningRow(model, port, context, scope, onExpired)
                    }
                    item {
                        when {
                            !model.listeningReady -> Centered { CoderSpinner() }
                            model.portsEmpty() -> Text(stringResource(R.string.ports_empty),
                                Modifier.padding(horizontal = 20.dp), style = type.bodySmall,
                                color = colors.contentSecondary)
                            model.emptyMessage() -> Text(
                                if (model.typedPort != null) stringResource(R.string.ports_no_match_connect, model.trimmedQuery)
                                else stringResource(R.string.ports_no_match_invalid, model.trimmedQuery, minPort, maxPort),
                                Modifier.padding(horizontal = 20.dp), style = type.bodySmall,
                                color = colors.contentSecondary)
                        }
                    }
                    item {
                        Text(stringResource(R.string.ports_shared),
                            Modifier.padding(start = 20.dp, top = 16.dp, bottom = 4.dp), style = type.label,
                            color = colors.contentSecondary)
                    }
                    when {
                        !model.templateLoaded -> item { Centered { CoderSpinner() } }
                        !model.canSharePorts -> item {
                            Text(stringResource(R.string.ports_shared_disabled),
                                Modifier.padding(horizontal = 20.dp), style = type.bodySmall,
                                color = colors.contentSecondary)
                        }
                        else -> {
                            items(model.sharedPorts, key = { it.port }) { share ->
                                SharedRow(model, share, context, scope, onExpired)
                            }
                            if (model.sharesFailed) item {
                                PortsError(errorText(model.sharesError!!)) { model.retryShares() }
                            }
                            if (model.showsShareControls) item {
                                DetailLink(stringResource(R.string.ports_form_title), onClick = { form = true },
                                    icon = { DetailIcon(R.drawable.ic_plus) }) { Chevron(false) }
                            }
                        }
                    }
                    item {
                        if (model.templateLoaded) {
                            Footnote(stringResource(if (model.canSharePorts) R.string.ports_shared_help
                            else R.string.ports_shared_disabled))
                            if (model.levelLimitNote) Footnote(
                                stringResource(if (model.levelLimitOrganization()) R.string.ports_limit_organization
                                else R.string.ports_limit_public))
                        }
                    }
                }
            }
        }
    }
}

// The model's own loads run in the sheet's scope, so leaving the sheet
// cancels them; only an expired session reaches the caller.
private suspend fun load(model: PortsModel, scope: CoroutineScope, onExpired: () -> Unit) {
    try {
        model.load(scope)
    } catch (_: SessionExpired) {
        onExpired()
    }
}

// One change at a time already holds in the model; only an expired session
// reaches the caller.
private fun change(model: PortsModel, scope: CoroutineScope, onExpired: () -> Unit,
    block: suspend PortsModel.() -> Unit) {
    scope.launch {
        try {
            model.block()
        } catch (e: CancellationException) {
            throw e
        } catch (_: SessionExpired) {
            onExpired()
        }
    }
}

@Composable
private fun Centered(content: @Composable () -> Unit) {
    Box(Modifier.fillMaxWidth().padding(vertical = 12.dp), contentAlignment = Alignment.Center) { content() }
}

@Composable
private fun Footnote(text: String) {
    Text(text, Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 4.dp),
        style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
}

@Composable
private fun errorText(error: Exception): String =
    (error as? HttpFailure)?.apiMessage ?: stringResource(R.string.ports_error_fallback)

// A failed change shows its message above the lists; a failed shares fetch
// retries (DECISIONS P24).
@Composable
private fun PortsError(text: String, retry: (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Text(text, Modifier.weight(1f), style = CoderTheme.type.bodySmall,
            color = CoderTheme.colors.contentDestructive, maxLines = 3)
        retry?.let { TextButton(onClick = it) { Text(stringResource(R.string.ports_retry)) } }
    }
}

@Composable
private fun ListeningSection(model: PortsModel) {
    val type = CoderTheme.type
    val colors = CoderTheme.colors
    Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp)) {
        Text(stringResource(R.string.ports_listening), style = type.label, color = colors.contentSecondary)
        Text(stringResource(R.string.ports_listening_help), Modifier.padding(top = 2.dp),
            style = type.bodySmall, color = colors.contentSecondary)
        ChoiceField(
            label = stringResource(R.string.ports_protocol),
            options = portProtocols,
            current = model.listeningProtocol,
            text = { protocolLabel(it) },
            onSelect = { model.setListeningProtocol(it) },
            modifier = Modifier.padding(top = 8.dp),
        )
        Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(
                value = model.query, onValueChange = { model.query = it },
                modifier = Modifier.weight(1f), singleLine = true,
                label = { Text(stringResource(R.string.ports_port)) },
                textStyle = type.body,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
            )
            val context = LocalContext.current
            OutlinedButton(onClick = { context.openWebLink(model.connectUrl) },
                enabled = model.connectUrl != null) {
                Icon(painterResource(R.drawable.ic_external), null, Modifier.size(16.dp))
                Spacer(Modifier.width(6.dp))
                Text(stringResource(R.string.ports_connect))
            }
        }
    }
}

// The listening row opens the port's URL; the share button shares it at the
// listening protocol and the default level (PortForwardButton.tsx:266-268).
@Composable
private fun ListeningRow(model: PortsModel, port: ListeningPort, context: Context,
    scope: CoroutineScope, onExpired: () -> Unit) {
    val url = model.listeningUrl(port.port)
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .then(if (url == null) Modifier else Modifier.clickable(role = Role.Button) { context.openWebLink(url) })
        .padding(horizontal = 20.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        DetailIcon(R.drawable.ic_receipt_globe)
        Column(Modifier.weight(1f)) {
            Text(port.port.toString(), style = type.listTitle)
            if (port.processName.isNotEmpty()) Text(port.processName, style = type.bodySmall,
                color = colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (model.pendingPort == port.port) CoderSpinner(size = 16.dp, label = null)
        if (model.showsShareControls) IconButton(
            onClick = { change(model, scope, onExpired) { share(port) } },
            enabled = !model.changePending) {
            Icon(painterResource(R.drawable.ic_action_share),
                stringResource(R.string.ports_share_port, port.port))
        }
    }
}

// The shared row opens the port's URL; with the update permission its
// protocol and level menus change it and the level menu ends with Remove
// (PortForwardButton.tsx:494-560). Read-only rows show the two as text.
@Composable
private fun SharedRow(model: PortsModel, share: PortShare, context: Context,
    scope: CoroutineScope, onExpired: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .clickable(role = Role.Button) { context.openWebLink(model.url(share)) }
        .padding(horizontal = 20.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        DetailIcon(levelIcon(share.level))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text(share.port.toString(), style = type.listTitle)
                if (model.pendingPort == share.port) CoderSpinner(size = 16.dp, label = null)
            }
            if (model.showsShareControls) {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    MenuChip(protocolLabel(share.protocol),
                        stringResource(R.string.ports_protocol_for, share.port, protocolLabel(share.protocol)),
                        enabled = !model.changePending) {
                        for (option in portProtocols) DropdownMenuItem(
                            text = { Text(protocolLabel(option), style = type.body) },
                            trailingIcon = { if (option == share.protocol) Icon(painterResource(R.drawable.ic_check), null) },
                            onClick = { change(model, scope, onExpired) { setProtocol(option, share) } },
                        )
                    }
                    MenuChip(levelLabel(share.level),
                        stringResource(R.string.ports_level_for, share.port, levelLabel(share.level)),
                        enabled = !model.changePending) {
                        // The levels the template does not allow stay listed and
                        // disabled (DECISIONS P24).
                        for (level in shareLevels) DropdownMenuItem(
                            text = { Text(levelLabel(level), style = type.body) },
                            enabled = model.isAllowed(level),
                            trailingIcon = { if (level == share.level) Icon(painterResource(R.drawable.ic_check), null) },
                            onClick = { change(model, scope, onExpired) { setLevel(level, share) } },
                        )
                        HorizontalDivider(color = colors.borderDefault)
                        DropdownMenuItem(
                            text = { Text(stringResource(R.string.ports_remove), color = colors.contentDestructive) },
                            leadingIcon = { Icon(painterResource(R.drawable.ic_trash), null, Modifier.size(20.dp),
                                tint = colors.contentDestructive) },
                            onClick = { change(model, scope, onExpired) { remove(share) } },
                        )
                    }
                }
            } else {
                Text(protocolLabel(share.protocol) + " \u00B7 " + levelLabel(share.level),
                    style = type.bodySmall, color = colors.contentSecondary)
            }
        }
    }
}

// LockOpenIcon, BuildingIcon and LockIcon (PortForwardButton.tsx:494-500).
private fun levelIcon(level: String) = when (level) {
    "public" -> R.drawable.ic_lock_open
    "organization" -> R.drawable.ic_building
    else -> R.drawable.ic_lock
}

// A value chip that opens a dropdown, like the web's menu buttons.
@Composable
private fun MenuChip(label: String, description: String, enabled: Boolean,
    content: @Composable ColumnScope.() -> Unit) {
    var menu by remember { mutableStateOf(false) }
    Box {
        Surface(onClick = { menu = true }, enabled = enabled, shape = RoundedCornerShape(10.dp),
            color = CoderTheme.colors.surfaceTertiary,
            modifier = Modifier.semantics { contentDescription = description }) {
            Row(Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(label, style = CoderTheme.type.caption, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Icon(painterResource(R.drawable.ic_down), null, Modifier.size(12.dp))
            }
        }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }, content = content)
    }
}

// The "Share port" form (PortForwardButton.tsx:576-656). The form keeps its
// values when the change fails, so the message shows over what was sent.
@Composable
private fun ShareForm(model: PortsModel, scope: CoroutineScope, onExpired: () -> Unit,
    submitted: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        OutlinedTextField(
            value = model.formPort, onValueChange = { model.formPort = it },
            modifier = Modifier.fillMaxWidth(), singleLine = true, enabled = !model.changePending,
            label = { Text(stringResource(R.string.ports_port)) }, textStyle = type.body,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
        )
        ChoiceField(
            label = stringResource(R.string.ports_protocol),
            options = portProtocols,
            current = model.formProtocol,
            text = { protocolLabel(it) },
            enabled = !model.changePending,
            onSelect = { model.formProtocol = it },
        )
        ChoiceField(
            label = stringResource(R.string.ports_level),
            options = shareLevels,
            current = model.formLevelValue,
            text = { levelLabel(it) },
            enabled = !model.changePending,
            // The levels the template does not allow stay listed and disabled.
            isEnabled = model::isAllowed,
            onSelect = { model.formLevel = it },
        )
        Column {
            if (model.formPortInvalid()) Text(stringResource(R.string.ports_form_invalid, minPort, maxPort),
                style = type.bodySmall, color = colors.contentDestructive)
            if (model.levelLimitNote) Text(
                stringResource(if (model.levelLimitOrganization()) R.string.ports_limit_organization
                else R.string.ports_limit_public),
                style = type.bodySmall, color = colors.contentSecondary)
        }
        OutlinedButton(onClick = { scope.launch {
            try {
                if (model.submitForm()) submitted()
            } catch (e: CancellationException) {
                throw e
            } catch (_: SessionExpired) {
                onExpired()
            }
        } }, enabled = model.canSubmitForm, modifier = Modifier.fillMaxWidth()) {
            Icon(painterResource(R.drawable.ic_action_share), null, Modifier.size(16.dp))
            Spacer(Modifier.width(6.dp))
            Text(stringResource(R.string.ports_form_submit))
            if (model.changePending) {
                Spacer(Modifier.width(8.dp))
                CoderSpinner(size = 16.dp, label = null)
            }
        }
    }
}
