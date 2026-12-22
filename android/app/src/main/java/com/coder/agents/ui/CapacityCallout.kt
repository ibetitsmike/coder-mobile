package com.coder.agents.ui

import android.content.ActivityNotFoundException
import android.content.Intent
import androidx.compose.foundation.border
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withLink
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import com.coder.agents.R
import com.coder.agents.conversation.CapacityAction
import com.coder.agents.conversation.CapacityLimit
import com.coder.agents.conversation.CapacityNotice
import com.coder.agents.ui.theme.CoderTheme
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl

// The web's own link is a 404. The page is published under ai-coder/agents.
private val capacityDocs = "https://coder.com/docs/ai-coder/agents/platform-controls#concurrent-agents".toHttpUrl()
private const val salesAddress = "sales@coder.com"

@Composable
internal fun CapacityCallout(notice: CapacityNotice, origin: HttpUrl) {
    val colors = CoderTheme.colors
    val context = LocalContext.current
    val shape = RoundedCornerShape(8.dp)
    val limit = when (val limit = notice.limit) {
        CapacityLimit.Community -> stringResource(R.string.capacity_limit_community)
        CapacityLimit.License -> stringResource(R.string.capacity_limit_license)
        is CapacityLimit.AgentHours -> stringResource(R.string.capacity_limit_hours, limit.hours.toString())
    }
    val docs = { context.openWebLink(capacityDocs) }
    val action = when (notice.action) {
        CapacityAction.LearnMore -> linked(R.string.capacity_learn_more, R.string.capacity_learn_more_link to docs)
        CapacityAction.StartTrial -> linked(R.string.capacity_start_trial,
            R.string.capacity_start_trial_link to { context.openWebLink(origin.resolve("/deployment/premium")) },
            R.string.capacity_start_trial_docs to docs)
        CapacityAction.ContactSales -> linked(R.string.capacity_contact_sales, R.string.capacity_sales_address to {
            try {
                context.startActivity(Intent(Intent.ACTION_SENDTO, "mailto:$salesAddress".toUri()))
            } catch (_: ActivityNotFoundException) {
                // The address is readable in the text.
            }
        })
    }
    Row(Modifier.padding(horizontal = 12.dp, vertical = 8.dp).fillMaxWidth().background(colors.surfaceSecondary, shape)
        .border(1.dp, colors.borderDefault, shape)
        // With large fonts the text would take the transcript's room.
        .heightIn(max = 200.dp).verticalScroll(rememberScrollState()).padding(16.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(painterResource(R.drawable.ic_error), stringResource(R.string.capacity_warning),
            Modifier.padding(top = 2.dp).size(16.dp), tint = colors.contentWarning)
        Text(buildAnnotatedString {
            append(limit)
            append(' ')
            append(stringResource(R.string.capacity_queued))
            append(' ')
            append(action)
        }, Modifier.weight(1f), style = CoderTheme.type.bodySmall, color = colors.contentPrimary)
    }
}

// Puts each label into its place in the sentence as a link.
@Composable
private fun linked(sentence: Int, vararg links: Pair<Int, () -> Unit>): AnnotatedString {
    val labels = links.map { (label, _) -> stringResource(label) }
    val text = stringResource(sentence, *labels.toTypedArray())
    val styles = TextLinkStyles(SpanStyle(color = CoderTheme.colors.contentLink))
    return buildAnnotatedString {
        var end = 0
        labels.forEachIndexed { index, label ->
            val start = text.indexOf(label, end)
            append(text.substring(end, start))
            withLink(LinkAnnotation.Clickable(label, styles) { links[index].second() }) { append(label) }
            end = start + label.length
        }
        append(text.substring(end))
    }
}
