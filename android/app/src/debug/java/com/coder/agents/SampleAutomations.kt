package com.coder.agents

import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import com.coder.agents.auth.Account
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import com.coder.agents.automations.Act
import com.coder.agents.automations.ActResult
import com.coder.agents.automations.Automation
import com.coder.agents.automations.AutomationAccess
import com.coder.agents.automations.AutomationActs
import com.coder.agents.automations.AutomationFeed
import com.coder.agents.automations.AutomationPage
import com.coder.agents.automations.AutomationRef
import com.coder.agents.automations.AutomationRun
import com.coder.agents.automations.LinkedAutomations
import com.coder.agents.automations.decodeAutomations
import com.coder.agents.chats.ChatProject
import com.coder.agents.conversation.ChatModel
import com.coder.agents.conversation.ModelCatalog
import com.coder.agents.ui.AutomationScreen
import com.coder.agents.ui.AutomationsScreen
import com.coder.agents.ui.AutomationSheet
import com.coder.agents.ui.AutomationSheetState
import com.coder.agents.ui.automationSheetStateSaver
import com.coder.agents.wire.Organization
import java.io.IOException
import java.time.Instant
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject

private fun sampleRun(outcome: String, reason: String, at: Instant, chat: String? = null) = JSONObject()
    .put("at", at.toString()).put("outcome", outcome).put("reason", reason)
    .apply { if (chat != null) put("chat_id", chat) }

private fun sampleRow(
    id: String,
    name: String,
    organization: String,
    kind: String = "schedule",
    enabled: Boolean = true,
    owner: String = "user",
    ownerName: String = "Lena Meyer",
    cron: String? = "0 9 * * 1-5",
    zone: String? = "Europe/Berlin",
    next: Instant? = null,
    last: JSONObject? = null,
    event: JSONObject? = null,
    prompt: String = "Summarize the latest changes",
    targetMode: String? = null,
    model: String? = null,
    project: String? = null,
    chatId: String? = null,
    targetChat: JSONObject? = null,
    nextRuns: List<Instant> = emptyList(),
) = JSONObject()
    .put("id", id).put("organization_id", organization).put("owner_id", owner)
    .put("owner", JSONObject().put("id", owner).put("username", ownerName.lowercase())
        .put("name", ownerName).put("avatar_url", ""))
    .put("name", name).put("prompt", prompt).put("kind", kind)
    .put("enabled", enabled)
    .apply {
        if (cron != null) put("schedule_cron", cron)
        if (zone != null) put("schedule_time_zone", zone)
        if (next != null) put("schedule_next_run_at", next.toString())
        if (last != null) put("last_run", last)
        if (event != null) put("event", event)
        if (targetMode != null) put("target_mode", targetMode)
        if (model != null) put("new_chat_model_config_id", model)
        if (project != null) put("project_id", project)
        if (chatId != null) put("target_chat_id", chatId)
        if (targetChat != null) put("target_chat", targetChat)
        if (nextRuns.isNotEmpty()) put("next_run_times", JSONArray(nextRuns.map { it.toString() }))
    }

private fun sampleRows(): List<JSONObject> {
    val now = Instant.now()
    val next = now.plusSeconds(86_400)
    val last = now.minusSeconds(3_600)
    val event = JSONObject().put("event_name", "issue.created").put("state", "active")
    val ended = JSONObject().put("event_name", "issue.created").put("state", "terminated")
    return listOf(
        sampleRow("automation-1", "Morning summary", "org-one", next = next,
            last = sampleRun("accepted", "", last, "chat-1")),
        sampleRow("automation-2", "First one", "org-one", zone = "America/New_York", next = next),
        sampleRow("automation-3", "Busy chat", "org-one", cron = "*/30 * * * *", zone = "UTC",
            next = now.plusSeconds(1_800), last = sampleRun("skipped", "chat_busy", last, "chat-1")),
        sampleRow("automation-4", "Paused by hand", "org-one", enabled = false, owner = "sam", ownerName = "Sam",
            next = null, last = sampleRun("refused", "model_unavailable", last)),
        sampleRow("automation-5", "New issues", "org-two", kind = "mcp_event", cron = null, zone = null,
            event = event),
        sampleRow("automation-6", "Subscription over", "org-two", kind = "mcp_event", cron = null, zone = null,
            event = ended),
        sampleRow("automation-7", "From a newer server", "org-two", kind = "webhook", cron = null, zone = null,
            last = sampleRun("partly_done", "brand_new_reason", last)),
        sampleRow("automation-8", "A very long automation name that wraps only when the device text is large",
            "org-two", zone = "UTC", next = next),
    )
}

internal fun sampleProjectAutomations() = LinkedAutomations("https://coder.example.com".toHttpUrl(), send = {
    JSONArray(listOf(
        sampleRow("automation-page", "Nightly endpoint check", "org", targetMode = "new_chat", project = "p"),
        sampleRow("automation-event", "New issues", "org", kind = "mcp_event", enabled = false, cron = null, zone = null,
            targetMode = "new_chat", project = "p"),
    )).toString()
})

