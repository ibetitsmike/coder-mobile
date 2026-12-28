package com.coder.agents.automations

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.HttpFailure
import com.coder.agents.workspaces.phoneZone
import java.time.DayOfWeek
import java.time.LocalTime
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal sealed interface SaveResult {
    data class Saved(
        val automation: Automation,
        val missing: Set<FormField> = emptySet(),
        val paused: Boolean = false,
    ) : SaveResult

    data class NotSaved(
        val message: String? = null,
        val detail: String? = null,
    ) : SaveResult

    data object MayExist : SaveResult
    data object Lost : SaveResult
    data object Gone : SaveResult
    data object Unavailable : SaveResult
}

internal class AutomationEditor(
    private val feed: AutomationFeed,
    private val send: suspend (Request) -> String,
    private val scope: CoroutineScope,
    original: Automation? = null,
) {
    private var originalAutomation by mutableStateOf(original)
    private var editReference by mutableStateOf(original?.let {
        AutomationRef(it.organizationId, it.id)
    })
    private var formKind by mutableStateOf(original?.kind ?: AutomationKind.Schedule)

    private val initialForm = original?.let(AutomationForm::of) ?: AutomationForm.new(
        feed.organization?.takeIf { it.isNotBlank() }
            ?: feed.organizations.firstOrNull { it.default }?.id
            ?: feed.organizations.firstOrNull()?.id.orEmpty(),
        phoneZone(),
    )
    private var starting by mutableStateOf(initialForm)
    private val errorsState = mutableStateOf<Map<FormField, String>>(emptyMap())

    private val formState = mutableStateOf(initialForm)
    var form: AutomationForm
        get() = formState.value
        set(value) {
            val edited = editedFields(form, value)
            errorsState.value = errorsState.value.filterKeys { it !in edited }
            formState.value = value
        }

    val problems: Map<FormField, FormProblem>
        get() = form.problems(formKind)

    val fieldErrors: Map<FormField, String>
        get() = errorsState.value

    var saving by mutableStateOf(false)
        private set

    var result by mutableStateOf<SaveResult?>(null)
        private set

    private val editing: Boolean
        get() = editReference != null

    val changed: Boolean
        get() = when {
            editing && originalAutomation == null -> false
            editing -> form.changes(starting, formKind).length() > 0
            else -> form != starting
        }

    fun save() {
        if (saving || problems.isNotEmpty() || !changed) return
        val before = starting
        val snapshot = form
        val existing = originalAutomation
        val body = if (existing == null) snapshot.createBody() else {
            snapshot.changes(before, existing.kind)
        }
        if (existing != null && body.length() == 0) return
        saving = true
        result = null
        errorsState.value = emptyMap()
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                val requests = AutomationRequests(feed.origin,
                    existing?.organizationId ?: snapshot.organization)
                val request = if (existing == null) requests.create(body) else requests.edit(existing.id, body)
                val answer = send(request)
                val updated = decodeAutomation(JSONObject(answer)) ?: throw JSONException("Invalid automation")
                saved(existing, snapshot, body, updated)
            } catch (e: CancellationException) {
                throw e
            } catch (e: HttpFailure) {
                result = failed(existing, snapshot, body, e)
            } catch (_: Exception) {
                result = uncertain(existing, snapshot, body)
            } finally {
                saving = false
            }
        }
        job.start()
    }

    private fun saved(
        before: Automation?,
        snapshot: AutomationForm,
        sent: JSONObject,
        updated: Automation,
    ) {
        if (before == null) {
            // A create answer is not a list row until the feed's next refresh.
            refreshLater()
        } else {
            feed.replace(updated)
        }
        val missing = missingSettings(sent, updated)
        originalAutomation = updated
        editReference = AutomationRef(updated.organizationId, updated.id)
        formKind = updated.kind
        starting = snapshot
        result = SaveResult.Saved(updated, missing, before?.enabled == true && !updated.enabled)
    }

    private fun refreshLater() {
        scope.launch {
            try {
                feed.refresh()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // The save result remains valid when the list cannot refresh.
            }
        }
    }

    private fun editableFields(snapshot: AutomationForm): Set<FormField> = when (formKind) {
        AutomationKind.Schedule -> buildSet {
            add(FormField.Organization)
            add(FormField.Name)
            add(FormField.Prompt)
            add(FormField.Schedule)
            add(FormField.Zone)
            when (snapshot.mode) {
                TargetMode.NewChat -> {
                    add(FormField.Model)
                    add(FormField.Project)
                }
                TargetMode.ExistingChat -> add(FormField.Chat)
            }
        }
        AutomationKind.Event, AutomationKind.Unknown -> setOf(FormField.Name, FormField.Prompt)
    }

    private fun validationFailure(
        snapshot: AutomationForm,
        failure: HttpFailure,
    ): SaveResult? {
        val available = editableFields(snapshot)
        val mapped = mutableMapOf<FormField, String>()
        val rest = mutableListOf<String>()
        for ((wire, detail) in failure.fields) {
            val field = FormField.entries.firstOrNull { it.wire == wire }
            if (field != null && field in available) mapped[field] = detail
            else if (detail.isNotBlank()) rest += detail
        }
        errorsState.value = mapped
        if (rest.isEmpty() && failure.fields.isNotEmpty()) return null
        val detail = rest.joinToString("\n").ifEmpty { failure.detail }
        return SaveResult.NotSaved(failure.apiMessage, detail)
    }

    private suspend fun failed(
        before: Automation?,
        snapshot: AutomationForm,
        sent: JSONObject,
        failure: HttpFailure,
    ): SaveResult? {
        if (failure.status !in 400..499) return uncertain(before, snapshot, sent)
        if (before == null && failure.status == 404) return SaveResult.Unavailable
        if (before != null) {
            val found = readAutomationAgain(feed, before)
            if (found != null) feed.applyAutomationFound(before, found)
            if (failure.status == 404) {
                return when (found) {
                    AutomationFeed.Found.Deleted -> SaveResult.Gone
                    AutomationFeed.Found.Unavailable -> SaveResult.Unavailable
                    null -> SaveResult.Lost
                    is AutomationFeed.Found.Row -> SaveResult.NotSaved(failure.apiMessage, failure.detail)
                }
            }
        }
        if (failure.status == 400 && (failure.validations > 0 || failure.fields.isNotEmpty())) {
            return validationFailure(snapshot, failure)
        }
        return SaveResult.NotSaved(failure.apiMessage, failure.detail)
    }

    private suspend fun uncertain(
        before: Automation?,
        snapshot: AutomationForm,
        sent: JSONObject,
    ): SaveResult {
        if (before == null) {
            refreshLater()
            return SaveResult.MayExist
        }
        val found = readAutomationAgain(feed, before) ?: return SaveResult.Lost
        if (found == AutomationFeed.Found.Deleted) {
            feed.applyAutomationFound(before, found)
            return SaveResult.Gone
        }
        if (found == AutomationFeed.Found.Unavailable) return SaveResult.Unavailable
        val updated = (found as AutomationFeed.Found.Row).automation
        feed.replace(updated)
        val missing = missingSettings(sent, updated)
        if (missing.isNotEmpty()) return SaveResult.NotSaved(null, null)
        originalAutomation = updated
        editReference = AutomationRef(updated.organizationId, updated.id)
        formKind = updated.kind
        starting = snapshot
        return SaveResult.Saved(updated, missing, before.enabled && !updated.enabled)
    }

    private fun editedFields(before: AutomationForm, after: AutomationForm): Set<FormField> = buildSet {
        if (before.organization != after.organization) add(FormField.Organization)
        if (before.name != after.name) add(FormField.Name)
        if (before.prompt != after.prompt) add(FormField.Prompt)
        if (before.schedule != after.schedule) add(FormField.Schedule)
        if (before.zone != after.zone) add(FormField.Zone)
        if (before.model != after.model || before.mode != after.mode) {
            add(FormField.Model)
            add(FormField.Project)
        }
        if (before.chat != after.chat || before.mode != after.mode) add(FormField.Chat)
    }

    fun saved(): String {
        val originalRow = editReference?.let { ref ->
            JSONObject()
                .put("organization", ref.organization)
                .put("id", ref.id)
                .put("kind", formKind.name)
                .put("enabled", originalAutomation?.enabled == true)
        } ?: JSONObject.NULL
        return JSONObject()
            .put("form", form.toJson())
            .put("initial", starting.toJson())
            .put("original", originalRow)
            .toString()
    }

    suspend fun restore(text: String) {
        val saved = JSONObject(text)
        val restored = automationForm(saved.getJSONObject("form"))
        val initial = saved.optJSONObject("initial")?.let(::automationForm) ?: restored
        val originalRow = saved.optJSONObject("original")
        val ref = originalRow?.let { row ->
            val organization = row.optString("organization", row.optString("organization_id", ""))
            val id = row.optString("id", "")
            if (organization.isBlank() || id.isBlank()) null else AutomationRef(organization, id)
        }
        var restoredOriginal: Automation? = if (ref == null) null else originalAutomation
        var restoreResult: SaveResult? = null
        if (ref == null) {
            editReference = null
        } else {
            editReference = ref
            restoredOriginal = null
            val known = feed.version(ref) ?: feed.rows.firstOrNull {
                it.organizationId == ref.organization && it.id == ref.id
            }
            if (known != null) {
                restoredOriginal = known
            } else try {
                when (val found = feed.find(ref.organization, ref.id)) {
                    is AutomationFeed.Found.Row -> {
                        restoredOriginal = found.automation
                        feed.show(found.automation)
                    }
                    AutomationFeed.Found.Deleted -> restoreResult = SaveResult.Gone
                    AutomationFeed.Found.Unavailable -> restoreResult = SaveResult.Unavailable
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                restoreResult = SaveResult.Lost
            }
            if (restoredOriginal == null && restoreResult == null) restoreResult = SaveResult.Lost
        }
        originalAutomation = restoredOriginal
        formKind = restoredOriginal?.kind ?: originalRow?.optString("kind")?.let { kind ->
            AutomationKind.entries.firstOrNull { it.name == kind }
        } ?: formKind
        starting = initial
        form = restored
        errorsState.value = emptyMap()
        result = restoreResult
        saving = false
    }
}

