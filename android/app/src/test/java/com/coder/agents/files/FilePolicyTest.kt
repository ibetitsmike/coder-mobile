package com.coder.agents.files

import com.coder.agents.answer
import com.coder.agents.testAccount
import com.coder.agents.testSession
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.decodeWorkspace
import java.io.IOException
import java.util.Collections
import kotlinx.coroutines.runBlocking
import okio.ByteString.Companion.encodeUtf8
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FilePolicyTest {
    private val workspace: Workspace = decodeWorkspace(JSONObject("""{
        "id":"w", "owner_id":"me", "owner_name":"demo", "name":"dev", "template_id":"template",
        "template_name":"linux", "latest_build":{"workspace_id":"w", "id":"b", "status":"running",
        "transition":"start", "job":{"status":"succeeded"}, "resources":[]}
    }"""))

    private fun session(
        entitlementStatus: Int = 200,
        entitlementEnabled: Boolean = false,
        templateStatus: Int = 200,
        templateEnabled: Boolean? = null,
        requests: MutableList<String> = mutableListOf(),
    ): Session = testSession(testAccount()) { request ->
        requests += request.url.encodedPath
        when (request.url.encodedPath) {
            "/api/v2/entitlements" -> answer(request, entitlementStatus, JSONObject().put("features",
                JSONObject().put("browser_only", JSONObject().put("enabled", entitlementEnabled))).toString())
            "/api/v2/templates/template" -> {
                val body = if (templateEnabled == null) JSONObject() else JSONObject().put("browser_only", templateEnabled)
                answer(request, templateStatus, body.toString())
            }
            else -> throw IOException(request.url.toString())
        }
    }

    private fun host(blocked: Boolean = false) = FileHost("/root".encodeUtf8(), "/work".encodeUtf8(), blocked)

    private fun block(
        session: Session,
        blocked: Boolean = false,
    ): TransferBlock? = runBlocking { transferBlock(session, workspace, host(blocked)) }

    @Test fun `agent deployment and template reasons have priority order`() {
        // Both requests run at the same time.
        val requests = Collections.synchronizedList(mutableListOf<String>())
        val session = session(entitlementEnabled = true, templateEnabled = true, requests = requests)
        assertEquals(TransferBlock.Agent, block(session, blocked = true))
        assertTrue(requests.isEmpty())
        assertEquals(TransferBlock.Deployment, block(session))
        assertEquals(setOf("/api/v2/entitlements", "/api/v2/templates/template"), requests.toSet())

        val templateSession = session(templateEnabled = true)
        assertEquals(TransferBlock.Template, block(templateSession))
        assertNull(block(session(templateEnabled = false)))
    }

    @Test fun `unreadable or fieldless templates do not block`() {
        for (status in listOf(403, 404)) {
            assertNull(block(session(templateStatus = status, templateEnabled = true)))
        }
        assertNull(block(session(templateEnabled = null)))
    }

    @Test fun `missing entitlements do not block and the template is still checked`() {
        val requests = Collections.synchronizedList(mutableListOf<String>())
        assertNull(block(session(entitlementStatus = 404, requests = requests)))
        assertTrue(requests.contains("/api/v2/templates/template"))
        assertEquals(TransferBlock.Template,
            block(session(entitlementStatus = 404, templateEnabled = true)))
    }

    @Test fun `other HTTP failures are thrown`() {
        val templateFailure = runCatching { block(session(templateStatus = 500)) }.exceptionOrNull()
        assertTrue(templateFailure is HttpFailure)
        assertEquals(500, (templateFailure as HttpFailure).status)
        val entitlementFailure = runCatching { block(session(entitlementStatus = 500)) }.exceptionOrNull()
        assertTrue(entitlementFailure is HttpFailure)
        assertEquals(500, (entitlementFailure as HttpFailure).status)
    }
}
