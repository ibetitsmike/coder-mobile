package com.coder.agents.workspaces

import com.coder.agents.auth.HttpFailure
import com.coder.agents.wire.nilUuid
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Buffer
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class WorkspaceRequestsTest {
    private val host = "https://coder.example.com:8443"
    private val requests = WorkspaceRequests(host.toHttpUrl())

    @Test fun `pages keep the fixed limit and omit an empty query`() {
        assertEquals("$host/api/v2/workspaces?limit=25&offset=50", requests.page("", 50).toString())
        assertEquals("$host/api/v2/workspaces?q=owner%3Ame&limit=25&offset=0", requests.page("owner:me", 0).toString())
        assertEquals("$host/api/v2/workspaces?q=name%3Aa%26b%20c%2Bd%3F&limit=25&offset=75",
            requests.page("name:a&b c+d?", 75).toString())
        assertThrows(IllegalArgumentException::class.java) { requests.page("owner:me", -1) }
    }

    @Test fun `workspace ids join with one comma and a comma never travels inside an id`() {
        assertEquals("$host/api/v2/chats/by-workspace?workspace_ids=w1%2Cw2",
            requests.chats(listOf("w1", "w2")).toString())
        for (ids in listOf(emptyList(), listOf(nilUuid), listOf("a,b"), listOf("a,b,c"),
            listOf("a/b"), listOf(""), listOf("."), listOf(".."), listOf("w1", "a\\b"))) {
            assertThrows(IllegalArgumentException::class.java) { requests.chats(ids) }
        }
    }

    @Test fun `chat lookup enforces the server limit even outside a workspace page`() {
        val ids = List(25) { "w$it" }
        assertEquals(ids.joinToString(","), requests.chats(ids).queryParameter("workspace_ids"))
        assertThrows(IllegalArgumentException::class.java) { requests.chats(ids + "extra") }
    }

    @Test fun `links ingest only requested workspaces with valid chat ids`() {
        val ids = listOf("w1", "w2", "w3", "w4", "w5", "w6")
        val body = """{"w1":"chat-1","w2":42,"w3":null,"w4":"$nilUuid","w5":"a,b","w6":"a/b","extra":"chat"}"""
        assertEquals(mapOf("w1" to "chat-1"), decodeWorkspaceChats(body, ids))
        assertEquals(emptyMap<String, String>(), decodeWorkspaceChats("{}", ids))
        assertThrows(JSONException::class.java) { decodeWorkspaceChats("[]", ids) }
        assertThrows(JSONException::class.java) { decodeWorkspaceChats("not json", ids) }
    }

    @Test fun `choices read templates, the dormant flag and the everyone permission`() {
        val body = """[{"id":"t1","name":"docker-go","organization_name":"acme"}]"""
        val answers = mapOf(
            "/api/v2/templates" to body,
            "/api/v2/entitlements" to """{"features":{"advanced_template_scheduling":{"enabled":true}}}""",
            "/api/v2/authcheck" to """{"viewDeploymentConfig":true}""",
        )
        val choices = runBlocking {
            requests.choices { request -> answers.getValue(request.url.encodedPath) }
        }
        assertEquals(listOf(WorkspaceFilterTemplate("docker-go", "docker-go", "acme", "acme")), choices.templates)
        assertEquals(true, choices.dormant)
        assertEquals(true, choices.everyone)
        assertTrue(choices.complete)
    }

    @Test fun `the everyone permission is one check at the top level`() {
        val body = Buffer().also { requests.viewDeploymentConfig().body!!.writeTo(it) }.readUtf8()
        val check = JSONObject(body).getJSONObject("checks").getJSONObject("viewDeploymentConfig")
        assertEquals("read", check.getString("action"))
        assertEquals("deployment_config", check.getJSONObject("object").getString("resource_type"))
    }

    @Test fun `a failed choice request only marks that choice missing`() {
        val requests = WorkspaceRequests(host.toHttpUrl())
        val choices = runBlocking {
            requests.choices { request ->
                when (request.url.encodedPath) {
                    "/api/v2/templates" -> throw HttpFailure(500)
                    "/api/v2/entitlements" -> """{"features":{"advanced_template_scheduling":{"enabled":true}}}"""
                    else -> """{"viewDeploymentConfig":false}"""
                }
            }
        }
        assertEquals(null, choices.templates)
        assertEquals(true, choices.dormant)
        assertEquals(false, choices.everyone)
        assertFalse(choices.complete)
    }

    @Test fun `template choices decode names and labels and skip blank names`() {
        val body = """[{"id":"t1","name":"docker-go","display_name":"Docker Go","organization_name":"acme","organization_display_name":"Acme"},
            {"id":"t2","name":"node","organization_name":"acme"},
            {"id":"t3","name":"  ","organization_name":"acme"}]"""
        assertEquals(listOf(
            WorkspaceFilterTemplate("docker-go", "Docker Go", "acme", "Acme"),
            WorkspaceFilterTemplate("node", "node", "acme", "acme")), decodeWorkspaceTemplates(body))
        assertThrows(JSONException::class.java) { decodeWorkspaceTemplates("""[{"id":"t"}]""") }
    }

    @Test fun `dormant follows the feature flag alone`() {
        assertEquals(false, dormantFilterVisible("{}"))
        assertEquals(true, dormantFilterVisible("""{"features":{"advanced_template_scheduling":{"enabled":true,"visible":false}}}"""))
        assertEquals(false, dormantFilterVisible("""{"features":{"advanced_template_scheduling":{"enabled":false}}}"""))
        assertEquals(false, dormantFilterVisible("""{"features":{"other":{"enabled":true}}}"""))
        assertThrows(JSONException::class.java) { dormantFilterVisible("[]") }
        // The demo deployment carries the flag the sheet reads.
        javaClass.getResourceAsStream("/demo/entitlements.json")!!.let { source ->
            assertEquals(true, dormantFilterVisible(source.bufferedReader().use { it.readText() }))
        }
    }
}
