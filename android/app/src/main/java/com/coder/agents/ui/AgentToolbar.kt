package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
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
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.Color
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
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.ChatFilters
import com.coder.agents.chats.ProjectScope
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun AgentToolbar(
    account: @Composable () -> Unit,
    inbox: @Composable () -> Unit,
    input: String,
    onInput: (String) -> Unit,
    filters: ChatFilters,
    onFilters: (ChatFilters) -> Unit,
    scope: ProjectScope,
    counts: Map<String?, Int>?,
    onScope: (String?) -> Unit,
    everywhere: Boolean,
    onEverywhere: (Boolean) -> Unit,
    onManageProjects: () -> Unit,
    canCreateProject: Boolean,
    onNewProject: () -> Unit,
    preview: Boolean,
    pane: Boolean,
    searching: Boolean,
    onSearching: (Boolean) -> Unit,
    inlineTitle: Boolean,
    usageVisible: Boolean,
    usage: @Composable (Boolean, Boolean) -> Unit = { _, _ -> },
    onProjectSettings: (String) -> Unit = {},
) {
    var filtering by remember { mutableStateOf(false) }
    val colors = CoderTheme.colors
    val search = stringResource(R.string.toolbar_search)
    val field = remember { FocusRequester() }
    if (!preview) KeyShortcuts {
        if (it != KeyShortcut.Find) return@KeyShortcuts false
        if (searching) field.requestFocus() else onSearching(true)
        true
    }
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (searching) {
            fun close() {
                onInput("")
                onEverywhere(false)
                onSearching(false)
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
            if (pane) {
                Box(Modifier.weight(1f).padding(start = 8.dp)) {
                    ScopeHeading(scope, counts, onScope, onManageProjects,
                        canCreateProject, onNewProject, loadIcons = !preview)
                }
            } else {
                Crossfade(
                    targetState = inlineTitle,
                    modifier = Modifier.weight(1f),
                    animationSpec = tween<Float>(150),
                    label = "agentScopeTitle",
                ) { inline ->
                    when {
                        inline -> ScopeHeading(scope, counts, onScope, onManageProjects,
                            canCreateProject, onNewProject, loadIcons = !preview, compact = true,
                            modifier = Modifier.fillMaxWidth().padding(start = 8.dp),
                            onProjectSettings = { scope.id?.let { id -> onProjectSettings(id) } })
                        usageVisible -> CompactUsageSlot(
                            usage = { usage(true, !preview) },
                            modifier = Modifier.fillMaxWidth(),
                        )
                        else -> Spacer(Modifier.fillMaxWidth())
                    }
                }
            }
            IconButton(onClick = { onSearching(true) }) {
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
    val project = scope.name
    if (searching && project != null) Row(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) {
        AgentChip(project, !everywhere, { onEverywhere(false) }, Modifier.weight(1f, fill = false))
        AgentChip(stringResource(R.string.toolbar_all_chats), everywhere, { onEverywhere(true) })
    }
}

/** Measures the rings without constraining them to the space left in the bar. */
@Composable
private fun CompactUsageSlot(
    usage: @Composable () -> Unit,
    modifier: Modifier = Modifier,
) {
    Layout(content = usage, modifier = modifier) { measurables, constraints ->
        val placeables = measurables.map { child ->
            child.measure(Constraints(
                minWidth = 0, maxWidth = Constraints.Infinity,
                minHeight = 0, maxHeight = Constraints.Infinity,
            ))
        }
        val width = placeables.maxOfOrNull { it.width } ?: 0
        val height = placeables.maxOfOrNull { it.height } ?: 0
        val fits = width <= constraints.maxWidth
        layout(constraints.maxWidth, if (fits) height.coerceIn(constraints.minHeight, constraints.maxHeight) else 0) {
            if (fits) placeables.forEach { it.place(0, 0) }
        }
    }
}

@Composable
internal fun ScopeHeading(
    scope: ProjectScope,
    counts: Map<String?, Int>?,
    onScope: (String?) -> Unit,
    onManageProjects: () -> Unit,
    canCreateProject: Boolean,
    onNewProject: () -> Unit,
    loadIcons: Boolean,
    large: Boolean = false,
    compact: Boolean = false,
    modifier: Modifier = Modifier,
    onProjectSettings: (() -> Unit)? = null,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val allChats = stringResource(R.string.toolbar_all_chats)
    val projects = scope.projects
    val title = scope.name ?: allChats
    val spoken = stringResource(R.string.scope_unread_elsewhere, title)
    val hasMenu = projects.isNotEmpty() || scope.id != null
    var menuOpen by remember { mutableStateOf(false) }
    var showAll by remember { mutableStateOf(false) }
    val clickable = if (hasMenu) Modifier.clickable(
        onClickLabel = stringResource(R.string.toolbar_scope_hint),
        role = if (compact || large) Role.Button else Role.DropdownList,
    ) { menuOpen = true } else Modifier
    val titleSemantics = Modifier.semantics { if (scope.unreadElsewhere) contentDescription = spoken }
    @Composable
    fun scopeMenu() {
        if (menuOpen) {
            val height = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.height.toDp() }
            val visible = scope.menu((height / 2 / 48.dp).toInt().coerceIn(2, 8))
            val unread = stringResource(R.string.chat_row_unread)
            AgentMenu(menuOpen, onDismissRequest = { menuOpen = false }) {
                DropdownMenuItem(
                    text = { Text(allChats, style = type.body) },
                    modifier = Modifier.semantics {
                        selected = scope.id == null
                        if (scope.anyUnread) stateDescription = unread
                    },
                    trailingIcon = {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            if (scope.anyUnread) UnreadDot()
                            ScopeCheck(scope.id == null)
                        }
                    },
                    onClick = { menuOpen = false; onScope(null) },
                )
                for (project in visible) {
                    val count = counts?.getOrDefault(project.id, 0)
                    val mark = scope.mark(project)
                    val state = mark?.label()
                    DropdownMenuItem(
                        text = { Text(project.name, style = type.body, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                        modifier = Modifier.semantics {
                            selected = project.id == scope.id
                            if (state != null) stateDescription = state
                        },
                        leadingIcon = { MarkedTile(project, mark, loadIcons) },
                        trailingIcon = {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                if (count != null) ProjectCount(count)
                                ScopeCheck(project.id == scope.id)
                            }
                        },
                        onClick = { menuOpen = false; onScope(project.id) },
                    )
                }
                if (projects.size > visible.size) DropdownMenuItem(
                    text = { Text(stringResource(R.string.toolbar_all_projects, projects.size), style = type.body) },
                    trailingIcon = if (scope.unreadOutside(visible)) ({ UnreadDot() }) else null,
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
                if (compact && scope.id != null && onProjectSettings != null) DropdownMenuItem(
                    text = { Text(stringResource(R.string.scope_project_settings), style = type.body) },
                    leadingIcon = { Icon(painterResource(R.drawable.ic_settings), null) },
                    onClick = { menuOpen = false; onProjectSettings() },
                )
            }
        }
    }
    if (large) {
        Column(modifier.fillMaxWidth()) {
            Box {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Layout(
                        content = {
                            Text(title, style = type.display, maxLines = 2, overflow = TextOverflow.Ellipsis,
                                modifier = titleSemantics)
                            if (hasMenu) ScopeChevron(32.dp, scope.unreadElsewhere, spacing = 10.dp, iconSize = 16.dp)
                        },
                        modifier = Modifier.weight(1f).heightIn(min = 48.dp).then(clickable),
                    ) { measurables, constraints ->
                        val chevron = measurables.getOrNull(1)?.measure(constraints.copy(minWidth = 0, minHeight = 0))
                        val titleWidth = (constraints.maxWidth - (chevron?.width ?: 0)).coerceAtLeast(0)
                        val title = measurables[0].measure(
                            constraints.copy(minWidth = 0, minHeight = 0, maxWidth = titleWidth))
                        val height = maxOf(title.height, chevron?.height ?: 0)
                            .coerceIn(constraints.minHeight, constraints.maxHeight)
                        layout(constraints.maxWidth, height) {
                            title.place(0, (height - title.height) / 2)
                            chevron?.place(title.width, (height - chevron.height) / 2)
                        }
                    }
                    if (scope.id != null && onProjectSettings != null) {
                        IconButton(onClick = onProjectSettings, modifier = Modifier.size(48.dp)) {
                            Icon(painterResource(R.drawable.ic_settings), stringResource(R.string.scope_project_settings))
                        }
                    }
                }
                scopeMenu()
            }
            scope.active?.description?.takeIf { it.isNotBlank() }?.let { description ->
                Text(description, Modifier.padding(top = 2.dp), style = type.bodySmall,
                    color = colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    } else {
        val narrow = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.width.toDp() < 340.dp || fontScale > 1.2f }
        Box(modifier) {
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).then(clickable),
                verticalAlignment = Alignment.CenterVertically) {
                Text(title, style = if (compact || narrow) type.barTitle else type.heading,
                    maxLines = if (narrow) 2 else 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false).then(titleSemantics))
                if (hasMenu) ScopeChevron(20.dp, scope.unreadElsewhere)
            }
            scopeMenu()
        }
    }
    if (showAll) ProjectSheet(scope, counts, loadIcons, onScope) { showAll = false }
}

@Composable
private fun ScopeChevron(size: Dp, unread: Boolean, spacing: Dp = 6.dp, iconSize: Dp = 12.dp) {
    val colors = CoderTheme.colors
    Box(
        Modifier.padding(start = spacing).size(size).background(colors.surfaceTertiary, CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        Icon(painterResource(R.drawable.ic_conversation_chevron), null,
            Modifier.size(iconSize).disclosure(expanded = true), tint = colors.contentPrimary)
        if (unread) UnreadDot(Modifier.align(Alignment.TopEnd).offset(x = 2.dp, y = (-2).dp))
    }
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
        AccountButton(host, initials(name), onAccount = onAccount)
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
internal fun AccountButton(host: String, initials: String, avatar: String? = null, onAccount: () -> Unit) {
    val accountLabel = stringResource(R.string.toolbar_account, host)
    IconButton(onClick = onAccount, modifier = Modifier.semantics { contentDescription = accountLabel }) {
        Avatar(host, avatar, 32.dp, initials = initials)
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
    modifier: Modifier = Modifier,
    leading: (@Composable () -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = null,
    enabled: Boolean = true,
) {
    val colors = CoderTheme.colors
    val fill = selectionColor(selected, colors.surfaceTertiary)
    val edge = selectionColor(selected, colors.borderSecondary, colors.borderDefault)
    val labelTint = if (leading == null) selectionColor(selected, colors.contentPrimary, colors.contentSecondary)
        else colors.contentPrimary
    FilterChip(
        selected = selected,
        onClick = onClick,
        modifier = modifier,
        enabled = enabled,
        label = { Text(label, style = CoderTheme.type.bodySmall, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        trailingIcon = trailing,
        leadingIcon = if (selected) {
            { Icon(painterResource(R.drawable.ic_check), null, Modifier.size(16.dp)) }
        } else leading,
        shape = RoundedCornerShape(6.dp),
        border = FilterChipDefaults.filterChipBorder(
            enabled = enabled,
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
