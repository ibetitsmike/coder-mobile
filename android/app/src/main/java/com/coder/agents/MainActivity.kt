package com.coder.agents

import android.animation.ValueAnimator
import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Bundle
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.StartActivityForResult
import androidx.activity.viewModels
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.window.DialogProperties
import androidx.core.net.toUri
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import com.coder.agents.alerts.AlertDestinations
import com.coder.agents.alerts.BuildAlert
import com.coder.agents.alerts.ChatAlert
import com.coder.agents.alerts.MessageAlert
import com.coder.agents.alerts.alertOwner
import com.coder.agents.auth.SessionExpired
import com.coder.agents.auth.tokenPage
import com.coder.agents.chats.ChatQuery
import com.coder.agents.chats.named
import com.coder.agents.ui.ChatSelection
import com.coder.agents.ui.CoderSpinner
import com.coder.agents.ui.DeploymentScreen
import com.coder.agents.ui.HomeSection
import com.coder.agents.ui.HomeTab
import com.coder.agents.ui.KnownDeployments
import com.coder.agents.ui.SessionEndedScreen
import com.coder.agents.ui.SharedFile
import com.coder.agents.ui.StartAnimation
import com.coder.agents.ui.StartHeldScreen
import com.coder.agents.ui.WelcomeScreen
import com.coder.agents.ui.compactWindow
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.news.WhatsNewViewModel
import kotlinx.coroutines.CancellationException
import net.openid.appauth.AuthorizationService

class MainActivity : AppWindow() {
    private val entries by viewModels<AppEntries>()
    private val news by viewModels<WhatsNewViewModel>()

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        entries.dispatch(intent, ShareTargets(applicationContext)::destination)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) entries.dispatch(intent, ShareTargets(applicationContext)::destination)
    }

    @Composable
    override fun Content() {
        KnownDeployments(model.deployments.accounts) { MainContent() }
    }

    @Composable
    private fun MainContent() {
        val signedIn = model.signedIn
        val context = LocalContext.current.applicationContext
        LaunchedEffect(model.loading) {
            if (model.loading) return@LaunchedEffect
            news.start(context, model.choices.accounts.isNotEmpty() || model.endedHost != null)
        }
        model.demo?.let { demo ->
            val selection = rememberSaveable(demo, saver = ChatSelection.saver) { ChatSelection() }
            return AccountHome(model, demo, demo.home, selection, onLeave = {})
        }
        val route = entries.pending
        val owner = remember(route, model.deployments, model.choices) {
            when (route) {
                is AlertRoute -> model.deployments.alertOwner(this, route.key)
                is HomeChat -> model.deployments.accounts.singleOrNull { it.windowKey == route.account }
                is IncomingShare -> model.choices.accounts.singleOrNull { it.windowKey == route.chat?.account }
                else -> null
            }
        }
        LaunchedEffect(route, owner, model.loading) {
            if (route !is HomeChat || owner != null || model.loading) return@LaunchedEffect
            entries.clear()
            model.error = R.string.chat_deployment_not_signed_in
        }
        when {
            model.loading -> Box(contentAlignment = Alignment.Center) { CoderSpinner() }
            owner != null && signedIn?.session?.account !== owner -> {
                Box(contentAlignment = Alignment.Center) { CoderSpinner() }
                LaunchedEffect(route, model.busy) {
                    if (!model.busy) model.select(owner) {
                        if (entries.pending === route) entries.clear()
                    }
                }
            }
            signedIn == null || model.adding -> {
                var switching by remember(signedIn) { mutableStateOf(false) }
                val ended = model.endedHost
                if (ended != null) SessionEndedScreen(ended, onSignIn = { model.leaveEnded(ended) }, onSwitch = {
                    switching = model.choices.others.isNotEmpty()
                    model.leaveEnded(if (switching) null else "")
                }) else {
                    val held = model.heldAccount?.takeIf { !model.adding }
                    held?.let {
                        StartHeldScreen(it.host, model.choices.others.isNotEmpty(), model::openHeld,
                            { switching = true }, model::signOutHeld)
                    } ?: key(model.adding) {
                        Onboarding(model, { switching = true }.takeIf { model.choices.others.isNotEmpty() },
                            linked = entries.pending != null, covered = switching || model.error != null)
                    }
                }
                // What was shared waits for an account, also for the one that is picked here.
                if (switching) DeploymentSwitcher(model, { if (entries.pending !is IncomingShare) entries.clear() }, { switching = false })
            }
            else -> key(signedIn.session.account.preferenceKey) {
                val selection = rememberSaveable(signedIn.session, saver = ChatSelection.saver) { ChatSelection() }
                AccountHome(model, signedIn, signedIn.home, selection, onLeave = entries::clear,
                    entry = entries.pending?.let { pending ->
                        if (pending is HomeChat && pending.account != signedIn.session.account.windowKey) null
                        else { { OpenEntry(pending, entries, signedIn, selection) } }
                    },
                    news = news.news?.takeIf { entries.normalStart })
            }
        }
        model.error?.let { message ->
            AlertDialog(
                onDismissRequest = { model.error = null },
                text = { Text(stringResource(message), style = CoderTheme.type.body) },
                confirmButton = {
                    TextButton(onClick = { model.error = null }) { Text(stringResource(android.R.string.ok)) }
                },
            )
        }
    }
}

