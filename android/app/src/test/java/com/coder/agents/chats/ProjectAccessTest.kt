package com.coder.agents.chats

import com.coder.agents.auth.HttpFailure
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Buffer
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ProjectAccessTest {
    private val project = ChatProject("p", "Storefront", organization = "org", update = true, share = true)
    private val sam = ShareOption.User(ShareMember("u2", "sam", null, "sam@example.com"))

    private class Source : ProjectAccessSource {
        override val userId = "me"
        var entries = listOf(
            ProjectAccessEntry("own", "Alex", "alex"),
            ProjectAccessEntry("me", "Demo", "demo", role = "admin"),
            ProjectAccessEntry("u", "Priya", "priya", role = "use"),
            ProjectAccessEntry("g", "Release", group = ShareGroup("g", "release", "", 4, "org"), role = "use"),
        )
        var loadFailure: Exception? = null
        var changeFailure: Exception? = null
        var gate: CompletableDeferred<Unit>? = null
        val changes = mutableListOf<Triple<String, Boolean, String>>()
        override suspend fun projectAccess(project: ChatProject): List<ProjectAccessEntry> {
            loadFailure?.let { throw it }
            return entries
        }
        override suspend fun changeProjectAccess(project: ChatProject, id: String, group: Boolean, role: String) {
            gate?.await()
            changes += Triple(id, group, role)
            changeFailure?.let { throw it }
            entries = entries.filter { it.id != id || role.isNotEmpty() }.map { if (it.id == id) it.copy(role = role) else it }
        }
        override suspend fun shareDirectory(organization: String) = ShareDirectory(
            listOf(ShareMember("me", "demo", "Demo", null), ShareMember("own", "alex", "Alex", null),
                ShareMember("u2", "sam", null, "sam@example.com")),
            listOf(ShareGroup("g", "release", "", 4, "org"), ShareGroup("org", "Everyone", "", 9, "org")),
        )
    }

    private fun model(source: Source, project: ChatProject = this.project, onChanged: () -> Unit = {}) =
        ProjectAccessModel(source, project, onChanged = onChanged)

    @Test fun `the list has the owner first, then sorted users and groups`() {
        val entries = decodeProjectAccess("""{
            "owner":{"id":"o","username":"zoe","name":"Zoe","avatar_url":"/z.png"},
            "users":[{"id":"b","username":"sam","name":"","role":"use"},{"id":"a","username":"x","name":"émile","role":"admin"},
                     {"id":"c","username":"y","name":"Eric","role":"later"}],
            "groups":[{"id":"g","name":"release","display_name":"Release","organization_id":"org","total_member_count":4,"role":"use"},
                      {"id":"org","name":"Everyone","display_name":"","organization_id":"org","total_member_count":9,"role":"use"}]}""")
        assertEquals(listOf("Zoe", "émile", "Eric", "sam", "Everyone", "Release"), entries.map { it.name })
        assertEquals("/z.png", entries.first().avatarUrl)
        assertEquals(listOf("zoe", "x", "y", null, null, null), entries.map { it.username })
        assertEquals(listOf(null, "admin", "later", "use", "use", "use"), entries.map { it.role })
        assertEquals(listOf("org"), entries.filter { it.isEveryone }.map { it.id })
    }

    @Test fun `a change names one user or group and the empty role removes it`() {
        val requests = ProjectAccessRequests("https://coder.example.com".toHttpUrl(), project)
        assertEquals("/api/experimental/organizations/org/chats/projects/p/acl", requests.url.encodedPath)
        val change = requests.change("g", group = true, role = "")
        assertEquals("PATCH", change.method)
        val body = JSONObject(Buffer().also { change.body!!.writeTo(it) }.readUtf8())
        assertEquals("""{"group_roles":{"g":""}}""", body.toString())
        val user = requests.change("u", group = false, role = "admin")
        assertEquals("""{"user_roles":{"u":"admin"}}""", Buffer().also { user.body!!.writeTo(it) }.readUtf8())
    }

    @Test fun `managers edit everyone but the owner and themselves`() = runBlocking {
        val source = Source()
        val model = model(source)
        model.load()
        assertEquals(listOf("u", "g"), model.entries.orEmpty().filter(model::isEditable).map { it.id })
        val viewer = model(source, project.copy(share = false))
        viewer.load()
        assertTrue(viewer.entries.orEmpty().none(viewer::isEditable))
        viewer.selection = sam
        assertFalse(viewer.canAdd)
        viewer.remove(viewer.entries.orEmpty().last())
        assertTrue(source.changes.isEmpty())
    }

    @Test fun `the picker leaves out listed people, groups and the viewer`() = runBlocking {
        val model = model(Source())
        model.load()
        assertTrue(model.options("").isEmpty())
        model.loadOptions()
        assertEquals(listOf("org", "u2"), model.options("").map { it.id })
        assertEquals(listOf("u2"), model.options("SAM@").map { it.id })
    }

    @Test fun `a saved change refreshes both lists and resets the form`() = runBlocking {
        val source = Source()
        var refreshes = 0
        val model = model(source) { refreshes++ }
        model.load()
        model.selection = sam
        model.newRole = PROJECT_ROLE_ADMIN
        model.add()
        assertEquals(Triple("u2", false, "admin"), source.changes.single())
        assertNull(model.selection)
        assertEquals(PROJECT_ROLE_USE, model.newRole)
        model.setRole(model.entries!!.first { it.id == "u" }, "admin")
        assertEquals("admin", model.entries!!.first { it.id == "u" }.role)
        model.setRole(model.entries!!.first { it.id == "u" }, "admin")
        model.remove(model.entries!!.first { it.id == "g" })
        assertEquals(Triple("g", true, ""), source.changes.last())
        assertEquals(listOf("own", "me", "u"), model.entries!!.map { it.id })
        assertEquals(3, refreshes)
    }

    @Test fun `a failed change keeps the selection and still refreshes`() = runBlocking {
        val source = Source()
        var refreshes = 0
        val model = model(source) { refreshes++ }
        model.load()
        model.selection = sam
        source.changeFailure = HttpFailure(403)
        model.add()
        assertEquals(sam, model.selection)
        assertTrue(model.changeError is HttpFailure)
        assertNull(model.pending)
        assertEquals(1, refreshes)
        assertFalse(model.sharingDisabled)
    }

    @Test fun `one change runs at a time and finishes after the page closes`() = runBlocking {
        val source = Source()
        val gate = CompletableDeferred<Unit>()
        source.gate = gate
        val model = model(source)
        model.load()
        val change = launch(start = CoroutineStart.UNDISPATCHED) { model.remove(model.entries!!.first { it.id == "u" }) }
        assertEquals("u", model.pending)
        model.remove(model.entries!!.first { it.id == "g" })
        change.cancel()
        gate.complete(Unit)
        change.join()
        assertEquals(listOf("u"), source.changes.map { it.first })
        assertNull(model.pending)
        assertEquals(listOf("own", "me", "g"), model.entries!!.map { it.id })
    }

    @Test fun `a 403 means sharing is off and other failures can be retried`() = runBlocking {
        val source = Source()
        val model = model(source)
        source.loadFailure = HttpFailure(403)
        model.load()
        assertTrue(model.sharingDisabled)
        source.loadFailure = IOException("offline")
        model.load()
        assertFalse(model.sharingDisabled)
        assertTrue(model.failure is IOException)
        source.loadFailure = null
        model.load()
        assertNull(model.failure)
        assertEquals(4, model.entries!!.size)
        // A failed refresh keeps the list, unless sharing was turned off.
        source.loadFailure = IOException("offline")
        model.load()
        assertEquals(4, model.entries!!.size)
        source.loadFailure = HttpFailure(403)
        model.load()
        assertTrue(model.sharingDisabled)
        assertNull(model.entries)
    }
}