private val automationActionScreens = setOf(
    "automation-sheet", "automation-sheet-off", "automation-run", "automation-delete",
)

private val automationPageScreens = setOf(
    "automation", "automation-chat", "automation-event", "automation-gone",
) + automationActionScreens

private fun sampleAutomationRef(screen: String) = AutomationRef("org-one", when (screen) {
    "automation" -> "automation-page"
    "automation-chat" -> "automation-chat"
    "automation-event" -> "automation-event"
    "automation-sheet" -> "automation-sheet"
    "automation-sheet-off" -> "automation-sheet-off"
    "automation-run" -> "automation-run"
    "automation-delete" -> "automation-delete"
    else -> "automation-gone"
})

private fun samplePageRow(screen: String): JSONObject {
    val now = Instant.now()
    val next = now.plusSeconds(86_400)
    val last = now.minusSeconds(3_600)
    return when (screen) {
        "automation" -> sampleRow("automation-page", "Morning summary", "org-one", owner = "sam", ownerName = "Sam",
            next = next, nextRuns = List(5) { next.plusSeconds(it * 86_400L) }, targetMode = "new_chat",
            model = "model-1", project = "project-1", prompt = "Summarize what changed.\n\n**Plain text**, not Markdown.",
            last = sampleRun("skipped", "chat_busy", last, "chat-1"))
        "automation-chat" -> {
            val chat = JSONObject().put("id", "chat-archived").put("title", "Release notes").put("archived", true)
            sampleRow("automation-chat", "Paused release notes", "org-one", enabled = false, owner = "sam",
                ownerName = "Sam", next = null, targetMode = "existing_chat", chatId = "chat-archived",
                targetChat = chat, last = sampleRun("accepted", "", last, "chat-archived"))
        }
        "automation-event" -> {
            val chat = JSONObject().put("id", "chat-1").put("title", "Release notes").put("archived", false)
            val event = JSONObject().put("event_name", "issue.created").put("state", "active")
            sampleRow("automation-event", "New issues", "org-one", kind = "mcp_event", cron = null, zone = null,
                targetMode = "existing_chat", chatId = "chat-1", targetChat = chat, event = event,
                last = sampleRun("accepted", "", last, "chat-1"))
        }
        "automation-sheet" -> sampleRow("automation-sheet", "Morning summary", "org-one", next = next,
            targetMode = "new_chat", model = "model-1")
        "automation-sheet-off" -> sampleRow("automation-sheet-off", "Paused by hand", "org-one", enabled = false,
            owner = "sam", ownerName = "Sam", next = null)
        "automation-run" -> {
            val chat = JSONObject().put("id", "chat-1").put("title", "Release notes").put("archived", false)
            sampleRow("automation-run", "Morning summary", "org-one", next = next,
                targetMode = "existing_chat", chatId = "chat-1", targetChat = chat,
                last = sampleRun("accepted", "", last, "chat-1"))
        }
        "automation-delete" -> sampleRow("automation-delete", "Team summary", "org-one", next = next,
            owner = "sam", ownerName = "Sam")
        else -> sampleRow("automation-gone", "Deleted automation", "org-one", next = next)
    }
}

private fun sampleCatalog() = ModelCatalog(
    options = listOf(ChatModel("model-1", "Coder Large", "provider-1", "Coder", emptyList(), null)),
    defaultId = "model-1", needsKey = false,
)

private fun sampleProjects() = listOf(ChatProject("project-1", "Platform API"))

internal data class SampleAutomationData(
    val feed: AutomationFeed,
    val session: Session,
    val send: suspend (Request) -> String,
    val automations: List<Automation>,
)

internal fun sampleAutomations(screen: String): SampleAutomationData {
    val origin = "https://coder.example.com/".toHttpUrl()
    val session = Session(Account(origin, "client", origin, origin, "user", "lena", Tokens("sample", "sample")),
        OAuth(OkHttpClient())) {}
    val organizations = listOf(
        Organization("org-one", "First", true),
        Organization("org-two", "Second", false),
    )
    val rows = if (screen in automationPageScreens) listOf(samplePageRow(screen)) else sampleRows()
    val pageId = sampleAutomationRef(screen).id
    val pageBase = "/api/experimental/organizations/org-one/chats/automations"
    val send: suspend (Request) -> String = { request ->
        val path = request.url.encodedPath
        when {
            path == "/api/v2/authcheck" -> "{}"
            request.method == "POST" && path.endsWith("/runs") ->
                sampleRun("accepted", "", Instant.now(), "chat-1").toString()
            request.method == "DELETE" -> ""
            request.method == "PATCH" -> rows.firstOrNull { row ->
                row.getString("id") == request.url.pathSegments.last()
            }?.toString() ?: rows.first().toString()
            screen == "automations-unavailable" -> throw HttpFailure(404)
            screen == "automations-empty" -> "[]"
            screen == "automations-failed" && path.contains("/org-one/") -> throw IOException("sample failure")
            screen in automationPageScreens && path == "$pageBase/$pageId" -> {
                if (screen == "automation-gone") throw HttpFailure(404) else rows.single().toString()
            }
            screen in automationPageScreens && path == pageBase -> {
                if (screen == "automation-gone") "[]" else JSONArray(rows).toString()
            }
            else -> JSONArray(rows.filter { row ->
                row.getString("organization_id").let { id -> path.contains("/$id/") }
            }).toString()
        }
    }
    val feed = AutomationFeed(origin, send = send, organizations = { organizations })
    return SampleAutomationData(feed, session, send, decodeAutomations(JSONArray(rows).toString()))
}

