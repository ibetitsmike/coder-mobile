package com.coder.agents.conversation

import com.coder.agents.answer
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SessionExpired
import com.coder.agents.testSession
import com.coder.agents.wire.Organization
import java.util.zip.ZipInputStream
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class SkillSettingsTest {
    private val origin = "https://coder.example.com:8443/".toHttpUrl()
    private val personal = PersonalSkillRequests(origin)

    @Test fun `personal writes use the original name and send only the changed fields`() {
        val list = "${origin}api/experimental/users/me/skills"
        assertEquals(list, personal.list.toString())
        val create = personal.save(null, "file", true)
        assertEquals("POST", create.method)
        assertEquals(list, create.url.toString())
        create.assertBody("""{"content":"file","model_invocable":true}""")
        val edit = personal.save("example", "new", false)
        assertEquals("PATCH", edit.method)
        assertEquals("$list/example", edit.url.toString())
        edit.assertBody("""{"content":"new","model_invocable":false}""")
        personal.save("example", null, false).assertBody("""{"model_invocable":false}""")
        val toggle = personal.enable("example", false)
        assertEquals("PATCH", toggle.method)
        assertEquals(edit.url, toggle.url)
        toggle.assertBody("""{"enabled":false}""")
        assertEquals("DELETE", personal.delete("example").method)
        assertEquals(edit.url, personal.delete("example").url)
        assertThrows(IllegalArgumentException::class.java) { personal.delete("..") }
    }

    @Test fun `the file and the switch agree on automatic use`() {
        fun file(setting: String) = "---\nname: a\n$setting\n---\n"
        val on = SkillEditor("a", file(""))
        val off = on.edited(file("disable-model-invocation: true"))
        assertFalse(off.modelInvocable)
        assertTrue(off.edited(file("disable-model-invocation: false")).modelInvocable)
        // Other edits leave the switch where the user put it.
        val chosen = off.copy(modelInvocable = true)
        assertTrue(chosen.edited(off.content + "more").modelInvocable)
        assertFalse(off.edited("---").modelInvocable)
        assertFalse(off.imported(file("")).modelInvocable)
        assertTrue(off.copy(name = null).imported(file("")).modelInvocable)
        assertFalse(on.imported(file("disable-model-invocation: true")).modelInvocable)
    }

    @Test fun `organization preference writes never edit the shared skill`() {
        val org = SkillRequests(origin, SkillScope("team"))
        val toggle = org.useInChats("s", true)
        assertEquals("PATCH", toggle.method)
        assertEquals("${origin}api/experimental/organizations/team/members/me/skill-preferences", toggle.url.toString())
        toggle.assertBody("""{"skills":{"s":true}}""")
        org.useInChats(null, false).assertBody("""{"all_skills_disabled":true}""")
        val prefs = SkillPreferences.decode("""{"members_can_disable_skills":true,"all_skills_disabled":true,"disabled_skill_ids":["s"]}""")
        assertTrue(prefs.disabled && prefs.editable && "s" in prefs.excluded)
        assertFalse(SkillPreferences.decode("""{"members_can_disable_skills":false}""").editable)
    }

    @Test fun `dashboard visibility is not membership`() {
        val orgs = listOf(Organization("other", "Other", false), Organization("team", "Team", false), Organization("default", "Default", true))
        assertEquals(listOf(orgs[2], orgs[1]), memberOrganizations(orgs, JSONObject("""{"organization_ids":["team","default"]}""")))
    }

    @Test fun `export uses separate skill directories and preserves content`() = runBlocking {
        val skills = managedSkills("""[{"id":"x","name":"one","enabled":true},{"id":"y","name":"two","enabled":false},
            {"id":"z","name":"../invalid","enabled":true}]""")
        val bytes = skillArchive(skills) { "# $it" }
        ZipInputStream(bytes.inputStream()).use { zip ->
            for (name in listOf("one", "two")) {
                assertEquals("$name/SKILL.md", zip.nextEntry.name)
                assertEquals("# $name", zip.readBytes().decodeToString())
            }
            assertNull(zip.nextEntry)
        }
    }

    private var readStatus = 200
    private var writeStatus = 200
    private var stored = listOf("one", "two")
    private var beforeRead: suspend () -> Unit = {}
    private val session = testSession { request ->
        if (request.method == "GET") runBlocking { beforeRead() }
        val path = request.url.encodedPath
        val list = stored.joinToString(",", "[", "]") { """{"id":"$it","name":"$it","enabled":true}""" }
        val body = when {
            path.endsWith("/skill-preferences") -> """{"members_can_disable_skills":true,"disabled_skill_ids":[${if (request.method == "GET") "" else "\"one\""}]}"""
            path.endsWith("/skills") -> list
            else -> """{"content":"# File","model_invocable":false}"""
        }
        answer(request, if (path == "/token") 400 else if (request.method == "GET") readStatus else writeStatus, body)
    }
    private val directory = SkillDirectory(session)
    private fun SkillList.states() = skills!!.associate { it.name to it.enabled }

    @Test fun `confirmed changes show without another load`() = runBlocking {
        val list = SkillList(session, directory)
        list.load()
        readStatus = 500
        list.enable(list.skills!![0], false)
        assertEquals(mapOf("one" to false, "two" to true), list.states())
        list.askToRemove("two")
        list.remove()
        assertNull(list.removing)
        assertEquals(mapOf("one" to false), list.states())
        assertFalse(list.failed)
        assertNull(list.failure)
    }

    @Test fun `a load that began before a change does not undo it`() = runBlocking {
        val list = SkillList(session, directory)
        list.load()
        beforeRead = { beforeRead = {}; list.enable(list.skills!![0], false) }
        list.load()
        assertEquals(mapOf("one" to false, "two" to true), list.states())

        val shared = SkillList(session, directory, SkillRequests(session.account.origin, SkillScope("team")), list.skills)
        shared.load()
        beforeRead = { beforeRead = {}; shared.enable(shared.skills!![0], false) }
        shared.load()
        assertEquals(setOf("one"), shared.preferences!!.excluded)
    }

    @Test fun `a saved skill closes the editor even when the list fails to load`() = runBlocking {
        val list = SkillList(session, directory)
        list.load()
        list.open("one")
        assertEquals(SkillEditor("one", "# File", modelInvocable = false), list.editor)
        writeStatus = 500
        list.save(list.editor!!.edited("# New"))
        assertEquals("one", list.editor?.name)
        assertTrue(list.failure is HttpFailure)
        writeStatus = 200
        readStatus = 500
        list.save(list.editor!!.edited("# New"))
        assertNull(list.editor)
        assertNull(list.failure)
        assertTrue(list.failed)
        assertEquals(setOf("one", "two"), list.states().keys)
        readStatus = 200
        stored = listOf("new")
        list.load()
        assertEquals(setOf("new"), list.states().keys)
    }

    @Test fun `organization choices change only the preferences`() = runBlocking {
        val team = Organization("team", "Team", true)
        val list = session.organizationSkills(directory, listOf(team)).getValue(team)!!
        list.load()
        assertEquals(emptySet<String>(), list.preferences!!.excluded)
        list.enable(list.skills!![0], false)
        assertEquals(setOf("one"), list.preferences!!.excluded)
        assertEquals(mapOf("one" to true, "two" to true), list.states())
        readStatus = 500
        assertNull(session.organizationSkills(directory, listOf(team)).getValue(team))
        readStatus = 200
        stored = emptyList()
        assertTrue(session.organizationSkills(directory, listOf(team)).isEmpty())
    }

    @Test fun `an expired session changes nothing and shows no failure`() {
        val list = SkillList(session, directory)
        runBlocking { list.load() }
        writeStatus = 401
        assertThrows(SessionExpired::class.java) { runBlocking { list.enable(list.skills!![0], false) } }
        assertEquals(mapOf("one" to true, "two" to true), list.states())
        assertNull(list.failure)
        assertFalse(list.busy)
    }
}
