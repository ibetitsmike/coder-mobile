package com.coder.agents.conversation

import com.coder.agents.wire.optional
import org.json.JSONArray
import org.json.JSONObject

// "Debug with Coder Agents" (workspaceBuildDebug.ts). The texts match the web's byte for byte.

/** The web's limit. The server sends the file uncut on every turn. */
internal const val debugLogsBytes = 128 * 1024
/** The job's error has no limit on the server. Terraform puts the summary first. */
private const val jobErrorBytes = 8 * 1024
private const val omitted = "[earlier output omitted to fit the attachment size limit]\n"

/** What came of opening New chat for a failed build. */
internal sealed interface BuildDebug {
    data object Loading : BuildDebug
    data object Ready : BuildDebug
    data class Unavailable(val message: String?) : BuildDebug
    data class NotFailed(val number: Long, val workspace: String, val status: String) : BuildDebug
}

private val JSONObject.debugWorkspace get() = "${getString("workspace_owner_name")}/${getString("workspace_name")}"

internal fun buildNotFailed(build: JSONObject): BuildDebug.NotFailed? {
    val status = build.getJSONObject("job").getString("status")
    return if (status == "failed") null else BuildDebug.NotFailed(build.getLong("build_number"), build.debugWorkspace, status)
}

internal fun buildDebugDraft(build: JSONObject, logs: JSONArray): ComposerDraft {
    val name = "workspace-build-logs-${build.debugWorkspace.replace('/', '-')}-${build.getLong("build_number")}.txt"
    return ComposerDraft(buildDebugPrompt(build), files = listOf(textAttachment(name, buildDebugLogs(build, logs)).copy(deferred = true)))
}

internal fun buildDebugPrompt(build: JSONObject): String {
    val transition = build.getString("transition")
    return "Workspace ${build.debugWorkspace} failed to $transition. Review the attached log information, " +
        "determine why the workspace failed to $transition, and what resolving action the user can take. " +
        "Respond with a 2-3 sentence summary of what the problem is and the action the user can take. " +
        "Be concise, and keep it at a 15-year-old level. Do not start a new workspace."
}

/** The build's facts, then as much of the newest log output as fits. */
internal fun buildDebugLogs(build: JSONObject, logs: JSONArray): String {
    val job = build.getJSONObject("job")
    val header = buildString {
        appendLine("Workspace: ${build.debugWorkspace}")
        appendLine("Template version: ${build.getString("template_version_name")}")
        appendLine("Build: #${build.getLong("build_number")} (${build.getString("transition")}, reason: ${build.getString("reason")})")
        appendLine("Build status: ${build.getString("status")}")
        job.optional("error_code")?.takeIf { it.isNotEmpty() }?.let { appendLine("Job error code: $it") }
        job.optional("error")?.takeIf { it.isNotEmpty() }?.let {
            val error = it.utf8Head(jobErrorBytes)
            appendLine("Job error: $error${if (error.length < it.length) " (error truncated)" else ""}")
        }
        if (job.optBoolean("logs_overflowed")) {
            appendLine("Note: the build hit the provisioner log limit, so the end of the log is missing.")
        }
        appendLine("\nBuild logs:")
    }
    val body = buildString {
        var stage: String? = null
        for (index in 0 until logs.length()) {
            val log = logs.getJSONObject(index)
            val next = log.getString("stage")
            if (next != stage) appendLine("\n=== $next (${log.getString("created_at")}) ===")
            stage = next
            appendLine("[${log.getString("log_level")}] ${log.getString("output")}")
        }
        if (logs.length() == 0) appendLine("(no build logs were recorded)")
    }
    val budget = debugLogsBytes - header.toByteArray().size
    return header + if (body.toByteArray().size <= budget) body else omitted + body.utf8Tail(budget - omitted.length)
}

private fun Byte.continues() = toInt() and 0xC0 == 0x80

/** Whole characters only, as is the tail. */
internal fun String.utf8Head(limit: Int): String {
    val bytes = toByteArray()
    if (bytes.size <= limit) return this
    var end = limit
    while (end > 0 && bytes[end].continues()) end--
    return String(bytes, 0, end)
}

internal fun String.utf8Tail(limit: Int): String {
    val bytes = toByteArray()
    if (bytes.size <= limit) return this
    var start = bytes.size - limit
    while (start < bytes.size && bytes[start].continues()) start++
    return String(bytes, start, bytes.size - start)
}
