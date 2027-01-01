package com.coder.agents.ui

import androidx.compose.runtime.Composable
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import com.coder.agents.R
import com.coder.agents.conversation.stringList
import com.coder.agents.wire.optional
import org.json.JSONObject

@Composable
internal fun catalogToolLabel(
    name: String,
    args: JSONObject?,
    result: JSONObject?,
    running: Boolean,
    failed: Boolean,
): String? = when (name) {
    "create_workspace", "start_workspace", "stop_workspace" -> workspaceLabel(name, result, running, failed)
    "request_workspace" -> result?.optJSONObject("workspace")?.takeUnless { failed }?.let {
        stringResource(if (result.optional("outcome") == "attached") R.string.catalog_uses_workspace else R.string.catalog_asked_workspace,
            "${it.optional("owner").orEmpty()}/${it.optional("name").orEmpty()}")
    }
    "read_template" -> {
        val template = result?.optJSONObject("template")
        val title = template?.optional("display_name").orEmpty().ifEmpty { template?.optional("name").orEmpty() }
        when {
            running -> stringResource(R.string.catalog_reading_template)
            title.isEmpty() -> stringResource(R.string.catalog_read_template)
            else -> stringResource(R.string.catalog_read_template_named, title)
        }
    }
    "list_templates" -> {
        val count = result?.optInt("count", listCount(result, "templates")) ?: 0
        if (running || count == 0) stringResource(R.string.catalog_listing_templates)
        else pluralStringResource(R.plurals.catalog_listed_templates, count, count)
    }
    "list_agents" -> {
        val shown = listCount(result, "agents")
        when {
            running -> stringResource(R.string.catalog_listing_agents)
            shown == 0 -> stringResource(R.string.catalog_listed_zero_agents)
            else -> stringResource(R.string.catalog_listed_shown_of_total_agents, shown, result?.optInt("total", shown) ?: shown)
        }
    }
    "list_subagent_models" -> {
        val count = listCount(result, "models")
        if (running) stringResource(R.string.catalog_listing_subagent_models)
        else pluralStringResource(R.plurals.catalog_listed_subagent_models, count, count)
    }
    "read_skill" -> skillLabel(
        args?.optional("name").orEmpty().trim().takeIf { it.isNotEmpty() }
            ?.let { stringResource(R.string.catalog_skill_named, it) }
            ?: stringResource(R.string.catalog_skill),
        running,
    )
    "read_skill_file" -> skillLabel(skillFileLabel(args), running)
    "find_tools" -> findToolsLabel(args, result, running, failed)
    "chat_cleared" -> stringResource(R.string.catalog_context_cleared)
    "chat_summarized" -> when {
        running -> stringResource(R.string.catalog_summarizing)
        (result?.optional("source") ?: "").ifBlank { args?.optional("source") ?: "" } == "manual" ->
            stringResource(R.string.catalog_summarized_manual)
        else -> stringResource(R.string.catalog_summarized)
    }
    "advisor" -> when {
        result?.optional("type") == "limit_reached" -> stringResource(R.string.catalog_advisor_limit_reached)
        running -> stringResource(R.string.catalog_consulting_advisor)
        failed || result?.optional("type") == "error" -> stringResource(R.string.catalog_failed_consult_advisor)
        else -> stringResource(R.string.catalog_consulted_advisor)
    }
    "computer" -> {
        val action = computerAction(args)
        when {
            running && action != "screenshot" -> stringResource(R.string.catalog_using_computer)
            running -> stringResource(R.string.catalog_taking_screenshot)
            action == "key" -> stringResource(R.string.catalog_press_key)
            action != "screenshot" -> humanize(action)
            else -> stringResource(R.string.catalog_screenshot)
        }
    }
    else -> null
}

@Composable
private fun workspaceLabel(name: String, result: JSONObject?, running: Boolean, failed: Boolean): String {
    val workspace = result?.optional("workspace_name").orEmpty()
    val subject = workspace.ifBlank { stringResource(R.string.catalog_workspace) }
    if (running) return stringResource(when (name) {
        "create_workspace" -> R.string.catalog_creating_workspace
        "start_workspace" -> R.string.catalog_starting_workspace
        else -> R.string.catalog_stopping_workspace
    })
    if (result?.optional("error_code") == "INSUFFICIENT_QUOTA") {
        return result.optional("title").orEmpty().trim().ifBlank { stringResource(R.string.catalog_workspace_quota_reached) }
    }
    if (failed) return stringResource(when (name) {
        "create_workspace" -> R.string.catalog_failed_create_workspace
        "start_workspace" -> R.string.catalog_failed_start_workspace
        else -> R.string.catalog_failed_stop_workspace
    }, subject)
    return when {
        name == "start_workspace" -> stringResource(R.string.catalog_started_workspace, subject)
        name == "stop_workspace" -> stringResource(R.string.catalog_stopped_workspace, subject)
        result?.opt("created") == false -> stringResource(R.string.catalog_workspace_already_exists, workspace)
        workspace.isEmpty() -> stringResource(R.string.catalog_created_workspace)
        else -> stringResource(R.string.catalog_created_workspace_named, workspace)
    }
}

private fun listCount(result: JSONObject?, key: String): Int =
    result?.optJSONArray(key)?.length() ?: 0

@Composable
private fun skillFileLabel(args: JSONObject?): String {
    val skill = args?.optional("name").orEmpty()
    val path = args?.optional("path").orEmpty()
    val label = when {
        skill.isNotEmpty() && path.isNotEmpty() -> "$skill/$path"
        skill.isNotEmpty() || path.isNotEmpty() -> skill + path
        else -> stringResource(R.string.catalog_skill_file)
    }
    return label
}

@Composable
private fun skillLabel(label: String, running: Boolean): String =
    if (running) stringResource(R.string.catalog_reading, label)
    else stringResource(R.string.catalog_read, label)

@Composable
private fun findToolsLabel(
    args: JSONObject?,
    result: JSONObject?,
    running: Boolean,
    failed: Boolean,
): String? {
    if (args == null) return null
    val terms = mutableListOf<String>()
    for (key in listOf("queries", "names")) {
        if (!args.has(key)) continue
        terms.addAll(args.stringList(key) ?: return null)
    }
    val suffix = terms.joinToString(", ").let { if (it.isEmpty()) it else ": $it" }
    if (running) return stringResource(R.string.catalog_searching_tools, suffix)
    if (failed) return stringResource(R.string.catalog_failed_search_tools, suffix)
    val names = foundTools(result)?.map { it.name } ?: return null
    return when (names.size) {
        0 -> stringResource(R.string.catalog_no_tools_matched, suffix)
        else -> pluralStringResource(R.plurals.catalog_matched_tools, names.size, names.size, names.joinToString(", "))
    }
}

private fun computerAction(args: JSONObject?): String =
    args?.optional("action").orEmpty().trim().let { if (it == "") "screenshot" else it }

internal fun humanize(name: String): String =
    name.replace(Regex("_+"), " ").trim().let { words ->
        if (words.isEmpty()) name else words.replaceFirstChar { it.uppercase() }
    }
