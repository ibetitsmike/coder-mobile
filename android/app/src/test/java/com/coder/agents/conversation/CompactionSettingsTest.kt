package com.coder.agents.conversation

import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test

class CompactionSettingsTest {
    @Test fun `only whole percentages can be saved and reset has no body`() {
        val origin = "https://coder.example.com:8443/".toHttpUrl()
        val url = "${origin}api/v2/chats/config/user-compaction-thresholds/model%20id"
        for (value in listOf(0, 65, 100)) {
            assertEquals(value, parseThreshold(" $value "))
            val save = origin.changeThreshold("model id", value)
            assertEquals(url, save.url.toString())
            assertEquals("PUT", save.method)
            save.assertBody("""{"threshold_percent":$value}""")
        }
        for (bad in listOf("", "-1", "+1", "3.5", "101", "1e1")) assertNull(parseThreshold(bad))
        assertThrows(IllegalArgumentException::class.java) { origin.changeThreshold("..", 50) }
        assertThrows(IllegalArgumentException::class.java) { origin.changeThreshold("x", 101) }
        val reset = origin.changeThreshold("model id", null)
        assertEquals("DELETE", reset.method)
        assertEquals(url, reset.url.toString())
        assertEquals(0L, reset.body!!.contentLength())
    }

    @Test fun `models requiring a key can still be configured but cannot trigger organization compaction`() {
        val models = """{"providers":[{"id":"a","type":"provider","available":false}],"models":[
            {"id":"x","model":"fast","organization_id":"org","ai_provider_id":"a","enabled":true,"context_limit":1000,"compression_threshold":90}]}"""
        assertTrue(ModelCatalog.decode(models, "org").options.isEmpty())
        val all = ModelCatalog.decode(models, "org", includeUnavailable = true)
        val model = all.options.single()
        val group = CompactionGroup(all, ContextSettings(mapOf("x" to 55.0), "x", false))
        assertNull(group.effective(model, 100))
        assertEquals(90.0, group.effective(model, null)?.percent)
        val active = group.copy(catalog = all.copy(availableProviderIds = setOf("a")))
        assertEquals(Compaction(80.0, organization = true), active.effective(model, 100))
        assertEquals(Compaction(20.0), active.effective(model, 20))
    }
}
