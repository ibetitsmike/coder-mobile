package com.coder.agents.ui

import android.hardware.biometrics.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import android.hardware.biometrics.BiometricPrompt
import android.os.CancellationSignal
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.collectAsState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.SignedIn
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun LockedCopies(account: SignedIn, modifier: Modifier = Modifier) {
    val locked by account.copiesLocked.collectAsState()
    if (!locked || !account.keepsChats) return
    val context = LocalContext.current
    val title = stringResource(R.string.app_name)
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var prompt by remember(account) { mutableStateOf<CancellationSignal?>(null) }
    DisposableEffect(account, lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) {
                prompt?.cancel()
                prompt = null
            }
        }
        lifecycle.addObserver(observer)
        onDispose {
            prompt?.cancel()
            prompt = null
            lifecycle.removeObserver(observer)
        }
    }
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.keep_chats_locked), Modifier.weight(1f),
            style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
        TextButton(onClick = {
            prompt?.cancel()
            val cancellation = CancellationSignal()
            prompt = cancellation
            BiometricPrompt.Builder(context)
                .setTitle(title)
                .setAllowedAuthenticators(DEVICE_CREDENTIAL)
                .build().authenticate(cancellation, context.mainExecutor,
                    object : BiometricPrompt.AuthenticationCallback() {
                        override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                            if (prompt === cancellation && !cancellation.isCanceled) {
                                prompt = null
                                account.retryCopies()
                            }
                        }

                        override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                            if (prompt === cancellation) prompt = null
                        }
                    })
        }) { Text(stringResource(R.string.unlock)) }
    }
}
