package com.coder.agents.chats

import com.coder.agents.answer
import com.coder.agents.auth.JvmCopyKeyStore
import com.coder.agents.auth.SavedCopies
import com.coder.agents.testSession
import java.io.File
import java.nio.file.Files
import java.time.Instant
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class SavedChatsTest {
    private lateinit var root: File
    private lateinit var copies: SavedCopies
    private lateinit var saved: SavedChats
    private var now = 100_000L

    @Before fun setUp() {
        root = Files.createTempDirectory("saved-chats").toFile()
        copies = SavedCopies(File(root, "account"), JvmCopyKeyStore(), clock = { now })
        copies.open()
        saved = SavedChats(copies, clock = { now })
    }

    @After fun tearDown() {
        root.deleteRecursively()
    }

    private fun chat(id: String, parent: String? = null, archived: Boolean = false,
        children: JSONArray? = null) = JSONObject()
        .put("id", id).put("title", id).put("status", "running")
        .put("updated_at", "2026-02-01T05:05:00Z").put("archived", archived)
        .apply {
            if (parent != null) put("parent_chat_id", parent)
            if (children != null) put("children", children)
        }

    private fun page(vararg chats: JSONObject) = JSONArray().apply { chats.forEach { put(it) } }.toString()

    private suspend fun copy(chat: JSONObject) {
        copies.write("chat:${chat.getString("id")}", chat.toString().toByteArray(Charsets.UTF_8))
    }

    private suspend fun readArray(name: String) = JSONArray(copies.read(name)!!.bytes.decodeToString())

    @Test fun `the saved first page returns its rows without observing them`() = runBlocking {
        val seen = mutableListOf<String>()
        val source = DeploymentChats(testSession { request ->
            answer(request, 200, page(chat("answer")))
        }, observe = { chat, _ -> seen += chat.id }, savedChats = saved)
        source.page(ChatQuery(), 0)
        assertEquals(listOf("answer"), seen)
        seen.clear()

        val loaded = source.saved(ChatQuery())!!
        assertEquals(listOf("answer"), loaded.rows.map { it.id })
        assertTrue(seen.isEmpty())
    }

    @Test fun `other pages and narrowed queries do not save`() = runBlocking {
        val seen = mutableListOf<String>()
        val source = DeploymentChats(testSession { request ->
            answer(request, 200, page(chat("other")))
        }, observe = { chat, _ -> seen += chat.id }, savedChats = saved)
        source.page(ChatQuery(), 50)
        assertNull(copies.read("chats"))
        source.page(ChatQuery(search = "x"), 0)
        assertNull(copies.read("chats"))
        source.page(ChatQuery(ChatFilters(archived = true)), 0)
        assertNull(copies.read("chats"))
        assertNull(source.saved(ChatQuery(search = "x")))
    }

    @Test fun `page rows children and confirmation time come back`() = runBlocking {
        val child = chat("child", parent = "root")
        val rootChat = chat("root", children = JSONArray().put(child))
        saved.savePage(page(rootChat))

        val loaded = saved.load()!!
        assertEquals(listOf("root"), loaded.rows.map { it.id })
        assertEquals(listOf("child"), loaded.rows.single().children.map { it.id })
        assertEquals(Instant.ofEpochMilli(now), loaded.confirmedAt)
    }

    @Test fun `opened chats follow the page without duplicating page chats or children`() = runBlocking {
        val child = chat("child", parent = "root")
        val rootChat = chat("root", children = JSONArray().put(child))
        saved.savePage(page(rootChat))
        val old = chat("old")
        val openedRoot = chat("root")
        val openedChild = chat("child", parent = "root")
        for (chat in listOf(old, openedRoot, openedChild)) {
            copy(chat)
            saved.opened(chat)
        }

        val rows = saved.load()!!.rows
        assertEquals(listOf("root", "old"), rows.map { it.id })
        assertEquals(listOf("child"), rows.first().children.map { it.id })
        assertEquals(1, rows.count { it.id == "root" })
        assertEquals(1, rows.flatMap { listOf(it) + it.children }.count { it.id == "child" })
    }

    @Test fun `opened chat without a copy disappears from rows and the next opened file`() = runBlocking {
        val first = chat("first")
        val second = chat("second")
        val third = chat("third")
        for (chat in listOf(first, second)) {
            copy(chat)
            saved.opened(chat)
        }
        copies.delete("chat:first")

        val loaded = saved.load()!!
        assertEquals(listOf("second"), loaded.rows.map { it.id })
        assertEquals(setOf("second"), loaded.kept)

        copy(third)
        saved.opened(third)
        val stored = readArray("opened")
        assertEquals(listOf("third", "second"),
            (0 until stored.length()).map { stored.getJSONObject(it).getString("id") })
    }

    @Test fun `archived opened chat is not a row`() = runBlocking {
        val archived = chat("archived", archived = true)
        copy(archived)
        saved.opened(archived)

        val loaded = saved.load()!!
        assertTrue(loaded.rows.isEmpty())
        assertTrue(loaded.kept.isEmpty())
    }

    @Test fun `opened subagents are repaired or attached to their page parent`() = runBlocking {
        val parent = chat("parent")
        saved.savePage(page(parent))
        val orphan = chat("orphan", parent = "missing")
        val child = chat("child", parent = "parent")
        for (chat in listOf(orphan, child)) {
            copy(chat)
            saved.opened(chat)
        }

        val rows = saved.load()!!.rows
        assertEquals(listOf("parent", "orphan"), rows.map { it.id })
        assertEquals(listOf("child"), rows.first().children.map { it.id })
        assertNull(rows.last().parentId)
        assertEquals("parent", rows.first().children.single().parentId)
    }

    @Test fun `an opened subagent of a nested child stays a row`() = runBlocking {
        val child = chat("child", parent = "root")
        val root = chat("root", children = JSONArray().put(child))
        saved.savePage(page(root))
        val deep = chat("deep", parent = "child")
        copy(deep)
        saved.opened(deep)

        val rows = saved.load()!!.rows
        assertEquals(listOf("root", "deep"), rows.map { it.id })
        assertNull(rows.last().parentId)
    }

    @Test fun `kept contains only copied rows and children`() = runBlocking {
        val child = chat("child", parent = "root")
        val rootChat = chat("root", children = JSONArray().put(child))
        saved.savePage(page(rootChat))
        copy(rootChat)
        assertEquals(setOf("root"), saved.load()!!.kept)

        copy(child)
        assertEquals(setOf("root", "child"), saved.load()!!.kept)
    }

    @Test fun `savePage waits sixty seconds between writes`() = runBlocking {
        saved.savePage(page(chat("first")))
        now += 1_000
        saved.savePage(page(chat("second")))
        assertEquals(listOf("first"), saved.load()!!.rows.map { it.id })

        now = 160_000L
        saved.savePage(page(chat("second")))
        assertEquals(listOf("second"), saved.load()!!.rows.map { it.id })
    }

    @Test fun `savePage writes again after the clock was set back`() = runBlocking {
        now = 10_000_000L
        saved.savePage(page(chat("first")))
        now += 30_000
        saved.savePage(page(chat("early")))
        assertEquals(listOf("first"), saved.load()!!.rows.map { it.id })

        now -= 3_600_000
        saved.savePage(page(chat("second")))
        assertEquals(listOf("second"), saved.load()!!.rows.map { it.id })
    }

    @Test fun `a closed savePage does not start the throttle`() = runBlocking {
        val closing = SavedChats(copies, clock = { now })
        copies.close()
        closing.savePage(page(chat("closed")))
        copies.open()
        closing.savePage(page(chat("after")))

        assertEquals(listOf("after"), closing.load()!!.rows.map { it.id })
    }

    @Test fun `invalid page is deleted without losing opened chats`() = runBlocking {
        val opened = chat("opened")
        copy(opened)
        saved.opened(opened)
        copies.write("chats", "not json".toByteArray(Charsets.UTF_8))

        assertEquals(listOf("opened"), saved.load()!!.rows.map { it.id })
        assertNull(copies.read("chats"))
        copies.deleteAll()
        assertNull(saved.load())
    }

    @Test fun `invalid date deletes only its file`() = runBlocking {
        val opened = chat("opened")
        copy(opened)
        saved.opened(opened)
        val invalid = chat("invalid").put("updated_at", "not a date")
        copies.write("chats", page(invalid).toByteArray(Charsets.UTF_8))

        assertEquals(listOf("opened"), saved.load()!!.rows.map { it.id })
        assertNull(copies.read("chats"))
    }

    @Test fun `opened does not change its argument`() = runBlocking {
        val argument = chat("root", children = JSONArray().put(chat("child")))
        copy(argument)
        saved.opened(argument)

        assertTrue(argument.has("children"))
        assertFalse(readArray("opened").getJSONObject(0).has("children"))
    }
}
