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
    private var stored: String? = "[]"
    private var overrides: String? = """{"enabled":true,"root":{},"general":{},"explore":{}}"""
    private var meet: CountDownLatch? = null

    private val rows = SettingsRows(testSession { request ->
        meet?.let {
            it.countDown()
            if (!it.await(3, TimeUnit.SECONDS)) throw IOException()
        }
        val body = when (request.url.encodedPath) {
            "/api/v2/authcheck" -> admin?.let { """{"editDeploymentConfig":$it}""" }
            keys -> stored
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
