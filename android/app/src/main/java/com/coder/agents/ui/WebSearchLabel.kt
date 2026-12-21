package com.coder.agents.ui

import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import com.coder.agents.R
import com.coder.agents.chats.optional
import com.coder.agents.conversation.stringList
import org.json.JSONObject

internal data class WebSearchLabel(val text: String, val queries: List<String>)

@Composable
internal fun webSearchLabel(
    args: JSONObject?,
    running: Boolean,
    failed: Boolean,
    hasResult: Boolean,
): WebSearchLabel {
    val type = args?.optional("type").orEmpty()
    val url = args?.optional("url")?.trim().orEmpty()
    val opened = type == "open_page" && url.isNotEmpty()
    val finding = type == "find_in_page" && url.isNotEmpty()
    val queries = if (opened || finding) emptyList() else queriesOf(args)
    val objectText = when {
        opened -> url
        finding -> findInPageObject(args, url)
        else -> searchObject(queries)
    }
    val id = when {
        failed ->
            if (opened) R.string.web_search_open_failed else R.string.web_search_search_failed
        running ->
            if (opened) R.string.web_search_open_running else R.string.web_search_search_running
        hasResult ->
            if (opened) R.string.web_search_open_done else R.string.web_search_search_done
        else ->
            if (opened) R.string.web_search_open_unfinished else R.string.web_search_search_unfinished
    }
    return WebSearchLabel(stringResource(id, objectText), queries)
}

@Composable
private fun findInPageObject(args: JSONObject?, url: String): String {
    val pattern = args?.optional("pattern")?.trim().orEmpty()
    return if (pattern.isEmpty()) {
        url
    } else {
        stringResource(R.string.web_search_url_for_pattern, url, pattern)
    }
}

@Composable
private fun searchObject(queries: List<String>): String {
    return if (queries.isEmpty()) {
        stringResource(R.string.web_search_the_web)
    } else {
        stringResource(R.string.web_search_for_queries, queries.joinToString(", "))
    }
}

private fun queriesOf(args: JSONObject?): List<String> {
    val values = args?.stringList("queries") ?: listOf(args?.optional("query").orEmpty().trim())
    return values.filter { it.isNotEmpty() }.distinct()
}
