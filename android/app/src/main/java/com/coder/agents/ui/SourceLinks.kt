package com.coder.agents.ui

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.SourceLink
import com.coder.agents.ui.theme.CoderTheme
import org.json.JSONObject

@Composable
internal fun Sources(sources: List<SourceLink>) {
    var expanded by remember { mutableStateOf(false) }
    val context = LocalContext.current
    Box {
        AssistChip(onClick = { expanded = true }, label = {
            Text(stringResource(R.string.web_sources, sources.size), style = CoderTheme.type.caption)
        })
        AgentMenu(expanded, onDismissRequest = { expanded = false }, modifier = Modifier.widthIn(max = 320.dp)) {
            for (source in sources) {
                DropdownMenuItem(
                    enabled = source.href != null,
                    text = {
                        Column(Modifier.padding(vertical = 6.dp)) {
                            Text(source.label, style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentPrimary)
                            Text(source.href?.host ?: source.url, style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
                        }
                    },
                    trailingIcon = if (source.href == null) null else { { ExternalIcon() } },
                    onClick = {
                        expanded = false
                        context.openWebLink(source.href)
                    },
                )
            }
        }
    }
}

@Composable
internal fun WebSearch(pages: List<SourceLink>, args: JSONObject?, running: Boolean, failed: Boolean, hasResult: Boolean, error: String?) {
    val label = webSearchLabel(args, running, failed, hasResult)
    val count = if (pages.isNotEmpty()) pluralStringResource(R.plurals.web_search_pages, pages.size, pages.size) else null
    val body: (@Composable () -> Unit)? = if (label.queries.isEmpty() && pages.isEmpty() && !failed) null else {
        {
            Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                if (failed) Text(error ?: stringResource(R.string.web_search_failed), style = CoderTheme.type.bodySmall,
                    color = CoderTheme.colors.contentDestructive)
                for (query in label.queries) Text(query, style = CoderTheme.type.listSupporting, color = CoderTheme.colors.contentSecondary)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    val context = LocalContext.current
                    for (page in pages) {
                        if (page.href == null) Text(page.label, style = CoderTheme.type.caption)
                        else AssistChip(
                            onClick = { context.openWebLink(page.href) },
                            label = { Text(page.label, style = CoderTheme.type.caption, maxLines = 2, overflow = TextOverflow.Ellipsis) },
                            trailingIcon = { ExternalIcon() },
                        )
                    }
                }
            }
        }
    }
    ToolCard(label.text, null, running, failed,
        initiallyExpanded = false, secondaryLabel = count, leadingIcon = { ToolIcon("web_search", running) }, content = body)
}

@Composable
private fun ExternalIcon() {
    Icon(painterResource(R.drawable.ic_external), null, Modifier.size(16.dp), tint = CoderTheme.colors.contentSecondary)
}
