package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.DateTimeException
import java.time.DayOfWeek
import java.time.LocalTime
import java.time.ZoneId
import java.util.Locale
import kotlinx.coroutines.CancellationException
import org.json.JSONObject

private const val hourMillis = 3_600_000L
private const val maxAutostopMillis = 30L * 24 * hourMillis
private val timeZonePrefix = Regex("""^CRON_TZ=(\S+)\s+""")
internal val weekdays = DayOfWeek.entries.toSet() - DayOfWeek.SATURDAY - DayOfWeek.SUNDAY
private val dayNames = listOf("SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT")

internal fun cronDayExpression(days: Set<DayOfWeek>): String {
    val cronDays = days.map { it.value % 7 }.sorted()
    return when (cronDays) {
        (0..6).toList() -> "*"
        (1..5).toList() -> "1-5"
        else -> cronDays.joinToString(",")
    }
}

// What the schedule form needs of a template.
internal data class TemplateSchedule(
    val autostart: Boolean,
    val autostop: Boolean,
    val days: Set<DayOfWeek>,
    val defaultTtl: Long,
    val activityBump: Long,
)

internal fun decodeTemplateSchedule(body: String): TemplateSchedule {
    val row = JSONObject(body)
    val days = row.optJSONObject("autostart_requirement")?.optJSONArray("days_of_week")
    return TemplateSchedule(
        autostart = row.optBoolean("allow_user_autostart"),
        autostop = row.optBoolean("allow_user_autostop"),
        days = if (days == null) DayOfWeek.entries.toSet() else {
            val names = List(days.length()) { days.optString(it).uppercase(Locale.ROOT) }
            DayOfWeek.entries.filter { it.name in names }.toSet()
        },
        defaultTtl = row.optLong("default_ttl_ms"),
        activityBump = row.optLong("activity_bump_ms"),
    )
}

internal data class AutostartForm(
    val on: Boolean = false,
    val days: Set<DayOfWeek> = emptySet(),
    val time: LocalTime? = null,
    val zone: String = "",
) {
    // formValuesToAutostartRequest (formToRequest.ts:4-60). An empty schedule
    // turns autostart off.
    val schedule: String
        get() {
            if (!on || time == null) return ""
            return String.format(Locale.ROOT, "CRON_TZ=%s %02d %02d * * %s",
                zone, time.minute, time.hour, cronDayExpression(days))
        }

    companion object {
        // defaultSchedule (schedule.ts:51-62), without days the template blocks.
        fun default(template: TemplateSchedule, zone: String) = AutostartForm(true,
            weekdays.intersect(template.days),
            LocalTime.of(9, 30), zone)
    }
}

// transformSchedule (schedule.ts:64-91). The form holds one time a day, so a
// schedule with more, which only the API can set, leaves the time empty.
internal fun parseAutostart(schedule: String?): AutostartForm {
    if (schedule.isNullOrBlank()) return AutostartForm()
    val zone = timeZonePrefix.find(schedule)
    // The server reads a schedule without a zone as UTC (cron.go parse).
    val fields = schedule.removePrefix(zone?.value.orEmpty()).trim().split(Regex("\\s+"))
    val minute = fields.getOrNull(0)?.toIntOrNull()?.takeIf { it in 0..59 }
    val hour = fields.getOrNull(1)?.toIntOrNull()?.takeIf { it in 0..23 }
    return AutostartForm(true, cronDays(fields.getOrNull(4).orEmpty()),
        if (minute == null || hour == null) null else LocalTime.of(hour, minute), zone?.groupValues?.get(1) ?: "UTC")
}

internal fun cronDays(field: String): Set<DayOfWeek> = buildSet {
    for (part in field.split(',')) {
        val (range, step) = part.split('/').let { it[0] to (it.getOrElse(1) { "1" }.toIntOrNull() ?: return emptySet()) }
        val ends = if (range == "*" || range == "?") listOf(0, 6) else range.split('-').map { cronDay(it) ?: return emptySet() }
        if (step < 1) return emptySet()
        // A step after a single day runs to the end of the week.
        val last = if (ends.size == 1 && '/' in part) 6 else ends.last()
        for (day in ends.first()..last step step) add(DayOfWeek.of(if (day == 0) 7 else day))
    }
}

internal fun cronDay(text: String): Int? =
    text.toIntOrNull()?.takeIf { it in 0..6 } ?: dayNames.indexOf(text.uppercase(Locale.ROOT)).takeIf { it >= 0 }

