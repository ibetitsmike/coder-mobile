package com.coder.agents

import com.coder.agents.automations.automationCreateOrganizations
import com.coder.agents.automations.automationsOffered
import com.coder.agents.automations.automationsShown
import com.coder.agents.automations.AutomationFeed
import com.coder.agents.auth.Deployments
import com.coder.agents.auth.Session
import com.coder.agents.conversation.assertBody
import kotlinx.coroutines.runBlocking
import okhttp3.Request
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test

class SignInModelTest {
    @Test fun `selecting the open account while idle does nothing`() {
        val open = testAccount()
        val other = testAccount(origin = "https://other.example.com/".toHttpUrl())
        val choices = Deployments(open, listOf(other))

        assertEquals(SelectionDecision.NothingToDo, selectionDecision(false, open, open, choices))
    }

    @Test fun `selecting an unknown account refuses the switch`() {
        val open = testAccount()
        val other = testAccount(origin = "https://other.example.com/".toHttpUrl())
        val unknown = testAccount(origin = "https://unknown.example.com/".toHttpUrl())
        val choices = Deployments(open, listOf(other))

        assertEquals(SelectionDecision.Refused, selectionDecision(false, open, unknown, choices))
    }

    @Test fun `selecting the open account while busy refuses the switch`() {
        val open = testAccount()
        val choices = Deployments(open)

        assertEquals(SelectionDecision.Refused, selectionDecision(true, open, open, choices))
    }

    @Test fun `selecting another saved account switches`() {
        val open = testAccount()
        val other = testAccount(origin = "https://other.example.com/".toHttpUrl())
        val choices = Deployments(open, listOf(other))

        assertEquals(SelectionDecision.Switch, selectionDecision(false, open, other, choices))
    }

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

    @Test fun `saved automation answer yields to the deployment answer`() {
        assertTrue(automationsShown(known = false, offered = false, saved = "true"))
        assertFalse(automationsShown(known = false, offered = true, saved = "false"))
        assertTrue(automationsShown(known = true, offered = true, saved = "false"))
        assertFalse(automationsShown(known = true, offered = false, saved = "true"))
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
