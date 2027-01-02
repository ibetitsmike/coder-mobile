package com.coder.agents.ui

import com.coder.agents.conversation.modelCatalog
import android.app.KeyguardManager
import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.SharedPreferences
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Surface
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.core.content.edit
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.coder.agents.Appearance
import com.coder.agents.BuildConfig
import com.coder.agents.R
import com.coder.agents.SignedIn
import com.coder.agents.alerts.NotificationChoices
import com.coder.agents.alerts.NotificationKind
import com.coder.agents.alerts.backgroundMinutesKey
import com.coder.agents.alerts.completionSoundKey
import com.coder.agents.automations.ActResult
import com.coder.agents.automations.AutomationEditor
import com.coder.agents.automations.AutomationPage
import com.coder.agents.automations.SaveResult
import com.coder.agents.automations.AutomationRef
import com.coder.agents.conversation.VoiceSettings
import com.coder.agents.conversation.models
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okhttp3.HttpUrl

// Sign out must stay in reach on a slow network.
private const val settingsWait = 3_000L

internal data class AutomationSaveNavigation(
    val ref: AutomationRef,
    val openPage: Boolean,
    val report: ActResult.SavedWithout?,
    val keepPage: Boolean = false,
)

internal fun automationSaveNavigation(
    creating: Boolean,
    openedFromPage: Boolean,
    saved: SaveResult.Saved,
    formVisible: Boolean = true,
): AutomationSaveNavigation {
    val report = if (saved.missing.isNotEmpty() || saved.paused) {
        ActResult.SavedWithout(saved.missing, saved.paused)
    } else null
    val keepPage = !formVisible
    return AutomationSaveNavigation(
        ref = saved.automation.ref,
        openPage = !keepPage && (creating || openedFromPage),
        report = report,
        keepPage = keepPage,
    )
}

internal fun automationFormVisible(
    editor: AutomationEditor?,
    automationChatId: String?,
    automation: AutomationRef?,
): Boolean = editor != null && (
    automationChatId == null || editor.edited?.ref == automation
)

private enum class SettingsRoute { General, Agents, Skills, Compaction, Mcp, Secrets, Notifications, Usage, Proxy, Voice, Schedule, News, Feedback }

