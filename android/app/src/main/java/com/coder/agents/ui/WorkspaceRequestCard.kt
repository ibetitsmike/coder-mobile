package com.coder.agents.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.WorkspaceAnswer
import com.coder.agents.conversation.canAnswerWorkspace
import com.coder.agents.conversation.requestWorkspaceTool

private val buttonRow = 57.dp

/** Held above the composer while the agent waits for a yes or no to the workspace it wants to use. */
@Composable
internal fun WorkspaceRequestCard(view: ConversationView, submit: (WorkspaceAnswer) -> Unit) {
    val request = view.workspaceRequest ?: return
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    BoxWithConstraints(Modifier.fillMaxWidth().padding(start = 8.dp, end = 8.dp, top = 8.dp)) {
        val limit = ((maxHeight * 0.4f).coerceIn(48.dp, 280.dp) + buttonRow)
            .coerceAtMost((maxHeight - LocalDensity.current.composerRoom()).coerceAtLeast(48.dp))
        // The buttons scroll with the text, so that nobody approves before all of it was on the screen.
        Column(Modifier.fillMaxWidth().questionCard().heightIn(max = limit).verticalScroll(rememberScrollState())) {
            Column(Modifier.padding(horizontal = 14.dp, vertical = 12.dp), Arrangement.spacedBy(4.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    ToolIcon(requestWorkspaceTool)
                    Text(stringResource(R.string.workspace_request_title), style = type.bodySmall, color = colors.contentSecondary)
                }
                Text("${request.owner}/${request.name}", style = type.listTitle)
                // Above the template, so that large text does not push it out of view.
                if (request.shared) Text(stringResource(R.string.workspace_request_shared, request.owner),
                    style = type.bodySmall, color = colors.contentPrimary)
                Text(stringResource(R.string.workspace_request_detail, request.template, request.status),
                    style = type.bodySmall, color = colors.contentSecondary)
            }
            HorizontalDivider(color = colors.borderDefault)
            FlowRow(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp), Arrangement.spacedBy(8.dp)) {
                val ready = view.canAnswerWorkspace
                Button(onClick = { submit(WorkspaceAnswer(request.toolId, true)) }, enabled = ready) {
                    Text(stringResource(R.string.workspace_request_approve))
                }
                OutlinedButton(onClick = { submit(WorkspaceAnswer(request.toolId, false)) }, enabled = ready) {
                    Text(stringResource(R.string.workspace_request_decline))
                }
            }
        }
    }
}
