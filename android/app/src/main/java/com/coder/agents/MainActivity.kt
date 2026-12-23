package com.coder.agents

import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Bundle
import android.view.KeyEvent
import android.view.KeyboardShortcutGroup
import android.view.Menu
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts.StartActivityForResult
import androidx.activity.viewModels
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.core.net.toUri
import androidx.core.view.WindowCompat
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import com.coder.agents.alerts.AlertDestinations
import com.coder.agents.alerts.BuildAlert
import com.coder.agents.alerts.ChatAlert
import com.coder.agents.alerts.alertOwner
import com.coder.agents.auth.SessionExpired
import com.coder.agents.ui.AgentsHome
import com.coder.agents.ui.AttachmentDownloads
import com.coder.agents.ui.ChatSelection
import com.coder.agents.ui.CoderSpinner
import com.coder.agents.ui.DeploymentPicker
import com.coder.agents.ui.DeploymentScreen
import com.coder.agents.ui.HomeSection
import com.coder.agents.ui.KeyShortcut
import com.coder.agents.ui.LocalShortcutHandlers
import com.coder.agents.ui.ShortcutHandlers
import com.coder.agents.ui.WelcomeScreen
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.CancellationException
import net.openid.appauth.AuthorizationService

class MainActivity : ComponentActivity() {
    private val model by viewModels<SignInModel>()
    private val entries by viewModels<AppEntries>()
    private val shortcuts = ShortcutHandlers()

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        entries.dispatch(intent)
    }

    // Android asks here for a Ctrl key that nothing with focus used, so a terminal keeps its own.
    override fun onKeyShortcut(keyCode: Int, event: KeyEvent): Boolean =
        KeyShortcut.of(keyCode, event.metaState)?.let(shortcuts::handle) == true || super.onKeyShortcut(keyCode, event)

    override fun onProvideKeyboardShortcuts(data: MutableList<KeyboardShortcutGroup>, menu: Menu?, deviceId: Int) {
        super.onProvideKeyboardShortcuts(data, menu, deviceId)
        shortcuts.group(resources)?.let(data::add)
    }

    private fun signOut() {
        entries.clear()
        model.signOut()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) entries.dispatch(intent)
        enableEdgeToEdge()
        setRecentsScreenshotEnabled(false)
        setContent {
            val signedIn = model.signedIn
            val demo = model.demo
            val dark = when ((demo ?: signedIn)?.appearance) {
                Appearance.Light -> false
                Appearance.Dark -> true
                else -> isSystemInDarkTheme()
            }
            LaunchedEffect(dark) {
                val bars = WindowCompat.getInsetsController(window, window.decorView)
                bars.isAppearanceLightStatusBars = !dark
                bars.isAppearanceLightNavigationBars = !dark
            }
            CompositionLocalProvider(LocalShortcutHandlers provides shortcuts) { CoderTheme(dark) {
                Surface(Modifier.fillMaxSize()) {
                    if (demo != null) {
                        val selection = rememberSaveable(demo, saver = ChatSelection.saver) { ChatSelection() }
                        AttachmentDownloads(demo.session) {
                            AgentsHome(demo, 0, selection, false, onSwitch = { selection.section = HomeSection.Settings }, onSignOut = model::exitDemo)
                        }
                        return@Surface
                    }
                    var switching by remember(signedIn) { mutableStateOf(false) }
                    var avatarApproved by remember(signedIn) { mutableStateOf(false) }
                    val switch = { switching = true }
                    val picker: @Composable () -> Unit = {
                        if (switching) DeploymentPicker(model.deployments, select = {
                            switching = false
                            entries.clear()
                            model.select(it)
                        }, add = {
                            switching = false
                            entries.clear()
                            model.addDeployment(true, it?.host)
                        }, dismiss = { switching = false },
                            approveAvatar = if (avatarApproved) null else ({ avatarApproved = true; switching = false }))
                    }
                    val alert = entries.pending as? AlertRoute
                    val owner = remember(alert, model.deployments) {
                        alert?.let { model.deployments.alertOwner(this@MainActivity, it.key) }
                    }
                    when {
                        model.loading -> Box(contentAlignment = Alignment.Center) { CoderSpinner() }
                        owner != null && signedIn?.session?.account !== owner -> {
                            Box(contentAlignment = Alignment.Center) { CoderSpinner() }
                            LaunchedEffect(alert, model.busy) {
                                if (!model.busy) model.select(owner) {
                                    if (entries.pending === alert) entries.clear()
                                }
                            }
                        }
                        signedIn == null || model.adding -> {
                            key(model.adding) { Onboarding(model, switch.takeIf { model.deployments.others.isNotEmpty() }) }
                            picker()
                        }
                        else -> key(signedIn.session.account.preferenceKey) {
                            val session = signedIn.session
                            LifecycleResumeEffect(signedIn) {
                                signedIn.alerts?.reconcile()
                                onPauseOrDispose { }
                            }
                            val selection = rememberSaveable(session, saver = ChatSelection.saver) { ChatSelection() }
                            AttachmentDownloads(session) {
                                AccountGate(signedIn, onBack = ::signOut) {
                                    val target = entries.pending
                                    if (target != null) OpenEntry(target, entries, signedIn, selection)
                                    else AgentsHome(signedIn, model.deployments.accounts.size, selection, avatarApproved,
                                        onSwitch = switch, onSignOut = ::signOut)
                                    picker()
                                }
                            }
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
            } }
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
    val form = signedIn.newChat
    val context = LocalContext.current.applicationContext
    Box(contentAlignment = Alignment.Center) { CoderSpinner() }
    BackHandler { entries.clear() }
    val waiting = target is IncomingShare && form.state.submitting
    LaunchedEffect(target, waiting) {
        if (waiting || entries.pending !== target) return@LaunchedEffect
        if (target is ChatRoute || target is AlertRoute) {
            val id = try {
                if (target is ChatRoute) Launcher.resolve(signedIn, target.key)
                else when (val alert = checkNotNull(signedIn.alerts).open((target as AlertRoute).key)) {
                    is ChatAlert -> alert.id
                    is BuildAlert -> {
                        signedIn.workspaces.requestedLog = alert.row
                        selection.section = HomeSection.Workspaces
                        null
                    }
                    null -> {
                        val routes = AlertDestinations(signedIn.prefs)
                        val route = routes.find(target.key)
                        if (route?.build != null) {
                            val row = signedIn.workspaces.builds.alertedBuild(route.id.removePrefix("workspace/"),
                                route.build, signedIn.session.account.id)
                            if (entries.pending !== target) return@LaunchedEffect
                            if (routes.find(target.key) != route) {
                                entries.clear()
                                return@LaunchedEffect
                            }
                            signedIn.workspaces.requestedLog = row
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
            if (id != null && id != selection.chatId) selection.chatId?.let { signedIn.conversation(it).endVisit() }
            entries.open(selection, id)
            return@LaunchedEffect
        }
        if (target is IncomingShare) {
            val files = target.images(context, form.state.draft.files)
            if (entries.pending !== target) return@LaunchedEffect
            if (files == null) {
                Toast.makeText(context, R.string.attach_failed_read, Toast.LENGTH_LONG).show()
                entries.clear()
                return@LaunchedEffect
            }
            form.share(target.text, files)
        }
        form.speak(target == Shortcut.Voice)
        entries.open(selection)
    }
}

private const val welcomeRoute = "welcome"
private const val deploymentRoute = "deployment"

@Composable
private fun Onboarding(model: SignInModel, onSwitch: (() -> Unit)?) {
    val nav = rememberNavController()
    val context = LocalContext.current
    val docs = "https://coder.com/docs"
    var showLink by remember { mutableStateOf(false) }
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
            if (entry.destination.route == welcomeRoute) model.resetSignInRecovery()
        }
    }
    NavHost(nav, startDestination = if (model.adding) deploymentRoute else welcomeRoute) {
        composable(welcomeRoute) {
            WelcomeScreen(
                onSwitch = onSwitch,
                onDemo = model::tryDemo,
                onConnect = { nav.navigate(deploymentRoute) { launchSingleTop = true } },
                onDocs = {
                    try {
                        CustomTabsIntent.Builder().build().launchUrl(context, docs.toUri())
                    } catch (_: ActivityNotFoundException) {
                        showLink = true
                    }
                },
            )
        }
        composable(deploymentRoute) {
            DeploymentScreen(
                onBack = { if (model.adding) model.addDeployment(false) else nav.popBackStack() }, check = model.discovery::check,
                onContinue = { model.begin(it.endpoints) }, busy = model.busy,
                initialAddress = model.reconnectHost.orEmpty(),
                signInError = model.signInError, onResetRecovery = model::resetSignInRecovery,
            )
            BackHandler(enabled = model.busy || model.adding) { model.addDeployment(false) }
        }
    }
    if (showLink) {
        AlertDialog(
            onDismissRequest = { showLink = false },
            text = { SelectionContainer { Text(docs, style = CoderTheme.type.body) } },
            confirmButton = {
                TextButton(onClick = { showLink = false }) { Text(stringResource(android.R.string.ok)) }
            },
        )
    }
}
