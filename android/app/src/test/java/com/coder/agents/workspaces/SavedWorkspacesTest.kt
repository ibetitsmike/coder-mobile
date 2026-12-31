package com.coder.agents.workspaces

import com.coder.agents.auth.JvmCopyKeyStore
import com.coder.agents.auth.SavedCopies
import java.io.File
import java.nio.file.Files
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class SavedWorkspacesTest {
    private lateinit var root: File
    private lateinit var copies: SavedCopies
    private lateinit var saved: SavedWorkspaces
    private var now = 100_000L

    @Before fun setUp() {
        root = Files.createTempDirectory("saved-workspaces").toFile()
        copies = SavedCopies(File(root, "account"), JvmCopyKeyStore(), clock = { now })
        copies.open()
        saved = SavedWorkspaces(copies, clock = { now })
    }

    @After fun tearDown() {
        root.deleteRecursively()
    }

    private fun agent() = JSONObject()
        .put("id", "a1").put("name", "main").put("status", "connected")
        .put("lifecycle_state", "ready").put("health", JSONObject().put("healthy", true))
        .put("first_connected_at", "2026-02-01T05:05:00Z")

    private fun resource() = JSONObject()
        .put("id", "r1").put("type", "agent").put("name", "main")
        .put("agents", JSONArray().put(agent()))

    private fun build() = JSONObject()
        .put("id", "b1").put("workspace_id", "w1").put("status", "running")
        .put("transition", "start").put("job", JSONObject().put("status", "running"))
        .put("resources", JSONArray().put(resource()))

    private fun workspace(name: String = "dev") = JSONObject()
        .put("id", "w1").put("name", name).put("owner_id", "o1").put("owner_name", "owner")
        .put("template_id", "t1").put("template_name", "linux").put("latest_build", build())

    private fun body(row: JSONObject = workspace()) = JSONObject()
        .put("count", 1).put("workspaces", JSONArray().put(row))

    @Test fun `saved page round trips the allowed workspace fields`() = runBlocking {
        val body = body()
        saved.save(body.toString())

        val loaded = saved.load()!!
        assertEquals(decodeWorkspacePage(body.toString()), loaded.page)
        assertEquals(Instant.ofEpochMilli(now), loaded.confirmedAt)
    }

    @Test fun `saved text excludes server fields and unknown keys`() = runBlocking {
        val row = workspace()
        val resource = row.getJSONObject("latest_build").getJSONArray("resources").getJSONObject(0)
        resource.put("metadata", JSONObject().put("value", "secret-3"))
        resource.getJSONArray("agents").getJSONObject(0)
            .put("environment_variables", JSONObject().put("TOKEN", "secret-1"))
            .put("scripts", JSONArray().put(JSONObject().put("script", "secret-2")))
            .put("apps", JSONArray().put(JSONObject()
                .put("id", "app1").put("slug", "code").put("command", "secret-4").put("url", "secret-5")))
        saved.save(body(row).put("unknown", "secret-6").toString())

        val stored = copies.read("workspaces")!!.bytes.decodeToString()
        for (secret in listOf("secret-1", "secret-2", "secret-3", "secret-4", "secret-5", "secret-6")) {
            assertFalse(secret, stored.contains(secret))
        }
    }

    @Test fun `a second save within sixty seconds writes nothing`() = runBlocking {
        saved.save(body(workspace("first")).toString())
        now += 1_000
        saved.save(body(workspace("second")).toString())

        assertEquals("first", saved.load()!!.page.rows.single().name)
    }

    @Test fun `a save after the clock was set back writes`() = runBlocking {
        now = 10_000_000L
        saved.save(body(workspace("first")).toString())
        now -= 3_600_000
        saved.save(body(workspace("second")).toString())

        assertEquals("second", saved.load()!!.page.rows.single().name)
    }

    @Test fun `invalid stored text is deleted`() = runBlocking {
        copies.write("workspaces", "not json".toByteArray(Charsets.UTF_8))

        assertNull(saved.load())
        assertNull(copies.read("workspaces"))
    }

    @Test fun `the unfiltered first feed page is saved`() = runBlocking {
        val requests = WorkspaceRequests("https://coder.example.com".toHttpUrl())
        val offsets = mutableListOf<Int>()
        val feed = requests.feed(WorkspaceQuery(), saved) { request ->
            offsets += request.url.queryParameter("offset")!!.toInt()
            """{"workspaces":[],"count":0}"""
        }
        val job = launch { feed.run() }
        withTimeout(3_000) {
            while (copies.read("workspaces") == null) delay(1)
        }

        assertEquals(listOf(0), offsets)
        job.cancelAndJoin()
    }

    @Test fun `a malformed agent does not break the list`() = runBlocking {
        val row = workspace()
        row.getJSONObject("latest_build").getJSONArray("resources").getJSONObject(0)
            .getJSONArray("agents").put("broken")
        val answer = body(row).toString()
        val requests = WorkspaceRequests("https://coder.example.com".toHttpUrl())
        val feed = requests.feed(WorkspaceQuery(), saved) { answer }
        val job = launch { feed.run() }
        withTimeout(3_000) {
            while (feed.page == null && feed.failure == null) delay(1)
        }

        assertNull(feed.failure)
        assertEquals(listOf("main"), feed.page!!.rows.single().agents.map { it.name })
        assertNull(copies.read("workspaces"))
        job.cancelAndJoin()
    }

    @Test fun `a narrowed feed neither saves nor shows the saved page`() = runBlocking {
        saved.save(body().toString())
        val original = copies.read("workspaces")!!.bytes.decodeToString()
        val answer = CompletableDeferred<String>()
        val requests = WorkspaceRequests("https://coder.example.com".toHttpUrl())
        val feed = requests.feed(WorkspaceQuery(search = "x"), saved) { answer.await() }
        val job = launch { feed.run() }
        withTimeout(3_000) {
            while (!feed.loading) delay(1)
        }
        assertNull(feed.page)

        answer.complete("""{"workspaces":[],"count":0}""")
        withTimeout(3_000) {
            while (feed.page == null) delay(1)
        }
        assertTrue(feed.page!!.rows.isEmpty())
        assertEquals(original, copies.read("workspaces")!!.bytes.decodeToString())
        job.cancelAndJoin()
    }
}
