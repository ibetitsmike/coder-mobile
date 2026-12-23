package com.coder.agents.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.McpServer
import com.coder.agents.conversation.array
import com.coder.agents.conversation.owning
import com.coder.agents.ui.theme.CoderTheme
import org.json.JSONObject

internal data class FoundTool(val name: String, val description: String)

/** The tools a find_tools call matched, or null when the result is not a list of tools (Tool.tsx parseFindToolsMatches). */
internal fun foundTools(result: JSONObject?): List<FoundTool>? {
    val matches = result?.array("matches") ?: return null
    return List(matches.length()) {
        val item = matches.optJSONObject(it) ?: return null
        FoundTool(item.opt("name") as? String ?: return null, (item.opt("description") as? String ?: return null).trim())
    }
}

/** Each tool with its server's icon, name and description (FindToolsTool.tsx). */
@Composable
internal fun FoundTools(tools: List<FoundTool>, servers: List<McpServer>) {
    val margin = if (LocalInsideReceipt.current) 0.dp else 12.dp
    Column(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
        tools.forEachIndexed { index, tool ->
            key(index) { FoundToolRow(tool, servers.owning(tool.name), Modifier.padding(horizontal = margin)) }
        }
    }
}

private const val previewLines = 3
private val whitespace = Regex("\\s+")

@Composable
private fun FoundToolRow(tool: FoundTool, server: McpServer?, modifier: Modifier) {
    val type = CoderTheme.type
    var expanded by rememberSaveable { mutableStateOf(false) }
    var long by remember { mutableStateOf(false) }
    // A preview without the paragraph breaks shows more of the text.
    val preview = remember(tool.description) { tool.description.replace(whitespace, " ") }
    val action = stringResource(if (expanded) R.string.found_tool_less else R.string.found_tool_more)
    Row(
        Modifier.fillMaxWidth().then(if (long) Modifier.clickable(onClickLabel = action) { expanded = !expanded } else Modifier)
            .then(modifier).padding(vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        val line = with(LocalDensity.current) { type.bodySmall.lineHeight.toDp() }
        Box(Modifier.height(line), contentAlignment = Alignment.Center) { ToolIcon(tool.name, server = server) }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(tool.name, style = type.bodySmall, fontWeight = FontWeight.Medium, color = CoderTheme.colors.contentPrimary)
            if (tool.description.isNotEmpty()) Text(if (expanded) tool.description else preview, style = type.bodySmall, color = CoderTheme.colors.contentSecondary,
                maxLines = if (expanded) Int.MAX_VALUE else previewLines, overflow = TextOverflow.Ellipsis,
                onTextLayout = { if (!expanded) long = it.hasVisualOverflow })
        }
    }
}
