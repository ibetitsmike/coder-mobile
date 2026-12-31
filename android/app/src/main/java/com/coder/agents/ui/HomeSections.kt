package com.coder.agents.ui

import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.launch

/** The room above a screen's header. Beside the rail the header needs none. */
private val headerRoom = 44.dp
private val noPageAccount: @Composable () -> Unit = {}

@Composable
internal fun Modifier.screenInsets() = windowInsetsPadding(WindowInsets.safeDrawing.union(WindowInsets(top = headerRoom)))

internal enum class HomeSection(val title: Int, val icon: Int) {
    Agents(R.string.toolbar_title, R.drawable.ic_agents_tab),
    Workspaces(R.string.workspaces_title, R.drawable.ic_workspaces),
    Settings(R.string.settings_title, R.drawable.ic_settings),
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun HomeSections(
    selection: ChatSelection,
    chats: LazyListState,
    workspaceList: LazyListState,
    settingsScroll: ScrollState,
    workspaces: (@Composable (LazyListState) -> Unit)?,
    settings: (@Composable (ScrollState) -> Unit)?,
    onCreate: () -> Unit,
    onSearch: (() -> Unit)?,
    onDetailBack: (() -> Unit)?,
    hidesTabs: Boolean,
    previewChats: @Composable (Dp) -> Unit,
    account: @Composable () -> Unit,
    usage: @Composable () -> Unit,
    offersAutomations: Boolean = false,
    onShow: (HomeTab) -> Unit = selection::show,
    needsYou: Int = 0,
    agents: @Composable (Dp) -> Unit,
) {
    val scope = rememberCoroutineScope()
    val sections = listOfNotNull(HomeSection.Agents, HomeSection.Workspaces.takeIf { workspaces != null },
        HomeSection.Settings.takeIf { settings != null })
    val tabs = listOfNotNull(
        HomeTab.Chats,
        HomeTab.Projects,
        HomeTab.Automate.takeIf { offersAutomations },
        HomeTab.Workspaces.takeIf { workspaces != null },
    )
    val current = selection.section.takeIf { it in sections } ?: HomeSection.Agents
    fun select(section: HomeSection) {
        if (section == HomeSection.Settings) selection.showSettings()
        else if (current != section) selection.section = section
        if (current == section) scope.launch {
            when (section) {
                HomeSection.Agents -> chats.animateScrollToItem(0)
                HomeSection.Workspaces -> workspaceList.animateScrollToItem(0)
                HomeSection.Settings -> settingsScroll.animateScrollTo(0)
            }
        }
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val width = maxWidth
        val rail = if (width >= railThreshold) {
            railLayout(width, with(LocalDensity.current) { CoderTheme.type.label.fontSize.toDp() })
        } else null
        val detail = current == HomeSection.Agents &&
            (selection.creating || selection.chatId != null || selection.managingProjects || selection.projectPage != null)
        val projectsShown = current == HomeSection.Agents && selection.managingProjects &&
            selection.projectPage == null && selection.chatId == null && !selection.creating
        val homeBarVisible = rail == null && !WindowInsets.isImeVisible &&
            (!detail || projectsShown) && !(hidesTabs && current == HomeSection.Workspaces)
        val insets = if (rail != null) WindowInsets.safeDrawing.union(WindowInsets(top = 28.dp, bottom = 16.dp))
            else WindowInsets.safeDrawing.only(WindowInsetsSides.Bottom)
        val bottomBar: @Composable (Boolean) -> Unit = { moves ->
            if (!WindowInsets.isImeVisible) {
                HomeBar(
                    tabs = tabs,
                    selected = selection.tab,
                    needsYou = needsYou,
                    moves = moves,
                    onSelect = { tab ->
                        val pageOpen = tab == HomeTab.Automate && selection.automation != null
                        if (selection.tab == tab && !pageOpen) {
                            scope.launch {
                                when (tab) {
                                    HomeTab.Chats -> chats.animateScrollToItem(0)
                                    HomeTab.Projects -> selection.projectsList.animateScrollToItem(0)
                                    HomeTab.Automate -> selection.automationsList.animateScrollToItem(0)
                                    HomeTab.Workspaces -> workspaceList.animateScrollToItem(0)
                                }
                            }
                        } else onShow(tab)
                    },
                )
            }
        }
        val back: (() -> Unit)? = when {
            current != HomeSection.Agents -> ({ selection.backFromSettings() })
            detail -> onDetailBack
            else -> null
        }
        Row(Modifier.fillMaxSize().windowInsetsPadding(insets)) {
            if (rail != null) {
                Column(Modifier.width(rail.width).fillMaxHeight().padding(top = 4.dp, bottom = 8.dp),
                    horizontalAlignment = Alignment.CenterHorizontally) {
                    Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).selectableGroup(),
                        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        FilledIconButton(onClick = onCreate, modifier = Modifier.padding(bottom = if (onSearch == null) 18.dp else 0.dp).size(52.dp),
                            shape = RoundedCornerShape(12.dp), colors = IconButtonDefaults.filledIconButtonColors(
                                containerColor = CoderTheme.colors.surfaceInvert, contentColor = CoderTheme.colors.contentInvert)) {
                            Icon(painterResource(R.drawable.ic_queue_edit), stringResource(R.string.new_chat))
                        }
                        if (onSearch != null) IconButton(onClick = onSearch) {
                            Icon(painterResource(R.drawable.ic_search), stringResource(R.string.jump_title))
                        }
                        sections.forEach { section ->
                            SectionItem(section, current, Modifier.fillMaxWidth(), ::select)
                        }
                    }
                    usage()
                    account()
                }
            }
            Column(Modifier.weight(1f).padding(end = rail?.endInset ?: 0.dp)) {
                val body = if (rail != null) Modifier.consumeWindowInsets(WindowInsets(top = headerRoom)) else Modifier
                // One place for both layouts, or a resize across the breakpoint loses the state of the page.
                CompositionLocalProvider(LocalPageAccount provides if (rail == null) account else noPageAccount) {
                    BackReveal(listOf(selection.section, selection.chatId, selection.creating,
                        selection.managingProjects, selection.projectPage), back,
                        animate = selection.backToChats && (rail == null || !detail),
                        modifier = Modifier.weight(1f).then(body).clipToBounds(), destination = {
                            Column(Modifier.fillMaxSize()) {
                                Box(Modifier.weight(1f)) { previewChats(width) }
                                if (rail == null && detail && !projectsShown) bottomBar(false)
                            }
                        }) { foreground ->
                        Box(foreground) {
                            when (current) {
                                HomeSection.Workspaces -> workspaces?.invoke(workspaceList)
                                HomeSection.Settings -> settings?.invoke(settingsScroll)
                                HomeSection.Agents -> agents(width)
                            }
                            if (homeBarVisible) {
                                Box(
                                    Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(12.dp)
                                        .background(Brush.verticalGradient(
                                            listOf(Color.Transparent, CoderTheme.colors.surfacePrimary),
                                        )),
                                )
                            }
                        }
                    }
                }
                if (homeBarVisible) bottomBar(true)
            }
        }
    }
}

@Composable
private fun SectionItem(section: HomeSection, current: HomeSection, modifier: Modifier, onSelect: (HomeSection) -> Unit) {
    val selected = section == current
    Column(modifier.selectable(selected, role = Role.Tab, onClick = { onSelect(section) }),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically)) {
        val colors = CoderTheme.colors
        val color = selectionColor(selected, colors.contentPrimary, colors.contentSecondary)
        val fill = selectionColor(selected, colors.surfaceSelected)
        Surface(Modifier.size(56.dp, 32.dp), RoundedCornerShape(8.dp), color = fill) {
            Icon(painterResource(section.icon), null, Modifier.padding(vertical = 4.dp), tint = color)
        }
        Text(stringResource(section.title), color = color, style = CoderTheme.type.label,
            textAlign = TextAlign.Center, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
