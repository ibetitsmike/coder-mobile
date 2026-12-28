package com.coder.agents.automations

import kotlinx.coroutines.CancellationException

internal suspend fun readAutomationAgain(
    feed: AutomationFeed,
    ref: AutomationRef,
): AutomationFeed.Found? = try {
    feed.find(ref.organization, ref.id)
} catch (e: CancellationException) {
    throw e
} catch (_: Exception) {
    null
}

internal fun AutomationFeed.applyAutomationFound(ref: AutomationRef, found: AutomationFeed.Found) {
    when (found) {
        is AutomationFeed.Found.Row -> replace(found.automation)
        AutomationFeed.Found.Deleted -> remove(ref)
        AutomationFeed.Found.Unavailable -> Unit
    }
}
