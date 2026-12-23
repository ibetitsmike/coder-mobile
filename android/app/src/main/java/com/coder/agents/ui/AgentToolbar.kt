package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.inset
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight

import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.chats.ChatFilters
import com.coder.agents.chats.ChatProject
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun AgentToolbar(
    account: @Composable () -> Unit,
    inbox: @Composable () -> Unit,
    input: String,
    onInput: (String) -> Unit,
    filters: ChatFilters,
    onFilters: (ChatFilters) -> Unit,
    projects: List<ChatProject>,
    counts: Map<String?, Int>?,
    scope: String?,
    onScope: (String?) -> Unit,
    onManageProjects: () -> Unit,
    canCreateProject: Boolean,
    onNewProject: () -> Unit,
    preview: Boolean,
    pane: Boolean,
) {
    var searching by remember { mutableStateOf(input.isNotEmpty()) }
    var filtering by remember { mutableStateOf(false) }
    val colors = CoderTheme.colors
    val search = stringResource(R.string.toolbar_search)
    val field = remember { FocusRequester() }
    if (!preview) KeyShortcuts {
        if (it != KeyShortcut.Find) return@KeyShortcuts false
        if (searching) field.requestFocus() else searching = true
        true
    }
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (searching) {
            fun close() {
                onInput("")
                searching = false
            }
            if (!preview) BackHandler(onBack = ::close)
            IconButton(onClick = ::close) {
                Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back))
            }
            SearchField(input, onInput, search, Modifier.weight(1f), autofocus = !preview, requester = field) {
                if (input.isNotEmpty()) IconButton(onClick = { onInput("") }) {
                    Icon(painterResource(R.drawable.ic_queue_remove), stringResource(R.string.personal_instructions_clear))
                }
            }
        } else {
            if (!pane) account()
            Box(Modifier.weight(1f).padding(start = 8.dp)) {
                ScopeHeading(projects, counts, scope, onScope, onManageProjects,
                    canCreateProject, onNewProject, loadIcons = !preview)
            }
            IconButton(onClick = { searching = true }) {
                Icon(painterResource(R.drawable.ic_search), search)
            }
        }
        Box {
            val count = filters.modifiedCount
            val label = stringResource(R.string.filter_agents)
            val state = filterTitle(count).takeIf { count > 0 }
            IconButton(onClick = { filtering = true }, modifier = Modifier.semantics {
                contentDescription = label
                if (state != null) stateDescription = state
            }) {
                BadgedBox(badge = { if (count > 0) Badge { Text(count.toString()) } }) {
                    Icon(painterResource(R.drawable.ic_filter), null,
                        tint = if (count > 0) colors.contentLink else colors.contentPrimary)
                }
            }
        }
        if (filtering) ChatFilterSheet(filters, onFilters) { filtering = false }
        if (!searching) inbox()
    }
}

