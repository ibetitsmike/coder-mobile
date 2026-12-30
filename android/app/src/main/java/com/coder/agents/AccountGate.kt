package com.coder.agents

import android.Manifest
import android.app.KeyguardManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.IntentFilter
import android.content.SharedPreferences
import android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG
import android.hardware.biometrics.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import android.hardware.biometrics.BiometricPrompt
import android.os.CancellationSignal
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.RequestPermission
import androidx.compose.foundation.layout.Spacer
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.core.content.edit
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.alerts.NotificationChoices
import com.coder.agents.alerts.NotificationKind
import com.coder.agents.alerts.backgroundMinutesKey
import com.coder.agents.alerts.defaultCheckMinutes
import com.coder.agents.auth.configuredKey
import com.coder.agents.ui.CoderButton
import com.coder.agents.ui.NotificationsScreen
import com.coder.agents.ui.OnboardingPage

private val choicesSaver = Saver<NotificationChoices, BooleanArray>(
    save = { booleanArrayOf(it.needsYou, it.failures, it.working, it.finishes, it.lock) },
    restore = { NotificationChoices(it[0], it[1], it[2], it[3], it[4]) },
)

internal fun createChannels(context: Context) {
    val manager = context.getSystemService(NotificationManager::class.java)
    manager.createNotificationChannels(NotificationKind.entries.map {
        NotificationChannel(
            it.key, context.getString(it.title),
            if (it == NotificationKind.NeedsYou) NotificationManager.IMPORTANCE_HIGH
            else NotificationManager.IMPORTANCE_DEFAULT,
        )
    })
}

internal fun SharedPreferences.completeSetup(choices: NotificationChoices) {
    val setDefaultInterval = !contains(backgroundMinutesKey)
    edit {
        NotificationKind.entries.forEach { putBoolean(it.key, it.enabled(choices)) }
        putBoolean(configuredKey, true)
        if (setDefaultInterval) putInt(backgroundMinutesKey, defaultCheckMinutes)
    }
}

@Composable
internal fun AccountGate(account: SignedIn, onBack: () -> Unit, content: @Composable () -> Unit) {
    val prefs = account.prefs
    val context = LocalContext.current
    var configured by remember(prefs) { mutableStateOf(prefs.getBoolean(configuredKey, false)) }
    // Only a window that just opened can go in with one that is unlocked. A rotation or a new window size keeps the lock as it is.
    var opened by rememberSaveable { mutableStateOf(false) }
    var locked by retain(prefs) { mutableStateOf(account.lockEnabled && (opened || account.unlockedWindows == 0)) }
    SideEffect { opened = true }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val activity = LocalActivity.current
    DisposableEffect(prefs, lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP && account.lockEnabled && activity?.isChangingConfigurations != true) locked = true
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }
    if (!locked) LifecycleStartEffect(account) {
        account.windowUnlocked()
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: android.content.Intent) {
                if (intent.action == android.content.Intent.ACTION_USER_PRESENT) account.retryCopies()
            }
        }
        context.registerReceiver(receiver, IntentFilter(android.content.Intent.ACTION_USER_PRESENT),
            Context.RECEIVER_NOT_EXPORTED)
        onStopOrDispose {
            context.unregisterReceiver(receiver)
            account.windowLeft()
        }
    }
    // The lock takes the content away while a picker or the camera is open. Their answer
    // finds its way back only under the saved keys of the launchers.
    val saved = rememberSaveableStateHolder()
    when {
        locked -> Unlock(onSuccess = { locked = false }, onSignOut = onBack)
        configured -> saved.SaveableStateProvider(account.session.account.windowKey) { content() }
        else -> {
            val secure = context.getSystemService(KeyguardManager::class.java).isDeviceSecure
            var choices by rememberSaveable(prefs, stateSaver = choicesSaver) {
                mutableStateOf(NotificationChoices(lock = secure))
            }
            fun complete() {
                createChannels(context)
                account.lock(choices.lock && secure)
                prefs.completeSetup(choices)
                configured = true
            }
            val permission = rememberLauncherForActivityResult(RequestPermission()) { complete() }
            BackHandler(onBack = onBack)
            NotificationsScreen(
                choices = choices, canLock = secure, onChange = { choices = it }, onBack = onBack,
                onAllow = { permission.launch(Manifest.permission.POST_NOTIFICATIONS) },
                onSkip = ::complete,
            )
        }
    }
}

@Composable
private fun Unlock(onSuccess: () -> Unit, onSignOut: () -> Unit) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var attempt by remember { mutableIntStateOf(0) }
    val title = stringResource(R.string.app_name)
    DisposableEffect(attempt, lifecycle, title) {
        var signal: CancellationSignal? = null
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME && signal == null) {
                val cancellation = CancellationSignal()
                signal = cancellation
                BiometricPrompt.Builder(context)
                    .setTitle(title)
                    .setAllowedAuthenticators(BIOMETRIC_STRONG or DEVICE_CREDENTIAL)
                    .build().authenticate(cancellation, context.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                        override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                            if (!cancellation.isCanceled) onSuccess()
                        }
                    })
            } else if (event == Lifecycle.Event.ON_STOP) {
                signal?.cancel()
                signal = null
            }
        }
        lifecycle.addObserver(observer)
        onDispose {
            signal?.cancel()
            lifecycle.removeObserver(observer)
        }
    }
    OnboardingPage {
        Spacer(Modifier.weight(1f))
        CoderButton(stringResource(R.string.unlock), { attempt++ })
        CoderButton(stringResource(R.string.sign_out), onSignOut, outlined = true)
    }
}
