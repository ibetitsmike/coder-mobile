package com.coder.agents.conversation

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TurnErrorTest {
    private fun error(json: String) = TurnError.decode(JSONObject(json))

    @Test fun `an error keeps its kind detail provider and HTTP status`() {
        assertEquals(TurnError("Too busy", "overloaded", "upstream", "anthropic", 529),
            error("""{"message":" Too busy ","kind":"overloaded","detail":" upstream ","provider":"anthropic","status_code":529}"""))
        assertEquals(TurnError("Failed"), error("""{"message":"Failed","detail":" ","provider":null,"status_code":0}"""))
    }

    @Test fun `an error without a message counts as none`() {
        assertNull(TurnError.decode(null))
        assertNull(error("""{"message":"  ","kind":"auth"}"""))
    }

    @Test fun `only an overloaded Anthropic has a status page`() {
        val page = "https://status.anthropic.com"
        assertEquals(page, TurnError("x", "overloaded", provider = "Anthropic").statusPage)
        assertEquals(page, TurnRetry(1, "x", null, "overloaded", "anthropic").statusPage)
        assertNull(TurnError("x", "overloaded", provider = "openai").statusPage)
        assertNull(TurnError("x", "timeout", provider = "anthropic").statusPage)
    }
}