@Composable
private fun ScopeHeading(
    projects: List<ChatProject>,
    counts: Map<String?, Int>?,
    scope: String?,
    onScope: (String?) -> Unit,
    onManageProjects: () -> Unit,
    canCreateProject: Boolean,
    onNewProject: () -> Unit,
    loadIcons: Boolean,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val allChats = stringResource(R.string.toolbar_all_chats)
    val active = projects.firstOrNull { it.id == scope }
    val title = active?.name ?: allChats
    var menuOpen by remember { mutableStateOf(false) }
    var showAll by remember { mutableStateOf(false) }
    Row(
        Modifier.heightIn(min = 48.dp).clickable(
            enabled = projects.isNotEmpty() || scope != null,
            onClickLabel = stringResource(R.string.toolbar_scope_hint),
            role = Role.DropdownList,
        ) { menuOpen = true },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val narrow = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.width.toDp() < 340.dp || fontScale > 1.2f }
        Text(title, style = if (narrow) type.barTitle else type.heading,
            maxLines = if (narrow) 2 else 1, overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f, fill = false))
        if (projects.isNotEmpty() || scope != null) Box(
            Modifier.padding(start = 6.dp).size(20.dp).background(colors.surfaceTertiary, CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Icon(painterResource(R.drawable.ic_conversation_chevron), null,
                Modifier.size(12.dp).disclosure(expanded = true), tint = colors.contentPrimary)
        }
    }
    if (menuOpen) {
        val visible = scopeMenuRows(projects, active)
        AgentMenu(menuOpen, onDismissRequest = { menuOpen = false }) {
            DropdownMenuItem(
                text = { Text(allChats, style = type.body) },
                modifier = Modifier.semantics { selected = scope == null },
                trailingIcon = { ScopeCheck(scope == null) },
                onClick = { menuOpen = false; onScope(null) },
            )
            for (project in visible) {
                val count = counts?.getOrDefault(project.id, 0)
                DropdownMenuItem(
                    text = { Text(project.name, style = type.body, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                    modifier = Modifier.semantics { selected = project.id == scope },
                    leadingIcon = { ProjectTile(project, loadIcons) },
                    trailingIcon = {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            if (count != null) ProjectCount(count)
                            ScopeCheck(project.id == scope)
                        }
                    },
                    onClick = { menuOpen = false; onScope(project.id) },
                )
            }
            if (projects.size > visible.size) DropdownMenuItem(
                text = { Text(stringResource(R.string.toolbar_all_projects, projects.size), style = type.body) },
                onClick = { menuOpen = false; showAll = true },
            )
            if (canCreateProject) DropdownMenuItem(
                text = { Text(stringResource(R.string.projects_new), style = type.body) },
                leadingIcon = { Icon(painterResource(R.drawable.ic_plus), null) },
                onClick = { menuOpen = false; onNewProject() },
            )
            DropdownMenuItem(
                text = { Text(stringResource(R.string.scope_manage_projects), style = type.body) },
                leadingIcon = { Icon(painterResource(R.drawable.ic_folder), null) },
                onClick = { menuOpen = false; onManageProjects() },
            )
        }
    }
    if (showAll) ProjectSheet(projects, counts, scope, loadIcons, onScope) { showAll = false }
}

// Keep the current scope in the short menu even if it was chosen from the full list.
@Composable
private fun scopeMenuRows(projects: List<ChatProject>, active: ChatProject?): List<ChatProject> {
    val height = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.height.toDp() }
    val capacity = (height / 2 / 48.dp).toInt().coerceIn(2, 8)
    if (projects.size <= capacity) return projects
    val visible = projects.take(capacity - 1)
    return if (active == null || active in visible) visible else visible.dropLast(1) + active
}

@Composable
private fun ScopeCheck(selected: Boolean) {
    if (selected) Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp))
}

@Composable
internal fun DemoAccountButton(host: String, name: String, onAccount: () -> Unit) {
    val narrow = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.width.toDp() < 380.dp || fontScale > 1.2f }
    if (narrow) {
        Box(Modifier.size(48.dp).clickable(role = Role.Button, onClickLabel = host, onClick = onAccount),
            contentAlignment = Alignment.Center) { DemoBadge() }
    } else {
        val initials = name.split(' ').take(2).joinToString("") { it.take(1) }.uppercase()
        AccountButton(host, initials, onAccount = onAccount)
        DemoBadge()
    }
}

@Composable
internal fun DemoBadge() {
    val colors = CoderTheme.colors
    Text(stringResource(R.string.demo_label),
        Modifier.background(colors.surfaceSecondary, RoundedCornerShape(12.dp)).padding(horizontal = 6.dp, vertical = 2.dp),
        style = CoderTheme.type.caption, color = colors.contentPrimary, maxLines = 1)
}

@Composable
internal fun AccountButton(host: String, initials: String, image: ImageBitmap? = null, onAccount: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val shape = RoundedCornerShape(4.dp)
    val accountLabel = stringResource(R.string.toolbar_account, host)
    IconButton(onClick = onAccount, modifier = Modifier.semantics { contentDescription = accountLabel }) {
        Box(
            Modifier.size(32.dp).clip(shape).background(colors.surfaceSecondary).border(1.dp, colors.borderDefault, shape),
            contentAlignment = Alignment.Center,
        ) {
            if (image != null) Image(image, null, Modifier.matchParentSize())
            else Text(initials, style = type.label, fontSize = 11.sp, maxLines = 1, color = colors.contentSecondary)
        }
    }
}

@Composable
internal fun ListHeading(title: String, detail: String, margin: Dp = 0.dp) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 20.dp - margin).padding(top = 16.dp, bottom = 4.dp),
        verticalAlignment = Alignment.Bottom,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(title, style = type.title, modifier = Modifier.alignByBaseline())
        Text(detail, style = type.mono, color = colors.contentSecondary, maxLines = 1,
            overflow = TextOverflow.MiddleEllipsis, modifier = Modifier.padding(start = 12.dp).alignByBaseline())
    }
}

