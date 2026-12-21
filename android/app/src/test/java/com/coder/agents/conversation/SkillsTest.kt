package com.coder.agents.conversation

import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class SkillsTest {
    private val scope = SkillScope("org key", "p")
    private val personal = Skill(SkillSource.Personal, "deploy", "Ship")
    private val list = JSONArray("""[{"name":"review","enabled":true,"id":"a","action":true,"display_name":"Review changes"},
        {"name":"build","enabled":true,"id":"b"},{"name":"disabled","enabled":false,"id":"c"}]""")

    @Test fun `only complete skills for this scope are reused for less than a minute`() {
        val cached = Skills(scope, listOf(personal), emptySet())
        assertTrue(cached.reusableFor(scope, 59_999_999_999L))
        assertFalse(cached.reusableFor(scope, 60_000_000_000L))
        assertFalse(cached.reusableFor(scope.copy(project = null), 0))
        assertFalse(cached.reusableFor(scope.copy(organization = "other"), 0))
        assertFalse(cached.copy(failed = setOf(SkillSource.Personal)).reusableFor(scope, 0))
    }

    @Test fun `query paths are scoped to me and to the current organization and project`() {
        val urls = SkillRequests("https://coder.example.com".toHttpUrl(), scope)
        val org = "/api/experimental/organizations/org%20key"
        assertEquals("/api/experimental/users/me/skills", urls.personal.encodedPath)
        assertEquals("$org/skills", urls.skills.encodedPath)
        assertEquals("$org/members/me/skill-preferences", urls.preferences.encodedPath)
        assertEquals("$org/chats/projects/p/skills", urls.project!!.encodedPath)
        assertNull(SkillRequests(urls.skills, scope.copy(project = null)).project)
    }

    @Test fun `organization skills respect member opt outs only when the organization allows disabling`() {
        val preferences = JSONObject("""{"members_can_disable_skills":true,"all_skills_disabled":false,"disabled_skill_ids":["a"]}""")
        fun active() = decodeSkills(SkillSource.Organization, list, preferences)!!.map { it.name }
        assertEquals(listOf("build"), active())
        preferences.put("all_skills_disabled", true)
        assertTrue(active().isEmpty())
        preferences.put("members_can_disable_skills", false)
        assertEquals(listOf("review", "build"), active())
        assertNull(decodeSkills(SkillSource.Organization, list))
        assertTrue(decodeSkills(SkillSource.Organization, JSONArray())!!.isEmpty())
        assertEquals("Review changes", decodeSkills(SkillSource.Project, list)!!.first().actionLabel)
    }

    @Test fun `project actions use display labels with stable ties and keep their invocation identities`() {
        val rows = JSONArray("""[
            {"name":"z", "display_name":"Review", "enabled":true, "action":true},
            {"name":"build", "display_name":"", "enabled":true, "action":true},
            {"name":"a", "display_name":"Review", "enabled":true, "action":true},
            {"name":"ship", "display_name":"Analyze", "enabled":true, "action":true},
            {"name":"off", "enabled":false, "action":true},
            {"name":"ordinary", "enabled":true}
        ]""")
        val skills = decodeSkills(SkillSource.Project, rows)!!
        val menu = SkillMenu(skills + personal.copy(name = "build"), emptySet())
        assertEquals(listOf("Analyze", "build", "Review", "Review"), menu.projectActions.map { it.skill.actionLabel })
        assertEquals(listOf("/ship", "/project/build", "/z", "/a"), menu.projectActions.map { it.alias })
        assertEquals(listOf("/ship", null, "/z", "/a"), menu.projectActions.map { it.skill.actionCommand })
        assertEquals("/same", skills.first().copy(name = "same", displayName = "same").actionCommand)
        assertNotNull(menu.exact("/ordinary"))
    }

    @Test fun `enabled collisions require qualification and every unknown source hides built ins`() {
        val org = personal.copy(source = SkillSource.Organization)
        val menu = SkillMenu(listOf(personal, org, org.copy(name = "compact")), emptySet())
        assertNull(menu.exact("/deploy"))
        assertEquals(org, menu.exact("/org/deploy")?.skill)
        assertEquals(listOf(ChatCommand.Clear), menu.commands)
        val unresolved = SkillMenu(listOf(personal), setOf(SkillSource.Project))
        assertNull(unresolved.exact("/deploy"))
        assertEquals(personal, unresolved.exact("/personal/deploy")?.skill)
        assertTrue(unresolved.commands.isEmpty())
    }

    @Test fun `workspace uses first pinned healthy skill per name and personal group ranks prefixes before descriptions`() {
        val pinned = PinnedContext.decode(JSONObject("""{"resources":[
            {"kind":"skill","status":"ok","skill_name":"doc","skill_description":"one","source":"a"},
            {"kind":"skill","status":"ok","skill_name":"doc","skill_description":"two","source":"b"},
            {"kind":"skill","status":"ok","source":"/folder/compact"},
            {"kind":"skill","status":"invalid","skill_name":"clear","source":"c"}]}"""))
        val menu = Skills(scope, listOf(personal, personal.copy(name = "alpha", description = "deploy"),
            personal.copy(name = "predeploy")), emptySet()).menu(pinned)
        assertEquals(listOf("deploy", "predeploy", "alpha"), menu.matches("DE").map { it.skill.name })
        assertEquals("/deploy", menu.matches("personal/dep").single().alias)
        assertEquals("one", menu.exact("/workspace/doc")?.skill?.description)
        assertNull(menu.exact("/doc"))
        assertEquals(4, menu.options.size)
        assertEquals(2, menu.commands.size)
    }
}
