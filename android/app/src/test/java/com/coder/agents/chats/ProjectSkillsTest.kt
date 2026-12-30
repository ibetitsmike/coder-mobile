package com.coder.agents.chats

import java.time.Instant
import okio.Buffer
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ProjectSkillsTest {
    @Test fun `the demo fixture decodes into project skills`() {
        val rows = requireNotNull(javaClass.getResourceAsStream("/demo/skills.json"))
            .bufferedReader().use { it.readText() }
        val orgJson = org.json.JSONArray(rows)
        val skills = List(orgJson.length()) { decodeProjectSkill(orgJson.getJSONObject(it)) }
        val skill = skills.single()
        assertEquals("release-notes", skill.name)
        assertEquals("6f5e85db-2957-5712-8a96-0aed4aff2008", skill.id)
        assertTrue(skill.enabled)
        assertTrue(skill.modelInvocable)
        assertFalse(skill.action)
        assertEquals("", skill.displayName)
        assertEquals(Instant.parse("2025-12-07T12:00:00Z"), skill.updatedAt)
        // The composer's copy keeps the content; the list row does not need it.
        assertEquals("Draft release notes from the pull requests merged since the last tag.", skill.description)
    }

    @Test fun `missing optional fields decode as defaults`() {
        val skill = decodeProjectSkill(JSONObject("{}"))
        assertEquals("", skill.id)
        assertEquals("", skill.name)
        assertEquals("", skill.description)
        assertFalse(skill.enabled)
        assertFalse(skill.action)
        assertFalse(skill.modelInvocable)
        assertNull(skill.updatedAt)
    }

    @Test fun `the detail decodes the stored content`() {
        val body = """{"id":"x","name":"lint","description":"d","enabled":true,
            "display_name":"Lint","action":true,"model_invocable":false,
            "updated_at":"2026-01-02T03:04:05.000000Z","content":"---\nname: lint\n---\n\nbody\n"}"""
        val detail = decodeProjectSkillDetail(body)
        assertEquals("Lint", detail.skill.displayName)
        assertTrue(detail.skill.action)
        assertEquals(Instant.parse("2026-01-02T03:04:05Z"), detail.skill.updatedAt)
        assertEquals("---\nname: lint\n---\n\nbody\n", detail.content)
    }

    @Test fun `a create body carries the frontmatter content and the action fields`() {
        val edit = ProjectSkillEdit(content = "---\nname: lint\n---\n\nbody\n", action = true,
            modelInvocable = true, displayName = "")
        val body = ProjectSkillRequests("https://coder.example.com".toHttpUrl(), "org", "p").create(edit)
        assertEquals("POST", body.method)
        assertEquals("/api/experimental/organizations/org/chats/projects/p/skills", body.url.encodedPath)
        val payload = JSONObject(Buffer().apply { body.body!!.writeTo(this) }.readUtf8())
        assertEquals("---\nname: lint\n---\n\nbody\n", payload.getString("content"))
        assertEquals(true, payload.getBoolean("action"))
        assertEquals(true, payload.getBoolean("model_invocable"))
        // An action with no display name clears the stored one.
        assertEquals("", payload.getString("display_name"))
        assertFalse(payload.has("enabled"))
    }

    @Test fun `a save with unchanged content omits it and the toggle sends only enabled`() {
        val requests = ProjectSkillRequests("https://coder.example.com".toHttpUrl(), "org", "p")
        val update = requests.update("lint", ProjectSkillEdit(action = false, modelInvocable = true,
            displayName = null))
        assertEquals("PATCH", update.method)
        assertEquals("/api/experimental/organizations/org/chats/projects/p/skills/lint", update.url.encodedPath)
        val payload = JSONObject(Buffer().apply { update.body!!.writeTo(this) }.readUtf8())
        assertEquals(false, payload.getBoolean("action"))
        assertEquals(true, payload.getBoolean("model_invocable"))
        // The action is off, so the stored display name is left alone.
        assertFalse(payload.has("display_name"))
        assertFalse(payload.has("content"))
        val toggle = requests.update("lint", ProjectSkillEdit(enabled = false))
        val toggleBody = JSONObject(Buffer().apply { toggle.body!!.writeTo(this) }.readUtf8())
        assertEquals(false, toggleBody.getBoolean("enabled"))
        assertEquals(1, toggleBody.length())
    }

    @Test fun `delete names the skill`() {
        val delete = ProjectSkillRequests("https://coder.example.com".toHttpUrl(), "org", "p").delete("lint")
        assertEquals("DELETE", delete.method)
        assertEquals("/api/experimental/organizations/org/chats/projects/p/skills/lint", delete.url.encodedPath)
        assertEquals(0, delete.body!!.contentLength())
    }

    @Test fun `skill names must be lowercase kebab-case within the byte limit`() {
        assertTrue(isValidSkillName("release-notes"))
        assertTrue(isValidSkillName("a2"))
        assertFalse(isValidSkillName("Release-Notes"))
        assertFalse(isValidSkillName("-leading"))
        assertFalse(isValidSkillName("double--hyphen"))
        assertFalse(isValidSkillName("with_underscore"))
        assertFalse(isValidSkillName(""))
        // 256 bytes of 'a' passes, 257 fails.
        assertEquals(256, "a".repeat(256).toByteArray().size)
        assertTrue(isValidSkillName("a".repeat(256)))
        assertFalse(isValidSkillName("a".repeat(257)))
    }

    @Test fun `descriptions have a byte limit and content is measured in bytes`() {
        assertTrue(isValidSkillDescription("ok"))
        assertFalse(isValidSkillDescription("é".repeat(2049)))
        assertTrue(isValidSkillDescription("é".repeat(2048)))
        assertEquals("64.0 KiB", formatKiB(SKILL_MAX_SIZE_BYTES))
    }

    @Test fun `the editor body builds SKILL file frontmatter`() {
        assertEquals("---\nname: lint\n---\nBody text.\n",
            buildSkillMarkdown("lint", "", "  Body text.  "))
        assertEquals("---\nname: lint\ndescription: \"Adds a test.\"\n---\nBody text.\n",
            buildSkillMarkdown("lint", "Adds a test.", "Body text."))
        assertEquals("---\nname: lint\ndescription: \"Says \\\"hi\\\" and \\\\backslash.\"\n---\nBody.\n",
            buildSkillMarkdown("lint", "Says \"hi\" and \\backslash.", "Body."))
        // The web quotes a name YAML would read as a number.
        assertEquals("---\nname: \"2024-review\"\n---\nBody.\n",
            buildSkillMarkdown("2024-review", "", "Body."))
        assertEquals("---\nname: lint\n---\nOne.\n\nTwo.\n",
            buildSkillMarkdown("lint", "", "One.\n\nTwo."))
    }

    @Test fun `parsed SKILL file fills the editor fields`() {
        val parsed = parseSkillMarkdown(
            "\uFEFF---\r\nname: release-notes\r\ndescription: \"Writes notes\"\r\ndisable-model-invocation: true\r\n---\r\n\r\nWrite the notes.\r\n")
        assertEquals("release-notes", parsed.name)
        assertEquals("Writes notes", parsed.description)
        assertEquals("Write the notes.", parsed.body)
        assertEquals(false, parsed.modelInvocable)
        val plain = parseSkillMarkdown("---\nname: lint\n---\n\nBody\n")
        assertNull(plain.modelInvocable)
        assertEquals("", plain.description)
    }

    @Test fun `round tripping an edit keeps the fields`() {
        val description = "Says \"hi\""
        val markdown = buildSkillMarkdown("lint", description, "Body.")
        val parsed = parseSkillMarkdown(markdown)
        assertEquals("lint", parsed.name)
        assertEquals(description, parsed.description)
        assertEquals("Body.", parsed.body)
    }

    @Test fun `frontmatter reads the YAML forms a SKILL file uses`() {
        fun parse(vararg lines: String) = parseSkillMarkdown("---\n${lines.joinToString("\n")}\n---\nBody.\n")
        val lists = parse("# A comment", "name: lint # inline", "allowed-tools:", "  - Bash", "  - Read", "description: 'It''s: fine'")
        assertEquals("lint", lists.name)
        assertEquals("It's: fine", lists.description)
        assertEquals("one two\nthree", parse("name: a", "description: >-", "  one", "  two", "", "  three").description)
        assertEquals("one\n  two", parse("name: a", "description: |", "  one", "    two").description)
        assertEquals("plain text goes on", parse("name: a", "description: plain text", "  goes on").description)
        assertEquals("a \"b\" \\ é", parse("name: a", "description: \"a \\\"b\\\" \\\\ \\u00e9\"").description)
        assertNull(parse("name: a", "disable-model-invocation: \"true\"").modelInvocable)
        assertEquals(true, parse("name: a", "disable-model-invocation: false").modelInvocable)
        assertEquals(false, parse("name: a", "disable-model-invocation: true # manual only", "").modelInvocable)
        assertEquals(false, parse("name: a", "disable-model-invocation:", "  true").modelInvocable)
        assertEquals("A \uD83D\uDE00 é\tz", parse("name: a", """description: "\x41 \U0001F600 \u00e9\tz"""").description)
        for (invalid in listOf("description: \"\\q\"", "description: [", "description: a: b", "name: twice")) {
            val error = assertThrows(SkillMarkdownException::class.java) { parse("name: a", invalid) }
            assertTrue(error.message, error.message.orEmpty().startsWith("Invalid frontmatter: "))
        }
        for (name in listOf("12", "true", "", "[a]")) {
            val error = assertThrows(SkillMarkdownException::class.java) { parse("name: $name") }
            assertEquals("Skill name must be a string.", error.message)
        }
    }

    @Test fun `frontmatter nesting and size are limited`() {
        fun markdown(frontmatter: String) = "---\n$frontmatter\n---\nBody.\n"
        for (frontmatter in listOf(
            "[".repeat(60_000),
            "- ".repeat(30_000),
            "{a: ".repeat(15_000),
        )) {
            val content = markdown(frontmatter)
            val error = assertThrows(SkillMarkdownException::class.java) { parseSkillMarkdown(content) }
            assertEquals("Invalid frontmatter: nested too deeply", error.message)
            assertNull(skillModelInvocable(content))
        }
        val nested = markdown("name: lint\nnested: " + "[".repeat(10) + "]".repeat(10))
        assertEquals("lint", parseSkillMarkdown(nested).name)
        val tooLarge = markdown("name: lint\ndescription: \"" + "a".repeat(SKILL_MAX_SIZE_BYTES) + "\"")
        val error = assertThrows(SkillMarkdownException::class.java) { parseSkillMarkdown(tooLarge) }
        assertTrue(error.message.orEmpty().startsWith("Invalid frontmatter: "))
    }

    @Test fun `malformed SKILL file fails with the web's messages`() {
        val cases = mapOf(
            "name: lint\n---\n\nbody" to "Missing opening frontmatter delimiter.",
            "---\nname: lint\n\nbody" to "Missing closing frontmatter delimiter.",
            "---\ndescription: d\n---\n\nbody" to "Skill name is required.",
            "---\nname: lint\n---\n" to "Skill body is required.",
        )
        for ((content, message) in cases) {
            val error = assertThrows(SkillMarkdownException::class.java) { parseSkillMarkdown(content) }
            assertEquals(message, error.message)
        }
    }
}
