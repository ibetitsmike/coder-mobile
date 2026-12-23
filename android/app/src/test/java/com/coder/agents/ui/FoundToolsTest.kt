package com.coder.agents.ui

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class FoundToolsTest {
    private fun found(result: String?) = foundTools(result?.let(::JSONObject))

    @Test fun `every match has a name and a description`() {
        assertEquals(listOf(FoundTool("superblink__chat_start", "Starts a chat."), FoundTool("execute", "")),
            found("""{"matches":[{"name":"superblink__chat_start","description":"\n  Starts a chat.\n"},{"name":"execute","description":""}]}"""))
        assertEquals(emptyList<FoundTool>(), found("""{"matches":[]}"""))
    }

    @Test fun `a result of another shape is not a list of tools`() {
        for (result in listOf(null, "{}", """{"matches":"none"}""", """{"matches":["execute"]}""",
            """{"matches":[{"name":"execute"}]}""", """{"matches":[{"name":1,"description":"x"}]}""")) {
            assertNull(result, found(result))
        }
    }

    @Test fun `initials come from the first two words`() {
        assertEquals("JL", initials("Jordan Lee"))
        assertEquals("SO", initials("sam.ortiz-smith"))
        assertEquals("Z", initials("zoe"))
        assertEquals("", initials(" - "))
        assertEquals("\uD83E\uDD16", initials("\uD83E\uDD16bot"))
    }
}
