package com.coder.agents.workspaces

import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import java.io.IOException
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PortsTest {
    private val origin = "https://coder.example.com/".toHttpUrl()

    private fun body(request: Request, code: Int, text: String) =
        Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(code).message("")
            .body(text.toResponseBody()).build()

    private fun session(routing: (Request) -> Response) =
        Session(Account(origin, "client", origin.resolve("token")!!, origin.resolve("revoke")!!,
            "user", "demo", Tokens("t", "r")), OAuth(OkHttpClient.Builder()
            .addInterceptor { routing(it.request()) }.build())) {}

    private val workspaceId = "0f1c6a15-c99b-5a70-8b8f-8bd5dbf46be6"
    private val templateId = "cc86e8c5-ecc0-5243-8824-4e975a9456ce"

    private fun workspace() = Workspace(
        id = workspaceId, name = "dev", ownerId = "me", ownerName = "demo", templateId = templateId,
        template = "linux", build = WorkspaceBuild("b", "running", "start", "v", "succeeded"))

    private fun agent() = WorkspaceAgent(id = "a1", name = "main", status = "connected", lifecycle = "ready",
        displayApps = listOf("port_forwarding_helper"))

    private fun model(session: Session) = PortsModel(
        session, PortsRequests(origin), workspace(), agent(), host = "*.apps.example.com",
        origin = origin, protocol = PortProtocolPreference({ null }, { _, _ -> }))

    private fun entitlements(enabled: Boolean) =
        """{"has_license":true,"features":{"control_shared_ports":{"entitlement":"entitled","enabled":$enabled}}}"""

    // A session whose requests go through routing, and a model over it.
    private fun route(routing: (Request) -> Response) = model(session(routing))

    @Test fun `listening ports decode and skip malformed rows`() {
        val rows = JSONArray().put(JSONObject().put("process_name", "storefront").put("network", "tcp").put("port", 8080))
            .put(JSONObject().put("port", "x")).put(JSONObject().put("port", 9090)).put(JSONObject())
        val ports = decodeListeningPorts(JSONObject().put("ports", rows).toString())
        assertEquals(listOf(ListeningPort("storefront", "tcp", 8080), ListeningPort("", "", 9090)), ports)
        assertEquals(0, decodeListeningPorts(JSONObject().put("ports", JSONArray()).toString()).size)
    }

    @Test fun `port shares decode unknown levels and protocols`() {
        val shares = JSONArray()
            .put(JSONObject().put("workspace_id", workspaceId).put("agent_name", "main").put("port", 8080)
                .put("share_level", "organization").put("protocol", "https"))
            .put(JSONObject().put("workspace_id", workspaceId).put("agent_name", "main").put("port", 9090)
                .put("share_level", "hologram").put("protocol", "gopher"))
            .put(JSONObject().put("workspace_id", workspaceId).put("agent_name", "other").put("port", 1))
            .put(JSONObject().put("port", 2))
        val decoded = decodePortShares(JSONObject().put("shares", shares).toString())
        assertEquals(3, decoded.size)
        assertEquals("main", decoded[0].agentName)
        assertEquals("organization", decoded[0].level)
        assertEquals("https", decoded[0].protocol)
        assertEquals("hologram", decoded[1].level)
        assertEquals("Hologram", levelLabel(decoded[1].level))
        assertEquals("GOPHER", protocolLabel(decoded[1].protocol))
        assertEquals("Owner", levelLabel("owner"))
    }

    @Test fun `a template without a widest level shares unrestricted`() {
        assertNull(decodeTemplateMaxLevel("""{"id":"template","max_port_share_level":null}"""))
        assertNull(decodeTemplateMaxLevel("""{"id":"$templateId"}"""))
        assertEquals("owner", decodeTemplateMaxLevel("""{"id":"$templateId","max_port_share_level":"owner"}"""))
        assertTrue(decodeControlSharedPorts(entitlements(true)))
        assertFalse(decodeControlSharedPorts(entitlements(false)))
        assertFalse(decodeControlSharedPorts("""{"has_license":false}"""))
    }

    @Test fun `port urls build the wildcard subdomain with the s suffix for https`() {
        val expected = "https://12345--main--dev--demo.apps.example.com/"
        assertEquals(expected, portForwardUrl(origin, "*.apps.example.com", 12345, "main", "dev", "demo", "http").toString())
        assertEquals(expected.replace("12345", "12345s"),
            portForwardUrl(origin, "*.apps.example.com", 12345, "main", "dev", "demo", "https").toString())
        assertNull(portForwardUrl(origin, null, 8080, "main", "dev", "demo", "http"))
        assertNull(portForwardUrl(origin, "", 8080, "main", "dev", "demo", "http"))
        assertEquals("http://8080--main--dev--demo.apps.example.com/",
            portForwardUrl("http://coder.example.com".toHttpUrl(), "*.apps.example.com", 8080, "main", "dev", "demo", "http").toString())
    }

    @Test fun `parsePort keeps the web bounds and rejects trailing text`() {
        assertEquals(9, parsePort(" 9 "))
        assertEquals(65535, parsePort("65535"))
        assertNull(parsePort("8"))
        assertNull(parsePort("65536"))
        assertNull(parsePort("8080abc"))
        assertNull(parsePort("80.5"))
        assertNull(parsePort(""))
    }

    @Test fun `ports need a wildcard host and the port forwarding display app`() {
        assertTrue(portsAvailable(agent(), "*.apps.example.com"))
        assertFalse(portsAvailable(agent(), null))
        assertFalse(portsAvailable(agent(), ""))
        assertFalse(portsAvailable(agent().copy(displayApps = listOf("vscode")), "*.apps.example.com"))
        assertFalse(portsAvailable(agent().copy(displayApps = emptyList()), "*.apps.example.com"))
    }

    @Test fun `the template limits the level menu and the form default`() {
        fun limits(max: String?, controls: Boolean) = model(session { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> body(request, 200, """{"update":true}""")
                "/api/v2/entitlements" -> body(request, 200, entitlements(controls))
                "/api/v2/templates/$templateId" -> body(request, 200,
                    """{"id":"$templateId","max_port_share_level":${max?.let { "\"$it\"" } ?: "null"}}""")
                "/api/v2/workspaces/$workspaceId/port-share" -> body(request, 200, """{"shares":[]}""")
                else -> throw IOException(request.url.encodedPath)
            }
        }).also { model -> runBlocking { model.load(kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Unconfined)) } }

        val unrestricted = limits(null, true)
        assertTrue(unrestricted.canSharePorts && unrestricted.canShareAuthenticated && unrestricted.canSharePublic)
        assertEquals("authenticated", unrestricted.defaultShareLevel)

        val organization = limits("organization", true)
        assertTrue(organization.canSharePorts)
        assertFalse(organization.canShareAuthenticated)
        assertFalse(organization.canSharePublic)
        assertFalse(organization.isAllowed("public"))
        assertEquals("organization", organization.defaultShareLevel)
        assertTrue(organization.levelLimitNote && organization.levelLimitOrganization())

        val authenticated = limits("authenticated", true)
        assertTrue(authenticated.canSharePorts && authenticated.canShareAuthenticated)
        assertFalse(authenticated.canSharePublic)
        assertTrue(authenticated.levelLimitNote && !authenticated.levelLimitOrganization())

        val owner = limits("owner", true)
        assertFalse(owner.canSharePorts)
        assertFalse(owner.levelLimitNote)

        // Without the entitlement the template limits do not apply.
        val unlicensed = limits("owner", false)
        assertTrue(unlicensed.canSharePorts)
        assertTrue(unlicensed.isAllowed("public"))
    }

    @Test fun `a failed load shows an error and keeps the answer readable`() = runBlocking {
        val model = model(session { request ->
            when (request.url.encodedPath) {
                "/api/v2/templates/$templateId" -> throw IOException("offline")
                else -> throw IOException(request.url.encodedPath)
            }
        })
        model.load(kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Unconfined))
        assertFalse(model.templateLoaded)
        assertFalse(model.loading)
        assertTrue(model.failure is IOException)
        assertFalse(model.showsShareControls)
    }

    @Test fun `read-only shared ports hide the controls without update permission`() = runBlocking {
        val shares = """{"shares":[{"workspace_id":"$workspaceId","agent_name":"main","port":8080,"share_level":"authenticated","protocol":"http"}]}"""
        val model = route { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> body(request, 200, """{"update":false}""")
                "/api/v2/entitlements" -> body(request, 200, entitlements(true))
                "/api/v2/templates/$templateId" -> body(request, 200, """{"id":"$templateId"}""")
                "/api/v2/workspaces/$workspaceId/port-share" -> body(request, 200, shares)
                else -> throw IOException(request.url.encodedPath)
            }
        }
        model.load(kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Unconfined))
        assertTrue(model.templateLoaded)
        assertFalse(model.showsShareControls)
        assertEquals(8080, model.sharedPorts.single().port)
        assertEquals(listOf(8080), model.sharedPorts.map { it.port })
        assertTrue(model.unsharedPorts.isEmpty())
    }

    @Test fun `a change sends the web request and refetches the shares`() = runBlocking {
        val sent = AtomicReference<String?>()
        val posted = AtomicReference(false)
        val shared = JSONObject().put("shares", JSONArray().put(JSONObject()
            .put("workspace_id", workspaceId).put("agent_name", "main").put("port", 8080)
            .put("share_level", "authenticated").put("protocol", "http"))).toString()
        val model = route { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> body(request, 200, """{"update":true}""")
                "/api/v2/entitlements" -> body(request, 200, entitlements(true))
                "/api/v2/templates/$templateId" -> body(request, 200, """{"id":"$templateId"}""")
                "/api/v2/workspaces/$workspaceId/port-share" ->
                    if (request.method == "POST") {
                        sent.set(okio.Buffer().also { request.body!!.writeTo(it) }.readUtf8())
                        posted.set(true)
                        body(request, 200, """{"shares":[]}""")
                    } else body(request, 200, if (posted.get()) shared else """{"shares":[]}""")
                else -> throw IOException(request.url.encodedPath)
            }
        }
        model.load(kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Unconfined))
        assertTrue(model.showsShareControls)
        assertTrue(model.sharedPorts.isEmpty())
        assertTrue(model.share(ListeningPort("", "", 8080)))
        assertEquals(JSONObject().put("agent_name", "main").put("port", 8080)
            .put("share_level", "authenticated").put("protocol", "http").toString(),
            JSONObject(sent.get()!!).toString())
        assertEquals(8080, model.sharedPorts.single().port)
        assertFalse(model.changePending)
    }

    @Test fun `a failed change keeps the form values and reports the error`() = runBlocking {
        val writes = CompletableDeferred<Unit>()
        val model = route { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> body(request, 200, """{"update":true}""")
                "/api/v2/entitlements" -> body(request, 200, entitlements(true))
                "/api/v2/templates/$templateId" -> body(request, 200, """{"id":"$templateId"}""")
                "/api/v2/workspaces/$workspaceId/port-share" -> body(request, 200, """{"shares":[]}""")
                else -> throw IOException(request.url.encodedPath)
            }
        }
        model.load(kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Unconfined))
        val failing = model(session { request ->
            when {
                request.url.encodedPath == "/api/v2/authcheck" -> body(request, 200, """{"update":true}""")
                request.method == "POST" -> {
                    writes.complete(Unit)
                    body(request, 500, """{"message":"Port sharing is disabled"}""")
                }
                request.url.encodedPath == "/api/v2/entitlements" -> body(request, 200, entitlements(true))
                request.url.encodedPath == "/api/v2/templates/$templateId" -> body(request, 200, """{"id":"$templateId"}""")
                request.url.encodedPath == "/api/v2/workspaces/$workspaceId/port-share" -> body(request, 200, """{"shares":[]}""")
                else -> throw IOException(request.url.encodedPath)
            }
        })
        failing.load(kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Unconfined))
        failing.formPort = "8080"
        failing.formProtocol = "https"
        failing.formLevel = "public"
        assertFalse(failing.submitForm())
        assertTrue(failing.changeFailed)
        writes.await()
        assertEquals("8080", failing.formPort)
        assertEquals("https", failing.formProtocol)
        assertEquals("public", failing.formLevel)
        // The web re-enables a valid form after a failed submit, so the user can retry.
        assertTrue(failing.canSubmitForm)
    }

    @Test fun `requests build the web endpoints and bodies`() {
        val requests = PortsRequests(origin)
        assertEquals("https://coder.example.com/api/v2/workspaceagents/a1/listening-ports",
            requests.listeningPorts("a1").toString())
        assertEquals("https://coder.example.com/api/v2/workspaces/$workspaceId/port-share",
            requests.shares(workspaceId).toString())
        assertEquals("https://coder.example.com/api/v2/templates/$templateId",
            requests.template(templateId).toString())
        val upsert = requests.upsert(workspaceId, "main", 8080, "authenticated", "https")
        assertEquals("POST", upsert.method)
        fun Request.json() = JSONObject(okio.Buffer().also { body!!.writeTo(it) }.readUtf8())
        assertEquals(JSONObject().put("agent_name", "main").put("port", 8080).put("share_level", "authenticated").put("protocol", "https").toString(),
            upsert.json().toString())
        val remove = requests.remove(workspaceId, "main", 8080)
        assertEquals("DELETE", remove.method)
        assertEquals(JSONObject().put("agent_name", "main").put("port", 8080).toString(), remove.json().toString())
        assertEquals(JSONObject().put("update", JSONObject().put("object", JSONObject().put("resource_type", "workspace")
            .put("resource_id", workspaceId).put("owner_id", "me")).put("action", "update")).toString(),
            requests.permissions(workspace()).json().getJSONObject("checks").toString())
    }

    @Test fun `form rules match the web defaults`() {
        val model = route { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> body(request, 200, """{"update":true}""")
                "/api/v2/entitlements" -> body(request, 200, entitlements(true))
                "/api/v2/templates/$templateId" -> body(request, 200, """{"id":"$templateId","max_port_share_level":"organization"}""")
                "/api/v2/workspaces/$workspaceId/port-share" -> body(request, 200, """{"shares":[]}""")
                else -> throw IOException(request.url.encodedPath)
            }
        }
        runBlocking {
            model.load(kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Unconfined))
        }
        assertEquals("organization", model.formLevelValue)
        assertTrue(model.formPort.isEmpty() || model.formPortValue == null)
        assertFalse(model.canSubmitForm)
        model.formPort = "8080"
        assertTrue(model.canSubmitForm)
        assertFalse(model.formPortInvalid())
        model.formPort = "8080x"
        assertTrue(model.formPortInvalid())
        assertFalse(model.canSubmitForm)
    }
}