@Composable
private fun OpenEntry(target: AppEntry, entries: AppEntries, signedIn: SignedIn, selection: ChatSelection) {
    var failed by retain(target) { mutableStateOf(false) }
    if (failed) {
        AlertDialog(
            onDismissRequest = entries::clear,
            text = { Text(stringResource(R.string.conversation_failed)) },
            confirmButton = { TextButton(onClick = { failed = false }) { Text(stringResource(R.string.conversation_retry)) } },
            dismissButton = { TextButton(onClick = entries::clear) { Text(stringResource(R.string.back)) } },
        )
        return
    }
    val account = signedIn.session.account
    val picked = (target as? IncomingShare)?.chat
    var starts by retain(target) { mutableStateOf(picked == null || picked.account == account.windowKey) }
    if (!starts) {
        AlertDialog(
            onDismissRequest = entries::clear,
            title = { Text(stringResource(R.string.share_chat_ended_title)) },
            text = { Text(stringResource(R.string.share_chat_ended, account.host)) },
            confirmButton = { TextButton(onClick = { starts = true }) { Text(stringResource(R.string.share_new_chat)) } },
            dismissButton = { TextButton(onClick = entries::clear) { Text(stringResource(R.string.share_discard)) } },
            properties = DialogProperties(dismissOnClickOutside = false),
        )
        return
    }
    val form = signedIn.home.newChat
    val workspaces = signedIn.home.workspaces
    val context = LocalContext.current.applicationContext
    val compact = compactWindow()
    Box(contentAlignment = Alignment.Center) { CoderSpinner() }
    BackHandler { entries.clear() }
    val waiting = (target is IncomingShare || target is AppLink.NewChat) && form.state.submitting
    fun leaveChat(next: String?) {
        if (next != selection.chatId) selection.chatId?.let(signedIn::conversation)?.let { if (it.windows == 0) it.endVisit() }
    }
    LaunchedEffect(target, waiting) {
        if (waiting || entries.pending !== target) return@LaunchedEffect
        if (target is ChatRoute || target is AlertRoute || target is NamedChat) {
            val id = try {
                if (target is ChatRoute) Launcher.resolve(signedIn, target.key)
                else if (target is NamedChat) signedIn.chats.page(ChatQuery(search = target.name), 0).rows.named(target.name)?.id
                else when (val alert = checkNotNull(signedIn.alerts).open((target as AlertRoute).key)) {
                    is ChatAlert -> alert.id
                    is BuildAlert -> {
                        workspaces.requestedLog = alert.row
                        selection.section = HomeSection.Workspaces
                        null
                    }
                    is MessageAlert -> {
                        selection.inbox = true
                        null
                    }
                    null -> {
                        val routes = AlertDestinations(signedIn.prefs)
                        val route = routes.find(target.key)
                        if (route?.id?.startsWith("message/") == true) {
                            selection.inbox = true
                            routes.consume(target.key)
                            entries.clear()
                            return@LaunchedEffect
                        }
                        if (route?.build != null) {
                            val row = workspaces.builds.alertedBuild(route.id.removePrefix("workspace/"),
                                route.build, signedIn.session.account.id)
                            if (entries.pending !== target) return@LaunchedEffect
                            if (routes.find(target.key) != route) {
                                entries.clear()
                                return@LaunchedEffect
                            }
                            workspaces.requestedLog = row
                            selection.section = HomeSection.Workspaces
                        }
                        if (route != null) routes.consume(target.key)
                        route?.id?.takeIf { route.build == null }
                    }
                }
            } catch (e: SessionExpired) {
                entries.clear()
                throw e
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                if (entries.pending === target) failed = true
                return@LaunchedEffect
            }
            if (entries.pending !== target) return@LaunchedEffect
            if (id != null) leaveChat(id)
            entries.open(selection, id)
            return@LaunchedEffect
        }
        if (target is HomeChat) leaveChat(target.chat)
        if (target is AppLink.Chat) leaveChat(target.id)
        if (target is AppLink.Workspace) workspaces.closeTerminal()
        if (target is AppLink.NewChat) {
            if (target.build != null) signedIn.loadChatAccess()
            if (entries.pending !== target) return@LaunchedEffect
            if (target.build != null && signedIn.debugsBuilds) {
                selection.creatingProjectId = null
                selection.debugBuild = target.build
                form.enter(target.build)
            } else if (target.prompt != null) {
                selection.creatingProjectId = null
                selection.debugBuild = null
                form.link(target.prompt)
            }
        }
        if (target is IncomingShare) {
            val files = if (target.tooMany) null else target.files(context)
            if (entries.pending !== target) return@LaunchedEffect
            if (files == null || files.sharesTooMany()) {
                val message = if (files == null && !target.tooMany) R.string.attach_failed_read else R.string.share_too_many
                files.orEmpty().forEach { (it.source as? SharedFile)?.file?.delete() }
                Toast.makeText(context, message, Toast.LENGTH_LONG).show()
                entries.clear()
                return@LaunchedEffect
            }
            // A new chat takes what the picked one no longer can.
            val chat = picked?.takeIf { it.account == account.windowKey }?.let { signedIn.conversation(it.chat) }?.takeIf { it.takesShares() }
            if (entries.pending !== target) return@LaunchedEffect
            if (chat != null) {
                leaveChat(chat.id)
                chat.share(target.text, files)
                entries.open(selection, chat.id)
                return@LaunchedEffect
            }
            form.share(target.text, files)
        }
        if (target == AppLink.Agents && compact) {
            leaveChat(null)
            selection.show(HomeTab.Chats)
        }
        form.speak(target == Shortcut.Voice)
        entries.open(selection)
    }
}

