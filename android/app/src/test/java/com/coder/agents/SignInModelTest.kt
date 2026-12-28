package com.coder.agents

import com.coder.agents.automations.AutomationFeed
import com.coder.agents.auth.Session
import com.coder.agents.conversation.assertBody
import kotlinx.coroutines.runBlocking
import okhttp3.Request
import org.junit.Assert.*
import org.junit.Test

class SignInModelTest {
    private fun emptyFeed(session: Session) = AutomationFeed(
        session.account.origin,
        send = { error("Unexpected feed request") },
        organizations = { emptyList() },
    )

    @Test fun `automations require the experiment and a feed`() {
        assertFalse(automationsOffered(null, true))
        assertFalse(automationsOffered(emptySet(), true))
        assertFalse(automationsOffered(setOf("chat-automations"), false))
        assertTrue(automationsOffered(setOf("chat-automations"), true))
    }

    @Test fun `create permission loads organizations when the feed is empty`() = runBlocking {
        val requests = mutableListOf<Request>()
        val session = testSession(ownThread = true) { request ->
            requests += request
            when (request.url.encodedPath) {
                "/api/v2/organizations" -> answer(request, 200,
                    """[{"id":"org","name":"Organization"}]""")
                "/api/v2/authcheck" -> {
                    request.assertBody("""{"checks":{"user:org:create":{"object":{"resource_type":"chat_automation","owner_id":"user","organization_id":"org"},"action":"create"}}}""")
                    answer(request, 200, """{"user:org:create":true}""")
                }
                else -> error("Unexpected request: ${request.url}")
            }
        }
        val allowed = automationCreateOrganizations(session, emptyFeed(session), "user")
        assertEquals(listOf("org"), allowed.map { it.id })
        assertEquals(listOf("/api/v2/organizations", "/api/v2/authcheck"),
            requests.map { it.url.encodedPath })
    }

    @Test fun `create permission does not check auth without an organization`() = runBlocking {
        val requests = mutableListOf<Request>()
        val session = testSession(ownThread = true) { request ->
            requests += request
            when (request.url.encodedPath) {
                "/api/v2/organizations" -> answer(request, 200, "[]")
                else -> error("Unexpected request: ${request.url}")
            }
        }
        assertTrue(automationCreateOrganizations(session, emptyFeed(session), "user").isEmpty())
        assertEquals(listOf("/api/v2/organizations"), requests.map { it.url.encodedPath })
    }
}
