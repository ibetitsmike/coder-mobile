package com.coder.agents.conversation

import com.coder.agents.wire.Organization
import com.coder.agents.wire.decodeOrganizations
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import org.json.JSONException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class NewChatRequestsTest {
    private val host = "https://coder.example.com:8443"
    private val requests = NewChatRequests(host.toHttpUrl())

    private fun Request.check(path: String, body: String) {
        assertEquals("POST", method)
        assertEquals(host + path, url.toString())
        assertBody(body)
    }

    @Test fun `global and organization create checks use distinct check keys`() {
        assertEquals("$host/api/v2/organizations", requests.organizations.toString())
        assertEquals("$host/api/v2/entitlements", requests.entitlements.toString())
        requests.permissions().check("/api/v2/authcheck", """{"checks":{"createChat":{"action":"create",
            "object":{"resource_type":"chat","any_org":true,"owner_id":"me"}}}}""")
        val orgs = decodeOrganizations("""[{"id":"a","name":"one","display_name":"First","is_default":true},{"id":"b","name":"two"}]""")
        assertEquals(listOf(Organization("a", "First", true, "one"), Organization("b", "two", false)), orgs)
        requests.permissions(orgs).check("/api/v2/authcheck", """{"checks":{
            "a":{"action":"create","object":{"resource_type":"chat","owner_id":"me","organization_id":"a"}},
            "b":{"action":"create","object":{"resource_type":"chat","owner_id":"me","organization_id":"b"}}}}""")
    }

    @Test fun `organization icons decode when present and drop missing, null or blank values`() {
        val orgs = decodeOrganizations("""[
            {"id":"a","name":"one"}, {"id":"b","name":"two","icon":null},
            {"id":"c","name":"three","icon":" "}, {"id":"d","name":"four","icon":"/icons/logo.svg"},
            {"id":"e","name":"five","icon":"https://cdn.example.com/icon.png"}
        ]""")
        assertEquals(listOf(null, null, null, "/icons/logo.svg", "https://cdn.example.com/icon.png"), orgs.map { it.icon })
    }

    @Test fun `workspace and override catalogs are scoped to self`() {
        assertEquals("$host/api/v2/workspaces?q=owner%3Ame&limit=0", requests.workspaces.toString())
        assertEquals("$host/api/v2/organizations/org/members/me/chats/model-overrides", requests.overrides("org").toString())
        assertThrows(IllegalArgumentException::class.java) { requests.overrides("../a") }
        assertEquals(listOf(ChatWorkspace("w", "sample", "o", bound = BoundWorkspace("sample"))),
            decodeWorkspaces("""{"workspaces":[{"id":"w","name":"sample","organization_id":"o"},
                {"id":"x","name":"locked","organization_id":"o","template_loaded":false}]}"""))
        assertEquals(ModelOverride("m", "low"), rootOverride("""{"enabled":true,"root":{
            "mode":"model","model_config_id":"m","is_set":true,"reasoning_effort":"low"}}"""))
        for (mode in listOf("chat_default", "future")) {
            assertEquals(ModelOverride(), rootOverride("""{"enabled":true,"root":{"mode":"$mode","model_config_id":"m","is_set":true}}"""))
        }
        assertEquals(ModelOverride(), rootOverride("""{"enabled":false}"""))
        assertThrows(JSONException::class.java) { rootOverride("{}") }
    }

    @Test fun `first message omits empty selections and always identifies the UI client`() {
        requests.create("o", TurnInput("  Test  "), emptyList(), null, null, false).check("/api/v2/chats",
            """{"organization_id":"o","client_type":"ui","content":[{"type":"text","text":"Test"}]}""")
        requests.create("o", TurnInput("Test", "m", "high"), listOf("s"), "w", "p", true).check("/api/v2/chats",
            """{"organization_id":"o","client_type":"ui","content":[{"type":"text","text":"Test"}],
                "workspace_id":"w","project_id":"p","model_config_id":"m","reasoning_effort":"high",
                "mcp_server_ids":["s"],"plan_mode":"plan"}""")
    }

    @Test fun `multiple organization visibility needs enabled licensed feature within limits`() {
        fun visible(status: String, limit: Int, actual: Int) = multipleOrganizations("""{"has_license":true,
            "features":{"multiple_organizations":{"entitlement":"$status","enabled":true,"limit":$limit,"actual":$actual}}}""")
        assertFalse(multipleOrganizations("{}"))
        assertTrue(visible("grace_period", 2, 2))
        assertTrue(visible("entitled", 0, 12))
        assertFalse(visible("entitled", 2, 3))
        assertFalse(visible("future", 4, 2))
    }
}