@Composable
internal fun selectionColor(selected: Boolean, active: Color, inactive: Color = active.copy(alpha = 0f)): Color =
    animateColorAsState(if (selected) active else inactive, tween(150), label = "selectionColor").value

@Composable
internal fun AgentChip(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
    leading: (@Composable () -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = null,
) {
    val colors = CoderTheme.colors
    val fill = selectionColor(selected, colors.surfaceTertiary)
    val edge = selectionColor(selected, colors.borderSecondary, colors.borderDefault)
    val labelTint = if (leading == null) selectionColor(selected, colors.contentPrimary, colors.contentSecondary)
        else colors.contentPrimary
    FilterChip(
        selected = selected,
        onClick = onClick,
        label = { Text(label, style = CoderTheme.type.bodySmall, fontWeight = FontWeight.Medium, maxLines = 1) },
        trailingIcon = trailing,
        leadingIcon = if (selected) {
            { Icon(painterResource(R.drawable.ic_check), null, Modifier.size(16.dp)) }
        } else leading,
        shape = RoundedCornerShape(6.dp),
        border = FilterChipDefaults.filterChipBorder(
            enabled = true,
            selected = selected,
            borderColor = edge,
            selectedBorderColor = edge,
        ),
        colors = FilterChipDefaults.filterChipColors(
            containerColor = fill,
            labelColor = labelTint,
            iconColor = colors.contentSecondary,
            selectedContainerColor = fill,
            selectedLabelColor = labelTint,
            selectedLeadingIconColor = colors.contentPrimary,
        ),
    )
}

@Composable
internal fun SearchField(
    search: String,
    onSearch: (String) -> Unit,
    placeholder: String,
    modifier: Modifier,
    autofocus: Boolean = false,
    requester: FocusRequester = remember { FocusRequester() },
    onGo: (() -> Unit)? = null,
    trailing: @Composable () -> Unit = {},
) {
    val colors = CoderTheme.colors
    val style = CoderTheme.type.body
    LaunchedEffect(autofocus) { if (autofocus) requester.requestFocus() }
    var focused by remember { mutableStateOf(false) }
    // Text set from outside puts the cursor at its end.
    var typed by remember { mutableStateOf(TextFieldValue()) }
    val value = if (typed.text == search) typed else TextFieldValue(search, TextRange(search.length))
    Row(
        modifier.fillMaxWidth().fieldFocusRing(focused, 8.dp)
            .border(1.dp, if (focused) colors.contentLink else colors.borderDefault, RoundedCornerShape(8.dp)),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        BasicTextField(
            value = value,
            onValueChange = {
                typed = it
                if (it.text != search) onSearch(it.text)
            },
            singleLine = true,
            textStyle = style.copy(color = colors.contentPrimary),
            cursorBrush = SolidColor(colors.contentLink),
            keyboardOptions = if (onGo == null) KeyboardOptions.Default else KeyboardOptions(imeAction = ImeAction.Go),
            keyboardActions = KeyboardActions(onGo = onGo?.let { go -> { go() } }),
            modifier = Modifier.weight(1f).focusRequester(requester).onFocusChanged { focused = it.isFocused }
                .semantics { contentDescription = placeholder },
            decorationBox = { inner ->
                Row(
                    Modifier.heightIn(min = 48.dp).padding(start = 14.dp, end = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Icon(painterResource(R.drawable.ic_search), null, Modifier.size(24.dp), colors.contentSecondary)
                    Box(Modifier.weight(1f).padding(vertical = 12.dp)) {
                        if (search.isEmpty()) Text(placeholder, style = style, color = colors.contentSecondary)
                        inner()
                    }
                }
            },
        )
        trailing()
    }
}

@Composable
internal fun Modifier.fieldFocusRing(focused: Boolean, radius: Dp): Modifier {
    if (!focused) return this
    val color = CoderTheme.colors.contentLink.copy(alpha = 0.35f)
    return drawBehind {
        val stroke = 2.dp.toPx()
        inset(-stroke / 2) {
            drawRoundRect(color, cornerRadius = CornerRadius(radius.toPx() + stroke / 2), style = Stroke(stroke))
        }
    }
}
