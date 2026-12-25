package com.coder.agents.conversation

import com.coder.agents.answer
import com.coder.agents.testSession
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class SettingsRowsTest {
    private val keys = "/api/v2/users/me/ai-provider-keys"
    private var admin: String? = "false"
    private var organizationAdmin = false
    private var stored: String? = "[]"
    private var overrides: String? = """{"enabled":true,"root":{},"general":{},"explore":{}}"""
    private var meet: CountDownLatch? = null
    private var skills: String? = """[{"id":"s1","name":"review-go","enabled":true},{"id":"s2","name":"triage","enabled":false}]"""
    private var models: String? = """{"providers":[{"id":"p","type":"anthropic","enabled":true,"available":false}],"models":[
        {"id":"22222222-2222-4222-8222-222222222222","organization_id":"11111111-1111-4111-8111-111111111111","ai_provider_id":"p",
        "model":"opus","display_name":"Opus","enabled":true},
        {"id":"33333333-3333-4333-8333-333333333333","organization_id":"11111111-1111-4111-8111-111111111111","ai_provider_id":"p",
        "model":"sonnet","display_name":"Sonnet 5.5","enabled":true,"is_default":true}]}"""
    private var servers: String? = """[{"id":"a","enabled":true,"auth_type":"oauth2","auth_connected":true},
        {"id":"b","enabled":true,"auth_type":"oauth2"},{"id":"c","enabled":true,"auth_type":"none"},
        {"id":"d","enabled":false,"auth_type":"oauth2"}]"""

    private val rows = SettingsRows(testSession { request ->
        meet?.let {
            it.countDown()
            if (!it.await(3, TimeUnit.SECONDS)) throw IOException()
        }
        val body = when (request.url.encodedPath) {
            "/api/v2/authcheck" -> admin?.let { """{"editDeploymentConfig":$it,"chatModelConfig:read":$organizationAdmin}""" }
            keys -> stored
            "/api/v2/users/me" -> """{"organization_ids":["11111111-1111-4111-8111-111111111111"]}"""
            "/api/experimental/users/me/skills" -> skills
            "/api/v2/organizations/11111111-1111-4111-8111-111111111111/chats/models" -> models
            "/api/v2/organizations/11111111-1111-4111-8111-111111111111/mcp-servers" -> servers
            "/api/v2/organizations" -> """[{"id":"11111111-1111-4111-8111-111111111111","name":"one","display_name":"One","is_default":true}]"""
            else -> overrides
        } ?: throw IOException()
        answer(request, 200, body)
    })

    @Test fun `the questions are asked at the same time`() = runBlocking {
        meet = CountDownLatch(3)
        rows.load()
        assertTrue(rows.known)
    }

    @Test fun `the rows show the default model, the skills and the MCP sign-ins`() = runBlocking {
        rows.loadValues()
        assertEquals("Sonnet 5.5", rows.defaultModel)
        assertEquals(2, rows.skills)
        assertEquals(McpSignIns(1, 2), rows.mcpSignIns)
        servers = """[{"id":"c","enabled":true,"auth_type":"none"}]"""
        rows.loadValues()
        assertNull("nothing to sign in to", rows.mcpSignIns)
    }

    @Test fun `a failed value goes away and leaves the others`() = runBlocking {
        rows.loadValues()
        skills = null
        models = null
        rows.loadValues()
        assertNull(rows.skills)
        assertNull(rows.defaultModel)
        assertEquals(McpSignIns(1, 2), rows.mcpSignIns)
    }

    @Test fun `deployment and organization model admins can manage agents`() = runBlocking {
        rows.load()
        assertFalse(rows.managesAgents)
        organizationAdmin = true
        rows.load()
        assertTrue(rows.managesAgents)
        assertEquals("only deployment admins always have the keys row", false, rows.secrets)
        organizationAdmin = false
        admin = "true"
        rows.load()
        assertTrue(rows.managesAgents)
    }

    @Test fun `nothing is known until every answer is in`() = runBlocking {
        assertFalse(rows.known)
        overrides = null
        rows.load()
        assertEquals(false, rows.secrets)
        assertNull(rows.agents)
        assertFalse(rows.known)
    }

    @Test fun `an admin has the keys row whatever happens to the keys`() = runBlocking {
        admin = "true"
        stored = null
        rows.load()
        assertEquals(true, rows.secrets)
    }

    @Test fun `without an admin an unread key list stays unknown and a later failure keeps the answer`() = runBlocking {
        stored = null
        rows.load()
        assertNull(rows.secrets)
        stored = "[]"
        rows.load()
        assertEquals(false, rows.secrets)
        assertEquals(true, rows.agents)
        stored = null
        overrides = null
        rows.load()
        assertEquals(false, rows.secrets)
        assertEquals(true, rows.agents)
        assertTrue(rows.known)
    }
}
