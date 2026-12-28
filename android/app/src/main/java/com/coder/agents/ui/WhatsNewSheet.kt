package com.coder.agents.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.news.NewsEntry
import com.coder.agents.news.WhatsNew
import com.coder.agents.news.loadNews
import com.coder.agents.ui.theme.CoderTheme
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

@Composable
internal fun WhatsNewSheet(news: WhatsNew, feedbackAddress: String, onFeedback: () -> Unit) {
    val title = stringResource(R.string.whats_new_title)
    AgentSheet(onDismissRequest = news::close, modifier = Modifier.semantics { paneTitle = title }) {
        Text(title, Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 12.dp).semantics { heading() },
            style = CoderTheme.type.heading)
        LazyColumn(
            Modifier.weight(1f, fill = false).padding(horizontal = 24.dp),
            contentPadding = PaddingValues(bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            items(news.unseen) { NewsEntryContent(it) }
        }
        HorizontalDivider(color = CoderTheme.colors.borderDefault)
        Column(Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (feedbackAddress.isNotEmpty()) {
                CoderButton(stringResource(R.string.feedback_title), {
                    news.close()
                    onFeedback()
                }, outlined = true)
            }
            CoderButton(stringResource(R.string.whats_new_done), news::close)
        }
    }
}

@Composable
internal fun NewsEntryContent(entry: NewsEntry) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(entry.text, style = CoderTheme.type.body)
        entry.tip?.let { tip ->
            Text(stringResource(R.string.whats_new_try, tip), style = CoderTheme.type.bodySmall,
                color = CoderTheme.colors.contentSecondary)
        }
    }
}

@Composable
internal fun NewsSettingsPage(feedbackAddress: String, onFeedback: () -> Unit) {
    val context = LocalContext.current.applicationContext
    var entries by remember { mutableStateOf<List<NewsEntry>?>(null) }
    LaunchedEffect(context) {
        entries = loadNews(context)
    }
    val locale = LocalConfiguration.current.locales[0]
    val formatter = remember(locale) { DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale) }
    val all = entries
    when {
        all == null -> CoderSpinner()
        else -> {
            val groups = all.sortedWith(compareByDescending<NewsEntry> { it.date }.thenByDescending { it.number })
                .groupBy { it.date }
            groups.entries.forEachIndexed { index, (date, rows) ->
                Text(formatter.format(date),
                    Modifier.padding(top = if (index == 0) 0.dp else 12.dp).semantics { heading() },
                    style = CoderTheme.type.label,
                    color = CoderTheme.colors.contentSecondary)
                rows.forEach { NewsEntryContent(it) }
            }
        }
    }
    if (feedbackAddress.isNotEmpty()) {
        CoderButton(stringResource(R.string.feedback_title), onFeedback, outlined = true)
    }
}