@Composable
private fun sampleActs(data: SampleAutomationData): AutomationActs {
    val scope = rememberCoroutineScope()
    return remember(data.feed, scope) { AutomationActs(data.feed, data.send, scope) }
}

private fun sampleReportResults(rows: List<Automation>): List<Pair<Automation, ActResult>> {
    val base = rows.firstOrNull() ?: return emptyList()
    val now = Instant.now()
    val cases = listOf(
        "Accepted run" to ActResult.Ran(AutomationRun(now, "accepted", chatId = "chat-1")),
        "Skipped run" to ActResult.Ran(AutomationRun(now, "skipped", reason = "chat_busy")),
        "Refused run" to ActResult.Ran(AutomationRun(now, "refused", reason = "model_unavailable")),
        "New outcome" to ActResult.Ran(AutomationRun(now, "partly_done")),
        "Seen run" to ActResult.SeenRun(AutomationRun(now, "accepted", chatId = "chat-1")),
        "Uncertain run" to ActResult.MayHaveRun,
        "Server refusal" to ActResult.NotDone(Act.Run, "Conflict", "Changed meanwhile"),
        "Fallback refusal" to ActResult.NotDone(Act.Pause),
        "Lost pause" to ActResult.Lost(Act.Pause),
        "Deleted" to ActResult.Did(Act.Delete),
        "Deleted elsewhere" to ActResult.Gone,
        "Unavailable" to ActResult.Unavailable,
    )
    return cases.mapIndexed { index, (name, result) ->
        base.copy(id = "report-$index", name = name) to result
    }
}

@Composable
internal fun SampleAutomations(screen: String, onBack: () -> Unit) {
    val data = remember(screen) { sampleAutomations(screen) }
    val acts = sampleActs(data)
    if (screen == "automations-reports") {
        LaunchedEffect(acts) {
            sampleReportResults(data.automations).forEach { (automation, result) -> acts.publish(automation, result) }
        }
    }
    AutomationsScreen(data.feed, acts, data.session, viewer = "user", listState = remember { LazyListState() },
        onOpen = {}, onChat = {}, onBack = onBack)
}

@Composable
internal fun SampleAutomation(screen: String, onBack: () -> Unit) {
    val data = remember(screen) { sampleAutomations(screen) }
    val acts = sampleActs(data)
    val ref = remember(screen) { sampleAutomationRef(screen) }
    val page = remember(ref, data.feed) {
        AutomationPage(ref, data.feed, models = { sampleCatalog() }, projects = { sampleProjects() })
    }
    LaunchedEffect(data.feed) { data.feed.refresh() }
    AutomationScreen(page, acts, data.session, viewer = "user", onBack = onBack, onChat = {})
}

@Composable
internal fun SampleAutomationActions(screen: String, onBack: () -> Unit) {
    val data = remember(screen) { sampleAutomations(screen) }
    val acts = sampleActs(data)
    val automation = data.automations.single()
    val ref = remember(screen) { sampleAutomationRef(screen) }
    val page = remember(ref, data.feed) {
        AutomationPage(ref, data.feed, models = { sampleCatalog() }, projects = { sampleProjects() })
    }
    LaunchedEffect(data.feed) { data.feed.refresh() }
    val initialQuestion = when (screen) {
        "automation-run" -> Act.Run
        "automation-delete" -> Act.Delete
        else -> null
    }
    var state by rememberSaveable(stateSaver = automationSheetStateSaver) {
        mutableStateOf(AutomationSheetState(ref, initialQuestion))
    }
    val access = when (screen) {
        "automation-sheet-off" -> AutomationAccess(false, false, false)
        "automation-delete" -> AutomationAccess(false, true, true)
        else -> AutomationAccess(true, true, true)
    }
    if (screen == "automation-run") {
        LaunchedEffect(acts, automation) { acts.publish(automation, ActResult.MayHaveRun) }
    }
    AutomationScreen(page, acts, data.session, viewer = "user", onBack = onBack, onChat = {})
    AutomationSheet(
        state = state,
        onStateChange = { state = it },
        automation = automation,
        access = access,
        accessFailure = false,
        online = true,
        acts = acts,
        viewer = "user",
    )
}
