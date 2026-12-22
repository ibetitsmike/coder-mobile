package com.coder.agents.ui

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SessionExpired
import com.coder.agents.chats.ChatAcl
import com.coder.agents.chats.ChatCost
import com.coder.agents.chats.ChatPage
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.ChatQuery
import com.coder.agents.chats.ChatSource
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.ChatWatch
import com.coder.agents.chats.ChatWrites
import com.coder.agents.chats.ProjectSkill
import com.coder.agents.chats.ProjectSkillDetail
import com.coder.agents.chats.ProjectSkillEdit
import com.coder.agents.chats.ShareDirectory
import com.coder.agents.chats.ShareOption
import com.coder.agents.chats.SKILL_MAX_SIZE_BYTES
import com.coder.agents.chats.ShareGroup
import com.coder.agents.chats.ShareMember
import com.coder.agents.chats.buildSkillMarkdown
import com.coder.agents.chats.decodeProjectSkill
import com.coder.agents.conversation.Organization
import java.io.IOException
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ProjectSkillsModelTest {
    internal class FakeSource : ChatSource {
        // name -> (metadata row, content), stored per project id.
        val skills = mutableMapOf<String, MutableMap<String, Pair<JSONObject, String>>>()
        // Optional per-project gate: a project id with a gate waits until the
        // test completes it, so one project's answer can stay slow.
        val listGates = mutableMapOf<String, CompletableDeferred<Unit>>()
        var listing = false
        var listFailure: Exception? = null
        var saveFailure: Exception? = null
        val saved = mutableListOf<Pair<String?, ProjectSkillEdit>>()
        var deleted: String? = null

        init {
            skills["p"] = mutableMapOf("lint" to Pair(row("lint"), content("lint")))
        }

        private fun row(name: String, enabled: Boolean = true, action: Boolean = false) = JSONObject()
            .put("id", "id-$name").put("name", name).put("description", "desc").put("enabled", enabled)
            .put("display_name", "").put("action", action).put("model_invocable", true)
            .put("created_at", "2026-01-01T00:00:00Z").put("updated_at", "2026-01-02T00:00:00Z")
        private fun content(name: String) = "---\nname: $name\n---\nBody.\n"

        override val userId = "me"
        override val origin = "https://coder.example.com".toHttpUrl()
        override val writes = ChatWrites { _, _ -> }
        override suspend fun propose(id: String) = "proposed"
        override suspend fun workspaceName(chat: ChatSummary): String? = null
        override suspend fun page(query: ChatQuery, offset: Int) = ChatPage(emptyList(), 0)
        override suspend fun projects(): List<ChatProject> = emptyList()
        override suspend fun organizations(): List<Organization> = emptyList()
        override suspend fun createProject(organization: String, name: String, description: String, icon: String) =
            ChatProject("p", name, organization, update = true)
        override suspend fun updateProject(project: ChatProject, name: String, description: String, icon: String) = project
        override suspend fun deleteProject(project: ChatProject) = Unit

        override suspend fun projectSkills(project: ChatProject): List<ProjectSkill> {
            listing = true
            listFailure?.let { throw it }
            listGates[project.id]?.await()
            return skills.getValue(project.id).values.map { decodeProjectSkill(it.first) }
        }
        override suspend fun projectSkill(project: ChatProject, name: String): ProjectSkillDetail {
            val entry = skills.getValue(project.id)[name] ?: throw HttpFailure(404)
            return ProjectSkillDetail(decodeProjectSkill(entry.first), entry.second)
        }
        override suspend fun saveProjectSkill(project: ChatProject, name: String?, edit: ProjectSkillEdit) {
            saveFailure?.let { throw it }
            saved += name to edit
            val store = skills.getValue(project.id)
            if (name == null) {
                val created = JSONObject()
                    .put("id", "id-new").put("name", "lint").put("description", "desc").put("enabled", true)
                    .put("display_name", "").put("action", false).put("model_invocable", true)
                    .put("created_at", "2026-01-03T00:00:00Z").put("updated_at", "2026-01-03T00:00:00Z")
                store["lint"] = created to requireNotNull(edit.content)
            } else {
                val (row, _) = store.getValue(name)
                edit.enabled?.let { row.put("enabled", it) }
                row.put("updated_at", "2026-01-04T00:00:00Z")
            }
        }
        override suspend fun deleteProjectSkill(project: ChatProject, name: String) {
            deleted = name
            skills.getValue(project.id).remove(name) ?: throw HttpFailure(404)
        }
        override suspend fun showsCost() = false
        override suspend fun chatCost(root: String): ChatCost? = null
        override suspend fun chatAcl(chatId: String): ChatAcl = ChatAcl()
        override suspend fun changeAcl(chatId: String, target: ShareOption, read: Boolean) = Unit
        override suspend fun shareDirectory(organization: String) =
            ShareDirectory(emptyList(), emptyList())
        override suspend fun shareAllowed(chat: ChatSummary) = false
        override suspend fun watch(onOpen: () -> Unit, onUpdate: (ChatWatch) -> Unit) = Unit
    }

    private val project = ChatProject("p", "Project", organization = "org", update = true)
    private fun model(source: FakeSource = FakeSource(), id: String = "p", update: Boolean = true) =
        ProjectSkillsModel(source, ChatProject(id, "Project", organization = "org", update = update),
            onExpired = {}, onChanged = {})
    private fun editor(source: FakeSource, name: String? = null) =
        ProjectSkillsModel(source, project, onExpired = {}).makeEditor(name)

    @Test fun `a first failed load shows the error and a failed refresh keeps the list`() = runBlocking {
        val source = FakeSource()
        val skills = model(source)
        source.listFailure = IOException("offline")
        skills.load()
        assertNull(skills.skills)
        assertTrue(skills.failed)
        source.listFailure = null
        skills.load()
        assertEquals(listOf("lint"), skills.skills.orEmpty().map { it.name })
        source.listFailure = IOException("offline")
        skills.load()
        // The stale list stays visible; the summary shows Unknown instead.
        assertEquals(listOf("lint"), skills.skills.orEmpty().map { it.name })
        assertFalse(skills.failed)
    }

    @Test fun `a slow answer does not land in another project's model`() = runBlocking {
        val source = FakeSource()
        source.skills["q"] = mutableMapOf(
            "two" to Pair(
                JSONObject().put("id", "id-two").put("name", "two").put("description", "").put("enabled", true)
                    .put("display_name", "").put("action", false).put("model_invocable", true),
                "---\nname: two\n---\nB\n"))
        // Only project p's answer is slow, so q's load finishes first.
        source.listGates["p"] = CompletableDeferred()
        val first = model(source, id = "p")
        val second = model(source, id = "q")
        val job = launch { first.load() }
        withTimeout(5000) { while (!source.listing) delay(10) }
        second.load()
        assertEquals(listOf("two"), second.skills.orEmpty().map { it.name })
        source.listGates.getValue("p").complete(Unit)
        job.join()
        assertEquals(listOf("lint"), first.skills.orEmpty().map { it.name })
        // The slow answer landed in its own model, not in q's.
        assertEquals(listOf("two"), second.skills.orEmpty().map { it.name })
    }

    @Test fun `toggling a switch sends the enabled patch and notices failures`() = runBlocking {
        val source = FakeSource()
        val skills = model(source)
        skills.load()
        val lint = skills.skills.orEmpty().single { it.name == "lint" }
        skills.setEnabled(lint, false)
        assertEquals(false, source.saved.single().second.enabled)
        assertEquals(false, skills.isEnabled(skills.skills.orEmpty().single()))
        assertFalse(skills.isPending(skills.skills.orEmpty().single()))
        source.saveFailure = IOException("offline")
        skills.setEnabled(lint, true)
        assertEquals(ProjectSkillsModel.Kind.UpdateFailed, skills.notice?.kind)
        assertEquals("lint", skills.notice?.name)
    }

    @Test fun `deleting notices and a 404 counts as deleted while editing`() = runBlocking {
        val source = FakeSource()
        val skills = model(source)
        skills.load()
        val lint = skills.skills.orEmpty().single { it.name == "lint" }
        assertTrue(skills.remove(lint))
        assertEquals(ProjectSkillsModel.Kind.Deleted, skills.notice?.kind)
        assertTrue(skills.skills.orEmpty().isEmpty())
        skills.load()
        // Delete again: the skill is already gone, so the list reloads empty.
        skills.remove(lint)
        assertEquals(ProjectSkillsModel.Kind.DeletedWhileEditing, skills.notice?.kind)
    }

    @Test fun `a create editor saves the built SKILL file and shows its notice`() = runBlocking {
        val source = FakeSource()
        val skills = model(source)
        skills.load()
        val editor = skills.makeEditor(null)
        editor.name = "new-one"
        editor.body = "Body."
        assertTrue(editor.canSave)
        assertTrue(editor.submit())
        assertEquals(null to ProjectSkillEdit(
            content = buildSkillMarkdown("new-one", "", "Body."), action = false, modelInvocable = true,
            displayName = null), source.saved.single())
        assertEquals(ProjectSkillsModel.Kind.Created, skills.notice?.kind)
    }

    @Test fun `a failed save surfaces the server message`() = runBlocking {
        val source = FakeSource()
        source.saveFailure = HttpFailure(500, apiMessage = "boom", detail = "no")
        val editor = editor(source)
        editor.name = "lint"
        editor.body = "Body."
        assertFalse(editor.submit())
        val error = requireNotNull(editor.submitError)
        assertEquals("boom", (error as HttpFailure).apiMessage)
        assertEquals("no", error.detail)
    }

    @Test fun `saving an edit of a deleted skill closes with the deleted notice`() = runBlocking {
        val source = FakeSource()
        val skills = model(source)
        skills.load()
        val editor = skills.makeEditor("lint")
        editor.load()
        editor.body = "Changed."
        source.saveFailure = HttpFailure(404)
        assertTrue(editor.submit())
        assertEquals(ProjectSkillsModel.Kind.DeletedWhileEditing, skills.notice?.kind)
        assertNull(editor.submitError)
    }

    @Test fun `import limits and read failures map to their own states`() {
        val editor = editor(FakeSource())
        editor.importFile(null)
        assertEquals(ProjectSkillEditor.ImportStatus.ReadFailed, editor.importStatus)
        editor.importFile(ByteArray(0))
        assertEquals(ProjectSkillEditor.ImportStatus.Empty, editor.importStatus)
        editor.importFile(ByteArray(SKILL_MAX_SIZE_BYTES + 1))
        assertEquals(ProjectSkillEditor.ImportStatus.TooLarge, editor.importStatus)
        editor.importFile("not frontmatter".toByteArray())
        assertTrue(editor.importStatus is ProjectSkillEditor.ImportStatus.Parse)
        editor.importFile("---\nname: lint\n---\nBody.\n".toByteArray())
        assertEquals(ProjectSkillEditor.ImportStatus.DoneDetail.Create,
            (editor.importStatus as ProjectSkillEditor.ImportStatus.Done).detail)
        assertEquals("lint", editor.name)
    }

    @Test fun `a viewer cannot edit and sees no take of the fields`() {
        val source = FakeSource()
        val skills = model(source, update = false)
        val editor = skills.makeEditor("lint")
        assertFalse(skills.canEdit)
        assertTrue(editor.isReadOnly)
        assertFalse(editor.canSave)
    }

    @Test fun `a draft restore keeps the fields and the touched problems`() {
        val editor = editor(FakeSource())
        editor.name = "lint"
        editor.description = "Adds a test."
        editor.body = ""
        editor.touch(ProjectSkillEditor.Field.Name)
        editor.touch(ProjectSkillEditor.Field.Body)
        editor.importText = "---\nname: lint\n---\nBody.\n"
        val saved = editor.savedState
        val other = editor(FakeSource())
        other.restore(
            saved[0] as String, saved[1] as String, saved[2] as String, saved[3] as String,
            saved[4] as Boolean, saved[5] as Boolean,
            (saved[6] as List<*>).map { ProjectSkillEditor.Field.valueOf(it as String) }.toSet(),
            saved[7] as String,
        )
        assertEquals("lint", other.name)
        assertEquals("Adds a test.", other.description)
        assertEquals("", other.body)
        assertEquals("---\nname: lint\n---\nBody.\n", other.importText)
        // The touched fields keep their problems after the restore.
        assertNull(other.problem(ProjectSkillEditor.Field.Name))
        assertEquals(ProjectSkillEditor.Problem.BodyRequired,
            other.problem(ProjectSkillEditor.Field.Body))
    }

    @Test fun `an expired session calls onExpired`() = runBlocking {
        val source = FakeSource()
        source.listFailure = SessionExpired()
        var expired = false
        val skills = ProjectSkillsModel(source, project, onExpired = { expired = true })
        skills.load()
        assertTrue(expired)
    }
}
