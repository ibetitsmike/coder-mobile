package com.coder.agents.automations

import com.coder.agents.auth.Session
import com.coder.agents.conversation.NewChatRequests
import com.coder.agents.wire.Organization
import com.coder.agents.wire.decodeOrganizations
import org.json.JSONObject

internal fun automationsOffered(experiments: Set<Any>?, hasFeed: Boolean): Boolean =
    experiments?.contains("chat-automations") == true && hasFeed

internal fun automationsShown(known: Boolean, offered: Boolean, saved: String?): Boolean =
    if (known) offered else saved == "true"

internal suspend fun automationOrganizations(session: Session): List<Organization> =
    decodeOrganizations(session.get(NewChatRequests(session.account.origin).organizations))

internal suspend fun automationCreateOrganizations(
    session: Session,
    feed: AutomationFeed,
    viewer: String,
): List<Organization> {
    val organizations = feed.organizations
    val available = if (organizations.isEmpty()) automationOrganizations(session) else organizations
    if (available.isEmpty()) return emptyList()
    val answer = JSONObject(session.request(
        canCreate(session.account.origin, viewer, available.map { it.id }),
    ))
    return available.filter { answer.optBoolean("$viewer:${it.id}:create") }
}
