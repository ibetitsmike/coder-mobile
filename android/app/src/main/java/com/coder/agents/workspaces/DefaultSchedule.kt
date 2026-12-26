package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.optional
import java.time.DayOfWeek
import java.time.LocalTime
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject

private const val saveDelay = 1_000L

private fun jsonEqual(left: Any?, right: Any?): Boolean {
    if (left === right) return true
    if (left == null || right == null || left === JSONObject.NULL || right === JSONObject.NULL) {
        return (left == null || left === JSONObject.NULL) && (right == null || right === JSONObject.NULL)
    }
    if (left is JSONObject && right is JSONObject) {
        if (left.length() != right.length()) return false
        val keys = left.keys()
        while (keys.hasNext()) {
            val key = keys.next()
            if (!right.has(key) || !jsonEqual(left.get(key), right.get(key))) return false
        }
        return true
    }
    if (left is JSONArray && right is JSONArray) {
        if (left.length() != right.length()) return false
        for (index in 0 until left.length()) {
            if (!jsonEqual(left.get(index), right.get(index))) return false
        }
        return true
    }
    if (left is Number && right is Number) {
        return try {
            java.math.BigDecimal(left.toString()).compareTo(java.math.BigDecimal(right.toString())) == 0
        } catch (_: NumberFormatException) {
            left == right
        }
    }
    return left == right
}

// UserDefaultWorkspaceSchedule (codersdk/users.go). The two raw values go back
// as they came while their part is not edited, since the form cannot hold
// every schedule.
internal data class DefaultSchedule(
    val autostart: AutostartForm,
    val autostop: AutostopForm,
    val appliesToExisting: Boolean,
    val excluded: List<String>,
)

internal class SavedDefaultSchedule(
    private val row: JSONObject,
    private val cron: String,
    private val ttl: Long?,
    val form: DefaultSchedule,
) {
    // The server replaces the whole object, so every part is always sent.
    fun request(next: DefaultSchedule): JSONObject {
        val body = JSONObject(row.toString())
        body.put("autostart_schedule", if (next.autostart == form.autostart) cron else next.autostart.schedule)
        val stop = if (next.autostop == form.autostop) ttl else next.autostop.ttl
        if (stop == null) body.remove("ttl_ms") else body.put("ttl_ms", stop)
        if (next.appliesToExisting) body.put("apply_to_existing_workspaces", true)
        else body.remove("apply_to_existing_workspaces")
        if (next.excluded.isNotEmpty()) body.put("excluded_workspace_ids", JSONArray(next.excluded))
        else body.remove("excluded_workspace_ids")
        return body
    }

    fun sameAs(other: SavedDefaultSchedule) = jsonEqual(row, other.row)
    fun sameAs(body: JSONObject) = jsonEqual(row, body)
}

// scheduleToFormValues (userWorkspaceSchedule.ts). A part that is off keeps
// usable values, so its switch shows a complete schedule.
internal fun decodeDefaultSchedule(body: String, zone: String): SavedDefaultSchedule {
    val row = JSONObject(body)
    val cron = row.optional("autostart_schedule").orEmpty()
    val ttl = row.optLong("ttl_ms").takeIf { it > 0 }
    val excluded = row.optJSONArray("excluded_workspace_ids")
    return SavedDefaultSchedule(row, cron, ttl, DefaultSchedule(
        autostart = parseAutostart(cron).takeIf { it.on } ?: AutostartForm(false, weekdays, LocalTime.of(9, 0), zone),
        autostop = AutostopForm.of(ttl).takeIf { it.on } ?: AutostopForm(false, "8"),
        appliesToExisting = row.optBoolean("apply_to_existing_workspaces"),
        excluded = if (excluded == null) emptyList() else List(excluded.length(), excluded::getString),
    ))
}

// stopAfterOptions (workspaceSchedule.ts), plus the current value.
internal fun stopAfterOptions(current: String): List<String> =
    (listOf(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 16, 24).map(Int::toString) + current).distinct()
        .sortedBy { it.toBigDecimalOrNull() }

// The runs of daysSummary (workspaceSchedule.ts): three or more days in a row
// are one range, other days stand alone. All seven days have a text of their own.
internal fun dayRuns(days: Set<DayOfWeek>): List<ClosedRange<DayOfWeek>> {
    val runs = mutableListOf<ClosedRange<DayOfWeek>>()
    for (day in days.sorted()) {
        val last = runs.lastOrNull()
        if (last != null && last.endInclusive.value == day.value - 1) runs[runs.lastIndex] = last.start..day
        else runs += day..day
    }
    return runs.flatMap { run ->
        if (run.endInclusive.value - run.start.value == 1) listOf(run.start..run.start, run.endInclusive..run.endInclusive)
        else listOf(run)
    }
}