private const val welcomeRoute = "welcome"
private const val deploymentRoute = "deployment"

@Composable
private fun Onboarding(model: SignInModel, onSwitch: (() -> Unit)?, linked: Boolean, covered: Boolean) {
    // Kept out of the page's route, so it plays once for each time that the start page newly comes up.
    val start = retain { StartAnimation(plays = !linked && ValueAnimator.areAnimatorsEnabled()) }
    LaunchedEffect(linked) { if (linked) start.end() }
    val nav = rememberNavController()
    val context = LocalContext.current
    val docs = "https://coder.com/docs"
    var shownLink by remember { mutableStateOf<String?>(null) }
    fun open(link: String) {
        try {
            CustomTabsIntent.Builder().build().launchUrl(context, link.toUri())
        } catch (_: ActivityNotFoundException) {
            shownLink = link
        }
    }
    val browser = rememberLauncherForActivityResult(StartActivityForResult()) { result ->
        model.finish(result.data)
    }
    LaunchedEffect(model.request) {
        val request = model.takeRequest() ?: return@LaunchedEffect
        val service = AuthorizationService(context)
        try {
            browser.launch(service.getAuthorizationRequestIntent(request))
        } catch (_: ActivityNotFoundException) {
            model.fail(R.string.browser_required)
        } finally {
            service.dispose()
        }
    }
    LaunchedEffect(nav) {
        if (model.reconnectHost != null && nav.currentDestination?.route == welcomeRoute) nav.navigate(deploymentRoute)
        nav.currentBackStackEntryFlow.collect { entry ->
            if (entry.destination.route == welcomeRoute) model.resetSignInRecovery() else start.end()
        }
    }
    NavHost(nav, startDestination = if (model.adding) deploymentRoute else welcomeRoute) {
        composable(welcomeRoute) {
            WelcomeScreen(
                start, covered = covered || shownLink != null,
                onSwitch = onSwitch,
                onDemo = model::tryDemo,
                onConnect = { nav.navigate(deploymentRoute) { launchSingleTop = true } },
                onAbout = { open(docs) },
            )
        }
        composable(deploymentRoute) {
            LaunchedEffect(model.deployments) { model.loadRecents() }
            DeploymentScreen(
                onBack = { if (model.adding) model.addDeployment(false) else nav.popBackStack() }, check = model.discovery::check,
                onContinue = { model.begin(it.endpoints) }, busy = model.busy,
                initialAddress = model.reconnectHost.orEmpty(),
                signInError = model.signInError, onResetRecovery = model::resetSignInRecovery,
                recents = model.recents, onRemoveRecent = model::removeRecent,
                onTokenPage = { open(tokenPage(it).toString()) }, onToken = model::paste,
            )
            BackHandler(enabled = model.busy || model.adding) { model.addDeployment(false) }
        }
    }
    shownLink?.let { link ->
        AlertDialog(
            onDismissRequest = { shownLink = null },
            text = { SelectionContainer { Text(link, style = CoderTheme.type.body) } },
            confirmButton = {
                TextButton(onClick = { shownLink = null }) { Text(stringResource(android.R.string.ok)) }
            },
        )
    }
}
