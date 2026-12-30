package com.coder.agents.alerts

import android.app.Notification
import android.app.NotificationManager
import androidx.core.content.edit
import androidx.test.platform.app.InstrumentationRegistry
import androidx.work.NetworkType
import androidx.work.WorkManager
import com.coder.agents.R
import com.coder.agents.auth.Account
import com.coder.agents.auth.Deployments
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.SavedSessions
import com.coder.agents.auth.Tokens
import com.coder.agents.auth.configuredKey
import com.coder.agents.auth.preferences
import com.coder.agents.chats.ChatStatus
import com.coder.agents.conversation.AnswerOption
import com.coder.agents.conversation.PendingQuestion
import com.coder.agents.conversation.ToolQuestion
import com.coder.agents.createChannels
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceBuild
import java.time.Instant
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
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
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

class BackgroundChecksTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val work = WorkManager.getInstance(context)
    private val origin = "https://${UUID.randomUUID()}.invalid/".toHttpUrl()
    private val account = Account(origin, "client", origin.resolve("token")!!, origin.resolve("revoke")!!,
        "user", "tester", Tokens("first", "refresh"))
    private val prefs = context.preferences(account)
    private val checks = BackgroundChecks(context, account)
    private val started = CompletableDeferred<Unit>()
    private val resume = CompletableDeferred<Unit>()
    @Volatile private var pause = false
    @Volatile private var status = "running"
    @Volatile private var questionPage: String? = null
    private val requests = mutableListOf<String>()
    private val api = OAuth(OkHttpClient.Builder().addInterceptor { chain ->
        val request = chain.request()
        requests.add(request.url.encodedPath)
        if (pause && request.method == "GET") {
            started.complete(Unit)
            runBlocking { withTimeout(5_000) { resume.await() } }
        }
        val body = when (request.url.encodedPath) {
            "/api/v2/chats" -> """[{"id":"chat","title":"Example","status":"$status","owner_id":"user",
                "updated_at":"2026-12-10T12:00:0${requests.size}Z"}]"""
            "/api/v2/workspaces" -> """{"workspaces":[],"count":0}"""
            "/api/v2/chats/chat/messages" -> questionPage ?: "{}"
            else -> "{}"
        }
        Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(200).message("")
            .body(body.toResponseBody()).build()
    }.build())
    private val saved = SavedSessions(api, { null }, {}, { checks.disable() })

    @Before fun setup() {
        createChannels(context)
        prefs.edit { putBoolean(configuredKey, true); putInt(backgroundMinutesKey, 15) }
        runBlocking { saved.load(); saved.select(account, existing = false) }
        checks.schedule()
    }

    @After fun cleanup() {
        resume.complete(Unit)
        checks.disable()
        AlertNotifications(context, account.host).clear()
        prefs.edit { clear() }
    }

    private suspend fun awaitWorkingAlert(present: Boolean) = withTimeout(5_000) {
        while (manager.activeNotifications.any { it.id == 1 && it.tag == chatAlertKey("chat") } != present) {
            delay(50)
        }
    }

    private fun questionAlert() = ChatAlert(
        Turn("chat", "Example", ChatStatus.RequiresAction, Instant.EPOCH, null, NotificationKind.NeedsYou),
        PendingQuestion("question", listOf(ToolQuestion("Header", "Pick",
            listOf(AnswerOption("One", ""), AnswerOption("Two", ""))))),
    )

    private fun automaticQuestionPage() = """{"messages":[
        {"id":2,"role":"tool","content":[{"type":"tool-result","tool_call_id":"q","result":{
            "questions":[{"question":"Proceed?","options":[{"label":"Yes"}]}],"async":true}}]},
        {"id":1,"role":"assistant","content":[{"type":"tool-call","tool_name":"ask_user_question","tool_call_id":"q",
            "args":{"questions":[{"question":"Proceed?","options":[{"label":"Yes"}]}]}}]},
        {"id":3,"role":"user","content":[{"type":"text","text":"Automatic"}]},
        {"id":4,"role":"assistant","content":[{"type":"text","text":"Working"}]}]}"""

    private fun failedBuildAlert() = BuildAlert(Workspace("workspace", "dev", account.id, "tester",
        "template", "Linux", WorkspaceBuild("build", BuildStatus.Failed, "start", "version",
            BuildStatus.Failed, error = "failed")), retry = true)

    private suspend fun awaitCheckAlert(
        tag: String,
        condition: (Notification?) -> Boolean = { it != null },
    ): Notification? = withTimeout(5_000) {
        while (true) {
            val notification = manager.activeNotifications.firstOrNull {
                it.id == 3 && it.tag == tag
            }?.notification
            if (condition(notification)) return@withTimeout notification
            delay(50)
        }
        error("unreachable")
    }

    @Test fun updatesOneConnectedPeriodicJobAndCancelsOnSignOut() {
        val id = checks.generation!!
        fun jobs() = work.getWorkInfosForUniqueWork("alerts:$id").get(10, TimeUnit.SECONDS).filterNot { it.state.isFinished }
        val first = jobs().single()
        assertEquals(NetworkType.CONNECTED, first.constraints.requiredNetworkType)
        for (minutes in listOf(30, 60, 120, 15)) {
            prefs.edit { putInt(backgroundMinutesKey, minutes) }
            checks.schedule()
            val updated = jobs().single()
            assertEquals(first.id, updated.id)
            assertEquals(TimeUnit.MINUTES.toMillis(minutes.toLong()), updated.periodicityInfo!!.repeatIntervalMillis)
        }
        runBlocking { saved.session(account).signOut() }
        assertTrue(jobs().isEmpty())
        assertNull(checks.generation)
        assertEquals(15, prefs.getInt(backgroundMinutesKey, 0))
    }

    @Test fun offAndMissingIntervalsDoNotScheduleWork() {
        val id = checks.generation!!
        fun jobs() = work.getWorkInfosForUniqueWork("alerts:$id").get(10, TimeUnit.SECONDS).filterNot { it.state.isFinished }
        prefs.edit { putInt(backgroundMinutesKey, 0) }
        checks.schedule()
        assertTrue(jobs().isEmpty())
        assertNull(checks.generation)
        assertEquals(0, prefs.getInt(backgroundMinutesKey, -1))

        val restarted = BackgroundChecks(context, account)
        restarted.schedule()
        assertTrue(jobs().isEmpty())
        assertNull(restarted.generation)
        assertEquals(0, prefs.getInt(backgroundMinutesKey, -1))

        prefs.edit { remove(backgroundMinutesKey) }
        val existing = BackgroundChecks(context, account)
        existing.schedule()
        assertTrue(jobs().isEmpty())
        assertNull(existing.generation)
        assertFalse(prefs.contains(backgroundMinutesKey))
    }

    @Test fun alertLookupNeverFallsBackToAnotherAccountWithTheSameUserAndChat() {
        val second = "https://${UUID.randomUUID()}.invalid/".toHttpUrl()
        val active = Account(second, "client", second.resolve("token")!!, second.resolve("revoke")!!,
            account.id, "tester", Tokens("other", "another"))
        val deployments = Deployments(active, listOf(account))
        val routes = AlertDestinations(prefs)
        val alert = ChatAlert(Turn("chat", "Example", ChatStatus.RequiresAction, Instant.EPOCH, null, NotificationKind.NeedsYou))
        routes.remember(alert) {}
        assertSame(account, deployments.alertOwner(context, alert.key))
        assertSame(account, deployments.select(account).alertOwner(context, alert.key))
        assertNull(Deployments(active).alertOwner(context, alert.key))
        assertNull(AlertDestinations(context.preferences(active)).find(alert.key))
        routes.consume(alert.key)
        assertNull(deployments.alertOwner(context, alert.key))
    }

    @Test fun systemPermissionGatesReadsAndRestartDoesNotRepeatAlerts() = runBlocking {
        val id = checks.generation!!
        val initial = manager.activeNotifications.map { it.tag }.toSet()
        fun alerts() = manager.activeNotifications.filter { it.id == 3 && it.tag !in initial }
        suspend fun run() = withContext(Dispatchers.Main) { BackgroundChecks(context, account).run(id, saved) }
        run()
        assertTrue(alerts().isEmpty())
        if (!manager.areNotificationsEnabled()) {
            assertTrue(requests.isEmpty())
            return@runBlocking
        }
        assertTrue("/api/v2/chats" in requests)
        status = "requires_action"
        run()
        val first = withTimeout(5_000) {
            while (alerts().isEmpty()) delay(50)
            alerts().single()
        }
        assertEquals(NotificationKind.NeedsYou.key, first.notification.channelId)
        val routes = AlertDestinations(prefs)
        assertEquals("chat", routes.find(first.tag)?.id)
        run()
        assertEquals(first.tag, alerts().single().tag)
        checks.disable()
        assertNull(routes.find(first.tag))
        withTimeout(5_000) { while (alerts().isNotEmpty()) delay(50) }
    }

    @Test fun disablingDuringReadDropsTheLateResponse() = runBlocking {
        if (!manager.areNotificationsEnabled()) return@runBlocking
        val id = checks.generation!!
        withContext(Dispatchers.Main) { checks.run(id, saved) }
        status = "requires_action"
        pause = true
        val pending = async(Dispatchers.Main) { checks.run(id, saved) }
        withTimeout(5_000) { started.await() }
        saved.remove(account)
        resume.complete(Unit)
        pending.await()
        assertNull(checks.generation)
        assertTrue(manager.activeNotifications.none { AlertDestinations(prefs).find(it.tag.orEmpty()) != null })
    }

    @Test fun backgroundQuestionHasAnswersAndReplyUnlessLocked() = runBlocking {
        if (!manager.areNotificationsEnabled()) return@runBlocking
        val notifications = AlertNotifications(context, account.host, account)
        val alert = questionAlert()
        val locked = alert.copy(key = UUID.randomUUID().toString())
        try {
            notifications.postBackground(alert, locked = false)
            val posted = awaitCheckAlert(alert.key)!!
            val actions = posted.actions.orEmpty().map { it.title.toString() }
            assertEquals(listOf("One", "Two", context.getString(R.string.notify_reply)), actions)
            notifications.postBackground(locked, locked = true)
            assertTrue(awaitCheckAlert(locked.key)!!.actions.orEmpty().isEmpty())
        } finally {
            manager.cancel(alert.key, 3)
            manager.cancel(locked.key, 3)
        }
    }

    @Test fun backgroundSecretQuestionHasNoteAndNoActions() = runBlocking {
        if (!manager.areNotificationsEnabled()) return@runBlocking
        val notifications = AlertNotifications(context, account.host, account)
        val original = questionAlert()
        val alert = original.copy(question = original.question!!.copy(
            questions = listOf(ToolQuestion("Header", "Pick", listOf(AnswerOption("One", "")), secret = true))))
        try {
            notifications.postBackground(alert, locked = false)
            val posted = awaitCheckAlert(alert.key)!!
            assertTrue(posted.actions.orEmpty().isEmpty())
            assertEquals("Pick\n${context.getString(R.string.question_secret)}",
                posted.extras.getString(Notification.EXTRA_TEXT))
        } finally {
            manager.cancel(alert.key, 3)
        }
    }

    @Test fun backgroundFailedBuildHasOnlyRetry() = runBlocking {
        if (!manager.areNotificationsEnabled()) return@runBlocking
        val notifications = AlertNotifications(context, account.host, account)
        val alert = failedBuildAlert()
        try {
            notifications.postBackground(alert, locked = false)
            val posted = awaitCheckAlert(alert.key)!!
            val actions = posted.actions.orEmpty().map { it.title.toString() }
            assertEquals(listOf(context.getString(R.string.chat_retry)), actions)
        } finally {
            manager.cancel(alert.key, 3)
        }
    }

    @Test fun backgroundAlertCanBeUpdatedAndCancelledByKey() = runBlocking {
        if (!manager.areNotificationsEnabled()) return@runBlocking
        val notifications = AlertNotifications(context, account.host, account)
        val alert = failedBuildAlert()
        try {
            notifications.postBackground(alert, locked = false)
            awaitCheckAlert(alert.key)
            assertNotNull(notifications.active(alert.key))
            awaitNotificationQuota()
            notifications.updateActive(alert.key, R.string.notify_retry_failed, closed = true)
            val updated = awaitCheckAlert(alert.key) {
                it != null && it.actions.orEmpty().isEmpty()
            }!!
            assertTrue(updated.actions.orEmpty().isEmpty())
            notifications.cancelActive(alert.key)
            awaitCheckAlert(alert.key) { it == null }
            assertNull(notifications.active(alert.key))
            assertTrue(manager.activeNotifications.none { it.id == 3 && it.tag == alert.key })
        } finally {
            manager.cancel(alert.key, 3)
        }
    }

    @Test fun onlyWorkingKindClearsFinishedAlertsWithoutReadingWhenNothingIsShown() = runBlocking {
        if (!manager.areNotificationsEnabled()) return@runBlocking
        AlertReceiver.active = null
        NotificationKind.entries.forEach { kind ->
            prefs.edit { putBoolean(kind.key, kind == NotificationKind.Working) }
        }
        val id = checks.generation!!
        suspend fun run() = withContext(Dispatchers.Main) { BackgroundChecks(context, account).run(id, saved) }
        run()
        assertTrue(requests.isEmpty())
        val notifications = AlertNotifications(context, account.host)
        val working = ChatAlert(Turn("chat", "Example", ChatStatus.Running, Instant.EPOCH, null,
            NotificationKind.Working))
        notifications.update(listOf(working), locked = false, changed = working)
        awaitWorkingAlert(present = true)
        status = "waiting"
        run()
        awaitWorkingAlert(present = false)
        assertEquals(listOf("/api/v2/chats"), requests)
        assertTrue(manager.activeNotifications.none { it.id == 1 && it.tag == chatAlertKey("chat") })
    }

    @Test fun asyncQuestionAfterAutomaticMessageAlertsOnce() = runBlocking {
        if (!manager.areNotificationsEnabled()) return@runBlocking
        AlertReceiver.active = null
        prefs.edit { putBoolean(NotificationKind.Finishes.key, true) }
        val initial = manager.activeNotifications.map { it.tag }.toSet()
        fun alerts() = manager.activeNotifications.filter { it.id == 3 && it.tag !in initial }
        val id = checks.generation!!
        suspend fun run() = withContext(Dispatchers.Main) { BackgroundChecks(context, account).run(id, saved) }

        run()
        questionPage = automaticQuestionPage()
        status = "waiting"
        run()
        val first = withTimeout(5_000) {
            while (alerts().size != 1) delay(50)
            alerts().single()
        }
        assertTrue(BackgroundChecks(context, account).ledger!!.announced("chat", "q"))
        val firstText = first.notification.extras.getString(Notification.EXTRA_TEXT)

        status = "running"
        run()
        status = "waiting"
        run()
        val last = withTimeout(5_000) {
            while (alerts().size != 1) delay(50)
            alerts().single()
        }
        assertNotEquals(firstText, last.notification.extras.getString(Notification.EXTRA_TEXT))
    }
}
