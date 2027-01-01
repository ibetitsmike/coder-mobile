package com.coder.agents.conversation

import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import com.coder.agents.chats.ChatProject
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceBuild
import java.io.IOException
import java.util.concurrent.CountDownLatch
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

internal class TestFile(private val media: String, private val size: Long? = null) : LocalFile {
    override fun describe() = FileInfo("report", media, size)
    override fun open() = "example".byteInputStream()
}

class NewChatTest {
    private val chatUploads = mutableListOf<String?>()
    private var uploadStatus = 201
    private var firstStatus = 200
    private var cleanupStatus = 200
    private var archived = 0
    private val messages = mutableListOf<JSONObject>()
    private val prefs = mutableMapOf<String, String>()
    private val created = mutableListOf<JSONObject>()
    private var refuse = true
    private var overridesUnavailable = false
    private var overridesRow = """{"enabled":true,"root":{"is_set":true,"mode":"model",
        "model_config_id":"second","reasoning_effort":"low"}}"""
    private var denied = false
    private var offline = false
    private var noModels = false
    private var hold: CountDownLatch? = null
    private var idle: String? = null
    private var startStatus = 201
    private val builds = mutableListOf<JSONObject>()
    private val workspaceReads = mutableListOf<String>()
    private var disk: String? = null
    private var failure: JSONObject? = failedBuild()
    private var logReads = 0
    private val photo = DraftFile(null, FileInfo("photo.png", "image/png"), UploadedFile.Chat("photo"))

    // Each form reads the disk again, as after a restart of the app.
    private fun store() = ChatDraftStore({ disk?.let(::JSONObject) }, { disk = it?.toString() })

