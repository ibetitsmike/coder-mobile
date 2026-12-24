package com.coder.agents.conversation

import org.junit.Assert.assertEquals
import org.junit.Test

class RecentModelsTest {
    private val stored = mutableMapOf<String, String?>()
    private fun models(user: String = "me") = RecentModels(user, stored::get) { key, value -> stored[key] = value }

    @Test fun `keeps the last three models for each user, newest first`() {
        val models = models()
        for (id in listOf("a", "b", "c", "d", "b", null, "")) models.record(id)
        assertEquals(listOf("b", "d", "c"), models.ids)
        assertEquals(models.ids, models().ids)
        assertEquals(emptyList<String>(), models("other").ids)
    }

    @Test fun `a model that is not offered drops out`() {
        val options = listOf("a", "b").map { ChatModel(it, it, "p", "Provider", emptyList(), null) }
        assertEquals(listOf("b", "a"), options.recent(listOf("b", "gone", "a")).map { it.id })
    }
}
