package com.coder.agents

import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.coder.agents.news.WhatsNew
import com.coder.agents.ui.AgentsHome
import com.coder.agents.ui.AttachmentDownloads
import com.coder.agents.ui.ChatSelection
import com.coder.agents.ui.DeploymentPicker
import com.coder.agents.ui.HomeSection
import com.coder.agents.ui.LinkQuestions
import com.coder.agents.ui.WhatsNewSheet
import com.coder.agents.ui.compactWindow

/** An account's screens in one window. [entry] covers them while it opens what another app asked for. */
@Composable
internal fun AccountHome(model: SignInModel, signedIn: SignedIn, home: Home, selection: ChatSelection, onLeave: () -> Unit,
    entry: (@Composable () -> Unit)? = null, news: WhatsNew? = null,
    feedbackAddress: String = BuildConfig.FEEDBACK_ADDRESS) {
    val wide = !compactWindow()
    SideEffect { selection.wide = wide }
    val session = signedIn.session
    if (session.demo != null) return AttachmentDownloads(session) {
        LinkQuestions {
            AgentsHome(signedIn, home, 0, selection, onSwitch = { selection.section = HomeSection.Settings }, onSignOut = {
                model.exitDemo()
                onLeave()
            }, feedbackAddress = feedbackAddress)
        }
    }
    var switching by remember(signedIn) { mutableStateOf(false) }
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
            LinkQuestions {
                if (entry != null) entry()
                else AgentsHome(signedIn, home, model.choices.accounts.size, selection,
                    onSwitch = { switching = true }, onSignOut = ::signOut, feedbackAddress = feedbackAddress)
                if (switching) DeploymentSwitcher(model, onLeave, { switching = false })
                news?.takeIf { entry == null && !switching && it.unseen.isNotEmpty() }?.let {
                    WhatsNewSheet(it, feedbackAddress, onFeedback = {
                        selection.feedback = true
                        selection.section = HomeSection.Settings
                    })
                }
            }
        }
    }
}

@Composable
internal fun DeploymentSwitcher(model: SignInModel, onLeave: () -> Unit, dismiss: () -> Unit) =
    DeploymentPicker(model.choices, select = {
        dismiss()
        model.select(it)
        onLeave()
    }, add = {
        dismiss()
        model.addDeployment(true, it?.host)
        onLeave()
    }, remove = model::remove, dismiss = dismiss)
