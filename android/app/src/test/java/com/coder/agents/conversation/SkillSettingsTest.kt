package com.coder.agents.conversation

import java.util.zip.ZipInputStream
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class SkillSettingsTest {
    private val origin = "https://coder.example.com:8443/".toHttpUrl()
    private val personal = PersonalSkillRequests(origin)

    @Test fun `personal writes use the original name and send only the changed field`() {
        val list = "${origin}api/experimental/users/me/skills"
        assertEquals(list, personal.list.toString())
        val create = personal.save(null, "file")
        assertEquals("POST", create.method)
        assertEquals(list, create.url.toString())
        create.assertBody("""{"content":"file"}""")
        val edit = personal.save("example", "new")
        assertEquals("PATCH", edit.method)
        assertEquals("$list/example", edit.url.toString())
        edit.assertBody("""{"content":"new"}""")
        val toggle = personal.enable("example", false)
        assertEquals("PATCH", toggle.method)
        assertEquals(edit.url, toggle.url)
        toggle.assertBody("""{"enabled":false}""")
        assertEquals("DELETE", personal.delete("example").method)
        assertEquals(edit.url, personal.delete("example").url)
        assertThrows(IllegalArgumentException::class.java) { personal.delete("..") }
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
}
