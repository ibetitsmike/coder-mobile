package com.coder.agents.alerts

import android.content.Context
import com.coder.agents.R
import com.coder.agents.auth.Account
import com.coder.agents.auth.SavedSessions
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.auth.appLockKey
import com.coder.agents.auth.preferences
import com.coder.agents.windowKey
import okhttp3.HttpUrl
import okhttp3.Request

internal sealed interface DetachedSession {
    data class Ready(val account: Account, private val sessions: SavedSessions) : DetachedSession {
        suspend fun request(request: Request): String = withSession { it.request(request) }
        suspend fun get(url: HttpUrl): String = withSession { it.get(url) }

        private suspend fun <T> withSession(block: suspend (Session) -> T): T {
            val session = sessions.session(account)
            // A retired session fails before sending, so the current session can be retried safely.
            return try {
                block(session)
            } catch (_: SessionExpired) {
                block(sessions.session(account))
            }
        }
    }
    data object Missing : DetachedSession
    data object Locked : DetachedSession
}

internal suspend fun detachedSession(context: Context, windowKey: String): DetachedSession {
    val sessions = SavedSessions.get(context)
    val saved = sessions.load()
    val account = saved.accounts.singleOrNull { it.windowKey == windowKey } ?: return DetachedSession.Missing
    if (context.preferences(account).getBoolean(appLockKey, false)) return DetachedSession.Locked
    return DetachedSession.Ready(account, sessions)
}

internal fun showDetachedResult(context: Context, tag: String?, name: String, result: ActionResult?) {
    if (tag == null) return
    val notifications = AlertNotifications(context, "")
    when {
        result == null -> notifications.cancelActive(tag)
        result == ActionResult.Sent || result == ActionResult.Outdated && name == "stop" ->
            notifications.cancelActive(tag, replying = name == "reply")
        result == ActionResult.Outdated -> when (name) {
            "retry" -> notifications.updateActive(tag, R.string.notify_retry_closed, closed = true)
            else -> notifications.updateActive(tag, R.string.notify_question_closed, closed = true)
        }
        name == "retry" -> notifications.updateActive(tag, R.string.notify_retry_failed)
        name == "stop" -> notifications.updateActive(tag, R.string.notify_stop_failed)
        else -> notifications.updateActive(tag, R.string.notify_answer_failed)
    }
}
