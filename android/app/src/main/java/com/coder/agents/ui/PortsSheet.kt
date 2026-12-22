package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SessionExpired
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.PortShare
import com.coder.agents.workspaces.PortsModel
import com.coder.agents.workspaces.parsePort
import com.coder.agents.workspaces.portProtocols
import com.coder.agents.workspaces.portRange
import com.coder.agents.workspaces.shareLevels
import com.coder.agents.workspaces.url
import kotlinx.coroutines.launch
import okhttp3.HttpUrl

@Composable
internal fun PortsSheet(model: PortsModel, onExpired: () -> Unit, onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var form by rememberSaveable { mutableStateOf(false) }
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(lifecycle, model, attempt) { lifecycle.repeatOnStart(onExpired) { model.load() } }
    fun change(block: suspend PortsModel.() -> Unit) {
        scope.launch {
            try {
                model.block()
            } catch (_: SessionExpired) {
                onExpired()
            }
        }
    }
    val title = stringResource(if (form) R.string.ports_share else R.string.ports_title)
    AgentSheet(onDismissRequest = onDismiss, modifier = Modifier.semantics { paneTitle = title }) {
        BackHandler(enabled = form) { form = false }
        Row(Modifier.padding(start = if (form) 4.dp else 20.dp, end = 20.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (form) IconButton(onClick = { form = false }) {
                Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back))
            }
            Column(Modifier.weight(1f)) {
                Text(title, Modifier.semantics { heading() }, style = CoderTheme.type.heading)
                Text(model.agent.name, style = CoderTheme.type.mono, color = CoderTheme.colors.contentSecondary,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        Column(Modifier.fillMaxWidth().weight(1f, fill = false).verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            model.changeError?.let {
                Text((it as? HttpFailure)?.apiMessage ?: stringResource(R.string.ports_change_failed),
                    Modifier.padding(horizontal = 4.dp), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentDestructive)
            }
            if (form) ShareForm(model) { change { if (submitForm()) form = false } }
            else {
                ListeningPorts(model, ::change)
                SharedPorts(model, ::change, retry = { attempt++ }, onForm = { form = true })
            }
        }
    }
}

@Composable
private fun Note(text: String, error: Boolean = false) = Text(text, Modifier.padding(horizontal = 4.dp),
    style = CoderTheme.type.caption, color = if (error) CoderTheme.colors.contentDestructive else CoderTheme.colors.contentSecondary)

@Composable
private fun Waiting() = Box(Modifier.fillMaxWidth().padding(vertical = 12.dp), contentAlignment = Alignment.Center) { CoderSpinner() }

@Composable
private fun rangeText(id: Int, vararg before: String) = stringResource(id, *before, portRange.first.toString(), portRange.last.toString())

@Composable
private fun ListeningPorts(model: PortsModel, change: (suspend PortsModel.() -> Unit) -> Unit) {
    val context = LocalContext.current
    val connect = model.typedPort?.let { model.host.url(it, model.listeningProtocol) }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        DetailSection(stringResource(R.string.ports_listening)) {
            ChoiceField(stringResource(R.string.ports_protocol), portProtocols, model.listeningProtocol, text = { it.uppercase() },
                modifier = Modifier.padding(vertical = 8.dp), onSelect = model::setListeningProtocol)
            Row(Modifier.padding(vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                OutlinedTextField(model.query, { model.query = it }, Modifier.weight(1f), singleLine = true,
                    label = { Text(stringResource(R.string.ports_port)) }, textStyle = CoderTheme.type.body,
                    placeholder = { Text(stringResource(R.string.ports_filter)) },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
                OutlinedButton(onClick = { context.openWebLink(connect) }, enabled = connect != null) {
                    Icon(painterResource(R.drawable.ic_external), null, Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(stringResource(R.string.ports_connect), style = CoderTheme.type.button, maxLines = 1)
                }
            }
            val unshared = model.unsharedPorts
            val query = model.query.trim()
            val message = when {
                unshared == null -> null
                unshared.isEmpty() -> stringResource(R.string.ports_empty)
                model.filteredPorts.isNotEmpty() -> null
                model.typedPort != null -> stringResource(R.string.ports_no_match_connect, query)
                else -> rangeText(R.string.ports_no_match_invalid, query)
            }
            message?.let {
                Text(it, Modifier.padding(vertical = 12.dp), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
            }
            if (unshared == null) Waiting()
            for (port in model.filteredPorts) {
                HorizontalDivider(color = CoderTheme.colors.borderDefault)
                PortRow(R.drawable.ic_receipt_globe, port.port, port.processName, model.host.url(port.port, model.listeningProtocol),
                    model.pendingPort == port.port) {
                    if (model.controls) IconButton(onClick = { change { share(port) } }, enabled = model.pendingPort == null) {
                        Icon(painterResource(R.drawable.ic_action_share), stringResource(R.string.ports_share_port, port.port.toString()),
                            Modifier.size(20.dp))
                    }
                }
            }
        }
        Note(stringResource(R.string.ports_listening_help))
    }
}

@Composable
private fun PortRow(icon: Int, port: Int, detail: String?, url: HttpUrl?, saving: Boolean, trailing: @Composable () -> Unit) {
    val context = LocalContext.current
    Row(Modifier.fillMaxWidth().clickable(enabled = url != null, role = Role.Button) { context.openWebLink(url) }
        .heightIn(min = 48.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        DetailIcon(icon)
        Text(port.toString(), style = CoderTheme.type.listTitle)
        if (!detail.isNullOrEmpty()) Text(detail, Modifier.weight(1f), style = CoderTheme.type.code,
            color = CoderTheme.colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        else Spacer(Modifier.weight(1f))
        if (saving) CoderSpinner(size = 16.dp, label = null)
        trailing()
    }
}

@Composable
private fun SharedPorts(model: PortsModel, change: (suspend PortsModel.() -> Unit) -> Unit, retry: () -> Unit, onForm: () -> Unit) {
    val failure = model.failure
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        DetailSection(stringResource(R.string.ports_shared)) {
            when {
                model.sharesLoaded && !model.canShare -> Text(stringResource(R.string.ports_shared_disabled),
                    Modifier.padding(vertical = 12.dp), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
                model.sharesLoaded -> model.shares.orEmpty().forEachIndexed { index, share ->
                    if (index > 0) HorizontalDivider(color = CoderTheme.colors.borderDefault)
                    SharedPort(model, share, change)
                }
                failure != null -> WorkspaceError(failure, retry = retry)
                else -> Waiting()
            }
            if (model.controls) {
                if (!model.shares.isNullOrEmpty()) HorizontalDivider(color = CoderTheme.colors.borderDefault)
                DetailLink(stringResource(R.string.ports_share), onForm.takeIf { model.pendingPort == null },
                    icon = { DetailIcon(R.drawable.ic_plus) }) { Chevron(false) }
            } else if (model.sharesLoaded && model.canShare && model.shares.isNullOrEmpty()) {
                Text(stringResource(R.string.ports_shared_none), Modifier.padding(vertical = 12.dp), style = CoderTheme.type.bodySmall,
                    color = CoderTheme.colors.contentSecondary)
            }
        }
        if (model.sharesLoaded && model.canShare) {
            Note(stringResource(R.string.ports_shared_help))
            LevelNote(model)
        }
    }
}

// A menu item has no tooltip, so this says why levels are disabled.
@Composable
private fun LevelNote(model: PortsModel) {
    if (model.allows("public")) return
    Note(stringResource(if (model.allows("authenticated")) R.string.ports_limit_public else R.string.ports_limit_organization))
}

@Composable
private fun SharedPort(model: PortsModel, share: PortShare, change: (suspend PortsModel.() -> Unit) -> Unit) {
    val port = share.port.toString()
    val protocol = share.protocol.uppercase()
    val level = levelLabel(share.level)
    val url = model.host.url(share.port, share.protocol)
    val saving = model.pendingPort == share.port
    if (!model.controls) return PortRow(levelIcon(share.level), share.port, null, url, saving) {
        Text("$protocol · $level", style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
    }
    FlowRow(Modifier.fillMaxWidth(), itemVerticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Box(Modifier.weight(1f).widthIn(min = 112.dp)) { PortRow(levelIcon(share.level), share.port, null, url, saving) {} }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            ValueMenu(protocol, stringResource(R.string.ports_protocol_for, port, protocol), model.pendingPort == null) { close ->
                for (option in portProtocols) Option(option.uppercase(), option == share.protocol) {
                    close()
                    if (option != share.protocol) change { setProtocol(share, option) }
                }
            }
            ValueMenu(level, stringResource(R.string.ports_level_for, port, level), model.pendingPort == null) { close ->
                for (option in shareLevels) Option(levelLabel(option), option == share.level, levelIcon(option), model.allows(option)) {
                    close()
                    if (option != share.level) change { setLevel(share, option) }
                }
                HorizontalDivider(color = CoderTheme.colors.borderDefault)
                DropdownMenuItem({ Text(stringResource(R.string.ports_remove), color = CoderTheme.colors.contentDestructive, style = CoderTheme.type.body) },
                    onClick = {
                        close()
                        change { remove(share) }
                    }, leadingIcon = { DetailIcon(R.drawable.ic_trash, CoderTheme.colors.contentDestructive) })
            }
        }
    }
}

@Composable
private fun Option(label: String, selected: Boolean, icon: Int? = null, enabled: Boolean = true, onClick: () -> Unit) =
    DropdownMenuItem({ Text(label, style = CoderTheme.type.body) }, onClick, enabled = enabled,
        leadingIcon = icon?.let { { Icon(painterResource(it), null, Modifier.size(20.dp)) } },
        trailingIcon = { if (selected) Icon(painterResource(R.drawable.ic_check), null) })

@Composable
private fun ValueMenu(label: String, description: String, enabled: Boolean, items: @Composable ColumnScope.(close: () -> Unit) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        Surface({ open = true }, Modifier.semantics { contentDescription = description }, enabled, RoundedCornerShape(8.dp),
            CoderTheme.colors.surfaceTertiary, CoderTheme.colors.contentPrimary) {
            Row(Modifier.heightIn(min = 32.dp).padding(horizontal = 10.dp), horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text(label, style = CoderTheme.type.bodySmall, maxLines = 1)
                Chevron(true)
            }
        }
        DropdownMenu(open, { open = false }) { items { open = false } }
    }
}

@Composable
private fun ShareForm(model: PortsModel, submit: () -> Unit) {
    val saving = model.pendingPort != null
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        val invalid = model.formPort.isNotEmpty() && parsePort(model.formPort) == null
        OutlinedTextField(model.formPort, { model.formPort = it }, Modifier.fillMaxWidth(), singleLine = true, enabled = !saving,
            label = { Text(stringResource(R.string.ports_port)) }, textStyle = CoderTheme.type.body, isError = invalid,
            supportingText = if (invalid) ({ Text(rangeText(R.string.ports_form_invalid)) }) else null,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
        ChoiceField(stringResource(R.string.ports_protocol), portProtocols, model.formProtocol, text = { it.uppercase() },
            enabled = !saving, onSelect = { model.formProtocol = it })
        ChoiceField(stringResource(R.string.ports_level), shareLevels, model.formLevel, text = { levelLabel(it) },
            enabled = !saving, isEnabled = model::allows, onSelect = { model.chosenLevel = it })
        LevelNote(model)
        Button(submit, Modifier.fillMaxWidth(), enabled = model.canSubmitForm) {
            if (saving) CoderSpinner(size = 18.dp, label = null)
            else Icon(painterResource(R.drawable.ic_action_share), null, Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.ports_share), style = CoderTheme.type.button)
        }
    }
}

// LockOpenIcon, BuildingIcon and LockIcon (PortForwardButton.tsx:494-500).
private fun levelIcon(level: String) = when (level) {
    "public" -> R.drawable.ic_lock_open
    "organization" -> R.drawable.ic_building
    else -> R.drawable.ic_lock
}

@Composable
private fun levelLabel(level: String) = when (level) {
    "organization" -> stringResource(R.string.ports_level_organization)
    "authenticated" -> stringResource(R.string.ports_level_authenticated)
    "public" -> stringResource(R.string.ports_level_public)
    "owner" -> stringResource(R.string.ports_level_owner)
    else -> level.replaceFirstChar(Char::uppercase)
}