@Composable
internal fun SettingsScreen(account: SignedIn, savedCount: Int, scroll: ScrollState,
    selection: ChatSelection, onSwitch: () -> Unit, onSignOut: () -> Unit, onChat: (String) -> Unit,
    feedbackAddress: String, onShow: (HomeTab) -> Unit, width: Dp, onTake: (HomeTab) -> Unit = {}) {
    val listAlone = LocalListAlone.current
    val online by account.session.online.collectAsState()
    var route by rememberSaveable { mutableStateOf<SettingsRoute?>(null) }
    var feedbackFromPanel by rememberSaveable { mutableStateOf(false) }
    if (selection.feedback && !listAlone) {
        LaunchedEffect(Unit) {
            selection.feedback = false
            selection.automations = false
            if (feedbackAddress.isNotEmpty()) {
                feedbackFromPanel = selection.settingsFromPanel
                route = SettingsRoute.Feedback
            }
        }
        return
    }
    if (selection.automations || listAlone) {
        val feed = account.automations
        val acts = account.automationActs
        val forms = account.automationForms
        if (feed != null && acts != null && forms != null) {
            val editor = forms.open
            val choices = forms.choices
            val formVisible = !listAlone && !selection.formHidden && automationFormVisible(
                editor, selection.automationChatId, selection.automation,
            )
            if (editor != null && !listAlone) {
                LaunchedEffect(editor, editor.result, formVisible, selection.automation,
                    selection.automationChatId) {
                    val saved = editor.result as? SaveResult.Saved ?: return@LaunchedEffect
                    val navigation = automationSaveNavigation(
                        creating = editor.creating,
                        openedFromPage = selection.automation != null,
                        saved = saved,
                        formVisible = formVisible,
                    )
                    if (navigation.report == null) {
                        if (acts.results[navigation.ref]?.result is ActResult.SavedWithout) {
                            acts.dismiss(navigation.ref)
                        }
                    } else {
                        acts.publish(saved.automation, navigation.report)
                    }
                    forms.close()
                    selection.automationForm = null
                    if (!navigation.keepPage) {
                        selection.automations = true
                        selection.automation = if (navigation.openPage) navigation.ref else null
                        if (navigation.openPage) selection.formMade()
                    }
                }
            }
            val form = editor.takeIf { formVisible && choices != null }
            val ref = selection.automation.takeUnless { listAlone }
            AgentPanes(width, form != null || ref != null, whole = takesWholeRoom(form), list = {
                // Back closes the form, also when the list came after it.
                CompositionLocalProvider(LocalListAlone provides (listAlone || form != null)) { AutomationsScreen(feed, acts, account.session, account.session.account.id, selection.automationsList,
                    onOpen = {
                        onTake(HomeTab.Automate)
                        selection.automation = it.ref
                    }, onChat = onChat, onBack = {
                        onShow(HomeTab.Chats)
                    }, forms = forms, onCreate = { createAutomation(feed, forms, selection) }, onEdit = {
                        forms.edit(it)
                        selection.openForm(HomeSection.Settings)
                    }, selected = ref) }
            }, chat = { split ->
                if (form != null && choices != null) AutomationFormScreen(form, choices, feed.organizations,
                    form.edited?.let { feed.version(it.ref) }, online, onClose = {
                        forms.close()
                        selection.automationForm = null
                    })
                else if (ref == null) EmptyPane(R.string.automations_choose)
                else key(ref) {
                    val page = remember(feed, account) {
                        AutomationPage(ref, feed, models = { account.session.modelCatalog(it, includeUnavailable = true) },
                            projects = account.chats::projects)
                    }
                    BackKeys(selection::backFromAutomation.takeIf { width >= railThreshold && selection.covers })
                    AutomationScreen(page, acts, account.session, account.session.account.id,
                        onBack = selection::backFromAutomation, beside = split && !selection.covers,
                        onChat = onChat, onEdit = {
                            forms.edit(it)
                            selection.formHidden = false
                        }, form = editor)
                }
            })
            return
        }
    }
    route?.let { page ->
        val back = {
            route = null
            if (page == SettingsRoute.Feedback && feedbackFromPanel) {
                feedbackFromPanel = false
                selection.backFromSettings()
            }
        }
        if (page != SettingsRoute.Feedback) BackHandler(onBack = back)
        when (page) {
            SettingsRoute.General -> PersonalSettings(account.session, account.instructions, account.writes, back)
            SettingsRoute.Agents -> ModelOverridesScreen(account.session, account.writes, back)
            SettingsRoute.Skills -> SkillSettings(account, back)
            SettingsRoute.Compaction -> CompactionSettings(account.compaction, account.writes, back)
            SettingsRoute.Mcp -> SettingsPage(R.string.settings_mcp, back) {
                SettingsOrganizations(account.session) { organizations ->
                    if (organizations.isEmpty()) Text(stringResource(R.string.settings_no_memberships))
                    else OrganizationChoice(organizations) { org -> McpSettings(account.session, org) }
                }
            }
            SettingsRoute.Secrets -> SecretsPage(account.session, account.writes, back)
            SettingsRoute.Notifications -> NotificationSettings(account.prefs, account.session.account.origin, back)
            SettingsRoute.Usage -> UsageSettings(account.usage, back)
            SettingsRoute.Proxy -> WorkspaceProxySettings(account.proxies, back)
            SettingsRoute.Voice -> VoiceSettingsPage(back)
            SettingsRoute.Schedule -> DefaultSchedulePage(account.defaultSchedule, back)
            SettingsRoute.News -> SettingsPage(R.string.whats_new_title, back) {
                NewsSettingsPage(feedbackAddress, onFeedback = {
                    feedbackFromPanel = false
                    route = SettingsRoute.Feedback
                })
            }
            SettingsRoute.Feedback -> if (feedbackAddress.isNotEmpty()) {
                FeedbackPage(feedbackAddress, back)
            } else {
                LaunchedEffect(Unit) { route = null }
            }
        }
        return
    }
    ObserveUsage(account.usage)
    val demo = account.session.demo != null
    val host = if (demo) stringResource(R.string.demo_deployment) else account.session.account.host
    val exit = if (demo) R.string.demo_exit else R.string.sign_out
    var confirm by remember(account) { mutableStateOf(false) }
    if (confirm) SignOutConfirmation(host, demo, onSignOut = {
        confirm = false
        onSignOut()
    }, onDismiss = { confirm = false })
    val context = LocalContext.current
    var secure by remember { mutableStateOf(false) }
    fun enabledNotifications() = context.getSystemService(NotificationManager::class.java).let { manager ->
        NotificationKind.entries.count { manager.allows(it) && account.prefs.wants(it) }
    }
    var notifications by remember { mutableIntStateOf(enabledNotifications()) }
    LifecycleResumeEffect(Unit) {
        secure = context.getSystemService(KeyguardManager::class.java).isDeviceSecure
        notifications = enabledNotifications()
        onPauseOrDispose { }
    }
    val type = CoderTheme.type
    val colors = CoderTheme.colors
    val origin = account.session.account.origin
    val rows = account.settingsRows
    var waited by remember(account) { mutableStateOf(false) }
    LaunchedEffect(account) {
        launch {
            rows.load()
        }
        launch {
            rows.loadValues()
        }
        launch {
            if (!demo) account.loadExperiments()
        }
        launch {
            account.proxies.refetchIfStale()
        }
        launch {
            account.defaultSchedule.loadOrRefresh()
        }
        delay(settingsWait)
        waited = true
    }
    val proxies by account.proxies.state.collectAsState()
    val copiesUnavailable by account.copiesUnavailable.collectAsState()
    Crossfade(waited || rows.known && account.usage.answered && proxies.loaded && account.defaultSchedule.answered &&
        (demo || account.experimentsKnown), animationSpec = tween(150)) { ready ->
        if (!ready) return@Crossfade SettingsLoading()
        // Fixed while the page is open. A later answer counts the next time it opens.
        val secretsShown = remember { rows.secrets == true }
        val agentsShown = remember { rows.agents == true }
        val automationsShown = remember { account.offersAutomations }
        val manageShown = remember { rows.managesAgents && !demo }
        val usageShown = remember { account.usage.hasUsage }
        val proxyShown = remember { proxies.offersChoice }
        val scheduleShown = remember { account.defaultSchedule.offered == true }
        val voicePause = remember { if (context.offersVoice()) VoiceSettings.load(context.voicePreferences()).pause else null }
        Column(Modifier.fillMaxSize().screenInsets()
            .verticalScroll(scroll).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(stringResource(R.string.settings_title), Modifier.semantics { heading() }, style = type.title)
            SettingsGroup {
                Row(Modifier.fillMaxWidth().padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (demo) DemoPicture(32.dp, Modifier.padding(8.dp))
                    else AccountButton(host, account.session.account.username.take(2).uppercase(),
                        account.session.account.avatar?.url?.toString(), onSwitch)
                    Column(Modifier.weight(1f).padding(start = 8.dp)) {
                        Text(if (demo) stringResource(R.string.demo_user) else account.session.account.username, style = type.barTitle)
                        Text(host, style = type.mono, color = colors.contentSecondary,
                            maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                    }
                }
                if (!demo) SettingsLink(R.string.switch_deployment, value = stringResource(R.string.settings_saved_count, savedCount), onClick = onSwitch)
                if (proxyShown) SettingsLink(R.string.proxy_title, value = proxySummary(proxies)) { route = SettingsRoute.Proxy }
                if (usageShown) {
                    val usage = usageSummary(account.usage)
                    SettingsLink(R.string.usage_title, value = usage?.text, exceeded = usage?.exceeded == true) { route = SettingsRoute.Usage }
                }
            }
            Text(stringResource(R.string.settings_agents), Modifier.semantics { heading() }, style = type.label, color = colors.contentSecondary)
            SettingsGroup {
                if (automationsShown) SettingsLink(R.string.automations_title) { onShow(HomeTab.Automate) }
                SettingsLink(R.string.personal_settings_title) { route = SettingsRoute.General }
                if (agentsShown) SettingsLink(R.string.agents_title, value = rows.defaultModel) { route = SettingsRoute.Agents }
                SettingsLink(R.string.settings_compaction) { route = SettingsRoute.Compaction }
                SettingsLink(R.string.pinned_skills, value = rows.skills?.toString()) { route = SettingsRoute.Skills }
                SettingsLink(R.string.settings_mcp, value = rows.mcpSignIns?.let {
                    stringResource(R.string.settings_count, it.connected, it.total)
                }) { route = SettingsRoute.Mcp }
                if (voicePause != null) SettingsLink(R.string.voice_settings, value = voicePause.label()) { route = SettingsRoute.Voice }
                if (secretsShown) SettingsLink(R.string.secrets_title) { route = SettingsRoute.Secrets }
                if (manageShown) DashboardLink(R.string.settings_manage_agents, origin.resolve("/ai/settings/coder-agents")!!)
            }
            if (!demo || scheduleShown) {
                Text(stringResource(R.string.settings_user), Modifier.semantics { heading() }, style = type.label, color = colors.contentSecondary)
                SettingsGroup {
                    if (!demo) {
                        DashboardLink(R.string.settings_profile, origin.resolve("/settings/account")!!)
                        DashboardLink(R.string.lock_group, origin.resolve("/settings/security")!!)
                    }
                    if (scheduleShown) SettingsLink(R.string.default_schedule_title) { route = SettingsRoute.Schedule }
                    if (!demo) SettingsLink(R.string.settings_notifications,
                        value = stringResource(R.string.settings_count, notifications, NotificationKind.entries.size)) { route = SettingsRoute.Notifications }
                }
            }
            if (!demo) {
                Text(stringResource(R.string.lock_group), style = type.label, color = colors.contentSecondary)
                SwitchGroup(listOf(SwitchRowSpec(R.string.lock_title, R.string.lock_sub,
                    secure && account.lockEnabled, secure, account::lock),
                    SwitchRowSpec(R.string.keep_chats_title,
                        if (copiesUnavailable && account.keepsChats) R.string.keep_chats_failed else R.string.keep_chats_sub,
                        account.keepsChats, true, account::keepChats)))
                LockedCopies(account, Modifier.fillMaxWidth())
            }
            ChoiceField(stringResource(R.string.settings_theme), Appearance.entries, account.appearance, text = { option ->
                stringResource(when (option) {
                    Appearance.System -> R.string.settings_system
                    Appearance.Light -> R.string.settings_light
                    Appearance.Dark -> R.string.settings_dark
                })
            }, onSelect = account::choose)
            SettingsGroup {
                SettingsLink(R.string.whats_new_title) { route = SettingsRoute.News }
                if (feedbackAddress.isNotEmpty()) {
                    SettingsLink(R.string.feedback_title) {
                        feedbackFromPanel = false
                        route = SettingsRoute.Feedback
                    }
                }
                VersionRow()
            }
            SettingsLink(exit, destructive = true) { confirm = true }
        }
    }
}

@Composable
internal fun SignOutConfirmation(host: String, demo: Boolean, onSignOut: () -> Unit, onDismiss: () -> Unit) {
    if (!demo) return SignOutDialog(host, onSignOut, onDismiss)
    val exit = R.string.demo_exit
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(exit)) },
        confirmButton = {
            TextButton(onClick = onSignOut) { Text(stringResource(exit)) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(android.R.string.cancel)) }
        },
    )
}

