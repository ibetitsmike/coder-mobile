package com.coder.agents

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.retain.RetainedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import com.coder.agents.auth.Account
import com.coder.agents.ui.ChatSelection
import com.coder.agents.ui.CoderSpinner
import com.coder.agents.ui.HomeSection
import com.coder.agents.ui.LocalKnownDeploymentHosts
import com.coder.agents.wire.validResourceId
import okio.ByteString.Companion.encodeUtf8

/** What a second window opens with, and the account it belongs to (iOS WindowTarget). */
internal data class WindowTarget(val account: String, val section: HomeSection, val id: String) {
    val segments get() = listOf(account, section.name, id)

    fun selection() = ChatSelection().also {
        it.section = section
        if (section == HomeSection.Workspaces) it.workspaceId = id else it.chatId = id
    }

    companion object {
        fun of(account: Account, section: HomeSection, id: String) = WindowTarget(account.windowKey, section, id)

        fun from(segments: List<String>): WindowTarget? {
            val (account, name, id) = segments.takeIf { it.size == 3 } ?: return null
            val section = listOf(HomeSection.Agents, HomeSection.Workspaces).firstOrNull { it.name == name } ?: return null
            return WindowTarget(account, section, id).takeIf { validResourceId(id) }
        }
    }
}

internal val Account.windowKey get() = preferenceKey.encodeUtf8().sha256().hex()

// Android compares the data: a target that has a window already goes back to it.
internal fun Context.openWindow(target: WindowTarget) {
    val data = Uri.Builder().scheme("coder-window").apply { target.segments.forEach(::appendPath) }.build()
    startActivity(Intent(this, WindowActivity::class.java).setData(data)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_DOCUMENT or Intent.FLAG_ACTIVITY_LAUNCH_ADJACENT))
}

/** Another window on the account that is open. It closes when that account does. */
class WindowActivity : AppWindow() {
    private var target: WindowTarget? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        target = intent.data?.pathSegments?.let(WindowTarget::from)
        super.onCreate(savedInstanceState)
    }

    private fun showMain() = startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))

    @Composable
    override fun Content() {
        val deployments = model.deployments
        val known = remember(deployments) {
            deployments.accounts.mapTo(mutableSetOf()) { it.origin.host }
        }
        CompositionLocalProvider(LocalKnownDeploymentHosts provides known) { WindowContent() }
    }

    @Composable
    private fun WindowContent() {
        if (model.loading) return Box(contentAlignment = Alignment.Center) { CoderSpinner() }
        val target = target
        val signedIn = (model.demo ?: model.signedIn)?.takeIf { it.session.account.windowKey == target?.account }
        if (target == null || signedIn == null) {
            LaunchedEffect(Unit) { finishAndRemoveTask() }
            return
        }
        key(target.account) {
            val home = retain(signedIn) { signedIn.openHome() }
            RetainedEffect(home) { onRetire { signedIn.closeHome(home) } }
            val selection = rememberSaveable(signedIn.session, saver = ChatSelection.saver) { target.selection() }
            AccountHome(model, signedIn, home, selection, onLeave = ::showMain)
        }
    }
}