    private fun form(preferences: String = "{}", drafts: ChatDraftStore? = null): NewChat {
        val origin = "https://coder.example.com".toHttpUrl()
        val account = Account(origin, "client", origin, origin, "user", "tester", Tokens("auth", "refresh"))
        val oauth = OAuth(OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            if (offline) throw IOException("Offline")
            val path = request.url.encodedPath
            fun body() = JSONObject(Buffer().also { request.body!!.writeTo(it) }.readUtf8())
            val (status, response) = when (path) {
                "/api/v2/organizations" -> 200 to """[{"id":"a","name":"one","is_default":true},
                    {"id":"b","name":"two"},{"id":"c","name":"hidden"}]"""
                "/api/v2/entitlements" -> 404 to ""
                "/api/v2/authcheck" -> if (body().getJSONObject("checks").has("createChat")) 200 to """{"createChat":${!denied}}"""
                    else if (body().getJSONObject("checks").has("editDeploymentConfig")) 200 to """{"editDeploymentConfig":false}"""
                    else 200 to """{"a":true,"b":true,"c":false}"""
                "/api/v2/workspaces" -> 200.also { hold?.await() } to """{"workspaces":[{"id":"wa","name":"dev","organization_id":"a",
                    "latest_build":{"resources":[{"agents":[{"id":"root","status":"connected"}]}]}},
                    {"id":"wb","name":"test","organization_id":"b"}${idle?.let { ",$it" }.orEmpty()}]}"""
                "/api/v2/workspaces/wi" -> 200.also { workspaceReads += path } to requireNotNull(idle)
                "/api/v2/workspaces/wi/builds" -> {
                    builds.add(body())
                    startStatus to """{"message":"No quota"}"""
                }
                "/api/v2/workspacebuilds/b1", "/api/v2/workspacebuilds/b2" -> failure?.let { 200 to it.toString() } ?: (404 to """{"message":"Gone"}""")
                "/api/v2/workspacebuilds/b1/logs", "/api/v2/workspacebuilds/b2/logs" -> 200.also { logReads++ } to
                    JSONArray(listOf(buildLog(1, "Plan", "No quota"))).toString()
                "/api/v2/users/me/preferences" -> 200 to preferences
                "/api/v2/chats/files" -> {
                    chatUploads.add(request.url.queryParameter("organization"))
                    uploadStatus to """{"id":"sent"}"""
                }
                "/api/v2/chats/created/workspace-files" -> uploadStatus to
                    """{"path":"/report","name":"report","media_type":"text/html","size":7,"workspace_id":"wa"}"""
                "/api/v2/chats/created/messages" -> {
                    messages.add(body())
                    firstStatus to "{}"
                }
                "/api/v2/chats/created" -> {
                    if (request.method == "PATCH" && body().getBoolean("archived")) archived++
                    cleanupStatus to "{}"
                }
                "/api/v2/chats" -> {
                    created.add(body())
                    if (refuse) 403 to """{"message":"Denied"}""" else 201 to """{"id":"created"}"""
                }
                else -> {
                    val org = request.url.pathSegments[3]
                    when {
                        path.endsWith("/model-overrides") -> if (overridesUnavailable) 503 to "" else 200 to overridesRow
                        path.endsWith("/chats/models") -> if (noModels) 200 to """{"providers":[],"models":[]}""" else 200 to
                            """{"providers":[{"id":"p","available":true,"type":"provider"}],
                            "models":[{"id":"first","organization_id":"$org","enabled":true,"model":"First","ai_provider_id":"p"},
                            {"id":"second","organization_id":"$org","enabled":true,"model":"Second","ai_provider_id":"p",
                            "reasoning_efforts":["low","medium","high"]}]}"""
                        path.endsWith("/mcp-servers") -> 200 to """[{"id":"s","availability":"force_on","enabled":true},
                            {"id":"optional","availability":"default_off","enabled":true}]"""
                        else -> 404 to ""
                    }
                }
            }
            Response.Builder().request(request).code(status).protocol(Protocol.HTTP_1_1).message("")
                .body(response.toResponseBody()).build()
        }.build())
        return NewChat(Session(account, oauth) {}, prefs::get, savedDrafts = drafts) { key, value ->
            if (value == null) prefs.remove(key) else prefs[key] = value
        }
    }

    @Test fun `creation waits for permission and personal overrides even when models load`() = runBlocking {
        val form = form()
        denied = true
        form.load()
        assertTrue(form.state.denied)
        form.edit { it.changed("blocked") }
        form.submit(emptyList())
        denied = false
        overridesUnavailable = true
        form.load()
        assertTrue(form.state.failed)
        assertFalse(form.state.enabled)
        form.submit(emptyList())
        assertTrue(created.isEmpty())
        overridesUnavailable = false
        form.load()
        assertEquals(listOf("a", "b"), form.state.organizations.map { it.id })
        assertEquals("a", form.state.organization)
        assertEquals("second", form.state.model?.id)
        assertEquals("low", form.state.effort)
        assertTrue(form.state.enabled)
    }

    @Test fun `a failed load allows text edits but no other draft changes`() = runBlocking {
        offline = true
        val form = form()
        form.load()
        assertFalse(form.state.canDraft)
        assertTrue(form.state.canWrite)
        assertFalse(form.state.canSend)
        form.edit { it.copy(text = "later") }
        assertEquals("later", form.state.draft.text)
        val files = form.state.draft.files
        form.edit { it.copy(files = it.files + DraftFile(TestFile("text/plain"))) }
        assertEquals(files, form.state.draft.files)
    }

    @Test fun `a skill chip moves with the text after a failed load`() = runBlocking {
        val drafts = store()
        val ship = SkillInvocation(4, "/ship", SkillSource.Personal, "ship")
        val first = form(drafts = drafts)
        first.load()
        first.edit { it.copy("run /ship now", skills = listOf(ship)) }
        first.clear()
        offline = true
        val form = form(drafts = drafts)
        form.restoreDraft()
        form.load()
        assertFalse(form.state.canDraft)
        assertEquals(listOf(ship), form.state.draft.skills)
        form.edit { it.changed("please run /ship now") }
        assertEquals("please run /ship now", form.state.draft.text)
        assertEquals(listOf(ship.copy(start = 11)), form.state.draft.skills)
        form.edit { it.changed("please run /shi now") }
        assertEquals("please run /shi now", form.state.draft.text)
        assertTrue(form.state.draft.skills.isEmpty())
    }

    @Test fun `a form without a usable model cannot be written in`() = runBlocking {
        noModels = true
        val form = form()
        form.load()
        assertTrue(form.state.canDraft)
        assertFalse(form.state.enabled)
        assertFalse(form.state.canWrite)
    }

    @Test fun `a draft written after a failed load survives a successful load`() = runBlocking {
        offline = true
        val form = form()
        form.load()
        form.edit { it.copy(text = "later") }
        offline = false
        form.load()
        assertEquals("later", form.state.draft.text)
        assertTrue(form.state.canDraft)
    }

    @Test fun `a denied or loading form cannot write`() = runBlocking {
        denied = true
        val deniedForm = form()
        deniedForm.load()
        assertTrue(deniedForm.state.denied)
        assertFalse(deniedForm.state.canWrite)
        deniedForm.edit { it.copy(text = "blocked") }
        assertEquals("", deniedForm.state.draft.text)

        denied = false
        val loadingForm = form()
        val gate = CountDownLatch(1).also { hold = it }
        val pending = launch { loadingForm.load() }
        yield()
        assertTrue(loadingForm.state.loading)
        assertFalse(loadingForm.state.canWrite)
        loadingForm.edit { it.copy(text = "blocked") }
        assertEquals("", loadingForm.state.draft.text)
        gate.countDown()
        pending.join()
    }

    @Test fun `a draft written after a failed load is saved`() = runBlocking {
        offline = true
        val drafts = store()
        val first = form(drafts = drafts)
        first.load()
        first.edit { it.copy(text = "later") }
        first.clear()
        val restored = form(drafts = drafts)
        restored.restoreDraft()
        assertEquals("later", restored.state.draft.text)
    }

    @Test fun `the last words of a draft are saved when the form closes`() = runBlocking {
        val first = form(drafts = store())
        first.load()
        val saving = launch { first.saveDrafts() }
        yield()
        first.edit { it.copy(text = "the last words") }
        saving.cancelAndJoin()
        first.edit { it.copy(text = "never shown") }
        val restored = form(drafts = store())
        restored.restoreDraft()
        assertEquals("the last words", restored.state.draft.text)
    }

    @Test fun `a spoken chat dictates once and stays spoken until the form ends`() {
        val form = form()
        form.speak(true)
        form.dictationStarted()
        assertTrue(form.speaking)
        assertFalse(form.dictates)
        form.clear()
        assertFalse(form.speaking)
    }

    @Test fun `a provider key change makes the loaded form stale until it loads again`() = runBlocking {
        val form = form()
        form.load()
        form.edit { it.copy(text = "draft") }
        assertFalse(form.stale)
        form.writes.version++
        assertTrue(form.stale)
        form.load()
        assertFalse(form.stale)
        assertEquals("draft", form.state.draft.text)
    }

    @Test fun `setup is independent of model availability and cleared across organizations`() = runBlocking {
        val form = form()
        form.load()
        assertTrue(form.state.enabled)
        assertNull(form.state.setup)
        form.loadSetup()
        assertEquals(ModelSetup.Member, form.state.setup)
        form.chooseOrganization("b")
        assertNull(form.state.setup)
        form.loadSetup()
        assertNull(form.state.setup)
    }

    @Test fun `MCP choice persists for its organization but cannot follow an organization switch`() = runBlocking {
        val form = form()
        form.load()
        form.toggleMcp("s")
        assertNull(form.state.pickedMcp)
        form.toggleMcp("optional")
        assertEquals(listOf("s", "optional"), form.state.mcpIds)
        form.chooseOrganization("b")
        assertNull(form.state.pickedMcp)
        form.load()
        assertEquals(listOf("s"), form.state.mcpIds)
        form.chooseOrganization("a")
        form.load()
        assertEquals(listOf("s", "optional"), form.state.mcpIds)
        form.edit { it.changed("request") }
        form.submit(emptyList())
        assertEquals(form.state.mcpIds, created.single().getJSONArray("mcp_server_ids").strings())
        assertEquals("https://coder.example.com/agents/settings/mcp-connections", form.mcpConnections.toString())
    }

    @Test fun `loading requires a modifier but an absent saved shortcut defaults to Enter`() = runBlocking {
        val form = form()
        assertTrue(form.state.modifierEnter)
        form.load()
        assertFalse(form.state.modifierEnter)
    }

    @Test fun `saved shortcut keeps modifier required after loading`() = runBlocking {
        val form = form("""{"agent_chat_send_shortcut":"modifier_enter"}""")
        form.load()
        assertTrue(form.state.enabled)
        assertTrue(form.state.modifierEnter)
    }

    @Test fun `organization switch invalidates project and workspace and preserves prompt`() = runBlocking {
        val form = form()
        form.load()
        form.chooseWorkspace("wb")
        assertNull(form.state.workspace)
        form.chooseWorkspace("wa")
        form.chooseProject("project-a")
        form.edit { it.changed("request") }
        form.chooseOrganization("c")
        assertEquals("a", form.state.organization)
        form.chooseOrganization("b")
        assertFalse(form.state.canSend)
        form.load()
        assertEquals("request", form.state.draft.text)
        assertEquals("b", form.state.organization)
        assertNull(form.state.workspace)
        assertNull(form.state.project)
        assertEquals(listOf("wb"), form.state.availableWorkspaces.map { it.id })
        form.chooseEffort("medium")
        form.chooseModel("first")
        assertNull(form.state.effort)
        form.chooseModel("second")
        assertEquals("medium", form.state.effort)
        form.chooseProject("project-a")
        form.chooseWorkspace("wb")
        form.plan()
        form.submit(listOf(ChatProject("project-a", "x", "a")))
        assertFalse(created.single().has("project_id"))
        assertEquals("wb", created.single().getString("workspace_id"))
        assertEquals("plan", created.single().getString("plan_mode"))
        assertEquals("s", created.single().getJSONArray("mcp_server_ids").getString(0))
        assertEquals("Denied", form.state.error)
        assertEquals("request", form.state.draft.text)
        assertTrue(form.recentModels.ids.isEmpty())
        refuse = false
        form.submit(emptyList())
        form.submit(emptyList())
        assertEquals(2, created.size)
        assertEquals("created", form.state.created)
        assertEquals(listOf("second"), form.recentModels.ids)
        assertEquals("", form.state.draft.text)
        form.clear()
        form.load()
        assertEquals("b", form.state.organization)
        assertEquals("wb", form.state.workspace)
        assertEquals("medium", form.state.effort)
        assertNull(form.state.project)
    }

    @Test fun `entering a project loads its organization once, selects it and ends with the form`() = runBlocking {
        val form = form()
        val project = ChatProject("project-b", "B", "b")
        form.enter(project)
        form.load()
        assertEquals("b", form.state.options!!.organization)
        assertEquals("project-b", form.state.project)
        assertFalse(prefs.containsKey("agents.selected-organization-id"))
        // A choice made in the form survives the screen entering again after a rotation, and a reload.
        form.chooseProject(null)
        form.enter(project)
        assertFalse(form.state.loading)
        form.load()
        assertNull(form.state.project)
        form.clear()
        form.load()
        assertEquals("a", form.state.organization)
        assertNull(form.state.project)
        // The same from a form that already loaded, also within one organization.
        form.enter(project)
        assertTrue(form.state.loading)
        form.load()
        assertEquals("project-b", form.state.project)
        form.clear()
        assertEquals("a", form.state.organization)
        form.enter(ChatProject("project-a", "A", "a"))
        form.load()
        assertEquals("project-a", form.state.project)
    }

    @Test fun `each project keeps its own draft apart from the general one`() = runBlocking {
        val form = form()
        val project = ChatProject("project-b", "B", "b")
        val image = sharedImage()
        val review = SkillInvocation(0, "/review", SkillSource.Project, "review")
        form.load()
        form.edit { it.changed("general").copy(files = listOf(photo, image), model = "first") }
        form.enter(project)
        assertEquals(ComposerDraft(), form.state.draft)
        form.load()
        form.edit { it.copy("/review this", files = listOf(photo), skills = listOf(review)) }
        form.clear()
        assertEquals("a", form.state.organization)
        assertEquals("general", form.state.draft.text)
        assertEquals(listOf(photo, image), form.state.draft.files)
        assertEquals("first", form.state.draft.model)
        form.enter(project)
        form.load()
        assertEquals("/review this", form.state.draft.text)
        assertEquals(listOf(photo), form.state.draft.files)
        assertEquals(listOf(review), form.state.draft.skills)
        // Another project's form would not have the action.
        form.chooseProject(null)
        form.clear()
        form.enter(project)
        assertTrue(form.state.draft.skills.isEmpty())
        form.enter(ChatProject("project-a", "A", "a"))
        assertEquals(ComposerDraft(), form.state.draft)
    }

    @Test fun `leaving a project's or a failed build's form brings the general one back`() = runBlocking {
        val form = form()
        form.load()
        form.edit { it.changed("general") }
        form.leave()
        assertEquals("general", form.state.draft.text)
        form.enter(ChatProject("project-b", "B", "b"))
        form.load()
        form.edit { it.changed("for the project") }
        form.leave()
        assertEquals("a", form.state.organization)
        assertEquals("general", form.state.draft.text)
        form.enter("b1")
        form.leave()
        assertNull(form.debug)
        assertEquals("general", form.state.draft.text)
    }

    @Test fun `a failed build fills the form and leaves the saved draft alone`() = runBlocking {
        store().save("new-chat", ComposerDraft("saved"), "a")
        refuse = false
        form(drafts = store()).run {
            load()
            enter("b1")
            assertEquals(BuildDebug.Loading, debug)
            assertEquals(ComposerDraft(), state.draft)
            loadBuild()
            load()
            assertEquals(BuildDebug.Ready, debug)
            assertEquals(buildDebugPrompt(failedBuild()), state.draft.text)
            assertTrue(state.canSend)
            edit { it.changed(it.text + " Please.") }
            // The screen enters again after a rotation.
            enter("b1")
            loadBuild()
            assertTrue(state.draft.text.endsWith(" Please."))
            assertEquals(1, logReads)
            clear()
            assertNull(debug)
            assertEquals("saved", state.draft.text)
            enter("b1")
            loadBuild()
            load()
            submit(emptyList())
            assertEquals("created", state.created)
            assertEquals(listOf<String?>("a"), chatUploads)
            clear()
        }
        assertEquals("saved", store().load("new-chat")?.text)
    }

    @Test fun `a build without a failure or an answer gives the usual form`() = runBlocking {
        store().save("new-chat", ComposerDraft("saved"), "a")
        val form = form(drafts = store())
        failure = failedBuild { put("status", "succeeded") }
        form.enter("b1")
        form.loadBuild()
        assertEquals(BuildDebug.NotFailed(7, "dfraley/my-workspace", "succeeded"), form.debug)
        assertEquals(0, logReads)
        assertEquals("saved", form.state.draft.text)
        failure = null
        form.enter("b2")
        form.loadBuild()
        assertEquals(BuildDebug.Unavailable("Gone"), form.debug)
        form.load()
        form.edit { it.changed("saved again") }
        form.clear()
        assertEquals("saved again", store().load("new-chat")?.text)
    }

    @Test fun `the text of a link shows alone and the saved draft stays`() = runBlocking {
        store().save("new-chat", ComposerDraft("saved"), "a")
        refuse = false
        val form = form(drafts = store())
        form.link("from a link\u202E")
        assertTrue(form.linked)
        form.load()
        assertEquals("from a link", form.state.draft.text)
        assertTrue(form.state.draft.sharedTextRemoved)
        form.edit { it.changed(it.text + "!") }
        form.link("another link")
        assertEquals("another link", form.state.draft.text)
        form.discardLink()
        assertFalse(form.linked)
        assertEquals("saved", form.state.draft.text)
        form.link("closed")
        form.leave()
        assertEquals("saved", form.state.draft.text)
        form.load()
        form.link("sent")
        form.submit(emptyList())
        assertEquals("created", form.state.created)
        form.clear()
        assertFalse(form.linked)
        assertEquals("saved", form.state.draft.text)
        assertEquals("saved", store().load("new-chat")?.text)
    }

    @Test fun `a link keeps what the user was writing, and shared text joins that draft`() = runBlocking {
        val form = form(drafts = store())
        form.load()
        form.edit { it.changed("mine") }
        form.link("from a link")
        assertTrue(form.state.enabled)
        assertEquals("mine", store().load("new-chat")?.text)
        form.share("shared", emptyList())
        assertFalse(form.linked)
        assertEquals("mine\nshared", form.state.draft.text)
        form.enter(ChatProject("project-b", "B", "b"))
        form.link("from a link")
        form.discardLink()
        assertEquals("mine\nshared", form.state.draft.text)
    }

    @Test fun `a project's form replaces a build's`() = runBlocking {
        val form = form()
        form.enter("b1")
        form.loadBuild()
        form.enter(ChatProject("project-b", "B", "b"))
        assertNull(form.debug)
        assertEquals(ComposerDraft(), form.state.draft)
    }

    private fun workspace(id: String, organization: String) = Workspace(id, id, "user", "tester", "t", "T",
        WorkspaceBuild("b", BuildStatus.Running, "start", null, null), organizationId = organization)

    @Test fun `a workspace opens the general form in its organization`() = runBlocking {
        store().save("new-chat", ComposerDraft("saved", files = listOf(photo)), "a")
        val form = form(drafts = store())
        form.enter(workspace("wa", "a"))
        form.load()
        assertEquals("wa", form.state.workspace)
        assertEquals("saved", form.state.draft.text)
        assertEquals(listOf(photo), form.state.draft.files)
        form.enter(ChatProject("project-a", "A", "a"))
        form.load()
        form.enter(workspace("wb", "b"))
        assertFalse(form.state.enabled)
        form.load()
        assertEquals("b", form.state.organization)
        assertEquals("wb", form.state.workspace)
        assertEquals("wb", prefs["agents.selected-workspace-id"])
        assertEquals("saved", form.state.draft.text)
        assertNull(form.state.project)
        form.enter("b1")
        form.loadBuild()
        form.enter(workspace("wa", "a"))
        assertNull(form.debug)
        assertEquals("saved", form.state.draft.text)
    }

    @Test fun `a restart restores the drafts until their chats are created`() = runBlocking {
        val project = ChatProject("project-b", "B", "b")
        form(drafts = store()).run {
            load()
            edit { it.changed("general").copy(files = listOf(photo, sharedImage())) }
            enter(project)
            load()
            edit { it.changed("for the project") }
            clear()
        }
        form(drafts = store()).run {
            enter(project)
            load()
            assertEquals("for the project", state.draft.text)
            refuse = true
            submit(listOf(project))
            clear()
        }
        form(drafts = store()).run {
            enter(project)
            load()
            assertEquals("for the project", state.draft.text)
            refuse = false
            submit(listOf(project))
            assertEquals("created", state.created)
        }
        form(drafts = store()).run {
            enter(project)
            load()
            assertEquals("", state.draft.text)
            clear()
            load()
            assertEquals("general", state.draft.text)
            assertEquals(listOf(photo), state.draft.files)
            submit(emptyList())
        }
        assertNull(disk)
    }

    @Test fun `a restored draft leaves its uploads behind in another organization`() = runBlocking {
        store().save("new-chat", ComposerDraft("request", files = listOf(photo)), "a")
        prefs["agents.selected-organization-id"] = "b"
        val form = form(drafts = store())
        form.load()
        assertEquals("b", form.state.organization)
        assertEquals("request", form.state.draft.text)
        assertTrue(form.state.draft.files.isEmpty())
    }

    @Test fun `shared text joins the saved draft before the form loads`() = runBlocking {
        store().save("new-chat", ComposerDraft("saved"), "a")
        val form = form(drafts = store())
        form.share("shared", emptyList())
        assertEquals("saved\nshared", form.state.draft.text)
        form.load()
        assertEquals("saved\nshared", form.state.draft.text)
    }

    @Test fun `shared hidden characters are removed and the note clears on edit`() = runBlocking {
        val form = form()
        form.load()
        form.share("\uDB40\uDC78shared\u202E", emptyList())
        assertEquals("shared", form.state.draft.text)
        assertTrue(form.state.draft.sharedTextRemoved)
        form.edit { it.changed(it.text + "!") }
        assertEquals("shared!", form.state.draft.text)
        assertFalse(form.state.draft.sharedTextRemoved)
    }

    @Test fun `shared hidden characters keep the removal note when the form loads`() = runBlocking {
        val form = form()
        form.share("\uDB40\uDC78shared\u202E", emptyList())
        assertEquals("shared", form.state.draft.text)
        assertTrue(form.state.draft.sharedTextRemoved)
        form.load()
        assertEquals("shared", form.state.draft.text)
        assertTrue(form.state.draft.sharedTextRemoved)
        form.edit { it.changed(it.text + "!") }
        assertEquals("shared!", form.state.draft.text)
        assertFalse(form.state.draft.sharedTextRemoved)
    }

    @Test fun `shared hidden characters join a filled draft and clearing drops the note`() = runBlocking {
        val form = form()
        form.load()
        form.edit { it.changed("saved") }
        form.share("\uDB40\uDC78shared\u202E", emptyList())
        assertEquals("saved\nshared", form.state.draft.text)
        assertTrue(form.state.draft.sharedTextRemoved)
        form.clear()
        assertFalse(form.state.draft.sharedTextRemoved)
        form.load()
        assertEquals("saved\nshared", form.state.draft.text)
        assertFalse(form.state.draft.sharedTextRemoved)
    }

    @Test fun `clean and Persian shares stay unchanged without a removal note`() = runBlocking {
        val clean = form()
        clean.load()
        clean.share("plain text", emptyList())
        assertEquals("plain text", clean.state.draft.text)
        assertFalse(clean.state.draft.sharedTextRemoved)

        val persian = form()
        persian.load()
        val text = "سلام\u200cجهان"
        persian.share(text, emptyList())
        assertEquals(text, persian.state.draft.text)
        assertFalse(persian.state.draft.sharedTextRemoved)
    }

    @Test fun `closing the form before its draft is read keeps the saved one`() = runBlocking {
        store().save("new-chat", ComposerDraft("saved"), "a")
        form(drafts = store()).clear()
        assertEquals("saved", store().load("new-chat")?.text)
    }

    @Test fun `a project in an organization without permission is refused, not moved elsewhere`() = runBlocking {
        val form = form()
        form.load()
        form.enter(ChatProject("project-c", "C", "c"))
        form.load()
        assertTrue(form.state.denied)
        assertFalse(form.state.enabled)
        assertNull(form.state.project)
        form.clear()
        form.load()
        assertEquals("a", form.state.organization)
        assertTrue(form.state.enabled)
    }

    @Test fun `workspace choice works without a model but generation and planning stay disabled`() = runBlocking {
        val form = form()
        form.load()
        assertTrue(form.state.enabled)
        form.chooseOrganization("b")
        assertFalse(form.state.canDraft)
        noModels = true
        form.load()
        assertNull(form.state.model)
        assertFalse(form.state.enabled)
        form.share("Keep", emptyList())
        assertFalse(form.state.canSend)
        assertTrue(form.state.canDraft)
        form.chooseWorkspace("wa")
        assertNull(form.state.workspace)
        form.chooseWorkspace("wb")
        assertEquals("wb", form.state.workspace)
        assertEquals("wb", prefs["agents.selected-workspace-id"])
        form.chooseWorkspace(null)
        assertNull(form.state.workspace)
        assertNull(prefs["agents.selected-workspace-id"])
        assertEquals("Keep", form.state.draft.text)
        form.plan()
        assertFalse(form.state.planning)
        form.chooseModel("first")
        assertNull(form.state.draft.model)
        form.submit(emptyList())
        assertTrue(created.isEmpty())
        denied = true
        form.load()
        assertTrue(form.state.denied)
        assertFalse(form.state.canDraft)
    }

    @Test fun `a new workspace is attached and the draft stays`() = runBlocking {
        val form = form()
        form.load()
        form.edit { it.changed("Keep").copy(model = "first") }
        val model = form.state.model
        idle = """{"id":"wi","name":"created","organization_id":"a","latest_build":{"resources":[]}}"""
        form.attach(workspace("wi", "a"))
        assertEquals("wi", form.state.workspace)
        assertEquals("Keep", form.state.draft.text)
        assertEquals(model, form.state.model)
        assertEquals(1, form.state.availableWorkspaces.count { it.id == "wi" })
        assertEquals("wi", prefs["agents.selected-workspace-id"])
        assertEquals(listOf("/api/v2/workspaces/wi"), workspaceReads)
    }

    @Test fun `a new workspace of another organization is not attached`() = runBlocking {
        val form = form()
        form.load()
        form.edit { it.changed("Keep").copy(model = "first") }
        val before = form.state
        val saved = prefs.toMap()
        form.attach(workspace("wb", "b"))
        assertEquals(before, form.state)
        assertEquals(saved, prefs)
        assertTrue(workspaceReads.isEmpty())
    }

    private suspend fun NewChat.attach(source: LocalFile): DraftFile {
        val file = DraftFile(source)
        edit { it.copy(files = it.files + file) }
        upload(file)
        return state.draft.files.last()
    }

    @Test fun `an upload and shared text that arrive during a reload stay in the draft`() = runBlocking {
        val form = form()
        form.load()
        val file = DraftFile(TestFile("text/plain"))
        form.edit { it.copy(files = listOf(file)) }
        val gate = CountDownLatch(1).also { hold = it }
        val reload = launch { form.load() }
        yield()
        assertTrue(form.state.loading)
        form.upload(file)
        form.share("Shared", emptyList())
        gate.countDown()
        reload.join()
        assertFalse(form.state.loading)
        assertEquals(UploadedFile.Chat("sent"), form.state.draft.files.single().result)
        assertEquals("Shared", form.state.draft.text)
        assertTrue(form.state.canSend)
    }

    @Test fun `an empty catalog allows a draft and chat uploads but no workspace upload or submission`() = runBlocking {
        val form = form()
        noModels = true
        form.load()
        form.chooseWorkspace("wa")
        assertEquals("wa", form.state.connectedWorkspace)
        form.edit { it.changed("Keep") }
        assertEquals("Keep", form.state.draft.text)
        assertEquals(UploadIssue.NoWorkspace, form.attach(TestFile("application/zip")).issue)
        assertEquals(UploadedFile.Chat("sent"), form.attach(TestFile("text/plain")).result)
        assertEquals(listOf("a"), chatUploads)
        assertFalse(form.state.canSend)
        form.submit(emptyList())
        assertTrue(created.isEmpty())
        noModels = false
        form.load()
        assertTrue(form.state.canSend)
        assertEquals("Keep", form.state.draft.text)
        assertEquals(UploadedFile.Chat("sent"), form.state.draft.files.last().result)
        assertEquals(listOf("a"), chatUploads)
    }

    @Test fun `a file for a stopped workspace waits for its start and goes with the new chat`() = runBlocking {
        fun workspace(status: String, transition: String, agent: String? = null) = """{"id":"wi","name":"idle","organization_id":"a",
            "latest_build":{"status":"$status","transition":"$transition","template_version_id":"v","resources":[{"agents":[
            ${agent?.let { """{"id":"root","status":"$it"}""" }.orEmpty()}]}]}}"""
        idle = workspace("stopped", "stop")
        refuse = false
        val form = form()
        form.load()
        form.chooseWorkspace("wi")
        form.edit { it.changed("Read this") }
        assertEquals(UploadIssue.NoWorkspace, form.attach(TestFile("application/zip")).issue)
        assertEquals(UploadGate.Stopped, form.state.uploadGate)
        startStatus = 403
        form.startWorkspace()
        assertEquals("No quota", form.state.startError?.message)
        assertEquals(UploadGate.Stopped, form.state.uploadGate)
        startStatus = 201
        idle = workspace("starting", "start")
        form.startWorkspace()
        assertNull(form.state.startError)
        assertEquals("v", builds.last().getString("template_version_id"))
        assertEquals(UploadGate.Starting, form.state.uploadGate)
        assertTrue(form.state.draft.files.single().deferred)
        assertFalse(form.state.canSend)
        idle = workspace("running", "start", "connected")
        form.refreshWorkspace()
        assertEquals(UploadGate.Connected, form.state.uploadGate)
        assertTrue(form.state.draft.files.single().deferred)
        assertTrue(form.state.canSend)
    }

    @Test fun `wrong agent and oversized files fail locally while uploaded files stay in the same organization`() = runBlocking {
        val workspace = JSONObject("""{"latest_build":{"resources":[{"agents":[{"id":"one","status":"connected"},
            {"id":"two","status":"disconnected"}]}]}}""")
        assertFalse(BoundWorkspace.decode(workspace).uploads("two"))
        assertTrue(BoundWorkspace.decode(workspace).uploads(null))
        assertTrue(BoundWorkspace.decode(workspace).uploads("missing"))
        val form = form()
        form.load()
        assertEquals(UploadIssue.NoWorkspace, form.attach(TestFile("text/html")).issue)
        assertEquals(UploadIssue.TooLarge(10485761L), form.attach(TestFile("text/plain", 10485761L)).issue)
        assertFalse(form.state.canSend)
        assertEquals(UploadedFile.Chat("sent"), form.attach(TestFile("text/plain")).result)
        assertTrue(form.state.canSend)
        form.clear()
        form.load()
        assertTrue(form.state.canSend)
        form.chooseOrganization("b")
        form.load()
        // Only the file that never found a workspace can still go to one there.
        assertEquals(UploadIssue.NoWorkspace, form.state.draft.files.single().issue)
    }

    private fun sharedImage() = TestFile("image/png").let { DraftFile(it, it.describe(), deferred = true) }

    @Test fun `shared content appends literal text and does not upload until send in the selected organization`() = runBlocking {
        val form = form()
        val image = sharedImage()
        form.share("Draft", listOf(image))
        form.load()
        form.share("/review https://example.com", emptyList())
        form.clear()
        form.load()
        form.chooseOrganization("b")
        form.load()
        assertTrue(form.state.canSend)
        assertEquals(listOf(image), form.state.draft.files)
        assertFalse(image.uploading)
        assertTrue(chatUploads.isEmpty())
        form.submit(emptyList())
        val parts = created.single().getJSONArray("content")
        assertEquals(2, parts.length())
        assertEquals("Draft\n/review https://example.com", parts.getJSONObject(0).getString("text"))
        assertEquals("sent", parts.getJSONObject(1).getString("file_id"))
        assertEquals("Denied", form.state.error)
        refuse = false
        form.submit(emptyList())
        assertEquals(listOf("b"), chatUploads)
        assertEquals("created", form.state.created)
    }

    @Test fun `shared image alone needs no workspace and failed upload does not create a shell`() = runBlocking {
        val form = form()
        form.load()
        val image = sharedImage()
        form.share("", listOf(image))
        assertTrue(form.state.canSend)
        uploadStatus = 503
        form.submit(emptyList())
        assertTrue(created.isEmpty())
        val rejected = form.state.draft.files.single()
        assertTrue(rejected.issue is UploadIssue.Failed)
        assertFalse(form.state.canSend)
        assertTrue(form.state.enabled)
        form.edit { it.replace(rejected, null) }
        form.share("", listOf(sharedImage()))
        uploadStatus = 201
        refuse = false
        form.submit(emptyList())
        assertEquals("sent", created.single().getJSONArray("content").getJSONObject(0).getString("file_id"))
        assertTrue(messages.isEmpty())
    }

    @Test fun `a shared file for the workspace waits until one is chosen`() = runBlocking {
        val form = form()
        val zip = TestFile("application/zip").let { DraftFile(it, it.describe(), deferred = true) }
        form.share("Unpack this", listOf(zip))
        form.load()
        assertEquals(UploadIssue.NoWorkspace, form.state.draft.files.single().issue)
        assertTrue(chatUploads.isEmpty())
        form.chooseWorkspace("wa")
        val waiting = form.state.draft.files.single()
        assertTrue(waiting.deferred && waiting.issue == null)
        assertTrue(form.state.canSend)
        form.share("", listOf(zip.copy(source = TestFile("application/zip"))))
        assertTrue(form.state.draft.files.all { it.deferred && it.issue == null })
        refuse = false
        form.submit(emptyList())
        assertEquals(3, messages.single().getJSONArray("content").length())
    }

    @Test fun `shared images and deferred workspace files arrive in the same initial message`() = runBlocking {
        val form = form()
        form.load()
        form.chooseWorkspace("wa")
        form.attach(TestFile("text/html"))
        form.share("", listOf(sharedImage()))
        refuse = false
        form.submit(emptyList())
        assertEquals(0, created.single().getJSONArray("content").length())
        val parts = messages.single().getJSONArray("content")
        assertEquals("sent", parts.getJSONObject(0).getString("file_id"))
        assertEquals("wa", parts.getJSONObject(1).getString("workspace_file_workspace_id"))
    }

    @Test fun `deferred creation archives unused shells and retries uploads before sending one complete message`() = runBlocking {
        val form = form()
        form.load()
        form.chooseWorkspace("wa")
        form.plan()
        assertTrue(form.attach(TestFile("text/html")).deferred)
        assertTrue(form.state.canSend)
        form.attach(TestFile("text/plain"))
        val draft = form.state.draft
        refuse = false
        uploadStatus = 503
        form.submit(emptyList())
        assertEquals(1, archived)
        assertEquals(0, created.single().getJSONArray("content").length())
        assertTrue(messages.isEmpty())
        assertEquals(draft, form.state.draft)
        uploadStatus = 201
        firstStatus = 503
        form.submit(emptyList())
        assertEquals(2, archived)
        assertEquals(draft, form.state.draft)
        val message = messages.single()
        assertEquals("plan", message.getString("plan_mode"))
        assertEquals("sent", message.getJSONArray("content").getJSONObject(0).getString("file_id"))
        assertEquals("wa", message.getJSONArray("content").getJSONObject(1).getString("workspace_file_workspace_id"))
        cleanupStatus = 409
        form.submit(emptyList())
        assertEquals("created", form.state.created)
        assertTrue(form.state.draft.empty)
    }

    @Test fun `project actions do not leak into a reopened form or a chat after losing the project`() = runBlocking {
        val form = form()
        form.load()
        val option = SkillOption(Skill(SkillSource.Project, "review", ""), "/review")
        fun choose() {
            form.chooseProject("project")
            form.edit { it.changed("/").insert(SlashTrigger(0, ""), option) }
            assertTrue(form.state.canSend)
        }
        choose()
        form.clear()
        form.load()
        assertFalse(form.state.canSend)
        choose()
        form.submit(emptyList())
        assertTrue(created.isEmpty())
        assertFalse(form.state.canSend)
    }

    @Test fun `reopening the form reloads the personal override`() = runBlocking {
        val form = form()
        form.load()
        assertEquals("second", form.state.model?.id)
        assertEquals("low", form.state.effort)
        // A save in settings changed the override; the closed form keeps its
        // state, and reopening clears it so the next load refetches.
        overridesRow = """{"enabled":true,"root":{"is_set":false,"mode":"chat_default"}}"""
        form.clear()
        assertTrue(form.state.loading)
        form.load()
        assertEquals("first", form.state.model?.id)
        assertNull(form.state.effort)
    }

    @Test fun `a saved effort the model no longer offers moves to the nearest one and stays saved`() = runBlocking {
        prefs["agents.reasoning-effort.second"] = "xhigh"
        val form = form()
        form.load()
        assertEquals("high", form.state.effort)
        assertEquals("xhigh", prefs["agents.reasoning-effort.second"])
    }
}
