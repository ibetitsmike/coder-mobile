package com.coder.agents.conversation

import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

class PersonalSettingsTest {
    private val origin = "https://coder.example.com:8443/".toHttpUrl()
    private val requests = PersonalSettingsRequests(origin)

    @Test fun `requests keep the origin and the wire paths`() {
        assertEquals("https://coder.example.com:8443/api/v2/users/me/preferences", requests.preferences.toString())
        assertEquals("https://coder.example.com:8443/api/v2/chats/config/user-prompt", requests.userPrompt.toString())
    }

    @Test fun `each preference update sends only its changed field`() {
        for ((request, body) in listOf(
            requests.thinking("preview") to """{"thinking_display_mode":"preview"}""",
            requests.shell("always_expanded") to """{"shell_tool_display_mode":"always_expanded"}""",
            requests.diff("always_collapsed") to """{"code_diff_display_mode":"always_collapsed"}""",
            requests.collapse(true) to """{"collapse_assistant_steps":true}""",
            requests.collapse(false) to """{"collapse_assistant_steps":false}""",
            requests.shortcut(true) to """{"agent_chat_send_shortcut":"modifier_enter"}""",
            requests.shortcut(false) to """{"agent_chat_send_shortcut":"enter"}""",
        )) {
            assertEquals("PUT", request.method)
            assertEquals(requests.preferences, request.url)
            request.assertBody(body)
        }
    }

    @Test fun `the prompt request carries only custom_prompt`() {
        val request = requests.prompt("Be brief.")
        assertEquals("PUT", request.method)
        assertEquals(requests.userPrompt, request.url)
        request.assertBody("""{"custom_prompt":"Be brief."}""")
        requests.prompt("").assertBody("""{"custom_prompt":""}""")
    }

    @Test fun `parse keeps the wire defaults when fields are missing`() {
        val parsed = parsePreferences(JSONObject())
        assertEquals(DisplayPreferences.Auto, parsed.thinking)
        assertEquals(DisplayPreferences.Auto, parsed.shell)
        assertEquals(DisplayPreferences.Auto, parsed.diff)
        assertEquals(null, parsed.collapseSteps)
        assertEquals(false, parsed.modifierEnter)
    }

    @Test fun `parse reads every field and keeps unknown enum values`() {
        val json = JSONObject()
            .put("thinking_display_mode", "preview")
            .put("shell_tool_display_mode", "always_expanded")
            .put("code_diff_display_mode", "always_collapsed")
            .put("collapse_assistant_steps", true)
            .put("agent_chat_send_shortcut", "modifier_enter")
        val parsed = parsePreferences(json)
        assertEquals("preview", parsed.thinking)
        assertEquals("always_expanded", parsed.shell)
        assertEquals("always_collapsed", parsed.diff)
        assertEquals(true, parsed.collapseSteps)
        assertEquals(true, parsed.modifierEnter)

        assertEquals(false, parsePreferences(json.put("collapse_assistant_steps", false)).collapseSteps)

        val unknown = parsePreferences(
            JSONObject().put("thinking_display_mode", "teal").put("agent_chat_send_shortcut", "both"),
        )
        assertEquals("teal", unknown.thinking)
        assertEquals(false, unknown.modifierEnter)
    }

    @Test fun `parse reads the saved prompt and tolerates a missing one`() {
        assertEquals("Be brief.", parseUserPrompt(JSONObject().put("custom_prompt", "Be brief.")))
        assertEquals("", parseUserPrompt(JSONObject()))
    }
}
