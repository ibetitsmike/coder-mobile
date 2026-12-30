package com.coder.agents.conversation

import com.coder.agents.answer
import com.coder.agents.auth.JvmCopyKeyStore
import com.coder.agents.auth.SavedCopies
import com.coder.agents.chats.ChatStatus
import com.coder.agents.testAccount
import com.coder.agents.testSession
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.time.Instant
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class ConversationCopyTest {
    private val origin = "https://coder.example.com/".toHttpUrl()
    private val opened = Channel<Socket>(Channel.UNLIMITED)
    private val workspaces = Channel<Socket>(Channel.UNLIMITED)
    @Volatile private var offline = false
    private lateinit var root: File
    private lateinit var copies: SavedCopies
    private lateinit var keys: JvmCopyKeyStore
    private var confirmedAt = 1_234L

    @Before fun setUp() {
        root = Files.createTempDirectory("conversation-copies").toFile()
        keys = JvmCopyKeyStore()
        copies = SavedCopies(File(root, "account"), keys, clock = { confirmedAt })
        runBlocking { copies.open() }
    }

    @After fun tearDown() {
        root.deleteRecursively()
    }

    private class Socket(private val request: Request, val listener: WebSocketListener) : WebSocket {
        val cancelled = CompletableDeferred<Unit>()
        override fun request() = request
        override fun cancel() { cancelled.complete(Unit) }
        override fun queueSize() = 0L
        val sent = mutableListOf<String>()
        override fun send(text: String) = sent.add(text)
        override fun send(bytes: ByteString) = error("read only")
        override fun close(code: Int, reason: String?) = true
    }

    private fun titled(title: String, status: String = "waiting") =
        """{"id":"c","title":"$title","status":"$status","owner_id":"user","organization_id":"o"}"""

    private fun copyPage(version: Long = 7, title: String = "Saved") = JSONObject()
        .put("messages", JSONArray().put(JSONObject().put("id", 30).put("role", "user")))
        .put("snapshot_version", version)
        .put("has_more", true)
        .put("chat", JSONObject(titled(title)))

    private suspend fun saveCopy(page: JSONObject) {
        copies.write("chat:c", page.toString().toByteArray(Charsets.UTF_8))
    }

    private suspend fun readCopy() = JSONObject(copies.read("chat:c")!!.bytes.decodeToString())

    private suspend fun waitForCopy(predicate: (JSONObject) -> Boolean): JSONObject = withTimeout(5000) {
        while (true) {
            val saved = copies.read("chat:c")
            if (saved != null) {
                val page = JSONObject(saved.bytes.decodeToString())
                if (predicate(page)) return@withTimeout page
            }
            delay(10)
        }
        error("unreachable")
    }

    private suspend fun leaveAfterOlderPage(feed: ConversationFeed, beforeOlder: () -> Unit = {}): ConversationView {
        return withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                opened.receive()
                feed.view.first { it.copiedAt == null && it.record?.title == "Current" }
                beforeOlder()
                feed.older()
                feed.view.first { it.failure != null || it.paging == Paging.Failed }
            } finally {
                job.cancelAndJoin()
            }
        }
    }

    private fun JSONObject.ids(): List<Long> {
        val rows = getJSONArray("messages")
        return List(rows.length()) { rows.getJSONObject(it).getLong("id") }
    }

    private suspend fun openRunningChat(feed: ConversationFeed): Socket {
        val socket = opened.receive()
        socket.listener.onMessage(socket,
            """[{"type":"message_part","message_part":{"part":{"type":"text","text":"working"}}}]""")
        socket.listener.onMessage(socket,
            """[{"type":"status","snapshot_version":8,"status":{"status":"running"}}]""")
        feed.view.first { it.history?.version == 8L && it.history?.status == ChatStatus.Running }
        return socket
    }

    private fun loseConnection(socket: Socket) {
        offline = true
        socket.listener.onFailure(socket, IOException(), null)
    }

    private fun feed(
        loadRecord: () -> Pair<Int, String> = { 200 to titled("Current") },
        write: (Request) -> Pair<Int, String> = { 405 to "" },
        mcp: () -> Pair<Int, String> = { 200 to "[]" },
        noModels: Boolean = false,
        preferences: () -> String = { """{"thinking_display_mode":"always_expanded","agent_chat_send_shortcut":"modifier_enter"}""" },
        prompts: () -> Pair<Int, String> = { 404 to "" },
        savedDrafts: ChatDraftStore? = null,
        copyStore: SavedCopies? = copies,
        onCopied: suspend (JSONObject) -> Unit = {},
        streamStatus: (Request) -> Int? = { null },
        onOfflineRequest: (Request) -> Unit = {},
        history: (HttpUrl) -> Pair<Int, String>,
    ): ConversationFeed {
        val session = testSession(testAccount(access = "auth")) { request ->
            if (offline) {
                val failure = IOException()
                onOfflineRequest(request)
                throw failure
            }
            val (code, value) = if (request.url.encodedPath == "/api/v2/authcheck") 200 to """{"editDeploymentConfig":false}"""
            else if (request.method != "GET") write(request) else when (request.url.encodedPath) {
                "/api/v2/users/me/preferences" -> 200 to preferences()
                "/api/v2/workspaces/work" -> 200 to """{"id":"work","name":"example"}"""
                "/api/v2/chats/c" -> loadRecord()
                "/api/v2/chats/c/prompts" -> prompts()
                "/api/v2/chats/config/user-compaction-thresholds" -> 200 to """{"thresholds":[{"model_config_id":"m","threshold_percent":75}]}"""
                "/api/v2/organizations/o/chats/model-overrides" -> 503 to ""
                "/api/v2/organizations/o/chats/models" -> if (noModels) 200 to """{"models":[],"providers":[]}""" else 200 to
                    """{"providers":[{"id":"p","type":"demo","available":true}],
                    "models":[{"id":"m","ai_provider_id":"p","model":"demo","enabled":true,"organization_id":"o"}]}"""
                "/api/v2/organizations/o/mcp-servers" -> mcp()
                else -> history(request.url)
            }
            answer(request, code, value)
        }
        return ConversationFeed(session, "c", object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                val socket = Socket(request, listener)
                if (offline) return socket.also { listener.onFailure(it, IOException(), null) }
                val rejected = if (request.url.encodedPath == "/api/v2/chats/c/stream") streamStatus(request) else null
                if (rejected != null) {
                    listener.onFailure(socket, IOException(), answer(request, rejected, ""))
                    return socket
                }
                listener.onOpen(socket, answer(request, 101, ""))
                if (request.url.encodedPath == "/api/v2/workspaces/work/watch-ws") workspaces.trySend(socket)
                else opened.trySend(socket)
                return socket
            }
        }, savedDrafts = savedDrafts, copies = copyStore, onCopied = onCopied)
    }

    @Test fun `a saved copy opens without a messages page and refreshes`() = runBlocking {
        saveCopy(copyPage())
        val release = CountDownLatch(1)
        val recordStarted = CountDownLatch(1)
        val messagePages = AtomicInteger()
        val feed = feed(loadRecord = {
            recordStarted.countDown()
            check(release.await(5, TimeUnit.SECONDS))
            200 to titled("Current")
        }) { url ->
            if (url.encodedPath == "/api/v2/chats/c/messages") messagePages.incrementAndGet()
            404 to ""
        }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                val socket = opened.receive()
                assertEquals("snapshot_version=7", socket.request().url.query)
                val saved = feed.view.first { it.copiedAt != null }
                assertEquals(Instant.ofEpochMilli(confirmedAt), saved.copiedAt)
                assertEquals("Saved", saved.record?.title)
                assertEquals(listOf(30L), saved.history?.messages?.map { it.id })
                recordStarted.await()
                assertEquals(0, messagePages.get())
                release.countDown()
                val current = feed.view.first { it.record?.title == "Current" && it.copiedAt == null }
                assertEquals(listOf(30L), current.history?.messages?.map { it.id })
                assertEquals(0, messagePages.get())
            } finally {
                release.countDown()
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `a stream event is added to the saved messages`() = runBlocking {
        saveCopy(copyPage())
        val feed = feed { 404 to "" }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                val socket = opened.receive()
                assertEquals("snapshot_version=7", socket.request().url.query)
                socket.listener.onMessage(socket, """[{"type":"message","snapshot_version":8,"message":{"id":31,"role":"assistant"}}]""")
                val updated = feed.view.first { it.history?.messages?.map { it.id } == listOf(30L, 31L) }
                assertEquals(8L, updated.history?.version)
            } finally {
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `invalid saved bytes are deleted and normal history loads`() = runBlocking {
        copies.write("chat:c", "not json".toByteArray(Charsets.UTF_8))
        val feed = feed { url ->
            if (url.encodedPath == "/api/v2/chats/c/messages") 200 to
                """{"messages":[{"id":30,"role":"user"}],"snapshot_version":4,"has_more":false}"""
            else 404 to ""
        }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                val socket = opened.receive()
                assertEquals("snapshot_version=4", socket.request().url.query)
                val loaded = feed.view.first { it.history?.version == 4L && it.record?.title == "Current" }
                assertNull(loaded.copiedAt)
                assertNull(copies.read("chat:c"))
            } finally {
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `a saved copy without a usable version is deleted`() = runBlocking {
        saveCopy(copyPage(version = 0))
        val feed = feed { url ->
            if (url.encodedPath == "/api/v2/chats/c/messages") 200 to
                """{"messages":[{"id":30,"role":"user"}],"snapshot_version":4,"has_more":false}"""
            else 404 to ""
        }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                val socket = opened.receive()
                assertEquals("snapshot_version=4", socket.request().url.query)
                val loaded = feed.view.first { it.history?.version == 4L && it.record?.title == "Current" }
                assertNull(loaded.copiedAt)
                assertNull(copies.read("chat:c"))
            } finally {
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `a rejected saved version loads the newest page`() = runBlocking {
        saveCopy(copyPage())
        val streams = AtomicInteger()
        val pages = AtomicInteger()
        val feed = feed(streamStatus = {
            if (streams.incrementAndGet() == 1) 400 else null
        }) { url ->
            if (url.encodedPath == "/api/v2/chats/c/messages") {
                pages.incrementAndGet()
                200 to """{"messages":[{"id":10,"role":"user"}],"snapshot_version":2,"has_more":false}"""
            } else 404 to ""
        }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                val replaced = feed.view.first {
                    it.history?.version == 2L && it.history?.messages?.map { message -> message.id } == listOf(10L)
                }
                assertEquals(2L, replaced.history?.version)
                assertEquals(1, pages.get())
                val reopened = opened.receive()
                assertEquals("snapshot_version=2", reopened.request().url.query)
            } finally {
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `a saved copy stays visible without a network`() = runBlocking {
        saveCopy(copyPage())
        offline = true
        val feed = feed { 200 to "" }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                val lost = feed.view.first { it.notice == StreamNotice.Reconnecting }
                assertEquals(Instant.ofEpochMilli(confirmedAt), lost.copiedAt)
                assertNull(lost.failure)
                assertEquals("Saved", lost.record?.title)
                assertEquals(listOf(30L), lost.history?.messages?.map { it.id })
            } finally {
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `a saved draft is restored with the saved copy`() = runBlocking {
        saveCopy(copyPage())
        var disk: JSONObject? = null
        val savedDrafts = ChatDraftStore({ disk }, { disk = it?.let { row -> JSONObject(row.toString()) } })
        savedDrafts.save("c", ComposerDraft(text = "Saved draft"), organization = "o")
        val release = CountDownLatch(1)
        val feed = feed(loadRecord = {
            check(release.await(5, TimeUnit.SECONDS))
            200 to titled("Current")
        }, savedDrafts = savedDrafts) { 404 to "" }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                val saved = feed.view.first { it.copiedAt != null }
                assertEquals("Saved draft", saved.composer.draft.text)
                assertEquals("Saved", saved.record?.title)
            } finally {
                release.countDown()
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `an offline saved copy saves a draft written before models load`() = runBlocking {
        saveCopy(copyPage())
        offline = true
        var disk: JSONObject? = null
        val savedDrafts = ChatDraftStore({ disk }, { disk = it?.let { row -> JSONObject(row.toString()) } })
        savedDrafts.save("c", ComposerDraft(text = "Saved draft"), organization = "o")
        val feed = feed(savedDrafts = savedDrafts) { 404 to "" }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                val saved = feed.view.first { it.copiedAt != null }
                assertEquals("Saved draft", saved.composer.draft.text)
                feed.edit { it.copy(text = "later") }
                assertEquals("later", feed.view.value.composer.draft.text)
            } finally {
                job.cancelAndJoin()
            }
            feed.visitEnded()
            assertEquals("later", savedDrafts.load("c")?.text)
        }
    }

    @Test fun `a turn end writes before the chat is read again`() = runBlocking {
        val reads = AtomicInteger()
        val refreshStarted = CountDownLatch(1)
        val releaseRefresh = CountDownLatch(1)
        val feed = feed(loadRecord = {
            if (reads.incrementAndGet() == 1) 200 to titled("Current", "running")
            else {
                refreshStarted.countDown()
                check(releaseRefresh.await(5, TimeUnit.SECONDS))
                200 to titled("Current", "running")
            }
        }) { 200 to copyPage().toString() }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                val socket = opened.receive()
                socket.listener.onMessage(socket, """[{"type":"message","snapshot_version":8,"message":{"id":31,"role":"assistant"}}]""")
                socket.listener.onMessage(socket, """[{"type":"status","snapshot_version":9,"status":{"status":"waiting"}}]""")
                check(refreshStarted.await(5, TimeUnit.SECONDS))
                val saved = waitForCopy {
                    it.ids() == listOf(31L, 30L) && it.getJSONObject("chat").getString("status") == "waiting"
                }
                assertEquals(9L, saved.getLong("snapshot_version"))
            } finally {
                releaseRefresh.countDown()
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `leaving writes the last stream version`() = runBlocking {
        val feed = feed(loadRecord = { 200 to titled("Current", "running") }) { 200 to copyPage().toString() }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                val socket = opened.receive()
                socket.listener.onMessage(socket, """[{"type":"message","snapshot_version":8,"message":{"id":31,"role":"assistant"}}]""")
                feed.view.first { it.history?.version == 8L }
            } finally {
                job.cancelAndJoin()
            }
            val saved = readCopy()
            assertEquals(8L, saved.getLong("snapshot_version"))
            assertEquals(listOf(31L, 30L), saved.ids())
        }
    }

    @Test fun `leaving while the stream opens writes the copy`() = runBlocking {
        val opening = CompletableDeferred<Unit>()
        val left = CountDownLatch(1)
        val feed = feed(loadRecord = { 200 to titled("Current", "running") }, streamStatus = {
            opening.complete(Unit)
            check(left.await(5, TimeUnit.SECONDS))
            null
        }) { 200 to copyPage().toString() }
        // One thread is left for the visit, and it opens the stream until the visit is cancelled.
        val threads = maxOf(2, Runtime.getRuntime().availableProcessors()) - 1
        val taken = CountDownLatch(threads)
        val release = CountDownLatch(1)
        val blockers = List(threads) { launch(Dispatchers.Default) { taken.countDown(); release.await() } }
        try {
            check(taken.await(5, TimeUnit.SECONDS))
            withTimeout(6000) {
                val job = launch { feed.run() }
                opening.await()
                job.cancel()
                left.countDown()
                job.join()
            }
        } finally {
            left.countDown()
            release.countDown()
            blockers.forEach { it.join() }
        }
        assertEquals(7L, readCopy().getLong("snapshot_version"))
    }

    @Test fun `leaving a chat reports the saved chat after writing it`() = runBlocking {
        val copied = mutableListOf<Pair<JSONObject, JSONObject>>()
        val feed = feed(loadRecord = { 200 to titled("Current", "running") },
            onCopied = { chat -> copied += chat to readCopy() }) { 200 to copyPage().toString() }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                opened.receive()
                feed.view.first { it.composer.connected }
            } finally {
                job.cancelAndJoin()
            }
        }
        assertEquals(1, copied.size)
        val (chat, saved) = copied.single()
        assertEquals("c", chat.getString("id"))
        assertEquals("Current", chat.getString("title"))
        assertEquals("Current", saved.getJSONObject("chat").getString("title"))
    }

    @Test fun `visitEnded waits for a cancelled visit to write its copy`() = runBlocking {
        val feed = feed(loadRecord = { 200 to titled("Current", "running") }) { 200 to copyPage().toString() }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                val socket = opened.receive()
                socket.listener.onMessage(socket, """[{"type":"message","snapshot_version":8,"message":{"id":31,"role":"assistant"}}]""")
                feed.view.first { it.history?.version == 8L }
                val ending = launch(start = CoroutineStart.UNDISPATCHED) { feed.visitEnded() }
                assertFalse(ending.isCompleted)
                job.cancel()
                ending.join()
                assertEquals(8L, readCopy().getLong("snapshot_version"))
                job.join()
            } finally {
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `visitEnded returns without a visit`() = runBlocking {
        val feed = feed(history = { 404 to "" })
        withTimeout(1000) { feed.visitEnded() }
    }

    @Test fun `leaving before a fresh record keeps the old copy`() = runBlocking {
        saveCopy(copyPage())
        val recordStarted = CountDownLatch(1)
        val release = CountDownLatch(1)
        val feed = feed(loadRecord = {
            recordStarted.countDown()
            check(release.await(5, TimeUnit.SECONDS))
            200 to titled("Current")
        }) { 404 to "" }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                opened.receive()
                feed.view.first { it.copiedAt != null }
                check(recordStarted.await(5, TimeUnit.SECONDS))
                confirmedAt = 9_999
                job.cancel()
                release.countDown()
                job.join()
                val saved = copies.read("chat:c")!!
                assertEquals(1_234L, saved.confirmedAt)
                assertEquals("Saved", JSONObject(saved.bytes.decodeToString()).getJSONObject("chat").getString("title"))
            } finally {
                release.countDown()
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `leaving a running chat saves its running status`() = runBlocking {
        val feed = feed(loadRecord = { 200 to titled("Current", "running") }) { 200 to copyPage().toString() }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                opened.receive()
                feed.view.first { it.composer.connected }
            } finally {
                job.cancelAndJoin()
            }
            assertEquals("running", readCopy().getJSONObject("chat").getString("status"))
        }
    }

    @Test fun `a missing chat on refresh deletes its copy`() = runBlocking {
        for (status in listOf(404, 403)) {
            saveCopy(copyPage())
            val feed = feed(loadRecord = { status to "" }) { 404 to "" }
            withTimeout(5000) { feed.run() }
            assertEquals(LoadFailure.Missing, feed.view.value.failure)
            assertNull(copies.read("chat:c"))
        }
    }

    @Test fun `a 403 for older messages deletes a saved copy`() = runBlocking {
        saveCopy(copyPage())
        val feed = feed { url ->
            if (url.queryParameter("before_id") != null) 403 to "" else 404 to ""
        }
        leaveAfterOlderPage(feed)
        assertEquals(LoadFailure.Missing, feed.view.value.failure)
        assertNull(copies.read("chat:c"))
    }

    @Test fun `a 404 for older messages deletes a saved copy`() = runBlocking {
        saveCopy(copyPage())
        val feed = feed { 404 to "" }
        leaveAfterOlderPage(feed)
        assertEquals(LoadFailure.Missing, feed.view.value.failure)
        assertNull(copies.read("chat:c"))
    }

    @Test fun `a failed older page keeps a saved copy`() = runBlocking {
        saveCopy(copyPage())
        val feed = feed { url ->
            if (url.queryParameter("before_id") != null) 500 to "" else 404 to ""
        }
        val failed = leaveAfterOlderPage(feed)
        assertEquals(Paging.Failed, failed.paging)
        assertNotNull(copies.read("chat:c"))
    }

    @Test fun `an offline older page keeps a saved copy`() = runBlocking {
        saveCopy(copyPage())
        val feed = feed { 404 to "" }
        val failed = leaveAfterOlderPage(feed, beforeOlder = { offline = true })
        assertEquals(Paging.Failed, failed.paging)
        assertNotNull(copies.read("chat:c"))
    }

    @Test fun `an oversized newest message deletes the older copy`() = runBlocking {
        val copied = mutableListOf<JSONObject>()
        val feed = feed(loadRecord = { 200 to titled("Current", "running") },
            onCopied = { copied += it }) { 200 to copyPage().toString() }
        withTimeout(10000) {
            val job = launch { feed.run() }
            try {
                val socket = opened.receive()
                feed.view.first { it.history?.version == 7L && it.record?.status?.wire == "running" }
                saveCopy(copyPage())
                val message = JSONObject().put("id", 31).put("role", "assistant")
                    .put("content", JSONArray()).put("padding", "x".repeat(2 * 1024 * 1024 + 1))
                val frame = JSONArray().put(JSONObject().put("type", "message")
                    .put("snapshot_version", 8).put("message", message)).toString()
                socket.listener.onMessage(socket, frame)
                feed.view.first { it.history?.messages?.any { row -> row.id == 31L } == true }
            } finally {
                job.cancelAndJoin()
            }
            assertNull(copies.read("chat:c"))
            assertTrue(copied.isEmpty())
        }
    }

    @Test fun `a saved running status waits for the chat to be read again`() = runBlocking {
        saveCopy(copyPage().put("chat", JSONObject(titled("Saved", "running"))))
        val recordStarted = CountDownLatch(1)
        val release = CountDownLatch(1)
        val feed = feed(loadRecord = {
            recordStarted.countDown()
            check(release.await(5, TimeUnit.SECONDS))
            200 to titled("Current", "running")
        }) { 404 to "" }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                opened.receive()
                val saved = feed.view.first { it.copiedAt != null }
                assertNull(saved.status)
                assertFalse(saved.active)
                assertTrue(saved.wasWorking)
                check(recordStarted.await(5, TimeUnit.SECONDS))
                release.countDown()
                val current = feed.view.first { it.copiedAt == null && it.record?.title == "Current" }
                assertEquals(ChatStatus.Running, current.status)
                assertFalse(current.wasWorking)
            } finally {
                release.countDown()
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `a stream status makes a saved running chat live`() = runBlocking {
        saveCopy(copyPage().put("chat", JSONObject(titled("Saved", "running"))))
        val recordStarted = CountDownLatch(1)
        val release = CountDownLatch(1)
        val feed = feed(loadRecord = {
            recordStarted.countDown()
            check(release.await(5, TimeUnit.SECONDS))
            200 to titled("Current", "running")
        }) { 404 to "" }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                val socket = opened.receive()
                feed.view.first { it.copiedAt != null }
                check(recordStarted.await(5, TimeUnit.SECONDS))
                socket.listener.onMessage(socket,
                    """[{"type":"status","snapshot_version":8,"status":{"status":"running"}}]""")
                val live = feed.view.first { it.copiedAt != null && it.history?.status == ChatStatus.Running }
                assertEquals(ChatStatus.Running, live.status)
                assertFalse(live.wasWorking)
            } finally {
                release.countDown()
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `a saved waiting status is not a working copy`() = runBlocking {
        saveCopy(copyPage().put("chat", JSONObject(titled("Saved", "waiting"))))
        val release = CountDownLatch(1)
        val feed = feed(loadRecord = {
            check(release.await(5, TimeUnit.SECONDS))
            200 to titled("Current", "waiting")
        }) { 404 to "" }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                val saved = feed.view.first { it.copiedAt != null }
                assertEquals(ChatStatus.Waiting, saved.status)
                assertFalse(saved.wasWorking)
            } finally {
                release.countDown()
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `a copy cut inside its last turn loads older messages once`() = runBlocking {
        saveCopy(copyPage().put("turn_start_id", 20))
        val recordStarted = CountDownLatch(1)
        val release = CountDownLatch(1)
        val messagePages = AtomicInteger()
        val feed = feed(loadRecord = {
            recordStarted.countDown()
            check(release.await(5, TimeUnit.SECONDS))
            200 to titled("Current")
        }) { url ->
            if (url.encodedPath == "/api/v2/chats/c/messages") {
                messagePages.incrementAndGet()
                200 to """{"messages":[{"id":10,"role":"user"}],"snapshot_version":7,"has_more":false}"""
            } else 404 to ""
        }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                feed.view.first { it.copiedAt != null }
                check(recordStarted.await(5, TimeUnit.SECONDS))
                assertEquals(0, messagePages.get())
                release.countDown()
                val loaded = feed.view.first {
                    it.copiedAt == null && it.history?.messages?.map { message -> message.id } == listOf(10L, 30L)
                }
                assertEquals(listOf(10L, 30L), loaded.history?.messages?.map { message -> message.id })
                assertEquals(1, messagePages.get())
            } finally {
                release.countDown()
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `a copy cut at its last turn does not load older messages`() = runBlocking {
        saveCopy(copyPage().put("turn_start_id", 30))
        val recordStarted = CountDownLatch(1)
        val release = CountDownLatch(1)
        val messageRequested = CountDownLatch(1)
        val messagePages = AtomicInteger()
        val feed = feed(loadRecord = {
            recordStarted.countDown()
            check(release.await(5, TimeUnit.SECONDS))
            200 to titled("Current")
        }) { url ->
            if (url.encodedPath == "/api/v2/chats/c/messages") {
                messagePages.incrementAndGet()
                messageRequested.countDown()
                200 to """{"messages":[{"id":10,"role":"user"}],"snapshot_version":7,"has_more":false}"""
            } else 404 to ""
        }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                feed.view.first { it.copiedAt != null }
                check(recordStarted.await(5, TimeUnit.SECONDS))
                assertEquals(0, messagePages.get())
                release.countDown()
                feed.view.first { it.copiedAt == null && it.record?.title == "Current" }
                assertFalse(messageRequested.await(100, TimeUnit.MILLISECONDS))
                assertEquals(0, messagePages.get())
            } finally {
                release.countDown()
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `a running chat that loses the connection was working`() = runBlocking {
        val feed = feed(loadRecord = { 200 to titled("Current", "running") }) { 200 to copyPage().toString() }
        withTimeout(10000) {
            val job = launch { feed.run() }
            try {
                val socket = openRunningChat(feed)
                loseConnection(socket)
                val lost = withTimeout(5000) { feed.view.first { it.copiedAt != null } }
                assertNull(lost.status)
                assertTrue(lost.wasWorking)
                assertFalse(lost.active)
                assertTrue(lost.busy)
                assertFalse(lost.canInterrupt)
                assertEquals(listOf(30L), lost.history?.messages?.map { it.id })
            } finally {
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `a retry does not keep counting down after disconnection`() = runBlocking {
        val feed = feed(loadRecord = { 200 to titled("Current", "running") }) { 200 to copyPage().toString() }
        withTimeout(10000) {
            val job = launch { feed.run() }
            try {
                val socket = openRunningChat(feed)
                socket.listener.onMessage(socket,
                    """[{"type":"retry","retry":{"attempt":0,"error":" temporary "}}]""")
                feed.view.first { it.history?.retry != null }
                loseConnection(socket)
                val lost = withTimeout(5000) { feed.view.first { it.copiedAt != null } }
                assertNull(lost.history?.retry)
            } finally {
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `a chat that is back online is live again`() = runBlocking {
        val reads = AtomicInteger()
        val refreshed = CountDownLatch(1)
        val pollFailed = CountDownLatch(1)
        val feed = feed(
            loadRecord = {
                if (reads.incrementAndGet() > 1) refreshed.countDown()
                200 to titled("Current", "running")
            },
            onOfflineRequest = { request ->
                if (request.url.encodedPath == "/api/v2/chats/c") pollFailed.countDown()
            },
        ) { 200 to copyPage().toString() }
        withTimeout(15000) {
            val job = launch { feed.run() }
            try {
                val socket = openRunningChat(feed)
                loseConnection(socket)
                withTimeout(5000) { feed.view.first { it.copiedAt != null } }
                feed.refresh()
                check(pollFailed.await(2, TimeUnit.SECONDS))
                offline = false
                opened.receive()
                check(refreshed.await(1500, TimeUnit.MILLISECONDS))
                val live = feed.view.first { it.copiedAt == null && it.active }
                assertEquals(ChatStatus.Running, live.status)
            } finally {
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `a dropped stream that opens again keeps the chat live`() = runBlocking {
        val feed = feed(loadRecord = { 200 to titled("Current", "running") }) { 200 to copyPage().toString() }
        withTimeout(10000) {
            val job = launch { feed.run() }
            try {
                val socket = opened.receive()
                feed.view.first { it.composer.connected }
                socket.listener.onFailure(socket, IOException(), null)
                val dropped = feed.view.first { !it.composer.connected }
                assertNull(dropped.copiedAt)
                opened.receive()
                feed.view.first { it.composer.connected }
                assertNull(feed.view.value.copiedAt)
            } finally {
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `a copy written offline keeps its time and status`() = runBlocking {
        val feed = feed(loadRecord = { 200 to titled("Current", "running") }) { 200 to copyPage().toString() }
        withTimeout(10000) {
            val job = launch { feed.run() }
            try {
                val socket = openRunningChat(feed)
                loseConnection(socket)
                val lost = withTimeout(5000) { feed.view.first { it.copiedAt != null } }
                val copiedAt = lost.copiedAt!!.toEpochMilli()
                confirmedAt = copiedAt + 10_000
                job.cancel()
                job.join()
                val saved = copies.read("chat:c")!!
                assertEquals(copiedAt, saved.confirmedAt)
                assertEquals("running", JSONObject(saved.bytes.decodeToString()).getJSONObject("chat").getString("status"))
            } finally {
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `a chat is saved when its key opens`() = runBlocking {
        keys.keyLocked = true
        val feed = feed(loadRecord = { 200 to titled("Current", "waiting") }) { 200 to copyPage().toString() }
        withTimeout(6000) {
            val job = launch { feed.run() }
            try {
                opened.receive()
                feed.view.first { it.record?.title == "Current" && it.composer.connected }
                assertTrue(copies.keyLocked.value)
                assertNull(copies.read("chat:c"))

                keys.keyLocked = false
                copies.retry()
                waitForCopy { it.getJSONObject("chat").getString("title") == "Current" }
                assertEquals(1, copies.reopened.value)
                assertFalse(job.isCompleted)
            } finally {
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `a waiting chat that loses the connection writes its copy while open`() = runBlocking {
        confirmedAt = Instant.now().toEpochMilli()
        val feed = feed(loadRecord = { 200 to titled("Current", "waiting") }) { 200 to copyPage().toString() }
        withTimeout(10000) {
            val job = launch { feed.run() }
            try {
                val socket = opened.receive()
                feed.view.first { it.composer.connected }
                loseConnection(socket)
                waitForCopy { it.getJSONObject("chat").getString("status") == "waiting" }
                val lost = feed.view.value
                assertTrue(lost.copiedAt != null)
                assertEquals(ChatStatus.Waiting, lost.status)
                assertFalse(lost.wasWorking)
                assertFalse(job.isCompleted)
            } finally {
                job.cancelAndJoin()
            }
        }
    }

}
