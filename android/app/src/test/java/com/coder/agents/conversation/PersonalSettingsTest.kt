package com.coder.agents.conversation

import com.coder.agents.answer
import com.coder.agents.auth.SessionExpired
import com.coder.agents.testSession
import java.util.concurrent.CountDownLatch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Buffer
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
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
            requests.shortcut(true) to """{"agent_chat_send_shortcut":"modifier_enter"}""",
            requests.shortcut(false) to """{"agent_chat_send_shortcut":"enter"}""",
            requests.overviewOrder(listOf(OverviewSection.Branches, OverviewSection.Repositories)) to
                """{"chat_overview_section_order":["pull_requests","repositories"]}""",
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
        assertEquals(false, parsed.modifierEnter)
        assertNull(parsed.overviewOrder)
    }

    @Test fun `parse reads every field and keeps unknown enum values`() {
        val json = JSONObject()
            .put("thinking_display_mode", "preview")
            .put("shell_tool_display_mode", "always_expanded")
            .put("code_diff_display_mode", "always_collapsed")
            .put("agent_chat_send_shortcut", "modifier_enter")
        val parsed = parsePreferences(json)
        assertEquals("preview", parsed.thinking)
        assertEquals("always_expanded", parsed.shell)
        assertEquals("always_collapsed", parsed.diff)
        assertEquals(true, parsed.modifierEnter)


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

    private var readStatus = 200
    private var writeStatus = 200
    private var prompt = "Be brief."
    private var slowWrite: CountDownLatch? = null
    private val session = testSession { request ->
        if (request.method == "PUT") slowWrite?.await()
        val body = if (request.method != "GET") Buffer().also { request.body!!.writeTo(it) }.readUtf8()
            else if (request.url.encodedPath.endsWith("/user-prompt")) JSONObject().put("custom_prompt", prompt).toString()
            else "{}"
        answer(request, if (request.url.encodedPath == "/token") 400 else if (request.method == "GET") readStatus else writeStatus, body)
    }

    @Test fun `saved instructions replace the draft and a failed save keeps it`() = runBlocking {
        val state = PersonalInstructions(session)
        state.load()
        state.edit("Be kind.")
        writeStatus = 500
        state.save()
        assertTrue(state.saveFailed)
        assertEquals("Be kind.", state.draft)
        assertEquals("Be brief.", state.stored)
        writeStatus = 200
        state.save()
        assertTrue(state.saved)
        assertFalse(state.saveFailed)
        assertNull(state.draft)
        assertEquals("Be kind.", state.stored)
        state.edit("Be kind.")
        assertNull(state.draft)
    }

    @Test fun `instructions that are saved while their page opens again do not show as unsaved`() = runBlocking {
        val state = PersonalInstructions(session)
        state.load()
        state.edit("Be kind.")
        val answer = CountDownLatch(1).also { slowWrite = it }
        // The page that started the save is gone.
        val save = ProviderKeyWrites(this).launch(Dispatchers.Unconfined) { state.save() }
        state.load()
        assertTrue(state.saving)
        answer.countDown()
        save.join()
        assertEquals("Be kind.", state.stored)
        assertNull(state.draft)
        assertFalse(state.saving || state.saveFailed)
    }

    @Test fun `a failed reload keeps the instructions and the draft`() = runBlocking {
        val state = PersonalInstructions(session)
        state.load()
        state.edit("Draft")
        readStatus = 500
        state.load()
        assertTrue(state.failed)
        assertEquals("Be brief.", state.stored)
        assertEquals("Draft", state.draft)
        readStatus = 200
        prompt = "From the web"
        state.load()
        assertFalse(state.failed)
        assertEquals("From the web", state.stored)
        assertEquals("Draft", state.draft)
    }

    @Test fun `a display choice shows from its answer and a refused one names its message`() = runBlocking {
        val state = DisplaySettings(session)
        state.load()
        readStatus = 500
        state.save(state.requests.thinking("preview"), 1)
        assertEquals("preview", state.current!!.thinking)
        assertFalse(state.failed)
        writeStatus = 500
        state.save(state.requests.thinking("auto"), 2)
        assertEquals(2, state.saveError)
        assertEquals("preview", state.current!!.thinking)
    }

    @Test fun `an expired session saves nothing and shows no failure`() {
        val state = PersonalInstructions(session)
        val display = DisplaySettings(session)
        runBlocking { state.load(); display.load() }
        state.edit("Be kind.")
        writeStatus = 401
        assertThrows(SessionExpired::class.java) { runBlocking { state.save() } }
        assertThrows(SessionExpired::class.java) { runBlocking { display.save(display.requests.shell("auto"), 1) } }
        assertEquals("Be kind.", state.draft)
        assertFalse(state.saveFailed || state.saved || state.saving || display.saving)
        assertNull(display.saveError)
    }
}
