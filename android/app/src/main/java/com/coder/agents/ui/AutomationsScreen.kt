package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.automations.*
import com.coder.agents.auth.Session
import com.coder.agents.auth.deploymentUnreachable
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.Organization
import java.time.Instant
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private data class AutomationOrganizationOption(val id: String?, val name: String)

internal fun automationCreateAllowed(organizations: List<Organization>?): Boolean =
    !organizations.isNullOrEmpty()

internal fun automationCreateOrganization(
    selectedOrganization: String?,
    organizations: List<Organization>,
    allowedOrganizations: List<Organization>,
): Organization? {
    val selected = selectedOrganization?.let { id -> allowedOrganizations.firstOrNull { it.id == id } }
    val default = organizations.firstOrNull { it.default }?.let { organization ->
        allowedOrganizations.firstOrNull { it.id == organization.id }
    }
    return selected ?: default ?: allowedOrganizations.firstOrNull()
}

@Composable
internal fun AutomationsScreen(
    feed: AutomationFeed,
    acts: AutomationActs,
    session: Session,
    viewer: String,
    listState: LazyListState,
    onOpen: (Automation) -> Unit,
    onChat: (String) -> Unit,
    onBack: () -> Unit,
    forms: AutomationForms? = null,
    onCreate: () -> Unit = {},
    onEdit: (Automation) -> Unit = {},
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val compact = compactWindow()
    val scope = rememberCoroutineScope()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val online by session.online.collectAsState()
    val filter = feed.filter
    val selectedOrganization = feed.organization
    val organizations = feed.organizations
    val rows = feed.rows
    val failures = feed.failures
    val organizationsFailure = feed.organizationsFailure
    val loaded = feed.loaded
    val unavailable = feed.unavailable
    val canCreate = online && automationCreateAllowed(forms?.createOrganizations)
    LaunchedEffect(feed, forms, online) {
        forms?.loadCreateOrganizations(online)
    }
    var search by remember(feed) { mutableStateOf(filter.search) }
    var searchOpen by rememberSaveable { mutableStateOf(search.isNotEmpty()) }
    var filtersOpen by rememberSaveable { mutableStateOf(false) }
    var sheetState by rememberSaveable(stateSaver = automationSheetStateSaver) {
        mutableStateOf(AutomationSheetState())
    }
    val sheetRef = sheetState.ref
    val sheetAutomation = sheetRef?.let { ref ->
        rows.firstOrNull { it.organizationId == ref.organization && it.id == ref.id }
    }

    LaunchedEffect(search) {
        delay(300)
        feed.filter = feed.filter.copy(search = search)
    }
    LaunchedEffect(compact, filter.enabled) {
        if (compact && filter.enabled != null) feed.filter = filter.copy(enabled = null)
    }
    LaunchedEffect(feed, filter, selectedOrganization, online) {
        lifecycle.repeatOnStart { feed.poll() }
    }
    val back = {
        when {
            sheetState.ref != null -> sheetState = AutomationSheetState()
            acts.results.isNotEmpty() -> {
                acts.results.keys.toList().forEach(acts::dismiss)
                onBack()
            }
            else -> onBack()
        }
    }
    BackHandler(onBack = back)
    LaunchedEffect(sheetRef, loaded, sheetAutomation) {
        if (sheetRef != null && loaded && sheetAutomation == null) sheetState = AutomationSheetState()
    }

    @Composable
    fun automationGroup(groupRows: List<Automation>) {
        AutomationGroup(
            groupRows,
            acts,
            viewer,
            Instant.now(),
            onOpen,
        ) { automation ->
            sheetState = AutomationSheetState(automation.ref)
        }
    }
    Column(Modifier.fillMaxSize().then(if (compact) Modifier.pageInsets() else Modifier.screenInsets())) {
        if (compact) {
            PageHeader(
                title = R.string.automations_title,
                search = PageSearch(
                    text = search,
                    onText = { search = it },
                    placeholder = R.string.automations_search,
                    open = searchOpen,
                    onOpen = { searchOpen = it },
                ),
                filter = if (unavailable) null else PageFilter(
                    label = R.string.page_filter_automations,
                    active = filter.mine || selectedOrganization != null,
                    onOpen = { filtersOpen = true },
                ),
            )
        } else {
            Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                BackButton(back)
                Text(stringResource(R.string.automations_title), Modifier.weight(1f).semantics { heading() },
                    style = type.heading)
                if (canCreate) IconButton(onClick = onCreate) {
                    Icon(painterResource(R.drawable.ic_plus), stringResource(R.string.automations_new))
                }
            }
        }
        if (acts.results.isNotEmpty()) {
            val reportHeight = with(LocalDensity.current) {
                LocalWindowInfo.current.containerSize.height.toDp()
            } * 0.4f
            Column(Modifier.fillMaxWidth().heightIn(max = reportHeight)
                .verticalScroll(rememberScrollState()).padding(horizontal = 16.dp)) {
                for ((ref, report) in acts.results) {
                    val automation = rows.firstOrNull {
                        it.organizationId == ref.organization && it.id == ref.id
                    }
                    Box(Modifier.padding(bottom = 8.dp)) {
                        AutomationReport(report, automation, Instant.now(), showName = true, onChat) {
                            acts.dismiss(ref)
                        }
                    }
                }
            }
        }
        PullToRefreshBox(isRefreshing = false, onRefresh = { scope.launch { feed.refresh() } },
            modifier = Modifier.weight(1f)) {
            LazyColumn(Modifier.fillMaxSize(), state = listState, contentPadding = PaddingValues(
                start = 16.dp, end = 16.dp, top = 4.dp, bottom = if (compact && canCreate) 88.dp else 32.dp)) {
                if (!compact) item(key = "intro") {
                    Text(stringResource(R.string.automations_intro), Modifier.padding(horizontal = 4.dp, vertical = 4.dp),
                        style = type.bodySmall, color = colors.contentSecondary)
                }
                if (!compact && !unavailable) {
                    item(key = "search") {
                        SearchField(search = search, onSearch = { search = it },
                            placeholder = stringResource(R.string.automations_search),
                            modifier = Modifier.padding(horizontal = 4.dp, vertical = 8.dp))
                    }
                    item(key = "filters") {
                        FlowRow(Modifier.padding(horizontal = 4.dp, vertical = 4.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            AgentChip(stringResource(R.string.automations_enabled), filter.enabled == true, onClick = {
                                feed.filter = filter.copy(enabled = if (filter.enabled == true) null else true)
                            })
                            AgentChip(stringResource(R.string.automations_paused), filter.enabled == false, onClick = {
                                feed.filter = filter.copy(enabled = if (filter.enabled == false) null else false)
                            })
                            AgentChip(stringResource(R.string.automations_mine), filter.mine, onClick = {
                                feed.filter = filter.copy(mine = !filter.mine)
                            })
                        }
                    }
                }
                if (!compact && organizations.size > 1) item(key = "organization") {
                    AutomationOrganizationChoice(organizations, selectedOrganization,
                        { feed.organization = it }, Modifier.padding(horizontal = 4.dp, vertical = 8.dp))
                }
                if (unavailable) {
                    item {
                        if (!online) AutomationError(stringResource(R.string.offline)) { scope.launch { feed.refresh() } }
                        else Text(stringResource(R.string.automations_unavailable), Modifier.padding(vertical = 48.dp),
                            style = type.body, color = colors.contentSecondary)
                    }
                } else {
                    if (!online) item {
                        AutomationError(stringResource(R.string.offline)) { scope.launch { feed.refresh() } }
                    }
                    if (online) {
                        if (organizationsFailure != null) item(key = "organizations-failure") {
                            val message = if (organizationsFailure.deploymentUnreachable) {
                                stringResource(R.string.unreachable, session.account.host)
                            } else stringResource(R.string.chat_load_failed)
                            AutomationError(message) { scope.launch { feed.refresh() } }
                        }
                        for (organization in organizations) {
                            if (organization.id !in failures) continue
                            item(key = "failure-${organization.id}") {
                                val message = if (organizations.size == 1) {
                                    stringResource(R.string.automations_load_failed)
                                } else stringResource(R.string.automations_load_failed_for, organization.name)
                                AutomationError(message) { scope.launch { feed.retry(organization.id) } }
                            }
                        }
                    }
                    if (!loaded && rows.isEmpty() && organizationsFailure == null && failures.isEmpty()) {
                        items(3) {
                            Box(Modifier.padding(vertical = 4.dp).fillMaxWidth().height(72.dp)
                                .background(colors.surfaceSecondary, RoundedCornerShape(14.dp)))
                        }
                    } else if (loaded && rows.isEmpty() && organizationsFailure == null && failures.isEmpty()) {
                        item {
                            val filtered = (if (compact) filter.copy(enabled = null) else filter) != AutomationFilter() ||
                                selectedOrganization != null
                            Column(Modifier.fillParentMaxWidth().padding(vertical = 48.dp),
                                horizontalAlignment = Alignment.CenterHorizontally) {
                                Text(stringResource(if (filtered) R.string.automations_no_matches
                                    else R.string.automations_empty_title), style = type.listTitle)
                                Text(stringResource(if (filtered) R.string.automations_no_matches_description
                                    else R.string.automations_empty_description), style = type.bodySmall,
                                    color = colors.contentSecondary)
                                if (!compact && !filtered && canCreate) {
                                    TextButton(onClick = onCreate, Modifier.padding(top = 8.dp)) {
                                        Icon(painterResource(R.drawable.ic_plus), null, Modifier.size(18.dp))
                                        Text(stringResource(R.string.automations_new), Modifier.padding(start = 8.dp))
                                    }
                                }
                            }
                        }
                    }
                    if (compact) {
                        val groups = listOf(
                            Triple("active", R.string.filter_active, rows.filter { it.enabled }),
                            Triple("paused", R.string.automations_paused, rows.filterNot { it.enabled }),
                        )
                        for ((key, heading, groupRows) in groups) {
                            if (groupRows.isEmpty()) continue
                            item(key = "heading-$key") {
                                Text(stringResource(heading), Modifier.padding(start = 12.dp, top = 18.dp, bottom = 8.dp)
                                    .semantics { heading() }, style = type.label, color = colors.contentSecondary)
                            }
                            item(key = "group-$key") { automationGroup(groupRows) }
                        }
                    } else {
                        val multiple = organizations.size > 1
                        for (organization in organizations) {
                            val organizationRows = rows.filter { it.organizationId == organization.id }
                            if (organizationRows.isEmpty()) continue
                            if (multiple) item(key = "heading-${organization.id}") {
                                Text(organization.name, Modifier.padding(start = 12.dp, top = 18.dp, bottom = 8.dp)
                                    .semantics { heading() }, style = type.label, color = colors.contentSecondary)
                            }
                            item(key = "group-${organization.id}") { automationGroup(organizationRows) }
                        }
                    }
                }
            }
            if (compact && canCreate) {
                CreateButton(R.string.automations_new, Modifier.align(Alignment.BottomEnd).padding(16.dp), onCreate)
            }
        }
    }
    if (filtersOpen && compact && !unavailable) {
        AutomationFilterSheet(
            mine = filter.mine,
            onMine = { feed.filter = feed.filter.copy(mine = it) },
            organizations = organizations,
            organization = selectedOrganization,
            onOrganization = { feed.organization = it },
            dismiss = { filtersOpen = false },
        )
    }
    AutomationSheet(
        state = sheetState,
        onStateChange = { sheetState = it },
        automation = sheetAutomation,
        access = sheetAutomation?.let { feed.access[feed.pair(it)] },
        accessFailure = feed.accessFailure != null,
        online = online,
        acts = acts,
        viewer = viewer,
        onEdit = onEdit,
        form = forms?.open,
    )
}

