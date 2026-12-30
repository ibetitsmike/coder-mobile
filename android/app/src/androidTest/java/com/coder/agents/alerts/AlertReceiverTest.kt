package com.coder.agents.alerts

import android.app.Notification
import android.app.NotificationManager
import android.service.notification.StatusBarNotification
import androidx.core.content.edit
import androidx.test.platform.app.InstrumentationRegistry
import com.coder.agents.R
import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import com.coder.agents.auth.configuredKey
import com.coder.agents.auth.preferences
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.conversation.AnswerOption
import com.coder.agents.conversation.PendingQuestion
import com.coder.agents.conversation.ToolQuestion
import com.coder.agents.createChannels
import com.coder.agents.workspaces.WorkspaceBuilds
import com.coder.agents.workspaces.WorkspaceController
import com.coder.agents.workspaces.WorkspaceFeed
import com.coder.agents.workspaces.WorkspacePage
import java.time.Instant
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test

// Keep notification updates below Android's per-app enqueue rate.
internal suspend fun awaitNotificationQuota() = delay(1_500)

class AlertReceiverTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val origin = "https://${UUID.randomUUID()}.invalid/".toHttpUrl()
    private val account = Account(origin, "client", origin.resolve("token")!!, origin.resolve("revoke")!!,
        "user", "tester", Tokens("first", "refresh"))
    private val prefs = context.preferences(account)
    @Volatile private var status = "running"
    private val api = OAuth(OkHttpClient.Builder().addInterceptor { chain ->
        val request = chain.request()
        val path = request.url.encodedPath
        val (code, body) = when {
            request.method == "POST" && path == "/api/v2/chats/chat/messages" -> 500 to "{}"
            path == "/api/v2/chats/chat" -> 200 to chatJson()
            path == "/api/v2/chats/chat/messages" -> 200 to questionPage
            else -> 200 to "{}"
        }
        Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(code).message("")
            .body(body.toResponseBody()).build()
    }.build())
    private val session = Session(account, api, persist = {})
    private val scope = CoroutineScope(Dispatchers.Main + SupervisorJob())
    private val feed = WorkspaceFeed(fetch = { WorkspacePage(emptyList(), 0) })
    private var alerts: AgentAlerts? = null
    private var workspaces: WorkspaceController? = null

    private val questionPage = """{"messages":[
        {"id":2,"role":"tool","content":[{"type":"tool-result","tool_call_id":"q","result":{}}]},
        {"id":1,"role":"assistant","content":[{"type":"tool-call","tool_name":"ask_user_question","tool_call_id":"q",
        "args":{"questions":[{"question":"Proceed?","options":[{"label":"Yes"},{"label":"No"}]}]}}]}]}"""

    @Before fun setup() = runBlocking {
        createChannels(context)
        prefs.edit {
            clear()
            putBoolean(configuredKey, true)
            NotificationKind.entries.forEach { putBoolean(it.key, true) }
        }
        withContext(Dispatchers.Main) {
            val builds = WorkspaceBuilds(account.origin, send = session::request)
            workspaces = WorkspaceController(account.id, builds, scope, feedFor = { feed })
            alerts = AgentAlerts(context, session, prefs, scope, workspaces!!)
        }
    }

    @After fun cleanup() = runBlocking {
        withContext(Dispatchers.Main) {
            alerts?.close()
            workspaces?.cancel()
            alerts = null
            workspaces = null
            AlertReceiver.active = null
        }
        scope.cancel()
        session.deactivate()
        AlertNotifications(context, account.host).clear()
        prefs.edit { clear() }
    }

    private fun chatJson() = """{"id":"chat","title":"Example","status":"$status","owner_id":"user",
        "updated_at":"2026-01-02T03:04:05Z"}"""

    private fun chat(status: ChatStatus, updated: Long) = ChatSummary(
        id = "chat", title = "Example", status = status,
        updatedAt = Instant.ofEpochSecond(updated), ownerId = account.id,
    )

    private fun message(id: String, created: Instant = Instant.EPOCH) = InboxItem(
        id = id, content = "Body $id", created = created, unread = true, actions = emptyList(),
        title = "Title $id", template = agentMessageTemplate,
    )

    private fun questionAlert() = ChatAlert(
        Turn("chat", "Example", ChatStatus.RequiresAction, Instant.EPOCH, null, NotificationKind.NeedsYou),
        PendingQuestion("question", listOf(ToolQuestion("Header", "Pick",
            listOf(AnswerOption("One", ""), AnswerOption("Two", ""))))),
    )

    private suspend fun awaitAlert(
        id: Int,
        tag: String? = null,
        condition: (StatusBarNotification) -> Boolean = { true },
    ): StatusBarNotification = withTimeout(5_000) {
        while (true) {
            val current = manager.activeNotifications.firstOrNull {
                it.id == id && (tag == null || it.tag == tag) && condition(it)
            }
            if (current != null) return@withTimeout current
            delay(50)
        }
        error("unreachable")
    }

    private suspend fun awaitGone(id: Int, tag: String) = withTimeout(5_000) {
        while (manager.activeNotifications.any { it.id == id && it.tag == tag }) delay(50)
    }

    private suspend fun awaitOnlyAlert(id: Int, tag: String) = withTimeout(5_000) {
        while (manager.activeNotifications.filter { it.id == id }.let { it.size != 1 || it[0].tag != tag }) {
            delay(50)
        }
    }

    private fun text(notification: Notification): String? =
        notification.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()

    @Test fun dismissingMessageStaysDismissed() = runBlocking {
        if (!manager.areNotificationsEnabled()) return@runBlocking
        withContext(Dispatchers.Main) { alerts!!.messages(listOf(message("one")), live = true) }
        val first = awaitAlert(1) { it.notification.deleteIntent != null }
        val firstTag = requireNotNull(first.tag)
        requireNotNull(first.notification.deleteIntent).send()
        awaitNotificationQuota()
        manager.cancel(firstTag, first.id)
        InstrumentationRegistry.getInstrumentation().waitForIdleSync()
        awaitGone(1, firstTag)
        withContext(Dispatchers.Main) {
            alerts!!.messages(listOf(message("two", Instant.ofEpochSecond(1))), live = true)
        }
        val second = awaitAlert(1) { it.tag != firstTag && it.notification.deleteIntent != null }
        awaitOnlyAlert(1, requireNotNull(second.tag))
    }

    @Test fun runningQuestionFailureSurvivesMessageRedraw() = runBlocking {
        if (!manager.areNotificationsEnabled()) return@runBlocking
        status = "running"
        withContext(Dispatchers.Main) { alerts!!.observe(chat(ChatStatus.Running, 0), null) }
        awaitAlert(1) { it.tag == chatAlertKey("chat") }
        status = "waiting"
        withContext(Dispatchers.Main) { alerts!!.observe(chat(ChatStatus.Waiting, 1), "status_change") }
        val question = awaitAlert(1) { row ->
            row.notification.actions.orEmpty().any { it.title.toString() == "Yes" }
        }
        val tag = requireNotNull(question.tag)
        val answer = requireNotNull(question.notification.actions.orEmpty()
            .first { it.title.toString() == "Yes" }.actionIntent)
        awaitNotificationQuota()
        answer.send()
        val failed = context.getString(R.string.notify_answer_failed)
        awaitAlert(1, tag) { text(it.notification) == failed }
        awaitNotificationQuota()
        withContext(Dispatchers.Main) {
            alerts!!.messages(listOf(message("redraw", Instant.ofEpochSecond(2))), live = true)
        }
        awaitAlert(1) { it.tag != tag && it.notification.deleteIntent != null }
        val redrawn = awaitAlert(1, tag) { text(it.notification) == failed }
        assertEquals(failed, text(redrawn.notification))
    }

    @Test fun activeChatAlertFindsOnlyQuestionAlerts() = runBlocking {
        if (!manager.areNotificationsEnabled()) return@runBlocking
        val notifications = AlertNotifications(context, account.host, account)
        val appAlert = questionAlert()
        val checkAlert = appAlert.copy(key = UUID.randomUUID().toString())
        val finishedAlert = appAlert.copy(
            turn = appAlert.turn.copy(status = ChatStatus.Waiting, kind = NotificationKind.Finishes),
            question = null,
        )
        try {
            withContext(Dispatchers.Main) { notifications.postBackground(checkAlert, locked = false) }
            val check = awaitAlert(3, checkAlert.key)
            assertEquals(chatAlertKey(checkAlert.id), check.notification.extras.getString(alertChatKeyExtra))
            assertEquals(check.tag, notifications.activeChatAlert(appAlert.id)?.tag)
            manager.cancel(checkAlert.key, 3)
            awaitGone(3, checkAlert.key)
            awaitNotificationQuota()
            withContext(Dispatchers.Main) {
                notifications.update(listOf(appAlert), locked = false, changed = appAlert)
            }
            val app = awaitAlert(1, appAlert.tag)
            assertEquals(chatAlertKey(appAlert.id), app.notification.extras.getString(alertChatKeyExtra))
            assertEquals(app.tag, notifications.activeChatAlert(appAlert.id)?.tag)
            awaitNotificationQuota()
            withContext(Dispatchers.Main) {
                notifications.update(listOf(finishedAlert), locked = false, changed = finishedAlert)
            }
            awaitAlert(1, finishedAlert.tag)
            assertNull(notifications.activeChatAlert(appAlert.id))
        } finally {
            manager.cancel(appAlert.tag, 1)
            manager.cancel(checkAlert.key, 3)
            manager.cancel(2)
        }
    }

    @Test fun checkAlertUsesDetachedActionsWhileRunning() = runBlocking {
        if (!manager.areNotificationsEnabled()) return@runBlocking
        val notifications = AlertNotifications(context, account.host, account)
        val alert = questionAlert()
        try {
            withContext(Dispatchers.Main) { notifications.postBackground(alert, locked = false) }
            val posted = awaitAlert(3, alert.key)
            val answer = requireNotNull(posted.notification.actions.orEmpty()
                .first { it.title.toString() == "One" }.actionIntent)
            awaitNotificationQuota()
            answer.send()
            awaitGone(3, alert.key)
        } finally {
            manager.cancel(alert.key, 3)
        }
    }

    @Test fun secretQuestionUsesBodyNoteAndHasNoReplyActions() = runBlocking {
        if (!manager.areNotificationsEnabled()) return@runBlocking
        val notifications = AlertNotifications(context, account.host, account)
        val question = PendingQuestion("secret", listOf(
            ToolQuestion("Header", "Token", emptyList(), secret = true)))
        val alert = ChatAlert(
            Turn("chat", "Example", ChatStatus.RequiresAction, Instant.EPOCH, null, NotificationKind.NeedsYou),
            question)
        try {
            withContext(Dispatchers.Main) { notifications.postBackground(alert, locked = false) }
            val posted = awaitAlert(3, alert.key)
            assertEquals("Token\n${context.getString(R.string.question_secret)}", text(posted.notification))
            assertEquals(0, posted.notification.actions.orEmpty().size)
        } finally {
            manager.cancel(alert.key, 3)
        }
    }
}
