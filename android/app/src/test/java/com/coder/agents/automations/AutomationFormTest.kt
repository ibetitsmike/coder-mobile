package com.coder.agents.automations

import java.time.DayOfWeek
import java.time.LocalTime
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Buffer
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class AutomationFormTest {
    private val contract = JSONObject(requireNotNull(javaClass.getResourceAsStream("/contracts/automations.json"))
        .bufferedReader().use { it.readText() })
    private val origin = "https://coder.example.com".toHttpUrl()

    private fun body(request: okhttp3.Request): String = Buffer().also { request.body!!.writeTo(it) }.readUtf8()

    private fun validForm() = AutomationForm.new("org", "UTC").copy(
        name = "Name", prompt = "Prompt", model = "model",
    )

    private fun automation(answer: JSONObject): Automation {
        val row = contract.getJSONArray("list").getJSONObject(0).getJSONObject("response")
        for (key in answer.keys()) row.put(key, answer.get(key))
        return requireNotNull(decodeAutomation(row))
    }

    @Test fun `every schedule fixture forms and cron expressions round trip`() {
        val cases = contract.getJSONArray("schedules")
        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            val cron = case.getString("cron")
            val entry = ScheduleEntry.of(cron)
            val form = case.optJSONObject("form")
            if (form == null) {
                assertTrue("custom at $index", entry.custom)
                assertEquals("custom text at $index", cron, entry.text)
            } else {
                assertFalse("structured at $index", entry.custom)
                val expectedDays = form.getJSONArray("days").let { days ->
                    buildSet {
                        for (day in 0 until days.length()) {
                            add(DayOfWeek.valueOf(days.getString(day).uppercase()))
                        }
                    }
                }
                assertEquals("days at $index", expectedDays, entry.days)
                assertEquals("time at $index", LocalTime.parse(form.getString("time")), entry.time)
                assertFalse("leading zero at $index", Regex("^0[0-9]").containsMatchIn(entry.cron))
            }
            assertEquals("cron at $index", entry.cron, ScheduleEntry.of(entry.cron).cron)
        }
    }

    @Test fun `cron uses numeric ascending days and normalized custom whitespace`() {
        val entry = ScheduleEntry(false, setOf(DayOfWeek.SATURDAY, DayOfWeek.SUNDAY,
            DayOfWeek.MONDAY), LocalTime.of(8, 5), "")
        assertEquals("5 8 * * 0,1,6", entry.cron)
        val custom = ScheduleEntry(true, emptySet(), LocalTime.MIDNIGHT, "  0  9 * *   1-5 ")
        assertEquals("0 9 * * 1-5", custom.cron)
        assertEquals("0 0 * * *", ScheduleEntry(false, DayOfWeek.entries.toSet(),
            LocalTime.MIDNIGHT, "").cron)
    }

    @Test fun `saved fixture comparisons use the server form`() {
        val cases = contract.getJSONArray("saved")
        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            val answer = automation(case.getJSONObject("answer"))
            val expected = case.getJSONArray("missing").let { values ->
                buildSet {
                    for (value in 0 until values.length()) {
                        add(when (values.getString(value)) {
                            "name" -> FormField.Name
                            "prompt" -> FormField.Prompt
                            else -> error(values.getString(value))
                        })
                    }
                }
            }
            assertEquals("case at $index", expected, missingSettings(case.getJSONObject("sent"), answer))
        }
    }

    @Test fun `validation counts code points and UTF-8 bytes`() {
        val valid = validForm()
        assertTrue(valid.problems(AutomationKind.Schedule).isEmpty())
        assertEquals(FormProblem.NameLong, valid.copy(name = "😀".repeat(129)).problems(AutomationKind.Schedule)[FormField.Name])
        assertTrue(valid.copy(name = "😀".repeat(128)).problems(AutomationKind.Schedule).isEmpty())
        assertEquals(FormProblem.PromptLong, valid.copy(prompt = "é".repeat(65_537))
            .problems(AutomationKind.Schedule)[FormField.Prompt])
        assertTrue(valid.copy(prompt = "é".repeat(65_536)).problems(AutomationKind.Schedule).isEmpty())
        assertEquals(FormProblem.PromptLong, valid.copy(prompt = "😀".repeat(32_769))
            .problems(AutomationKind.Schedule)[FormField.Prompt])
        assertTrue(valid.copy(prompt = "😀".repeat(32_768)).problems(AutomationKind.Schedule).isEmpty())
        assertEquals(FormProblem.ZeroCharacter, valid.copy(name = "a\u0000b").problems(AutomationKind.Schedule)[FormField.Name])
        assertEquals(FormProblem.ZeroCharacter, valid.copy(prompt = "a\u0000b").problems(AutomationKind.Schedule)[FormField.Prompt])
    }

    @Test fun `event validation only checks name and prompt`() {
        val form = AutomationForm("", name = "Name", prompt = "Prompt")
        assertTrue(form.problems(AutomationKind.Event).isEmpty())
        assertEquals(FormProblem.NameMissing, form.copy(name = " ").problems(AutomationKind.Event)[FormField.Name])
        assertEquals(FormProblem.PromptMissing, form.copy(prompt = " ").problems(AutomationKind.Event)[FormField.Prompt])
    }

    @Test fun `create body contains only the selected target and no enabled state`() {
        val newChat = validForm().copy(name = "  Name  ", project = null)
        val body = newChat.createBody()
        assertEquals("Name", body.getString("name"))
        assertEquals("new_chat", body.getString("target_mode"))
        assertEquals("model", body.getString("new_chat_model_config_id"))
        assertTrue(body.isNull("project_id"))
        assertFalse(body.has("target_chat_id"))
        assertFalse(body.has("enabled"))
        assertEquals("0 9 * * 1-5", body.getString("schedule_cron"))
        val existing = validForm().copy(mode = TargetMode.ExistingChat, chat = "chat")
        val existingBody = existing.createBody()
        assertEquals("chat", existingBody.getString("target_chat_id"))
        assertFalse(existingBody.has("new_chat_model_config_id"))
        assertFalse(existingBody.has("project_id"))
    }

    @Test fun `changes send only a name edit and a whole changed target`() {
        val original = validForm()
        assertEquals(0, original.changes(original, AutomationKind.Schedule).length())
        val renamed = original.copy(name = "  New name  ")
        val nameBody = renamed.changes(original, AutomationKind.Schedule)
        assertEquals(setOf("name"), nameBody.keys().asSequence().toSet())
        assertEquals("New name", nameBody.getString("name"))
        val project = original.copy(project = "other")
        val targetBody = project.changes(original, AutomationKind.Schedule)
        assertEquals(setOf("target_mode", "new_chat_model_config_id", "project_id"),
            targetBody.keys().asSequence().toSet())
        assertEquals("other", targetBody.getString("project_id"))
        val event = original.changes(original.copy(name = "Event"), AutomationKind.Event)
        assertEquals(setOf("name"), event.keys().asSequence().toSet())
    }

    @Test fun `organization changes clear the target choices only`() {
        val original = validForm().copy(mode = TargetMode.ExistingChat, model = "model",
            project = "project", chat = "chat")
        assertSame(original, original.inOrganization("org"))
        val changed = original.inOrganization("other")
        assertEquals("other", changed.organization)
        assertNull(changed.model)
        assertNull(changed.project)
        assertNull(changed.chat)
        assertEquals(original.name, changed.name)
        assertEquals(original.prompt, changed.prompt)
        assertEquals(original.mode, changed.mode)
        assertEquals(original.schedule, changed.schedule)
        assertEquals(original.zone, changed.zone)
    }

    @Test fun `create edit and create permission requests have exact shapes`() {
        val api = AutomationRequests(origin, "org")
        val create = api.create(validForm().createBody())
        assertEquals("POST", create.method)
        assertEquals("/api/experimental/organizations/org/chats/automations", create.url.encodedPath)
        val edit = api.edit("row", JSONObject().put("name", "New"))
        assertEquals("PATCH", edit.method)
        assertEquals("/api/experimental/organizations/org/chats/automations/row", edit.url.encodedPath)
        assertEquals("{\"name\":\"New\"}", body(edit))
        assertThrows(IllegalArgumentException::class.java) { api.edit("..", JSONObject()) }
        val permission = canCreate(origin, "user", listOf("one", "two", "one"))
        assertEquals("POST", permission.method)
        assertEquals("/api/v2/authcheck", permission.url.encodedPath)
        val checks = JSONObject(body(permission)).getJSONObject("checks")
        assertEquals(2, checks.length())
        for (organization in listOf("one", "two")) {
            val check = checks.getJSONObject("user:$organization:create")
            assertEquals("create", check.getString("action"))
            assertEquals("chat_automation", check.getJSONObject("object").getString("resource_type"))
            assertEquals("user", check.getJSONObject("object").getString("owner_id"))
            assertEquals(organization, check.getJSONObject("object").getString("organization_id"))
        }
    }

    @Test fun `an unknown target never sends target fields`() {
        val original = validForm().copy(targetKnown = false, model = null, project = null)
        assertTrue(original.problems(AutomationKind.Schedule).isEmpty())
        val changed = original.copy(
            name = "New",
            prompt = "Changed",
            schedule = ScheduleEntry.of("0 10 * * 1-5"),
            zone = "Europe/London",
        )
        val changes = changed.changes(original, AutomationKind.Schedule)
        assertEquals(
            setOf("name", "prompt", "schedule_cron", "schedule_time_zone"),
            changes.keys().asSequence().toSet(),
        )
        assertFalse(changes.has("target_mode"))

        val create = original.createBody()
        assertEquals(
            setOf("name", "prompt", "schedule_cron", "schedule_time_zone"),
            create.keys().asSequence().toSet(),
        )
        assertFalse(create.has("target_mode"))
    }


}
