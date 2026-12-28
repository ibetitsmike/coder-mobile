package com.coder.agents.automations

import com.coder.agents.workspaces.cronDayExpression
import com.coder.agents.workspaces.weekdays
import java.time.DayOfWeek
import java.time.LocalTime
import org.json.JSONObject

internal data class ScheduleEntry(
    val custom: Boolean,
    val days: Set<DayOfWeek>,
    val time: LocalTime,
    val text: String,
) {
    val cron: String
        get() = if (custom) {
            text.trim().split(Regex("\\s+")).joinToString(" ")
        } else {
            "${time.minute} ${time.hour} * * ${cronDayExpression(days)}"
        }

    companion object {
        fun of(cron: String?): ScheduleEntry {
            val form = scheduleForm(cron)
            return if (form == null) {
                ScheduleEntry(true, emptySet(), LocalTime.MIDNIGHT, cron.orEmpty())
            } else {
                ScheduleEntry(false, form.first, form.second, "")
            }
        }
    }
}

internal enum class TargetMode(val wire: String) {
    NewChat("new_chat"),
    ExistingChat("existing_chat"),
}

internal data class AutomationForm(
    val organization: String,
    val name: String = "",
    val prompt: String = "",
    val schedule: ScheduleEntry = ScheduleEntry.of(null),
    val zone: String = "",
    val mode: TargetMode = TargetMode.NewChat,
    val model: String? = null,
    val project: String? = null,
    val chat: String? = null,
    val chatTitle: String? = null,
    val targetKnown: Boolean = true,
) {
    fun inOrganization(id: String): AutomationForm =
        if (id == organization) this else copy(
            organization = id,
            model = null,
            project = null,
            chat = null,
            chatTitle = null,
        )

    fun withChat(id: String?, title: String? = null): AutomationForm = copy(
        chat = id,
        chatTitle = if (id.isNullOrBlank()) null else title,
    )

    companion object {
        const val nameMax = 128
        const val promptMax = 131_072

        fun new(organization: String, zone: String): AutomationForm = AutomationForm(
            organization = organization,
            schedule = ScheduleEntry(false, weekdays, LocalTime.of(9, 0), ""),
            zone = zone,
        )

        fun of(automation: Automation): AutomationForm {
            val target = automation.target
            val existingChat = target as? AutomationTarget.ExistingChat
            return AutomationForm(
                organization = automation.organizationId,
                name = automation.name,
                prompt = automation.prompt,
                schedule = ScheduleEntry.of(automation.cron),
                zone = automation.zone.orEmpty(),
                mode = when (target) {
                    is AutomationTarget.ExistingChat -> TargetMode.ExistingChat
                    else -> TargetMode.NewChat
                },
                model = (target as? AutomationTarget.NewChat)?.model,
                project = (target as? AutomationTarget.NewChat)?.project,
                chat = existingChat?.id,
                chatTitle = existingChat?.takeIf { it.readable && !it.id.isNullOrBlank() }?.title,
                targetKnown = target !is AutomationTarget.Unknown,
            )
        }
    }
}

internal enum class FormField(val wire: String) {
    Organization("organization_id"),
    Name("name"),
    Prompt("prompt"),
    Schedule("schedule_cron"),
    Zone("schedule_time_zone"),
    Model("new_chat_model_config_id"),
    Project("project_id"),
    Chat("target_chat_id"),
}

internal enum class FormProblem {
    NameMissing,
    NameLong,
    PromptMissing,
    PromptLong,
    ZeroCharacter,
    DaysMissing,
    FiveFields,
    ZoneMissing,
    ModelMissing,
    ChatMissing,
    OrganizationMissing,
}

private fun normalizedCron(value: String?): String = value.orEmpty().trim()
    .split(Regex("\\s+")).joinToString(" ")

private fun JSONObject.value(key: String): String? = when (val value = opt(key)) {
    is String -> value
    JSONObject.NULL -> null
    else -> value?.toString()
}

private fun JSONObject.putValue(key: String, value: String?) {
    put(key, value ?: JSONObject.NULL)
}