private fun JSONObject.putValue(key: String, value: String?) {
    put(key, value ?: JSONObject.NULL)
}

private fun ScheduleEntry.toJson(): JSONObject = JSONObject()
    .put("custom", custom)
    .put("days", JSONArray(days.map { it.value % 7 }.sorted()))
    .put("time", String.format(Locale.ROOT, "%02d:%02d", time.hour, time.minute))
    .put("text", text)

private fun AutomationForm.toJson(): JSONObject = JSONObject()
    .put("organization", organization)
    .put("name", name)
    .put("prompt", prompt)
    .put("schedule", schedule.toJson())
    .put("zone", zone)
    .put("mode", mode.wire)
    .apply {
        putValue("model", model)
        putValue("project", project)
        putValue("chat", chat)
    }

private fun JSONObject.stringOrNull(key: String): String? = when (val value = opt(key)) {
    is String -> value
    JSONObject.NULL -> null
    else -> value?.toString()
}

private fun automationForm(row: JSONObject): AutomationForm {
    val scheduleRow = row.optJSONObject("schedule")
    val schedule = if (scheduleRow == null) {
        ScheduleEntry.of(row.stringOrNull("schedule_cron"))
    } else {
        val days = buildSet {
            val values = scheduleRow.optJSONArray("days")
            for (index in 0 until (values?.length() ?: 0)) {
                when (val value = values?.opt(index)) {
                    is Number -> value.toInt().let { day ->
                        if (day in 0..6) add(DayOfWeek.of(if (day == 0) 7 else day))
                    }
                    is String -> runCatching { DayOfWeek.valueOf(value.uppercase(Locale.ROOT)) }
                        .getOrNull()?.let(::add)
                }
            }
        }
        val time = runCatching { LocalTime.parse(scheduleRow.optString("time", "00:00")) }
            .getOrDefault(LocalTime.MIDNIGHT)
        ScheduleEntry(scheduleRow.optBoolean("custom"), days, time, scheduleRow.optString("text", ""))
    }
    val mode = when (row.optString("mode", row.optString("target_mode", "new_chat"))) {
        "existing_chat" -> TargetMode.ExistingChat
        else -> TargetMode.NewChat
    }
    return AutomationForm(
        organization = row.optString("organization", row.optString("organization_id", "")),
        name = row.optString("name", ""),
        prompt = row.optString("prompt", ""),
        schedule = schedule,
        zone = row.optString("zone", row.optString("schedule_time_zone", "")),
        mode = mode,
        model = row.stringOrNull("model") ?: row.stringOrNull("new_chat_model_config_id"),
        project = row.stringOrNull("project") ?: row.stringOrNull("project_id"),
        chat = row.stringOrNull("chat") ?: row.stringOrNull("target_chat_id"),
    )
}