@Composable
internal fun SignOutDialog(host: String, onSignOut: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.settings_confirm_sign_out, host)) },
        confirmButton = { TextButton(onClick = onSignOut) { Text(stringResource(R.string.sign_out)) } },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(android.R.string.cancel)) }
        },
    )
}

@Composable
private fun VersionRow() {
    val value = stringResource(R.string.settings_version_value, BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE)
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.settings_version), style = CoderTheme.type.listTitle)
        SelectionContainer(Modifier.weight(1f).padding(start = 8.dp)) {
            Text(if (BuildConfig.COMMIT.isEmpty()) value else "$value · ${BuildConfig.COMMIT}", Modifier.fillMaxWidth(),
                style = CoderTheme.type.listTitle, color = CoderTheme.colors.contentSecondary, textAlign = TextAlign.End)
        }
    }
}

@Composable
private fun SettingsLoading() {
    // Most answers arrive before a spinner is worth showing.
    var late by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        delay(200)
        late = true
    }
    Box(Modifier.fillMaxSize().screenInsets().padding(16.dp)) {
        Text(stringResource(R.string.settings_title), Modifier.semantics { heading() }, style = CoderTheme.type.title)
        AnimatedVisibility(late, Modifier.align(Alignment.Center), enter = fadeIn(tween(200)), exit = ExitTransition.None) {
            CoderSpinner(24.dp, CoderTheme.colors.contentSecondary)
        }
    }
}