// Settings > Workspace schedule (UserWorkspaceSchedulePage.tsx, DECISIONS P80).
// Lives as long as the account, so a save that starts when the page closes ends
// before the page loads again.
internal class DefaultScheduleModel(private val session: Session, private val writes: CoroutineScope,
    private val zone: String = phoneZone(), private val announce: (Int) -> Unit = {}) {
    private val url = session.account.origin.resolve("/api/v2/users/me/workspace-schedule")!!
    private val requests = WorkspaceRequests(session.account.origin)

    /** Whether the deployment has the setting. Null until an answer is known. */
    var offered by mutableStateOf<Boolean?>(null)
        private set
    val answered get() = offered != null || failure != null
    var saved by mutableStateOf<SavedDefaultSchedule?>(null)
        private set
    var form by mutableStateOf<DefaultSchedule?>(null)
        private set
    var workspaces by mutableStateOf<List<Workspace>?>(null)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    var workspacesFailure by mutableStateOf<Exception?>(null)
        private set
    var saveError by mutableStateOf<Exception?>(null)
        private set
    var changedElsewhere by mutableStateOf(false)
        private set

    /** While the page is on screen it shows a failed save itself. */
    var shown = false

    private val requesting = Mutex()
    private var waiting: Job? = null
    private var sent: JSONObject? = null
    private var failedPut: JSONObject? = null
    private var editRevision = 0L
    private var pageOpened = false

    val startProblem get() = form?.let(::startProblem)
    val allExcluded get() = form?.let(::allExcluded) == true

    private fun stale(next: DefaultSchedule) = form?.let { it != next } == true

    // As in ScheduleModel, a part that did not change cannot be wrong.
    private fun startProblem(form: DefaultSchedule) = form.autostart.takeIf { it != saved?.form?.autostart }?.problem

    private fun allExcluded(form: DefaultSchedule): Boolean {
        val rows = workspaces
        return form.appliesToExisting && !rows.isNullOrEmpty() && rows.all { it.id in form.excluded }
    }

    suspend fun load() {
        form = null
        failure = null
        saveError = null
        changedElsewhere = false
        failedPut = null
        try {
            val answer = requesting.withLock { decodeDefaultSchedule(session.get(url), zone) }
            saved = answer
            form = answer.form
            offered = true
            sent = answer.request(answer.form)
            saveError = null
            failedPut = null
            changedElsewhere = false
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (e is HttpFailure && e.status == 404) offered = false
            failure = e
        }
    }

    /** Opens the page without repeating the Settings preload on its first visit. */
    suspend fun open(force: Boolean = false) {
        if (force || form == null || saved == null) {
            pageOpened = true
            load()
        } else if (pageOpened) {
            refresh()
        } else {
            pageOpened = true
        }
    }

    /** Reads for the foreground without discarding a form that is being edited. */
    fun refresh(): Job {
        val revision = editRevision
        val before = form
        val hadFailure = saveError != null
        return writes.launch(start = CoroutineStart.UNDISPATCHED) {
            requesting.withLock {
                try {
                    val answer = decodeDefaultSchedule(session.get(url), zone)
                    if (revision == editRevision && !hadFailure && saveError == null && form == before &&
                        form == saved?.form && waiting?.isActive != true) {
                        saved = answer
                        form = answer.form
                        offered = true
                        failure = null
                        sent = answer.request(answer.form)
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    if (revision == editRevision && !hadFailure && saveError == null) failure = e
                }
            }
        }
    }

    suspend fun loadWorkspaces() {
        workspacesFailure = null
        try {
            val rows = LinkedHashMap<String, Workspace>()
            var offset = 0
            do {
                val page = requests.load(WorkspaceQuery(), offset, session::request)
                page.rows.associateByTo(rows) { it.id }
                offset += page.rows.size
            } while (page.rows.isNotEmpty() && offset < page.total)
            workspaces = rows.values.toList()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            workspacesFailure = e
        }
    }

    fun edit(change: (DefaultSchedule) -> DefaultSchedule) {
        val current = form ?: return
        editRevision++
        changedElsewhere = false
        form = change(current)
        waiting?.cancel()
        waiting = writes.launch {
            delay(saveDelay)
            // The request gets its own job, which the next edit does not cancel.
            save()
        }
    }

    /** Saves what still waits for its delay. */
    fun flush() {
        val job = waiting ?: return
        if (!job.isActive) return
        job.cancel()
        save()
    }

    fun save() {
        // Taken now, because the page may load again while an earlier save runs.
        val next = form ?: return
        val revision = editRevision
        writes.launch(start = CoroutineStart.UNDISPATCHED) { requesting.withLock { send(next, revision) } }
    }

    private suspend fun send(next: DefaultSchedule, revision: Long) {
        val before = saved ?: return
        if (stale(next) || startProblem(next) != null || allExcluded(next)) return
        val proposed = before.request(next)
        // After a failure the server may have either version.
        if (saveError == null && before.form == next && sent?.let { jsonEqual(it, proposed) } == true) return
        try {
            val current = decodeDefaultSchedule(session.get(url), zone)
            // A newer edit or form has its own save and must not be replaced by this answer.
            if (revision != editRevision || stale(next)) return
            val recovered = saveError != null && failedPut?.let { body -> current.sameAs(body) } == true
            if (!current.sameAs(before) && !recovered) {
                saved = current
                form = current.form
                saveError = null
                failedPut = null
                sent = current.request(current.form)
                if (shown) changedElsewhere = true
                else {
                    changedElsewhere = false
                    announce(R.string.default_schedule_changed_elsewhere)
                }
                return
            }
            val hadFailure = saveError != null
            saved = current
            if (recovered) {
                saveError = null
                failedPut = null
            }
            sent = current.request(current.form)
            if (startProblem(next) != null || allExcluded(next)) return
            val body = current.request(next)
            if (current.sameAs(body)) {
                saveError = null
                failedPut = null
                if (hadFailure) announce(R.string.default_schedule_saved)
                return
            }
            failedPut = JSONObject(body.toString())
            sent = failedPut
            val answer = decodeDefaultSchedule(
                session.request(Request.Builder().url(url).put(body.jsonBody()).build()), zone)
            saved = answer
            sent = answer.request(answer.form)
            saveError = null
            failedPut = null
            changedElsewhere = false
            announce(R.string.default_schedule_saved)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            saveError = e
            if (!shown) announce(R.string.default_schedule_failed)
        }
    }
}
