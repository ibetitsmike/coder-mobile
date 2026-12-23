package com.coder.agents.chats

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SessionExpired
import com.coder.agents.conversation.Organization
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ProjectFormTest {
    private class FakeSource : FakeChatSource() {
        var createFailure: Exception? = null
        var created: List<String>? = null
        var updated: List<String>? = null
        var gate: CompletableDeferred<Unit>? = null
        private val project = ChatProject("p", "Project", organization = "org-a", update = true)

        override val userId = "me"
        override val origin = "https://coder.example.com".toHttpUrl()
        override val writes = ChatWrites { _, _ -> }
        override suspend fun propose(id: String) = "proposed"
        override suspend fun workspaceName(chat: ChatSummary): String? = null
        override suspend fun page(query: ChatQuery, offset: Int) = ChatPage(emptyList(), 0)
        override suspend fun projects(): List<ChatProject> = emptyList()
        override suspend fun organizations(): List<Organization> = emptyList()
        override suspend fun createProject(organization: String, name: String, description: String, icon: String): ChatProject {
            createFailure?.let { throw it }
            gate?.await()
            created = listOf(organization, name, description, icon)
            return project
        }
        override suspend fun updateProject(project: ChatProject, name: String, description: String, icon: String): ChatProject {
            createFailure?.let { throw it }
            gate?.await()
            updated = listOf(name, description, icon)
            return project
        }
        override suspend fun deleteProject(project: ChatProject) = Unit
    override suspend fun projectSkills(project: ChatProject): List<ProjectSkill> = emptyList()
    override suspend fun projectSkill(project: ChatProject, name: String): ProjectSkillDetail =
        error("not called")
    override suspend fun saveProjectSkill(project: ChatProject, name: String?, edit: ProjectSkillEdit) = Unit
    override suspend fun deleteProjectSkill(project: ChatProject, name: String) = Unit
        override suspend fun showsCost() = false
        override suspend fun chatCost(root: String): ChatCost? = null
        override suspend fun chatAcl(chatId: String): ChatAcl = ChatAcl()
        override suspend fun changeAcl(chatId: String, target: ShareOption, read: Boolean) = Unit
        override suspend fun shareDirectory(organization: String) =
            ShareDirectory(emptyList(), emptyList())
        override suspend fun shareAllowed(chat: ChatSummary) = false
        override suspend fun watch(onOpen: () -> Unit, onUpdate: (ChatWatch) -> Unit) = Unit
    }

    private val orgs = listOf(
        Organization("org-a", "Acme", default = true),
        Organization("org-b", "Beta", default = false),
    )

    private fun createForm(source: FakeSource = FakeSource(), orgs: List<Organization> = this.orgs) =
        ProjectForm(source, null, orgs)

    private val edit = ChatProject("p", "Project", organization = "org-a", description = "Old",
        icon = "/emojis/1f4c1.png", update = true)

    @Test fun `the name is required once touched`() {
        val form = createForm()
        assertNull(form.problem(ProjectForm.Field.Name))
        form.touch(ProjectForm.Field.Name)
        assertEquals(ProjectForm.Problem.Required, form.problem(ProjectForm.Field.Name))
    }

    @Test fun `a too long value shows before the field is touched`() {
        val form = createForm()
        form.name = "n".repeat(ProjectForm.nameMax + 1)
        assertEquals(ProjectForm.Problem.TooLong(ProjectForm.nameMax), form.problem(ProjectForm.Field.Name))
        form.description = "d".repeat(ProjectForm.descriptionMax + 1)
        assertEquals(ProjectForm.Problem.TooLong(ProjectForm.descriptionMax),
            form.problem(ProjectForm.Field.Description))
        form.icon = "/emojis/" + "a".repeat(ProjectForm.iconMax - 8) + ".png"
        assertEquals(ProjectForm.Problem.TooLong(ProjectForm.iconMax), form.problem(ProjectForm.Field.Icon))
    }

    @Test fun `the create form needs an organization from the offered list`() {
        val form = createForm().apply { organizationID = "" }
        form.name = "New"
        form.touch(ProjectForm.Field.Organization)
        assertEquals(ProjectForm.Problem.Required, form.problem(ProjectForm.Field.Organization))
        form.organizationID = "gone"
        assertEquals(ProjectForm.Problem.Unavailable, form.problem(ProjectForm.Field.Organization))
        form.organizationID = "org-b"
        assertNull(form.problem(ProjectForm.Field.Organization))
    }

    @Test fun `an edit form has no organization problem`() {
        val form = ProjectForm(FakeSource(), edit, orgs)
        form.organizationID = "gone"
        assertNull(form.problem(ProjectForm.Field.Organization))
        assertFalse(form.organizations.isNotEmpty())
    }

    @Test fun `counters show within thirty characters of the limit`() {
        val form = createForm()
        assertNull(form.counter(ProjectForm.Field.Organization))
        assertNull(form.counter(ProjectForm.Field.Name))
        form.name = "n".repeat(ProjectForm.nameMax - ProjectForm.counterMargin + 1)
        assertEquals(ProjectForm.nameMax - ProjectForm.counterMargin + 1 to ProjectForm.nameMax,
            form.counter(ProjectForm.Field.Name))
        form.description = "d".repeat(ProjectForm.descriptionMax - ProjectForm.counterMargin)
        assertNull(form.counter(ProjectForm.Field.Description))
    }

    @Test fun `counter lengths count code points not chars`() {
        val form = createForm()
        form.name = "\uD83D\uDCC1".repeat(35) // 35 code points, 70 chars
        assertEquals(35 to ProjectForm.nameMax, form.counter(ProjectForm.Field.Name))
    }

    @Test fun `an unchanged edit cannot save until a value changes`() {
        val form = ProjectForm(FakeSource(), edit, orgs)
        assertFalse(form.canSave)
        form.name = " Project "
        assertFalse(form.canSave) // trimming alone is not a change
        form.description = "New"
        assertTrue(form.canSave)
    }

    @Test fun `a create form cannot save without a change`() {
        val form = createForm()
        assertFalse(form.canSave)
        form.name = "New"
        assertTrue(form.canSave)
        form.organizationID = "gone"
        assertFalse(form.canSave) // no selected organization
    }

    @Test fun `a create form saves the trimmed values`() = runBlocking {
        val source = FakeSource()
        val form = createForm(source)
        form.name = " Name "
        form.description = " Desc "
        form.icon = " /emojis/1f44b.png "
        form.organizationID = "org-b"
        val saved = form.submit()
        assertEquals(listOf("org-b", "Name", "Desc", "/emojis/1f44b.png"), source.created)
        assertEquals("p", saved?.id)
        assertFalse(form.saving)
    }

    @Test fun `an edit form sends all three values`() = runBlocking {
        val source = FakeSource()
        val form = ProjectForm(source, edit, orgs)
        form.description = " New "
        val saved = form.submit()
        assertEquals(listOf("Project", "New", "/emojis/1f4c1.png"), source.updated)
        assertEquals("p", saved?.id)
    }

    @Test fun `a form that cannot save makes no request`() = runBlocking {
        val source = FakeSource()
        val form = createForm(source)
        assertNull(form.submit())
        assertNull(source.created)
    }

    @Test fun `a validation failure lands on the touched field`() = runBlocking {
        val source = FakeSource()
        source.createFailure = HttpFailure(400, fields = mapOf("name" to "taken"))
        val form = createForm(source)
        form.name = "Name"
        assertNull(form.submit())
        assertEquals(ProjectForm.Problem.Api("taken"), form.problem(ProjectForm.Field.Name))
        assertNull(form.alert) // field errors stay on the fields
    }

    @Test fun `picking an icon clears its field error`() = runBlocking {
        val source = FakeSource()
        source.createFailure = HttpFailure(400, fields = mapOf("icon" to "bad icon"))
        val form = createForm(source)
        form.name = "Name"
        assertNull(form.submit())
        assertEquals(ProjectForm.Problem.Api("bad icon"), form.problem(ProjectForm.Field.Icon))
        form.pickIcon("/emojis/1f44b.png")
        assertNull(form.problem(ProjectForm.Field.Icon))
        assertEquals("/emojis/1f44b.png", form.icon)
    }

    @Test fun `an error without field problems raises the alert`() = runBlocking {
        val source = FakeSource()
        source.createFailure = HttpFailure(500, apiMessage = "boom", detail = "no")
        val form = createForm(source)
        form.name = "Name"
        assertNull(form.submit())
        assertEquals("boom" to "no", form.alert)
    }

    @Test fun `a non http error falls back to the generic alert`() = runBlocking {
        val source = FakeSource()
        source.createFailure = IOException("offline")
        val form = createForm(source)
        form.name = "Name"
        assertNull(form.submit())
        assertEquals(null to null, form.alert)
    }

    @Test fun `an expired session saves nothing and shows no alert`() {
        val source = FakeSource()
        source.createFailure = SessionExpired()
        val form = createForm(source)
        form.name = "Name"
        assertThrows(SessionExpired::class.java) { runBlocking { form.submit() } }
        assertFalse(form.saving)
        assertNull(form.alert)
    }

    @Test fun `a saving form cannot save again`() = runBlocking {
        val source = FakeSource()
        source.gate = CompletableDeferred()
        val form = createForm(source)
        form.name = "Name"
        val job = launch { form.submit() }
        withTimeout(5000) {
            while (!form.saving) delay(10)
        }
        assertFalse(form.canSave)
        source.gate?.complete(Unit)
        job.join()
        assertFalse(form.saving)
        assertTrue(form.canSave)
    }

    @Test fun `the saved state restores the values and touches`() {
        val form = createForm()
        form.description = "Desc"
        form.touch(ProjectForm.Field.Name)
        val saved = form.savedState
        val other = createForm()
        other.restore(
            saved[0] as String, saved[1] as String, saved[2] as String, saved[3] as String,
            (saved[4] as List<*>).map { ProjectForm.Field.valueOf(it as String) }.toSet(),
        )
        assertEquals("Desc", other.description)
        // The restored touch shows the empty name's required error.
        assertEquals(ProjectForm.Problem.Required, other.problem(ProjectForm.Field.Name))
        assertNull(other.problem(ProjectForm.Field.Description))
    }

    @Test fun `the organization help covers none available and vanished`() {
        val empty = ProjectForm(FakeSource(), null, emptyList())
        assertEquals(ProjectForm.OrganizationHelp.NoneAvailable, empty.organizationHelp)
        val form = createForm()
        assertNull(form.organizationHelp)
        form.organizationID = "gone"
        assertEquals(ProjectForm.OrganizationHelp.Vanished, form.organizationHelp)
    }
}
