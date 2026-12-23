package com.coder.agents.workspaces

import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.ShareOption
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class WorkspaceSharingTest {
    private val row = Workspace("w", "dev", "u", "user", "t", "Linux",
        WorkspaceBuild("b", BuildStatus.Running, "start", "v", BuildStatus.Succeeded), organizationId = "org")
    private val calls = mutableListOf<String>()
    private val changes = mutableListOf<String>()
    private var settings: () -> String = { """{"sharing_disabled":false}""" }
    private var users = listOf("ada" to "use")
    private var groups = listOf("ops" to "admin")
    private var listFailure: Exception? = null
    private var changeFailure: Exception? = null
    private var gate: CompletableDeferred<Unit>? = null
    private val builds = WorkspaceBuilds("https://coder.example.com".toHttpUrl(), send = ::respond)

    private suspend fun respond(request: Request): String {
        calls += "${request.method} ${request.url.encodedPath}"
        return when (request.url.encodedPath) {
            "/api/v2/organizations/org/settings/workspace-sharing" -> settings()
            "/api/v2/organizations/org/paginated-members" -> """{"members":[
                {"user_id":"ada","username":"ada","name":"Ada","email":"ada@example.com"},
                {"user_id":"bob","username":"bob","name":"","email":"bob@example.com"},
                {"user_id":"u","username":"user","name":"Owner","email":"u@example.com"}]}"""
            "/api/v2/organizations/org/groups" -> """[{"id":"ops","name":"ops"},{"id":"org","name":"Everyone","organization_id":"org"}]"""
            "/api/v2/workspaces/w/acl" -> if (request.method == "GET") {
                listFailure?.let { throw it }
                acl()
            } else {
                gate?.await()
                changes += Buffer().also { request.body!!.writeTo(it) }.readUtf8()
                changeFailure?.let { throw it }
                val body = JSONObject(changes.last())
                body.optJSONObject("user_roles")?.let { users = users.with(it) }
                body.optJSONObject("group_roles")?.let { groups = groups.with(it) }
                ""
            }
            else -> error(request.url)
        }
    }

    private fun List<Pair<String, String>>.with(roles: JSONObject): List<Pair<String, String>> {
        val id = roles.keys().next()
        return filter { it.first != id } + listOf(id to roles.getString(id)).filter { it.second.isNotEmpty() }
    }

    private fun acl() = JSONObject()
        .put("users", JSONArray(users.map { JSONObject().put("id", it.first).put("username", it.first).put("role", it.second) }))
        .put("group", JSONArray(groups.map { JSONObject().put("id", it.first).put("name", it.first).put("role", it.second) })).toString()

    private fun model(manage: Boolean = true) = WorkspaceSharingModel(builds, "w", "org", manage)
    private fun WorkspaceSharingModel.share(id: String) = shares!!.first { it.target.id == id }
    private fun WorkspaceSharingModel.roles() = shares?.map { it.target.id to it.role }

    @Test fun `the acl lists groups before users`() {
        val shares = decodeWorkspaceShares("""{
            "users":[{"id":"u","username":"sam","name":"Sam Ortiz","role":"use"}],
            "group":[{"id":"g","name":"release","display_name":"Release managers","total_member_count":4,"organization_id":"org","role":"admin"}]}""")
        assertEquals(listOf("Release managers" to "admin", "sam" to "use"), shares.map { it.target.title to it.role })
        assertEquals(4, (shares.first().target as ShareOption.Group).group.totalMemberCount)
        assertEquals("Sam Ortiz", (shares.last().target as ShareOption.User).member.name)
        assertEquals(emptyList<WorkspaceShare>(), decodeWorkspaceShares("{}"))
    }

    @Test fun `who can share manages it and other readers wait for the setting`() = runBlocking {
        val reader = WorkspaceAccess(start = false, stop = false, update = false, siteOwner = false, read = true)
        assertEquals(SharingAccess.Manage, builds.sharing(row, reader.copy(share = true)))
        assertTrue(calls.isEmpty())
        assertEquals(SharingAccess.View, builds.sharing(row, reader))
        settings = { """{"sharing_disabled":true}""" }
        assertNull(builds.sharing(row, reader))
        settings = { throw HttpFailure(404) }
        assertNull(builds.sharing(row, reader))
        assertNull(builds.sharing(row, reader.copy(read = false)))
        assertNull(builds.sharing(row.copy(organizationId = null), reader.copy(share = true)))
    }

    @Test fun `disabled sharing never asks for the list`() = runBlocking {
        settings = { """{"sharing_disabled":true}""" }
        val model = model()
        model.load()
        assertEquals(false, model.allowed)
        assertEquals(listOf("GET /api/v2/organizations/org/settings/workspace-sharing"), calls)
    }

    @Test fun `a failed setting or list retries`() = runBlocking {
        settings = { throw IOException() }
        val model = model()
        model.load()
        assertNull(model.allowed)
        assertTrue(model.failure is IOException)
        settings = { """{"sharing_disabled":false}""" }
        listFailure = IOException()
        model.load()
        assertEquals(true, model.allowed)
        assertNull(model.shares)
        assertTrue(model.failure is IOException)
        listFailure = null
        model.load()
        assertNull(model.failure)
        assertEquals(listOf("ops" to "admin", "ada" to "use"), model.roles())
        listFailure = IOException()
        model.load()
        assertEquals(listOf("ops" to "admin", "ada" to "use"), model.roles())
    }

    @Test fun `the picker leaves out who has access and offers the owner`() = runBlocking {
        val model = model()
        model.load()
        model.loadOptions()
        assertEquals(listOf("org", "bob", "u"), model.options("").map { it.id })
        assertEquals(listOf("bob"), model.options("BOB@").map { it.id })
    }

    @Test fun `adding sends the role and resets the form`() = runBlocking {
        val model = model()
        model.load()
        model.loadOptions()
        assertFalse(model.canAdd)
        model.selection = model.options("bob").single()
        model.newRole = WORKSPACE_ROLE_ADMIN
        model.add()
        assertEquals(listOf("""{"user_roles":{"bob":"admin"}}"""), changes)
        assertEquals(listOf("ops" to "admin", "ada" to "use", "bob" to "admin"), model.roles())
        assertNull(model.selection)
        assertEquals(WORKSPACE_ROLE_USE, model.newRole)
        assertTrue(model.changed!!.added)
    }

    @Test fun `a removal warns about the restart until any later add`() = runBlocking {
        val model = model()
        model.load()
        model.loadOptions()
        model.remove(model.share("ops"))
        assertEquals("""{"group_roles":{"ops":""}}""", changes.last())
        assertTrue(model.needsRestart)
        assertEquals(listOf("ada" to "use"), model.roles())
        model.setRole(model.share("ada"), WORKSPACE_ROLE_ADMIN)
        assertTrue(model.needsRestart)
        model.selection = model.options("bob").single()
        model.add()
        assertFalse(model.needsRestart)
    }

    @Test fun `a failed change shows its error and the next one clears it`() = runBlocking {
        val model = model()
        model.load()
        changeFailure = HttpFailure(400, "Not allowed.")
        model.remove(model.share("ada"))
        assertSame(changeFailure, model.changeError)
        assertFalse(model.needsRestart)
        assertNull(model.changed)
        assertEquals(listOf("ops" to "admin", "ada" to "use"), model.roles())
        changeFailure = null
        model.setRole(model.share("ada"), WORKSPACE_ROLE_ADMIN)
        assertNull(model.changeError)
        assertEquals("admin", model.share("ada").role)
    }

    @Test fun `a saved change shows even when the refresh fails`() = runBlocking {
        val model = model()
        model.load()
        model.loadOptions()
        listFailure = IOException()
        model.setRole(model.share("ada"), WORKSPACE_ROLE_ADMIN)
        model.remove(model.share("ops"))
        model.selection = model.options("bob").single()
        model.add()
        assertEquals(listOf("ada" to "admin", "bob" to "use"), model.roles())
    }

    @Test fun `one change saves at a time and closing the sheet does not stop it`() = runBlocking {
        val model = model()
        model.load()
        model.loadOptions()
        val bob = model.options("bob").single()
        val owner = model.options("user").single()
        gate = CompletableDeferred()
        model.selection = bob
        val add = launch(start = CoroutineStart.UNDISPATCHED) { model.add() }
        assertEquals("bob", model.pending)
        model.remove(model.share("ada"))
        model.selection = owner
        assertFalse(model.canAdd)
        add.cancel()
        gate!!.complete(Unit)
        add.join()
        assertEquals(1, changes.size)
        assertNull(model.pending)
        assertEquals("use", model.share("bob").role)
        assertEquals(owner, model.selection)
    }

    @Test fun `a viewer reads the list and changes nothing`() = runBlocking {
        val model = model(manage = false)
        model.load()
        model.setRole(model.share("ada"), WORKSPACE_ROLE_ADMIN)
        model.remove(model.share("ada"))
        assertTrue(changes.isEmpty())
        assertEquals(listOf("ops" to "admin", "ada" to "use"), model.roles())
    }
}