@Composable
internal fun SettingsGroup(content: @Composable ColumnScope.() -> Unit) {
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp), color = CoderTheme.colors.surfaceSecondary) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 4.dp), content = content)
    }
}

private fun NotificationManager.allows(kind: NotificationKind) =
    areNotificationsEnabled() && getNotificationChannel(kind.key)?.importance != NotificationManager.IMPORTANCE_NONE

private fun SharedPreferences.wants(kind: NotificationKind) = getBoolean(kind.key, kind.enabled(NotificationChoices()))

@Composable
internal fun NotificationSettings(prefs: SharedPreferences, origin: HttpUrl, onBack: () -> Unit) {
    val context = LocalContext.current
    val manager = context.getSystemService(NotificationManager::class.java)
    var revision by remember { mutableIntStateOf(0) }
    LifecycleResumeEffect(Unit) {
        revision++
        onPauseOrDispose { }
    }
    val enabled = remember(revision) { manager.areNotificationsEnabled() }
    val blocked = remember(revision) {
        NotificationKind.entries.filterNot { manager.allows(it) }
    }
    fun set(key: String, value: Boolean) {
        prefs.edit { putBoolean(key, value) }
        revision++
    }
    fun systemSettings(channel: String?) {
        val intent = Intent(if (channel == null) Settings.ACTION_APP_NOTIFICATION_SETTINGS else Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        if (channel != null) intent.putExtra(Settings.EXTRA_CHANNEL_ID, channel)
        try {
            context.startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            context.startActivity(Intent(Settings.ACTION_SETTINGS))
        }
    }
    SettingsPage(R.string.settings_notifications, onBack) {
        Text(stringResource(R.string.notify_group), style = CoderTheme.type.label, color = CoderTheme.colors.contentSecondary)
        SwitchGroup(NotificationKind.entries.map { kind ->
            val allowed = kind !in blocked
            val checked = allowed && prefs.wants(kind)
            SwitchRowSpec(kind.title, kind.subtitle, checked, true) {
                if (allowed) set(kind.key, it) else systemSettings(kind.key.takeIf { enabled })
            }
        })
        if (!enabled) TextButton(onClick = { systemSettings(null) }) { Text(stringResource(R.string.allow_notifications)) }
        SwitchGroup(listOf(SwitchRowSpec(R.string.completion_sound, R.string.completion_sound_sub, prefs.getBoolean(completionSoundKey, false), true) {
            set(completionSoundKey, it)
        }))
        BackgroundCheckSettings(prefs.getInt(backgroundMinutesKey, 0)) { value ->
            prefs.edit { putInt(backgroundMinutesKey, value) }
            revision++
        }
        DashboardLink(R.string.inbox_settings, origin.resolve("/settings/notifications")!!)
    }
}

@Composable
private fun DashboardLink(label: Int, url: HttpUrl) {
    val context = LocalContext.current
    SettingsLink(label, external = true) { context.openWebLink(url) }
}

@Composable
private fun SettingsLink(label: Int, external: Boolean = false, destructive: Boolean = false,
    value: String? = null, exceeded: Boolean = false, onClick: () -> Unit) {
    val colors = CoderTheme.colors
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onClick)
        .padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(label), if (value == null) Modifier.weight(1f) else Modifier, style = CoderTheme.type.listTitle,
            color = if (destructive) colors.contentDestructive else colors.contentPrimary)
        if (value != null) Text(value, Modifier.weight(1f).padding(horizontal = 4.dp), style = CoderTheme.type.listTitle,
            color = if (exceeded) colors.contentDestructive else colors.contentSecondary, textAlign = TextAlign.End)
        if (!destructive) Icon(
            painterResource(if (external) R.drawable.ic_external else R.drawable.ic_conversation_chevron),
            if (external) stringResource(R.string.ws_open_dashboard) else null,
            Modifier.size(18.dp), tint = colors.contentSecondary,
        )
    }
}
