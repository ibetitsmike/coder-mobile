package com.coder.agents.conversation

import androidx.annotation.StringRes
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.R
import com.coder.agents.auth.Session
import com.coder.agents.auth.WatchStopped
import com.coder.agents.auth.coderHttp
import com.coder.agents.auth.watch
import okhttp3.WebSocket
import org.json.JSONException
import org.json.JSONObject

// WatchedPreviewFrame: the reload count and the state of one tab's switch.
// It belongs to the tab, not to a web view, so a reload keeps its revision.
internal class PreviewAutoRefresh {
    enum class Status { Watching, Reconnecting, Unavailable }

    var on by mutableStateOf(true)
    var changes by mutableIntStateOf(0)
        private set
    var status by mutableStateOf(Status.Watching)
        private set
    var partial by mutableStateOf(false)
        private set
    private var revision by mutableStateOf<String?>(null)

    val shouldWatch: Boolean get() = on && status != Status.Unavailable
    // The first revision is what tells the user that the server can watch.
    val offered: Boolean get() = revision != null || status == Status.Reconnecting

    @get:StringRes
    val label: Int
        get() = when {
            on && status == Status.Reconnecting -> R.string.preview_auto_refresh_reconnecting
            partial -> R.string.preview_auto_refresh_partial
            else -> R.string.preview_auto_refresh
        }

    @get:StringRes
    val help: Int?
        get() = when {
            on && status == Status.Reconnecting -> R.string.preview_auto_refresh_reconnecting_help
            partial -> R.string.preview_auto_refresh_partial_help
            else -> null
        }

    fun open() {
        if (status == Status.Reconnecting) status = Status.Watching
    }

    fun message(revision: String, partial: Boolean = false) {
        if (revision.isEmpty()) return
        // A reconnect starts at the current revision and can miss a change.
        if (this.revision != null && this.revision != revision) changes++
        this.revision = revision
        this.partial = partial
        status = Status.Watching
    }

    fun disconnect() {
        status = Status.Reconnecting
    }

    fun close(code: Int? = null, httpStatus: Int? = null) {
        if (code == unavailableCloseCode || httpStatus == 404) {
            status = Status.Unavailable
            revision = null
            partial = false
        } else disconnect()
    }

    // Reopening asks the server again after an unavailable watch.
    fun reopened() {
        if (status == Status.Unavailable) status = Status.Watching
    }

    companion object {
        const val unavailableCloseCode = 4004
    }
}

// watchAppPreview (site/src/api/api.ts). A 404 means an older deployment has
// no route; close 4004 means this preview cannot be watched. Both end this
// watch without changing Session.watch's retrying callers.
internal suspend fun Session.watchPreview(
    target: AppPreviewTarget,
    refresh: PreviewAutoRefresh,
    sockets: WebSocket.Factory = coderHttp,
) {
    val url = account.origin.newBuilder().encodedPath("/api/experimental/workspaces")
        .addPathSegment(target.workspaceId).addPathSegment("app-previews").addPathSegment("watch")
        .addQueryParameter("agent_name", target.agentName).addQueryParameter("preview_slug", target.slug).build()
    try {
        this.watch(requestUrl = { url }, sockets = sockets,
            onOpen = { refresh.open() }, onDisconnect = { refresh.disconnect() },
            onRejected = { error ->
                if (error.status == 404) {
                    refresh.close(httpStatus = error.status)
                    throw WatchStopped()
                } else false
            },
            onClose = { code ->
                if (code == PreviewAutoRefresh.unavailableCloseCode) {
                    refresh.close(code = code)
                    throw WatchStopped()
                }
            }) { frame ->
            try {
                val event = JSONObject(frame)
                refresh.message(event.optString("revision"), event.optBoolean("truncated"))
            } catch (_: JSONException) {
                // A malformed event is not a reason to drop the watch.
            }
        }
    } catch (_: WatchStopped) {
    }
}