@Composable
internal fun AutomationOrganizationChoice(
    organizations: List<Organization>,
    selectedOrganization: String?,
    onSelect: (String?) -> Unit,
    modifier: Modifier = Modifier,
) {
    if (organizations.size > 1) {
        val options = buildList {
            add(AutomationOrganizationOption(null, stringResource(R.string.automations_all_organizations)))
            organizations.forEach { add(AutomationOrganizationOption(it.id, it.name)) }
        }
        val current = options.firstOrNull { it.id == selectedOrganization } ?: options.first()
        ChoiceField(stringResource(R.string.automations_organization), options, current, text = { it.name },
            modifier = modifier, onSelect = { onSelect(it.id) })
    }
}

@Composable
internal fun AutomationError(message: String, onRetry: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Text(message, Modifier.weight(1f), style = CoderTheme.type.bodySmall,
            color = CoderTheme.colors.contentSecondary)
        TextButton(onClick = onRetry) { Text(stringResource(R.string.chat_retry)) }
    }
}

@Composable
private fun AutomationGroup(
    rows: List<Automation>,
    acts: AutomationActs,
    viewer: String,
    now: Instant,
    onOpen: (Automation) -> Unit,
    onActions: (Automation) -> Unit,
) {
    Column(Modifier.clip(RoundedCornerShape(14.dp))
        .background(CoderTheme.colors.surfaceSecondary)) {
        rows.forEachIndexed { index, row ->
            if (index > 0) HorizontalDivider(Modifier.padding(start = 16.dp, end = 16.dp),
                thickness = Dp.Hairline, color = CoderTheme.colors.borderDefault)
            AutomationRow(row, acts, viewer, now, onOpen, onActions)
        }
    }
}

