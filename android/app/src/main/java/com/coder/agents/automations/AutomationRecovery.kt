package com.coder.agents.automations

import kotlinx.coroutines.CancellationException

internal suspend fun readAutomationAgain(
    feed: AutomationFeed,
    automation: Automation,
): AutomationFeed.Found? = try {
    feed.find(automation.organizationId, automation.id)
} catch (e: CancellationException) {
    throw e
} catch (_: Exception) {
    null
}

internal fun AutomationFeed.applyAutomationFound(automation: Automation, found: AutomationFeed.Found) {
    when (found) {
        is AutomationFeed.Found.Row -> replace(found.automation)
        AutomationFeed.Found.Deleted -> remove(AutomationRef(automation.organizationId, automation.id))
        AutomationFeed.Found.Unavailable -> Unit
    }
}
