package com.coder.agents.automations

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.HttpFailure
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

internal data class Edited(
    val ref: AutomationRef,
    val kind: AutomationKind,
    val enabled: Boolean,
    // Needed for access invalidation when a restored edit has no Automation row.
    val owner: String,
    val targetKnown: Boolean = true,
)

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

    data object CannotEdit : SaveResult
    data object MayExist : SaveResult
    data object NotYet : SaveResult
    data object Lost : SaveResult
    data object Gone : SaveResult
    data object Unavailable : SaveResult
}

internal class AutomationEditor(
    private val feed: AutomationFeed,
    private val send: suspend (Request) -> String,
    private val scope: CoroutineScope,
    start: AutomationForm,
    edited: Edited? = null,
) {
    private val initialEdited = edited?.let { current ->
        current.copy(targetKnown = current.targetKnown && start.targetKnown)
    }
    private val initialForm = start.copy(
        targetKnown = start.targetKnown && (initialEdited?.targetKnown ?: true),
    )
    var edited by mutableStateOf(initialEdited)
        private set
    val creating: Boolean = initialEdited == null
    private var starting by mutableStateOf(initialForm)
    private val errorsState = mutableStateOf<Map<FormField, String>>(emptyMap())

    private val formState = mutableStateOf(initialForm)
    var form: AutomationForm
        get() = formState.value
        set(value) {
            val changedFields = editedFields(form, value)
            errorsState.value = errorsState.value.filterKeys { it !in changedFields }
            formState.value = value
        }

    val problems: Map<FormField, FormProblem>
        get() = problemsFor(form, starting, edited)

    val fieldErrors: Map<FormField, String>
        get() = errorsState.value

    var saving by mutableStateOf(false)
        private set

    var unsureCreate by mutableStateOf(false)
        private set

    var result by mutableStateOf<SaveResult?>(null)
        private set

    val changed: Boolean
        get() {
            val current = edited
            return if (current == null) {
                !form.sameSavedValues(starting)
            } else {
                form.changes(starting, current.kind).length() > 0
            }
        }

    fun save() {
        if (saving) return
        val before = starting
        val snapshot = form
        val existing = edited
        if (existing != null && feed.removed(existing.ref)) {
            result = SaveResult.Gone
            return
        }
        val body = if (existing == null) snapshot.createBody() else {
            snapshot.changes(before, existing.kind)
        }
        if (existing == null && snapshot.sameSavedValues(before)) return
        if (existing != null && body.length() == 0) return
        if (problemsFor(snapshot, before, existing).isNotEmpty()) return
        val unsureCreateBefore = unsureCreate
        if (existing == null) unsureCreate = true
        saving = true
        result = null
        errorsState.value = emptyMap()
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                val requests = AutomationRequests(feed.origin,
                    existing?.ref?.organization ?: snapshot.organization)
                val request = if (existing == null) requests.create(body) else requests.edit(existing.ref.id, body)
                val answer = send(request)
                val updated = decodeAutomation(JSONObject(answer)) ?: throw JSONException("Invalid automation")
                saved(existing, snapshot, body, updated)
            } catch (e: CancellationException) {
                throw e
            } catch (e: HttpFailure) {
                result = failed(existing, snapshot, body, e, unsureCreateBefore)
            } catch (_: Exception) {
                result = uncertain(existing, snapshot, body)
            }
        }
        job.invokeOnCompletion { saving = false }
        job.start()
    }

    private fun saved(
        before: Edited?,
        snapshot: AutomationForm,
        sent: JSONObject,
        updated: Automation,
    ) {
        if (before == null) {
            // A create answer is not a list row until the feed has read it again.
            unsureCreate = false
            refreshLater(snapshot.organization)
        } else {
            feed.replace(updated)
        }
        val missing = missingSettings(sent, updated)
        edited = Edited(
            AutomationRef(updated.organizationId, updated.id),
            updated.kind,
            updated.enabled,
            updated.ownerId,
            updated.target !is AutomationTarget.Unknown,
        )
        starting = AutomationForm.of(updated)
        formState.value = reconcileForm(snapshot, sent, updated)
        result = SaveResult.Saved(updated, missing, before?.enabled == true && !updated.enabled)
    }

    // Keep local values only for fields included in the request. Other fields
    // may have changed on the server while the answer was lost.
    private fun reconcileForm(
        snapshot: AutomationForm,
        sent: JSONObject,
        updated: Automation,
    ): AutomationForm {
        val server = AutomationForm.of(updated)
        val mode = if (sent.has("target_mode")) snapshot.mode else server.mode
        return snapshot.copy(
            organization = if (sent.has("organization_id")) snapshot.organization else server.organization,
            name = if (sent.has("name")) snapshot.name else server.name,
            prompt = if (sent.has("prompt")) snapshot.prompt else server.prompt,
            schedule = if (sent.has("schedule_cron")) snapshot.schedule else server.schedule,
            zone = if (sent.has("schedule_time_zone")) snapshot.zone else server.zone,
            mode = mode,
            model = if (mode == TargetMode.NewChat) {
                if (sent.has("new_chat_model_config_id")) snapshot.model else server.model
            } else snapshot.model,
            project = if (mode == TargetMode.NewChat) {
                if (sent.has("project_id")) snapshot.project else server.project
            } else snapshot.project,
            chat = if (mode == TargetMode.ExistingChat) {
                if (sent.has("target_chat_id")) snapshot.chat else server.chat
            } else snapshot.chat,
            chatTitle = if (mode == TargetMode.ExistingChat) {
                server.chatTitle ?: snapshot.chatTitle
            } else {
                null
            },
            targetKnown = updated.target !is AutomationTarget.Unknown,
        )
    }

    private fun refreshLater(organization: String) {
        scope.launch {
            try {
                feed.reload(organization)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // The save result remains valid when the list cannot refresh.
            }
        }
    }

    private fun editableFields(
        snapshot: AutomationForm,
        current: Edited?,
    ): Set<FormField> = when (current?.kind ?: AutomationKind.Schedule) {
        AutomationKind.Schedule -> buildSet {
            add(FormField.Organization)
            add(FormField.Name)
            add(FormField.Prompt)
            add(FormField.Schedule)
            add(FormField.Zone)
            if (snapshot.targetKnown && current?.targetKnown != false) {
                when (snapshot.mode) {
                    TargetMode.NewChat -> {
                        add(FormField.Model)
                        add(FormField.Project)
                    }
                    TargetMode.ExistingChat -> add(FormField.Chat)
                }
            }
        }
        AutomationKind.Event, AutomationKind.Unknown -> setOf(FormField.Name, FormField.Prompt)
    }

    private fun problemsFor(
        snapshot: AutomationForm,
        before: AutomationForm,
        current: Edited?,
    ): Map<FormField, FormProblem> {
        val all = snapshot.problems(current?.kind ?: AutomationKind.Schedule)
        if (current == null) return all
        val sent = snapshot.changes(before, current.kind)
        val fields = mutableSetOf<FormField>()
        for (key in sent.keys()) {
            FormField.entries.firstOrNull { it.wire == key }?.let(fields::add)
        }
        if (sent.has("target_mode") || sent.has("new_chat_model_config_id") ||
            sent.has("project_id") || sent.has("target_chat_id")) {
            when (snapshot.mode) {
                TargetMode.NewChat -> {
                    fields += FormField.Model
                    fields += FormField.Project
                }
                TargetMode.ExistingChat -> fields += FormField.Chat
            }
        }
        return all.filterKeys { it in fields }
    }

    private fun validationFailure(
        snapshot: AutomationForm,
        before: Edited?,
        failure: HttpFailure,
    ): SaveResult? {
        val available = editableFields(snapshot, before).let { fields ->
            if (before == null) fields else fields - FormField.Organization
        }
        val mapped = mutableMapOf<FormField, String>()
        val rest = mutableListOf<String>()
        for ((wire, detail) in failure.fields) {
            val field = FormField.entries.firstOrNull { it.wire == wire }
            if (field != null && field in available) {
                mapped[field] = detail
            } else if (detail.isNotBlank()) {
                rest += detail
            }
        }
        errorsState.value = mapped
        if (rest.isEmpty() && failure.fields.isNotEmpty()) return null
        val detail = rest.joinToString("\n").ifEmpty { failure.detail }
        return SaveResult.NotSaved(failure.apiMessage, detail)
    }

    private fun forgetAccess(edited: Edited) {
        feed.forgetAccess(feed.pair(edited.owner, edited.ref.organization))
    }

    private suspend fun failed(
        before: Edited?,
        snapshot: AutomationForm,
        sent: JSONObject,
        failure: HttpFailure,
        unsureCreateBefore: Boolean,
    ): SaveResult? {
        if (before == null && failure.status in 400..499) unsureCreate = unsureCreateBefore
        if (failure.status == 403 && before != null) forgetAccess(before)
        if (failure.status == 400 && (failure.validations > 0 || failure.fields.isNotEmpty())) {
            if (before != null && !sent.has("enabled") && failure.fields.containsKey("enabled")) {
                return SaveResult.CannotEdit
            }
            return validationFailure(snapshot, before, failure)
        }
        if (failure.status !in 400..499) return uncertain(before, snapshot, sent)
        if (before == null && failure.status == 404) return SaveResult.Unavailable
        if (before != null) {
            val found = readAutomationAgain(feed, before.ref)
            if (found != null) feed.applyAutomationFound(before.ref, found)
            if (failure.status == 404) {
                return when (found) {
                    AutomationFeed.Found.Deleted -> SaveResult.Gone
                    AutomationFeed.Found.Unavailable -> SaveResult.Unavailable
                    null -> SaveResult.Lost
                    is AutomationFeed.Found.Row -> SaveResult.NotSaved(failure.apiMessage, failure.detail)
                }
            }
        }
        return SaveResult.NotSaved(failure.apiMessage, failure.detail)
    }

    private suspend fun uncertain(
        before: Edited?,
        snapshot: AutomationForm,
        sent: JSONObject,
    ): SaveResult {
        if (before == null) {
            refreshLater(snapshot.organization)
            return SaveResult.MayExist
        }
        val found = readAutomationAgain(feed, before.ref) ?: return SaveResult.Lost
        if (found == AutomationFeed.Found.Deleted) {
            feed.applyAutomationFound(before.ref, found)
            return SaveResult.Gone
        }
        if (found == AutomationFeed.Found.Unavailable) return SaveResult.Unavailable
        val updated = (found as AutomationFeed.Found.Row).automation
        feed.applyAutomationFound(before.ref, found)
        val missing = missingSettings(sent, updated)
        edited = Edited(
            AutomationRef(updated.organizationId, updated.id),
            updated.kind,
            updated.enabled,
            updated.ownerId,
            updated.target !is AutomationTarget.Unknown,
        )
        starting = AutomationForm.of(updated)
        formState.value = reconcileForm(snapshot, sent, updated)
        if (missing.isNotEmpty()) return SaveResult.NotYet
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

    fun saved(): String? {
        if (result is SaveResult.Saved) return null
        val originalRow = edited?.let { current ->
            JSONObject()
                .put("organization", current.ref.organization)
                .put("id", current.ref.id)
                .put("kind", current.kind.name)
                .put("enabled", current.enabled)
                .put("owner", current.owner)
                .put("targetKnown", current.targetKnown)
        } ?: JSONObject.NULL
        return JSONObject()
            .put("form", form.toJson())
            .put("initial", starting.toJson())
            .put("original", originalRow)
            .put("unsureCreate", unsureCreate)
            .toString()
    }

    companion object {
        fun restore(
            text: String,
            feed: AutomationFeed,
            send: suspend (Request) -> String,
            scope: CoroutineScope,
        ): AutomationEditor? = try {
            val saved = JSONObject(text)
            val restored = automationForm(saved.getJSONObject("form"))
            val initial = saved.optJSONObject("initial")?.let(::automationForm) ?: restored
            val originalRow = saved.optJSONObject("original")
            val current = originalRow?.let { row ->
                val ref = AutomationRef(row.getString("organization"), row.getString("id"))
                val kind = AutomationKind.entries.firstOrNull { it.name == row.getString("kind") }
                    ?: throw JSONException("Invalid automation kind")
                val owner = row.getString("owner")
                Edited(ref, kind, row.getBoolean("enabled"), owner, row.optBoolean("targetKnown", true))
            }
            val targetKnown = restored.targetKnown && initial.targetKnown && (current?.targetKnown ?: true)
            val editor = AutomationEditor(
                feed, send, scope, restored.copy(targetKnown = targetKnown), current,
            )
            editor.starting = initial.copy(targetKnown = initial.targetKnown && targetKnown)
            if (editor.creating && saved.optBoolean("unsureCreate", false)) {
                editor.unsureCreate = true
                editor.result = SaveResult.MayExist
            }
            if (current != null && feed.removed(current.ref)) editor.result = SaveResult.Gone
            editor
        } catch (_: Exception) {
            null
        }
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
    .put("targetKnown", targetKnown)
    .apply {
        putValue("model", model)
        putValue("project", project)
        putValue("chat", chat)
        putValue("chatTitle", chatTitle)
    }

private fun JSONObject.stringOrNull(key: String): String? = when (val value = opt(key)) {
    is String -> value
    JSONObject.NULL -> null
    else -> value?.toString()
}

private fun automationForm(row: JSONObject): AutomationForm {
    val scheduleRow = row.optJSONObject("schedule")
    val schedule = if (scheduleRow == null) {
        ScheduleEntry.of(null)
    } else {
        val days = buildSet {
            val values = scheduleRow.optJSONArray("days")
            for (index in 0 until (values?.length() ?: 0)) {
                (values?.opt(index) as? Number)?.toInt()?.let { day ->
                    if (day in 0..6) add(DayOfWeek.of(if (day == 0) 7 else day))
                }
            }
        }
        val time = runCatching { LocalTime.parse(scheduleRow.optString("time", "00:00")) }
            .getOrDefault(LocalTime.MIDNIGHT)
        ScheduleEntry(scheduleRow.optBoolean("custom"), days, time, scheduleRow.optString("text", ""))
    }
    val mode = when (row.optString("mode", "new_chat")) {
        "existing_chat" -> TargetMode.ExistingChat
        else -> TargetMode.NewChat
    }
    val chat = row.stringOrNull("chat")
    return AutomationForm(
        organization = row.optString("organization", ""),
        name = row.optString("name", ""),
        prompt = row.optString("prompt", ""),
        schedule = schedule,
        zone = row.optString("zone", ""),
        mode = mode,
        model = row.stringOrNull("model"),
        project = row.stringOrNull("project"),
        chat = chat,
        chatTitle = if (chat.isNullOrBlank()) null else row.stringOrNull("chatTitle"),
        targetKnown = row.optBoolean("targetKnown", true),
    )
}

private fun AutomationForm.sameSavedValues(other: AutomationForm): Boolean =
    copy(chatTitle = null) == other.copy(chatTitle = null)