// The hours stay as typed. The web rounds them to whole hours, which would
// show 90 minutes as 2 hours.
internal data class AutostopForm(val on: Boolean = false, val hours: String = "") {
    val ttl: Long?
        get() = if (!on) null else hours.replace(',', '.').toBigDecimalOrNull()
            ?.multiply(BigDecimal(hourMillis))?.setScale(0, RoundingMode.HALF_UP)
            // Past any limit the exact number no longer matters.
            ?.min(BigDecimal(Long.MAX_VALUE))?.toLong()

    companion object {
        fun of(ttl: Long?) = if (ttl == null || ttl <= 0) AutostopForm() else AutostopForm(true, hoursText(ttl))
    }
}

private fun hoursText(ttl: Long) = BigDecimal(ttl).divide(BigDecimal(hourMillis), 2, RoundingMode.HALF_UP)
    .stripTrailingZeros().toPlainString()

internal enum class ScheduleProblem { Time, Days, Hours, TooManyHours }

// validationSchema (WorkspaceScheduleForm.tsx:66-154).
internal val AutostartForm.problem get() = when {
    !on -> null
    time == null -> ScheduleProblem.Time
    days.isEmpty() -> ScheduleProblem.Days
    else -> null
}

// The server's minimum is a minute.
internal val AutostopForm.problem get() = when {
    !on -> null
    (ttl ?: 0) < 60_000 -> ScheduleProblem.Hours
    ttl!! > maxAutostopMillis -> ScheduleProblem.TooManyHours
    else -> null
}

// The tz database's names, which the server reads. Android also lists old Java
// names such as ACT and SystemV/PST8, which the server refuses.
internal fun scheduleZones(all: Set<String> = ZoneId.getAvailableZoneIds()): List<String> =
    all.filter { (it !in ZoneId.SHORT_IDS || it in tzShortNames) && !it.startsWith("SystemV/") }.sorted()

private val tzShortNames = setOf("EST", "HST", "MST")

internal fun phoneZone() = try {
    ZoneId.systemDefault().id.takeIf { it in scheduleZones() }
} catch (_: DateTimeException) {
    null
} ?: "UTC"

// WorkspaceSchedulePage.tsx (DECISIONS P78). Each open starts from the row.
internal class ScheduleModel(private val builds: WorkspaceBuilds, private val row: Workspace,
    private val zone: String = phoneZone()) {
    private var savedStart by mutableStateOf(parseAutostart(row.autostartSchedule))
    private var savedStop by mutableStateOf(AutostopForm.of(row.ttl))
    var autostart by mutableStateOf(savedStart)
    var autostop by mutableStateOf(savedStop)
    var template by mutableStateOf<TemplateSchedule?>(null)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    var saving by mutableStateOf(false)
        private set
    var saveError by mutableStateOf<Exception?>(null)
        private set
    var saved by mutableStateOf<Saved?>(null)
        private set

    private val startChanged get() = autostart != savedStart
    private val stopChanged get() = autostop != savedStop

    // A part that did not change is not sent, so it cannot be wrong.
    val startProblem get() = autostart.problem.takeIf { startChanged }
    val stopProblem get() = autostop.problem.takeIf { stopChanged }
    val canSave get() = !saving && template != null && (startChanged || stopChanged) && startProblem == null && stopProblem == null

    suspend fun load() {
        failure = null
        try {
            template = builds.templateSchedule(row)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = e
        }
    }

    fun setAutostart(on: Boolean) {
        val template = template ?: return
        autostart = if (on) AutostartForm.default(template, zone) else AutostartForm()
    }

    fun setAutostop(on: Boolean) {
        val template = template ?: return
        autostop = if (on) AutostopForm(true, AutostopForm.of(template.defaultTtl).hours) else AutostopForm()
    }

    // Sends only the parts that changed. After a failure, a part that was
    // saved is not sent again.
    suspend fun save(show: ((Workspace) -> Workspace) -> Unit) {
        if (!canSave) return
        saving = true
        saveError = null
        val start = autostart
        val stop = autostop
        val restart = stopChanged && stop.on
        try {
            if (startChanged) {
                builds.setAutostart(row.id, start.schedule)
                savedStart = start
                show { it.copy(autostartSchedule = start.schedule.ifEmpty { null }) }
            }
            if (stopChanged) {
                val ttl = stop.ttl
                builds.setAutostop(row.id, ttl)
                savedStop = stop
                // Without autostop the server leaves a running build only the
                // template's own deadline (putWorkspaceTTL).
                show { if (ttl != null) it.copy(ttl = ttl) else it.copy(ttl = null).withDeadline(it.build.maxDeadline) }
            }
            saved = Saved(restart)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            saveError = e
        } finally {
            saving = false
        }
    }

    // A running build keeps its stop time when the hours change, so only a
    // restart applies them at once (WorkspaceSchedulePage.tsx:150-168).
    class Saved(val needsRestart: Boolean)
}