@Composable
private fun AutomationRow(
    automation: Automation,
    acts: AutomationActs,
    viewer: String,
    now: Instant,
    onOpen: (Automation) -> Unit,
    onActions: (Automation) -> Unit,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val schedule = automationScheduleLine(automation)
    val detail = automationDetailText(automation, now)
    val run = automation.lastRun
    val runLine = automationRunText(automation, run, now)
    val reason = automationReasonText(run?.reason)
    val owner = if (automation.ownerId == viewer) null else {
        stringResource(R.string.automations_owner, automation.ownerName ?: automation.ownerId)
    }
    val description = listOfNotNull(automation.name, schedule, detail, runLine, reason, owner).joinToString("\n")
    val warning = automation.detail() == AutomationDetail.Paused || automation.detail() == AutomationDetail.Ended
    val ref = automation.ref
    val running = acts.running[ref]
    Column(Modifier.fillMaxWidth().combinedClickable(role = Role.Button,
        onClick = { onOpen(automation) },
        onLongClickLabel = stringResource(R.string.automations_more_actions),
        onLongClick = { onActions(automation) })
        .padding(horizontal = 16.dp, vertical = 12.dp)
        .semantics(mergeDescendants = true) { contentDescription = description }) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(automation.name, style = type.listTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(schedule, Modifier.padding(top = 2.dp), style = type.bodySmall, color = colors.contentSecondary)
                if (detail != null) Text(detail, Modifier.padding(top = 2.dp), style = type.bodySmall,
                    color = if (warning) colors.contentWarning else colors.contentSecondary)
                AutomationRunLine(automation, run, now, Modifier.padding(top = 4.dp))
                if (reason != null) Text(reason, Modifier.padding(top = 4.dp), style = type.bodySmall,
                    color = colors.contentSecondary)
                if (owner != null) Text(owner, Modifier.padding(top = 4.dp), style = type.caption,
                    color = colors.contentSecondary)
            }
            if (running != null) {
                CoderSpinner(size = 16.dp, label = stringResource(automationActRunningLabel(running)))
            } else {
                Icon(painterResource(R.drawable.ic_conversation_chevron), null,
                    Modifier.padding(start = 8.dp).size(16.dp), tint = colors.contentSecondary)
            }
        }
    }
}

@Composable
internal fun AutomationRunLine(
    automation: Automation,
    run: AutomationRun?,
    now: Instant,
    modifier: Modifier = Modifier,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val runLine = automationRunText(automation, run, now)
    val runColor = when (run?.runOutcome) {
        RunOutcome.Accepted -> colors.contentSuccess
        RunOutcome.Failed -> colors.contentDestructive
        RunOutcome.Skipped -> colors.contentWarning
        else -> colors.contentSecondary
    }
    val icon = automationRunIcon(run?.runOutcome)
    val density = LocalDensity.current
    val iconSize = with(density) { 16.sp.toDp() }
    val lineHeight = with(density) { type.bodySmall.lineHeight.toDp() }
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        if (icon != null) Box(Modifier.height(lineHeight), contentAlignment = Alignment.Center) {
            Icon(painterResource(icon), null, Modifier.size(iconSize), tint = runColor)
        }
        Text(runLine, Modifier.weight(1f), style = type.bodySmall, color = runColor)
    }
}