internal fun AutomationForm.problems(kind: AutomationKind): Map<FormField, FormProblem> {
    val result = mutableMapOf<FormField, FormProblem>()
    val trimmedName = name.trim()
    when {
        trimmedName.isEmpty() -> result[FormField.Name] = FormProblem.NameMissing
        trimmedName.codePointCount(0, trimmedName.length) > AutomationForm.nameMax ->
            result[FormField.Name] = FormProblem.NameLong
        '\u0000' in name -> result[FormField.Name] = FormProblem.ZeroCharacter
    }
    when {
        prompt.isBlank() -> result[FormField.Prompt] = FormProblem.PromptMissing
        '\u0000' in prompt -> result[FormField.Prompt] = FormProblem.ZeroCharacter
        prompt.toByteArray(Charsets.UTF_8).size > AutomationForm.promptMax ->
            result[FormField.Prompt] = FormProblem.PromptLong
    }
    // Events and unknown kinds do not expose the schedule or target editor.
    if (kind != AutomationKind.Schedule) return result

    if (organization.isBlank()) result[FormField.Organization] = FormProblem.OrganizationMissing
    if (schedule.custom) {
        val fields = schedule.cron.trim().split(Regex("\\s+"))
        if (fields.size != 5 || fields.any { it.isEmpty() }) {
            result[FormField.Schedule] = FormProblem.FiveFields
        }
    } else if (schedule.days.isEmpty()) {
        result[FormField.Schedule] = FormProblem.DaysMissing
    }
    if (zone.isBlank()) result[FormField.Zone] = FormProblem.ZoneMissing
    if (!targetKnown) return result
    when (mode) {
        TargetMode.NewChat -> if (model.isNullOrBlank()) {
            result[FormField.Model] = FormProblem.ModelMissing
        }
        TargetMode.ExistingChat -> if (chat.isNullOrBlank()) {
            result[FormField.Chat] = FormProblem.ChatMissing
        }
    }
    return result
}

internal fun AutomationForm.createBody(): JSONObject {
    val body = JSONObject()
        .put("name", name.trim())
        .put("prompt", prompt)
    if (targetKnown) {
        body.put("target_mode", mode.wire)
        when (mode) {
            TargetMode.NewChat -> {
                body.putValue("new_chat_model_config_id", model)
                body.putValue("project_id", project)
            }
            TargetMode.ExistingChat -> body.putValue("target_chat_id", chat)
        }
    }
    return body
        .put("schedule_cron", schedule.cron)
        .put("schedule_time_zone", zone)
}

internal fun AutomationForm.changes(original: AutomationForm, kind: AutomationKind): JSONObject {
    val body = JSONObject()
    if (name.trim() != original.name.trim()) body.put("name", name.trim())
    if (prompt != original.prompt) body.put("prompt", prompt)
    // Events and unknown kinds have no schedule or target settings to edit.
    if (kind != AutomationKind.Schedule) return body

    if (schedule.cron != original.schedule.cron) body.put("schedule_cron", schedule.cron)
    if (zone != original.zone) body.put("schedule_time_zone", zone)
    if (targetKnown && original.targetKnown) {
        val targetChanged = mode != original.mode || when (mode) {
            TargetMode.NewChat -> model != original.model || project != original.project
            TargetMode.ExistingChat -> chat != original.chat
        }
        if (targetChanged) {
            body.put("target_mode", mode.wire)
            when (mode) {
                TargetMode.NewChat -> {
                    body.putValue("new_chat_model_config_id", model)
                    body.putValue("project_id", project)
                }
                TargetMode.ExistingChat -> body.putValue("target_chat_id", chat)
            }
        }
    }
    return body
}

internal fun missingSettings(sent: JSONObject, answer: Automation): Set<FormField> {
    val missing = mutableSetOf<FormField>()
    val newTarget = answer.target as? AutomationTarget.NewChat
    val existingTarget = answer.target as? AutomationTarget.ExistingChat
    for (key in sent.keys()) {
        val value = sent.value(key)
        when (key) {
            "name" -> if (value.orEmpty().trim() != answer.name.trim()) missing += FormField.Name
            "prompt" -> if (value.orEmpty() != answer.prompt) missing += FormField.Prompt
            "schedule_cron" -> if (normalizedCron(value) != normalizedCron(answer.cron)) {
                missing += FormField.Schedule
            }
            "schedule_time_zone" -> if (value.orEmpty() != answer.zone.orEmpty()) missing += FormField.Zone
            "new_chat_model_config_id" -> if (value.orEmpty() != newTarget?.model.orEmpty()) {
                missing += FormField.Model
            }
            "project_id" -> if (value.orEmpty() != newTarget?.project.orEmpty()) {
                missing += FormField.Project
            }
            "target_chat_id" -> if (value.orEmpty() != existingTarget?.id.orEmpty()) {
                missing += FormField.Chat
            }
        }
    }
    return missing
}
