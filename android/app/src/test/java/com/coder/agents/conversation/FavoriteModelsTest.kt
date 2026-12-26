package com.coder.agents.conversation

import com.coder.agents.answer
import com.coder.agents.testSession
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.job
import kotlinx.coroutines.runBlocking
import okio.Buffer
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FavoriteModelsTest {
    private var stored = """{"favorite_model_ids":["a","gone"]}"""
    private var status = 200
    private val writes = mutableListOf<String>()
    private fun CoroutineScope.favorites() = FavoriteModels(testSession { request ->
        if (request.method == "PUT") {
            stored = Buffer().also { request.body!!.writeTo(it) }.readUtf8()
            writes += stored
        }
        answer(request, status, stored)
    }, this)

    private suspend fun CoroutineScope.saves() = coroutineContext.job.children.forEach { it.join() }

    @Test fun `a star changes the server's current list and keeps models that are not available`() = runBlocking {
        val favorites = favorites()
        favorites.toggle("b")
        assertTrue("Nothing is saved before the list loads", writes.isEmpty())
        favorites.load()
        assertEquals(listOf("a", "gone"), favorites.ids)
        // Another client starred one in the meantime.
        stored = """{"favorite_model_ids":["a","gone","c"]}"""
        favorites.toggle("b")
        favorites.toggle("a")
        assertEquals("Both show before they are saved", listOf("gone", "b"), favorites.ids)
        saves()
        assertEquals(listOf("gone", "c", "b"), favorites.ids)
        assertEquals("""{"favorite_model_ids":["gone","c","b"]}""", JSONObject(writes.last()).toString())
    }

    @Test fun `a failed save restores the star and says so`() = runBlocking {
        val favorites = favorites()
        favorites.load()
        status = 500
        favorites.toggle("b")
        saves()
        assertEquals(listOf("a", "gone"), favorites.ids)
        assertTrue(favorites.saveFailed)
        status = 200
        favorites.toggle("b")
        assertFalse(favorites.saveFailed)
    }

    @Test fun `a server without favorites shows no stars and a failed load can be repeated`() = runBlocking {
        val favorites = favorites()
        stored = """{"thinking_display_mode":"auto"}"""
        favorites.load()
        assertNull(favorites.ids)
        assertFalse(favorites.loadFailed)
        status = 500
        favorites.load()
        assertTrue(favorites.loadFailed)
        status = 200
        stored = """{"favorite_model_ids":[]}"""
        favorites.load()
        assertEquals(emptyList<String>(), favorites.ids)
        assertFalse(favorites.loadFailed)
    }
}
