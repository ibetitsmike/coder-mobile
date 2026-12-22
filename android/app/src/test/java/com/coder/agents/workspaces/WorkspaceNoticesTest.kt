package com.coder.agents.workspaces

import com.coder.agents.R
import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import java.time.Instant
import java.time.ZoneId
import java.util.Locale
import java.util.concurrent.CompletableFuture
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WorkspaceNoticesTest {
    private val now = Instant.parse("2026-06-01T12:00:00Z")

    // The strings the notices resolve, as the English resources read them.
    private val patterns = mapOf(
        R.string.notice_update_title to "An update is available for your workspace",
        R.string.notice_autostart_title to "Autostart has been disabled for your workspace.",
        R.string.notice_autostart_detail to
            "Autostart is unable to automatically update your workspace. Manually update your workspace to reenable autostart.",
        R.string.notice_startup_title to "A startup script has failed",
        R.string.notice_startup_detail to
            "The workspace agent is running but a startup script exited with an error.",
        R.string.notice_agents_title to "One or more workspace agents need attention",
        R.string.notice_agents_detail to "Open an agent\u2019s startup logs to view its health details.",
        R.string.notice_dormant_title to "Workspace is dormant",
        R.string.notice_dormant_detail to
            "This workspace has not been used for %1\$s and was marked dormant on %2\$s. It is not scheduled for " +
            "auto-deletion but will become a candidate if auto-deletion is enabled on this template. " +
            "To keep it you must activate the workspace.",
        R.string.notice_dormant_deleting to
            "This workspace has not been used for %1\$s and was marked dormant on %2\$s. " +
            "It is scheduled to be deleted on %3\$s. To keep it you must activate the workspace.",
        R.string.notice_pending_title to "Workspace build is pending",
        R.string.notice_pending_detail to
            "This workspace build job is waiting for a provisioner to become available. If you have been waiting " +
            "for an extended period of time, please contact your administrator for assistance.",
        R.string.notice_pending_position to "Position in queue: %1\$d",
        R.string.notice_deprecated_title to "This workspace uses a deprecated template",
        R.string.notice_since_seconds to "a few seconds",
        R.string.notice_since_minute to "a minute",
        R.string.notice_since_minutes to "%1\$d minutes",
        R.string.notice_since_hour to "an hour",
        R.string.notice_since_hours to "%1\$d hours",
        R.string.notice_since_day to "a day",
        R.string.notice_since_days to "%1\$d days",
        R.string.notice_since_month to "a month",
        R.string.notice_since_months to "%1\$d months",
        R.string.notice_since_year to "a year",
        R.string.notice_since_years to "%1\$d years",
    )

    private fun format(locale: Locale = Locale.US) = NoticeFormat { id, args ->
        val pattern = patterns.getValue(id)
        if (args.isEmpty()) pattern else String.format(locale, pattern, *args.toTypedArray())
    }

    private fun workspace(
        status: String = "running",
        outdated: Boolean = false,
        requireActiveVersion: Boolean = false,
        automaticUpdates: String? = null,
        autostart: String? = null,
        dormantAt: String? = null,
        deletingAt: String? = null,
        lastUsed: String? = null,
        activeVersion: String? = null,
        created: String? = null,
        queuePosition: Int = 0,
        queueSize: Int = 0,
        healthy: Boolean = true,
        failingAgents: JSONArray? = null,
        agents: JSONArray? = null,
    ): Workspace {
        val job = JSONObject().put("status", "succeeded")
        if (queueSize > 0) job.put("queue_position", queuePosition).put("queue_size", queueSize)
        val row = JSONObject()
            .put("id", "w").put("owner_id", "me").put("owner_name", "demo").put("name", "dev")
            .put("template_id", "t").put("template_name", "linux").put("outdated", outdated)
            .put("automatic_updates", automaticUpdates ?: JSONObject.NULL)
            .put("template_require_active_version", requireActiveVersion)
            .put("autostart_schedule", autostart ?: JSONObject.NULL)
            .put("dormant_at", dormantAt ?: JSONObject.NULL)
            .put("deleting_at", deletingAt ?: JSONObject.NULL)
            .put("last_used_at", lastUsed ?: JSONObject.NULL)
            .put("template_active_version_id", activeVersion ?: JSONObject.NULL)
            .put("health", JSONObject().put("healthy", healthy)
                .put("failing_agents", failingAgents ?: JSONArray()))
            .put("latest_build", JSONObject()
                .put("workspace_id", "w").put("id", "b").put("status", status).put("transition", "start")
                .put("created_at", created ?: JSONObject.NULL)
                .put("job", job))
        if (agents != null) {
            row.getJSONObject("latest_build").put("resources", JSONArray().put(JSONObject().put("agents", agents)))
        }
        return decodeWorkspace(row)
    }

    private fun agents(lifecycle: String, troubleshooting: String? = null, ids: List<String> = listOf("a1")) =
        JSONArray(ids.map { id ->
            val row = JSONObject().put("id", id).put("name", "main").put("status", "connected")
                .put("lifecycle_state", lifecycle)
            if (troubleshooting != null) row.put("troubleshooting_url", troubleshooting)
            row
        })

    private fun notices(
        workspace: Workspace,
        template: JSONObject? = null,
        versionMessage: String? = null,
        autostartMismatch: Boolean? = null,
        advanced: Boolean = false,
        showsPending: Boolean = false,
        canUpdate: Boolean = true,
    ) = WorkspaceNotices.notices(
        workspace,
        WorkspaceNoticeData(
            template = template?.let { decodeWorkspaceTemplate(it) },
            versionMessage = versionMessage,
            autostartMismatch = autostartMismatch,
            advancedScheduling = advanced,
        ),
        showsPending = showsPending,
        canUpdateWorkspace = canUpdate,
        now = now,
        locale = Locale.US,
        zone = ZoneId.of("UTC"),
        format = format(),
    )

    @Test fun `an outdated workspace shows the update as info with the version message`() {
        val notice = notices(workspace(outdated = true), versionMessage = "Adds **Node 22**.").single()
        assertEquals(NoticeKind.Update, notice.kind)
        assertEquals(NoticeSeverity.Info, notice.severity)
        assertEquals("An update is available for your workspace", notice.title)
        assertEquals(NoticeBody.Markdown("Adds **Node 22**."), notice.body)
        assertEquals(listOf(NoticeAction.Command(WorkspaceAction.Update)), notice.actions)
    }

    @Test fun `autostart is disabled only when required scheduled and mismatched`() {
        val required = workspace(outdated = true, requireActiveVersion = true, autostart = "CRON_TZ=UTC 30 9 * * 1-5")
        assertTrue(WorkspaceNotices.needsResolveAutostart(required))
        val disabled = notices(required, versionMessage = "v2", autostartMismatch = true).single()
        assertEquals(NoticeKind.AutostartDisabled, disabled.kind)
        assertEquals(NoticeSeverity.Warning, disabled.severity)
        assertEquals("Autostart has been disabled for your workspace.", disabled.title)
        assertEquals(
            NoticeBody.Text("Autostart is unable to automatically update your workspace. " +
                "Manually update your workspace to reenable autostart."),
            disabled.body)
        assertEquals(listOf(NoticeAction.Command(WorkspaceAction.Update)), disabled.actions)
        // Without a mismatch, or without the schedule, the plain update shows.
        assertEquals(NoticeKind.Update,
            notices(required, versionMessage = "v2", autostartMismatch = false).single().kind)
        val unscheduled = workspace(outdated = true, requireActiveVersion = true)
        assertFalse(WorkspaceNotices.needsResolveAutostart(unscheduled))
        assertEquals(NoticeKind.Update, notices(unscheduled, versionMessage = "v2", autostartMismatch = true).single().kind)
        // Automatic updates always also require an update, so resolve-autostart is read.
        val always = workspace(outdated = true, automaticUpdates = "always", autostart = "0 9 * * *")
        assertTrue(WorkspaceNotices.needsResolveAutostart(always))
    }

    @Test fun `without the active version message there is no update notice`() {
        assertTrue(notices(workspace(outdated = true)).isEmpty())
        assertTrue(notices(workspace(), versionMessage = "v2").isEmpty())
    }

    @Test fun `unhealthy agents show only while the workspace runs`() {
        val sick = workspace(healthy = false, failingAgents = JSONArray().put("a1"), agents = agents("ready"))
        assertEquals(listOf(NoticeKind.Agents), notices(sick).map { it.kind })
        assertEquals(emptyList<NoticeKind>(),
            notices(workspace(status = "stopped", healthy = false, failingAgents = JSONArray().put("a1"),
                agents = agents("ready"))).map { it.kind })
    }

    @Test fun `a failed startup script offers no restart`() {
        val notice = notices(workspace(healthy = false, failingAgents = JSONArray().put("a1"),
            agents = agents("start_error"))).single()
        assertEquals(NoticeKind.StartupScript, notice.kind)
        assertEquals("A startup script has failed", notice.title)
        assertEquals(
            "The workspace agent is running but a startup script exited with an error.",
            (notice.body as NoticeBody.Text).text)
        assertTrue(notice.actions.isEmpty())
    }

    @Test fun `agents that need attention restart only with update permission`() {
        val sick = workspace(healthy = false, failingAgents = JSONArray().put("a1"), agents = agents("ready"))
        val notice = notices(sick).single()
        assertEquals(NoticeKind.Agents, notice.kind)
        assertEquals("Open an agent\u2019s startup logs to view its health details.",
            (notice.body as NoticeBody.Text).text)
        assertEquals(listOf(NoticeAction.Command(WorkspaceAction.Restart)), notice.actions)
        assertTrue(notices(sick, canUpdate = false).single().actions.isEmpty())
    }

    @Test fun `troubleshooting opens the first agent with a http url`() {
        val failing = JSONArray().put("a1")
        val startError = workspace(healthy = false, failingAgents = failing,
            agents = agents("start_error", troubleshooting = "https://coder.example.com/docs/troubleshooting"))
        assertEquals(NoticeAction.Troubleshooting("https://coder.example.com/docs/troubleshooting".toHttpUrl()),
            notices(startError).single().actions.single())
        val ready = workspace(healthy = false, failingAgents = failing,
            agents = agents("ready", troubleshooting = "https://example.com/help"))
        assertEquals(
            listOf(NoticeAction.Command(WorkspaceAction.Restart),
                NoticeAction.Troubleshooting("https://example.com/help".toHttpUrl())),
            notices(ready).single().actions)
        // Not an http url, no button.
        val broken = workspace(healthy = false, failingAgents = failing,
            agents = agents("ready", troubleshooting = "vscode://coder.coder-remote/open"))
        assertTrue(notices(broken).single().actions.none { it is NoticeAction.Troubleshooting })
    }

    @Test fun `the dormant notice needs the advanced scheduling entitlement`() {
        val dormant = workspace(dormantAt = "2026-06-01T10:00:00Z")
        assertTrue(notices(dormant).isEmpty())
        val notice = notices(dormant, advanced = true).single()
        assertEquals(NoticeKind.Dormant, notice.kind)
        assertEquals(NoticeSeverity.Warning, notice.severity)
        assertEquals(listOf(NoticeAction.Command(WorkspaceAction.Activate)), notice.actions)
    }

    @Test fun `the dormant detail names the unused time the day and the deletion time`() {
        val dormant = workspace(dormantAt = "2026-05-01T00:00:00Z", lastUsed = "2026-05-22T12:00:00Z")
        assertEquals(
            "This workspace has not been used for 10 days and was marked dormant on May 1, 2026. It is not " +
                "scheduled for auto-deletion but will become a candidate if auto-deletion is enabled on this " +
                "template. To keep it you must activate the workspace.",
            (notices(dormant, advanced = true).single().body as NoticeBody.Text).text)
        val deleting = workspace(dormantAt = "2026-05-01T00:00:00Z", deletingAt = "2026-06-15T09:30:00Z",
            lastUsed = "2026-05-22T12:00:00Z")
        // The localized time keeps the platform's space before AM.
        val deletingText = (notices(deleting, advanced = true).single().body as NoticeBody.Text).text
        assertEquals("June 15, 2026 at", deletingText.substringAfter("deleted on ").substringBefore(" 9"))
        assertTrue(deletingText.endsWith("To keep it you must activate the workspace."))
    }

    @Test fun `the dormant unused time follows the dayjs thresholds`() {
        fun unused(lastUsed: String?) = (notices(
            workspace(dormantAt = "2026-06-01T00:00:00Z", lastUsed = lastUsed), advanced = true).single().body
            as NoticeBody.Text).text.substringAfter("not been used for ").substringBefore(" and")
        assertEquals("10 days", unused("2026-05-22T12:00:00Z"))
        assertEquals("a day", unused("2026-05-31T12:00:00Z"))
        assertEquals("an hour", unused("2026-06-01T11:00:00Z"))
        assertEquals("30 minutes", unused("2026-06-01T11:30:00Z"))
        assertEquals("a few seconds", unused("2026-06-01T11:59:59Z"))
        assertEquals("2 months", unused("2026-03-20T12:00:00Z"))
        assertEquals("a year", unused("2025-03-01T12:00:00Z"))
        // Never used reads as the epoch.
        assertEquals("56 years", unused(null))
    }

    @Test fun `a queued build shows pending after five seconds with a queue`() {
        val queued = workspace(status = "pending", created = "2026-06-01T11:59:55Z", queuePosition = 2, queueSize = 3)
        assertEquals(5.0, WorkspaceNotices.pendingRemaining(queued, Instant.parse("2026-06-01T11:59:55Z"))!!, 0.0)
        assertEquals(4.0, WorkspaceNotices.pendingRemaining(queued, Instant.parse("2026-06-01T11:59:56Z"))!!, 0.0)
        assertEquals(0.0, WorkspaceNotices.pendingRemaining(queued, Instant.parse("2026-06-01T12:00:00Z"))!!, 0.0)
        assertTrue(WorkspaceNotices.isQueued(queued))
        val notice = notices(queued, showsPending = true).single()
        assertEquals(NoticeKind.Pending, notice.kind)
        assertEquals(NoticeSeverity.Info, notice.severity)
        assertEquals("Workspace build is pending", notice.title)
        assertEquals("Position in queue: 2", notice.footnote)
        assertTrue(notice.actions.isEmpty())
    }

    @Test fun `no pending notice without a queue created time or once off pending`() {
        val queued = workspace(status = "pending", queuePosition = 1, queueSize = 2)
        assertNull(WorkspaceNotices.pendingRemaining(queued, now))
        assertFalse(notices(queued, showsPending = false).any { it.kind == NoticeKind.Pending })
        val emptyQueue = workspace(status = "pending")
        assertNull(WorkspaceNotices.pendingRemaining(emptyQueue, now))
        val starting = workspace(status = "starting", created = "2026-06-01T11:59:55Z", queuePosition = 1, queueSize = 2)
        assertNull(WorkspaceNotices.pendingRemaining(starting, now))
        assertFalse(WorkspaceNotices.isQueued(starting))
    }

    @Test fun `a deprecated template warns with its markdown message`() {
        val deprecated = JSONObject().put("id", "t").put("deprecated", true)
            .put("deprecation_message", "Use **docker-v2**.")
        val notice = notices(workspace(), template = deprecated).single()
        assertEquals(NoticeKind.Deprecated, notice.kind)
        assertEquals(NoticeSeverity.Warning, notice.severity)
        assertEquals(NoticeBody.Markdown("Use **docker-v2**."), notice.body)
        // Without a message there is no body.
        val bare = JSONObject().put("id", "t").put("deprecated", true)
        assertNull(notices(workspace(), template = bare).single().body)
        // Not deprecated, no notice.
        val active = JSONObject().put("id", "t").put("deprecated", false)
        assertTrue(notices(workspace(), template = active).isEmpty())
    }

    @Test fun `warnings come before info each in the web order`() {
        val row = workspace(
            outdated = true,
            dormantAt = "2026-06-01T00:00:00Z",
            healthy = false,
            failingAgents = JSONArray().put("a1"),
            agents = agents("ready"),
        )
        val result = notices(
            row,
            template = JSONObject().put("id", "t").put("deprecated", true),
            versionMessage = "v2",
            advanced = true,
        )
        assertEquals(
            listOf(NoticeKind.Agents, NoticeKind.Dormant, NoticeKind.Deprecated, NoticeKind.Update),
            result.map { it.kind })
        assertEquals(NoticeSeverity.Warning, result[0].severity)
        assertEquals(NoticeSeverity.Info, result[3].severity)
    }

    // The reads the loader makes, answered per path.
    private fun routes(
        template: String? = null,
        version: String? = null,
        mismatch: Boolean = false,
        entitlements: String = "{}",
    ): (Request) -> Response {
        val origin = "https://coder.example.com/".toHttpUrl()
        fun body(code: Int, text: String) = Response.Builder()
            .request(Request.Builder().url(origin).build()).protocol(Protocol.HTTP_1_1).code(code).message("")
            .body(text.toResponseBody()).build()
        return { request ->
            val path = request.url.encodedPath
            when {
                path == "/api/v2/templates/t" && template != null -> body(200, template)
                path == "/api/v2/templateversions/v2" && version != null -> body(200, version)
                path == "/api/v2/workspaces/w/resolve-autostart" -> body(200, """{"parameter_mismatch":$mismatch}""")
                path == "/api/v2/entitlements" -> body(200, entitlements)
                else -> body(404, "{}")
            }
        }
    }

    private fun session(routing: (Request) -> Response): Session {
        val origin = "https://coder.example.com/".toHttpUrl()
        val account = Account(origin, "client", origin.resolve("token")!!, origin.resolve("revoke")!!,
            "user", "tester", Tokens("first", "refresh"))
        val client = OkHttpClient.Builder().addInterceptor { chain -> routing(chain.request()) }.build()
        return Session(account, OAuth(client)) {}
    }

    private val requests = BuildRequests("https://coder.example.com/".toHttpUrl())

    private fun loader(routing: (Request) -> Response) = WorkspaceNoticesLoader(session(routing), requests)

    @Test fun `the loader reads each source only while its notice can show`() = runBlocking {
        // A plain outdated workspace reads the template and the version only.
        var read = mutableListOf<String>()
        val routing = routes(
            template = """{"id":"t","deprecated":false}""",
            version = """{"id":"v2","template_id":"t","message":"Adds **Node 22**."}""",
        )
        val routing2 = { request: Request ->
            read.add(request.url.encodedPath)
            routing(request)
        }
        val plain = loader(routing2).load(workspace(outdated = true, activeVersion = "v2"))
        assertEquals(
            WorkspaceNoticeData(WorkspaceTemplate(false, ""), "Adds **Node 22**."),
            plain)
        assertTrue("/api/v2/workspaces/w/resolve-autostart" !in read)

        // A workspace that requires an update with autostart set also reads resolve-autostart.
        read = mutableListOf()
        val required = loader { request ->
            read.add(request.url.encodedPath)
            routes(template = """{"id":"t"}""", mismatch = true)(request)
        }.load(workspace(outdated = true, requireActiveVersion = true, autostart = "0 9 * * *", activeVersion = "v2"))
        assertEquals(true, required.autostartMismatch)
        assertTrue("/api/v2/workspaces/w/resolve-autostart" in read)

        // A dormant workspace reads the entitlements.
        read = mutableListOf()
        val entitled = loader { request ->
            read.add(request.url.encodedPath)
            routes(entitlements = """{"has_license":true,"features":{""" +
                """"advanced_template_scheduling":{"entitlement":"entitled","enabled":true}}}""")(request)
        }.load(workspace(dormantAt = "2026-06-01T10:00:00Z"))
        assertTrue(entitled.advancedScheduling)
        assertTrue("/api/v2/entitlements" in read)

        // A workspace that is neither dormant nor outdated reads none of that.
        read = mutableListOf()
        loader { request ->
            read.add(request.url.encodedPath)
            routes()(request)
        }.load(workspace())
        assertEquals(emptyList<String>(), read.filter { it != "/api/v2/templates/t" })
    }

    @Test fun `a failed read leaves its notice out`() = runBlocking {
        val noVersion = loader(routes(template = """{"id":"t"}""")).load(workspace(outdated = true, activeVersion = "v2"))
        assertEquals(WorkspaceNoticeData(template = WorkspaceTemplate(false, "")), noVersion)
        val noTemplate = loader(routes()).load(workspace())
        assertEquals(WorkspaceNoticeData(), noTemplate)
    }

    @Test fun `answers for another workspace are ignored`() = runBlocking {
        val wrongTemplate = loader(routes(template = """{"id":"other"}""")).load(workspace())
        assertEquals(WorkspaceNoticeData(), wrongTemplate)
        val wrongVersion = loader(routes(version = """{"id":"v2","template_id":"elsewhere","message":"x"}"""))
            .load(workspace(outdated = true, activeVersion = "v2"))
        assertNull(wrongVersion.versionMessage)
    }

    @Test fun `a slower answer for a cancelled workspace does not poison the next load`() = runBlocking {
        // The template read for workspace a is held at the server; a is cancelled,
        // then b loads: b gets b's data and a ends cancelled, never a's template.
        val gate = CompletableFuture<Unit>()
        val held = AtomicReference<Thread?>()
        val client = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            if (request.url.encodedPath == "/api/v2/templates/a") {
                held.set(Thread.currentThread())
                gate.get()
            }
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(200).message("OK")
                .body("""{"id":"a","deprecated":true}""".toResponseBody()).build()
        }.build()
        val origin = "https://coder.example.com/".toHttpUrl()
        val account = Account(origin, "client", origin.resolve("token")!!, origin.resolve("revoke")!!,
            "user", "tester", Tokens("first", "refresh"))
        val loader = WorkspaceNoticesLoader(Session(account, OAuth(client)) {}, requests)
        val a = decodeWorkspace(JSONObject("""{"id":"a","owner_id":"me","owner_name":"demo","name":"alpha",
            "template_id":"a","template_name":"linux","latest_build":{"workspace_id":"a","id":"ba",
            "status":"running","transition":"start","job":{"status":"succeeded"}}}"""))
        val b = decodeWorkspace(JSONObject("""{"id":"b","owner_id":"me","owner_name":"demo","name":"beta",
            "template_id":"b","template_name":"linux","latest_build":{"workspace_id":"b","id":"bb",
            "status":"running","transition":"start","job":{"status":"succeeded"}}}"""))
        val scope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Default)
        val job = scope.launch { loader.load(a) }
        withTimeout(3000) {
            while (held.get() == null) kotlinx.coroutines.delay(10)
        }
        job.cancel()
        val bData = loader.load(b)
        assertEquals(WorkspaceNoticeData(), bData)
        gate.complete(Unit)
        try {
            withTimeout(3000) { job.join() }
        } catch (_: CancellationException) {
            // The cancelled load unwinds through its own scope.
        }
        scope.cancel()
    }
}
