package com.coder.agents

import com.coder.agents.feedback.FeedbackFacts
import com.coder.agents.news.NewsEntry
import java.time.LocalDate

internal val sampleFeedbackFacts = FeedbackFacts(
    version = "1.2.3 (4)",
    commit = "abc1234",
    android = "16 (API 36)",
    device = "Example Phone",
)

internal fun sampleNews() = listOf(
    NewsEntry(2, LocalDate.parse("2026-12-28"), "Send feedback from Settings or What's new.",
        "Add a screenshot if it helps explain the problem."),
    NewsEntry(1, LocalDate.parse("2026-12-27"), "What's new lists every entry by date.", null),
)
