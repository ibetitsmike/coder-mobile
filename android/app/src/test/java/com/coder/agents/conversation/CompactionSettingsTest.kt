package com.coder.agents.conversation

import com.coder.agents.answer
import com.coder.agents.auth.SessionExpired
import com.coder.agents.testSession
import kotlinx.coroutines.runBlocking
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

    private var readStatus = 200
    private var writeStatus = 204
    private var beforeRead: suspend () -> Unit = {}
    private val org = "11111111-1111-4111-8111-111111111111"
    private val settings = CompactionModel(testSession { request ->
        val path = request.url.encodedPath
        if (path == "/api/v2/organizations") runBlocking { beforeRead() }
        val body = when {
            path == "/token" -> "{}"
            path == "/api/v2/organizations" -> """[{"id":"$org","name":"one","display_name":"One","is_default":true}]"""
            path.endsWith("/user-compaction-thresholds") -> """{"thresholds":[{"model_config_id":"x","threshold_percent":55}]}"""
            path.endsWith("/models") -> """{"providers":[{"id":"a","type":"provider","available":true}],"models":[
                {"id":"x","model":"fast","organization_id":"$org","ai_provider_id":"a","enabled":true,"context_limit":1000,"compression_threshold":90}]}"""
            else -> "{}"
        }
        answer(request, if (path == "/token") 400 else if (request.method == "GET") readStatus else writeStatus, body)
    })
    private fun personal() = settings.groups!!.values.single()!!.settings.personal

    @Test fun `a confirmed threshold shows at once and does not depend on another load`() = runBlocking {
        settings.load()
        assertEquals(mapOf("x" to 55.0), personal())
        readStatus = 500
        assertTrue(settings.save("x", 70))
        assertEquals(mapOf("x" to 70.0), personal())
        assertTrue(settings.save("x", null))
        assertEquals(emptyMap<String, Double>(), personal())
        assertFalse(settings.failed)
        settings.load()
        assertTrue(settings.failed)
    }

    @Test fun `a load that began before a save does not undo it`() = runBlocking {
        settings.load()
        beforeRead = { assertTrue(settings.save("x", 70)) }
        settings.load()
        assertEquals(mapOf("x" to 70.0), personal())
    }

    @Test fun `a refused threshold and an expired session keep the stored one`() {
        runBlocking { settings.load() }
        writeStatus = 500
        assertFalse(runBlocking { settings.save("x", 70) })
        writeStatus = 401
        assertThrows(SessionExpired::class.java) { runBlocking { settings.save("x", 70) } }
        assertEquals(mapOf("x" to 55.0), personal())
        assertFalse(settings.saving)
    }
}
