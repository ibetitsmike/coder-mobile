package com.coder.agents

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.coder.agents.ui.AgentsHome
import com.coder.agents.ui.AttachmentDownloads
import com.coder.agents.ui.ChatSelection
import com.coder.agents.ui.DeploymentPicker
import com.coder.agents.ui.HomeSection

/** An account's screens in one window. [entry] covers them while it opens what another app asked for. */
@Composable
internal fun AccountHome(model: SignInModel, signedIn: SignedIn, home: Home, selection: ChatSelection, onLeave: () -> Unit,
    entry: (@Composable () -> Unit)? = null) {
    val session = signedIn.session
    if (session.demo != null) return AttachmentDownloads(session) {
        AgentsHome(signedIn, home, 0, selection, false, onSwitch = { selection.section = HomeSection.Settings }, onSignOut = {
            model.exitDemo()
            onLeave()
        })
    }
    var switching by remember(signedIn) { mutableStateOf(false) }
    var avatarApproved by remember(signedIn) { mutableStateOf(false) }
    fun signOut() {
        model.signOut()
        onLeave()
    }
    LifecycleResumeEffect(signedIn) {
        signedIn.alerts?.reconcile()
        onPauseOrDispose { }
    }
    AttachmentDownloads(session) {
        AccountGate(signedIn, onBack = ::signOut) {
            if (entry != null) entry()
            else AgentsHome(signedIn, home, model.deployments.accounts.size, selection, avatarApproved,
                onSwitch = { switching = true }, onSignOut = ::signOut)
            if (switching) DeploymentSwitcher(model, onLeave, { switching = false },
                approveAvatar = if (avatarApproved) null else ({ avatarApproved = true; switching = false }))
        }
    }
}

@Composable
internal fun DeploymentSwitcher(model: SignInModel, onLeave: () -> Unit, dismiss: () -> Unit, approveAvatar: (() -> Unit)? = null) =
    DeploymentPicker(model.deployments, select = {
        dismiss()
        model.select(it)
        onLeave()
    }, add = {
        dismiss()
        model.addDeployment(true, it?.host)
        onLeave()
    }, dismiss = dismiss, approveAvatar = approveAvatar)
