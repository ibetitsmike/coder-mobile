package com.coder.agents.conversation

import com.coder.agents.answer
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.git.RemoteDiff
import com.coder.agents.chats.ChatWatch
import com.coder.agents.chats.DiffRef
import com.coder.agents.chats.decodeWatch
import com.coder.agents.git.GitPanel
import com.coder.agents.workspaces.BuildStatus
import java.io.IOException
import java.time.Instant
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.yield
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okhttp3.RequestBody
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertFalse
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ConversationFeedTest : ConversationServer() {
    private val origin = "https://coder.example.com/".toHttpUrl()
    override val chat = """{"id":"c","title":"Chat","status":"waiting","workspace_id":"work"}"""
    private val ownedChat = """{"id":"c","title":"Chat","status":"waiting","owner_id":"user","organization_id":"o"}"""
    private val newest = """{"messages":[{"id":30,"role":"user"}],"snapshot_version":4,"has_more":true}"""

    @Test fun `a live create refreshes the chat build binding without waiting for status to change`() = runBlocking {
        withTimeout(6000) {
            val reads = AtomicInteger()
            val feed = feed(loadRecord = {
                val build = if (reads.incrementAndGet() == 1) "old" else "new"
                200 to """{"id":"c","title":"Chat","status":"waiting","workspace_id":"work","build_id":"$build"}"""
            }) { 200 to newest }
            val job = launch { feed.run() }
            val socket = opened.receive()
            assertEquals("old", feed.view.value.record?.buildId)
            socket.listener.onMessage(socket, """[{"type":"message_part","message_part":{"part":{
                "type":"tool-result","tool_call_id":"t","tool_name":"create_workspace","result":{"build_id":"new"}}}}]""")
            feed.view.first { it.record?.buildId == "new" }
            assertEquals(2, reads.get())
            assertFalse(socket.cancelled.isCompleted)
            job.cancelAndJoin()
        }
    }

    @Test fun `workspace events repair an obsolete agent without replacing the chat stream or accepting another workspace`() = runBlocking {
        withTimeout(6000) {
            val reads = AtomicInteger()
            val feed = feed(loadRecord = {
                val agent = if (reads.incrementAndGet() == 1) "stale" else "new"
                200 to """{"id":"c","title":"Chat","status":"waiting","workspace_id":"work","agent_id":"$agent"}"""
            }) { 200 to newest }
            val job = launch { feed.run() }
            val chatSocket = opened.receive()
            val socket = workspaces.receive()
            feed.view.first { it.workspaceName == "example" }
            fun event(id: String, status: String) = socket.listener.onMessage(socket, """{"type":"data","data":{
                "id":"$id","name":"$status","latest_build":{"id":"build","status":"running","resources":[
                {"agents":[{"id":"new","status":"$status"},{"id":"other","status":"connected"}]}]}}}""")
            socket.listener.onMessage(socket, "{")
            event("elsewhere", "wrong")
            event("work", "disconnected")
            val repaired = feed.view.first { it.record?.agent == "new" }
            assertEquals("disconnected", repaired.workspaceName)
            assertFalse(repaired.workspaceConnected)
            event("work", "connected")
            feed.view.first { it.workspaceConnected }
            assertEquals(2, reads.get())
            assertFalse(chatSocket.cancelled.isCompleted)
            job.cancelAndJoin()
            socket.cancelled.await()
            chatSocket.cancelled.await()
        }
    }

    @Test fun `refresh context handles refusal and applies only the new snapshot without replacing the draft or title`() = runBlocking {
        val attempts = AtomicInteger()
        val record = """{"id":"c","title":"Chat","status":"waiting","owner_id":"user","organization_id":"o","context":{"dirty":true}}"""
        val feed = feed(record, write = { request ->
            if (request.method != "PUT" || request.url.encodedPath != "/api/v2/chats/c/context") 400 to ""
            else if (attempts.incrementAndGet() == 1) 503 to ""
            else 200 to """{"id":"c","title":"Older","context":{"dirty":false}}"""
        }) { 200 to newest }
        withTimeout(5000) {
            val job = launch { feed.run() }
            opened.receive()
            val loaded = feed.view.first { it.editable && it.contextSettings != null }
            assertEquals(Compaction(75.0, unavailable = true), loaded.contextSettings!!.resolve(loaded.composer.catalog!!, "m", 1000))
            feed.edit { it.copy(text = "pending") }
            feed.refreshContext()
            val failed = feed.view.first { it.contextRefresh == ContextRefresh.Failed }
            assertTrue(failed.record!!.context!!.dirty)
            feed.contextNotified()
            feed.refreshContext()
            val refreshed = feed.view.first { it.contextRefresh == ContextRefresh.Done }
            assertFalse(refreshed.record!!.context!!.dirty)
            assertEquals("Chat", refreshed.record.title)
            assertEquals("pending", refreshed.composer.draft.text)
            feed.refreshContext()
            assertEquals(ContextRefresh.Done, feed.view.value.contextRefresh)
            assertEquals(2, attempts.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `a threshold from the sheet shows once the server has it and a refusal keeps the old one`() = runBlocking {
        val methods = CopyOnWriteArrayList<String>()
        var status = 204
        val feed = feed(titled("Chat"), write = { request ->
            if (!request.url.encodedPath.endsWith("/user-compaction-thresholds/m")) 400 to "" else {
                methods += request.method
                status to ""
            }
        }) { 200 to newest }
        withTimeout(5000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.editable && it.contextSettings != null }
            fun personal() = feed.view.value.contextSettings!!.personal
            feed.saveCompaction("m", 75)
            assertTrue(methods.isEmpty())
            feed.saveCompaction("m", 40)
            feed.saveCompaction("m", 40)
            assertEquals(mapOf("m" to 40.0), personal())
            assertEquals(CompactionSave.Idle, feed.view.value.compactionSave)
            status = 500
            feed.saveCompaction("m", 60)
            assertEquals(CompactionSave.SaveFailed, feed.view.value.compactionSave)
            feed.saveCompaction("m", null)
            assertEquals(CompactionSave.ResetFailed, feed.view.value.compactionSave)
            assertEquals(mapOf("m" to 40.0), personal())
            feed.forgetCompactionFailure()
            assertEquals(CompactionSave.Idle, feed.view.value.compactionSave)
            status = 204
            feed.saveCompaction("m", null)
            assertEquals(emptyMap<String, Double>(), personal())
            assertEquals(listOf("PUT", "PUT", "DELETE", "DELETE"), methods)
            job.cancelAndJoin()
        }
    }

    @Test fun `of the thresholds that wait for a reset only the last is sent`() = runBlocking {
        val sent = CopyOnWriteArrayList<String>()
        val asked = CompletableDeferred<Unit>()
        val release = CountDownLatch(1)
        val feed = feed(titled("Chat"), write = { request ->
            sent += request.method + (request.body as RequestBody).let { body -> Buffer().also(body::writeTo).readUtf8() }
            asked.complete(Unit)
            release.await(5, TimeUnit.SECONDS)
            204 to ""
        }) { 200 to newest }
        withTimeout(5000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.editable && it.contextSettings != null }
            val reset = launch { feed.saveCompaction("m", null) }
            asked.await()
            val waiting = listOf(40, 60).map { launch(start = CoroutineStart.UNDISPATCHED) { feed.saveCompaction("m", it) } }
            release.countDown()
            (waiting + reset).joinAll()
            assertEquals(listOf("DELETE", "PUT{\"threshold_percent\":60}"), sent)
            assertEquals(mapOf("m" to 60.0), feed.view.value.contextSettings!!.personal)
            job.cancelAndJoin()
        }
    }

    @Test fun `without a model an owner can draft and upload a chat file but not send`() = runBlocking {
        val record = """{"id":"c","title":"Chat","status":"waiting","owner_id":"user","organization_id":"o"}"""
        val uploads = AtomicInteger()
        val feed = feed(record, noModels = true, write = { request ->
            if (request.method == "POST" && request.url.encodedPath == "/api/v2/chats/files" &&
                request.url.queryParameter("organization") == "o") {
                uploads.incrementAndGet()
                201 to """{"id":"attachment"}"""
            } else 405 to ""
        }) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.composer.catalog != null && it.composer.connected }
            val file = DraftFile(TestFile("text/plain"))
            feed.edit { it.copy(text = "Keep", files = listOf(file)) }
            assertEquals("Keep", feed.view.value.composer.draft.text)
            feed.upload(file)
            val view = feed.view.value
            assertEquals(1, uploads.get())
            assertEquals(UploadedFile.Chat("attachment"), view.composer.draft.files.single().result)
            assertNull(view.sendAction())
            job.cancelAndJoin()
        }
    }

    @Test fun `navigation closes the socket but preserves a late failed send and further typing`() = runBlocking {
        val release = CountDownLatch(1)
        val started = CompletableDeferred<Request>()
        val attempts = AtomicInteger()
        val record = """{"id":"c","title":"Chat","status":"waiting","owner_id":"user","organization_id":"o"}"""
        val feed = feed(record, write = { request ->
            attempts.incrementAndGet()
            started.complete(request)
            release.await(5, TimeUnit.SECONDS)
            403 to """{"message":"Denied"}"""
        }) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            feed.view.first { it.editable && it.composer.connected }
            feed.edit { it.copy(text = "first") }
            feed.submit(Submission.Send)
            assertEquals("/api/v2/chats/c/messages", started.await().url.encodedPath)
            feed.edit { it.copy(text = "second") }
            feed.submit(Submission.Send)
            assertEquals(1, attempts.get())
            assertTrue(feed.view.value.history!!.shownMessages.last().id.isPendingId())
            job.cancel()
            socket.cancelled.await()
            release.countDown()
            job.join()
            val next = launch { feed.run() }
            val restored = feed.view.first { it.editable }
            assertEquals("first\n\nsecond", restored.composer.draft.text)
            assertEquals("Denied", restored.composer.error?.message)
            assertTrue(feed.recentModels.ids.isEmpty())
            assertEquals(30L, restored.history!!.shownMessages.single().id)
            assertEquals(1, attempts.get())
            next.cancelAndJoin()
        }
    }

    @Test fun `a sent message makes its model the most recent one`() = runBlocking {
        val record = """{"id":"c","title":"Chat","status":"waiting","owner_id":"user","organization_id":"o"}"""
        val feed = feed(record, write = { 200 to "{}" }) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            val model = feed.view.first { it.editable && it.composer.connected }.selectedModel?.id
            feed.edit { it.copy(text = "first") }
            feed.submit(Submission.Send)
            feed.view.first { it.composer.pending == null }
            assertEquals(listOf(model), feed.recentModels.ids)
            job.cancelAndJoin()
        }
    }

    @Test fun `archive and newer titles patch the open chat and stale record refresh cannot undo them`() = runBlocking {
        val count = AtomicInteger()
        val begun = CompletableDeferred<Unit>()
        val completed = CompletableDeferred<Unit>()
        val release = CountDownLatch(1)
        val feed = feed(loadRecord = {
            when (count.incrementAndGet()) {
                2 -> {
                    begun.complete(Unit)
                    release.await(3, TimeUnit.SECONDS)
                }
                3 -> completed.complete(Unit)
            }
            if (count.get() == 3) 503 to "" else 200 to chat
        }) { 200 to newest }
        fun event(kind: String, title: String, time: Long): ChatWatch {
            val summary = ChatSummary("c", title, ChatStatus.Waiting, Instant.EPOCH, titleUpdatedAt = Instant.ofEpochSecond(time))
            return ChatWatch(kind, summary, null, null, null)
        }
        withTimeout(5000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.refresh()
            begun.await()
            feed.update(event("title_change", "New", 9))
            feed.update(event("title_change", "Old", 3))
            feed.update(event("deleted", "Older", 2))
            assertTrue(feed.view.value.record!!.archived)
            assertEquals("New", feed.view.value.record!!.title)
            release.countDown()
            feed.refresh()
            completed.await()
            assertTrue(feed.view.value.record!!.archived)
            feed.update(event("created", "Older", 2))
            assertFalse(feed.view.value.record!!.archived)
            assertEquals("New", feed.view.value.record!!.title)
            assertEquals(3, count.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `two windows on a chat share one stream and its draft, and the second keeps it going`() = runBlocking {
        withTimeout(6000) {
            val feed = feed(record = """{"id":"c","title":"Chat","status":"waiting","owner_id":"user","organization_id":"o"}""") { 200 to newest }
            feed.windows = 2
            val first = launch { feed.run() }
            val socket = opened.receive()
            val second = launch { feed.run() }
            feed.view.first { it.editable }
            feed.edit { it.copy(text = "typed once") }
            feed.git.panel.value = GitPanel()
            feed.endVisit()
            assertNotNull(feed.git.panel.value)
            assertNull(opened.tryReceive().getOrNull())
            first.cancelAndJoin()
            socket.cancelled.await()
            opened.receive()
            assertEquals("typed once", feed.view.value.composer.draft.text)
            feed.windows = 1
            feed.endVisit()
            assertNull(feed.git.panel.value)
            second.cancelAndJoin()
        }
    }

    @Test fun `the overview order shows at once, sends only the last move and goes back when the server refuses it`() = runBlocking {
        val sent = mutableListOf<String>()
        val first = CountDownLatch(1)
        var refuse = false
        val feed = feed(write = { request ->
            sent.add(Buffer().also { request.body!!.writeTo(it) }.readUtf8())
            first.await()
            if (refuse) 500 to "" else 200 to sent.last()
        }, preferences = { """{"chat_overview_section_order":[]}""" }) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            feed.view.first { it.preferences.overviewOrder == OverviewSection.entries }
            val orders = (0..2).map { step -> OverviewSection.entries.drop(step + 1) + OverviewSection.entries.take(step + 1) }
            val saves = orders.map { async(start = CoroutineStart.UNDISPATCHED) { feed.saveOverviewOrder(it) } }
            assertEquals(orders.last(), feed.view.value.preferences.overviewOrder)
            first.countDown()
            assertEquals(listOf(true, true, true), saves.awaitAll())
            assertEquals(2, sent.size)
            assertEquals(orders.last(), feed.view.value.preferences.overviewOrder)
            refuse = true
            val refused = orders.dropLast(1).map { async(start = CoroutineStart.UNDISPATCHED) { feed.saveOverviewOrder(it) } }
            assertFalse(refused.awaitAll().last())
            assertEquals(orders.last(), feed.view.value.preferences.overviewOrder)
            job.cancelAndJoin()
        }
    }

    @Test fun `a preferences answer from before a move does not undo it`() = runBlocking {
        val moved = OverviewSection.entries.reversed()
        for (savedFirst in listOf(true, false)) {
            val asked = Channel<Unit>(Channel.UNLIMITED)
            val visits = AtomicInteger()
            val answers = Semaphore(1)
            val writes = Semaphore(if (savedFirst) 1 else 0)
            val feed = feed(write = {
                writes.tryAcquire(5, TimeUnit.SECONDS)
                200 to """{"chat_overview_section_order":[${moved.joinToString { "\"${it.id}\"" }}]}"""
            }, preferences = {
                val visit = visits.incrementAndGet()
                asked.trySend(Unit)
                answers.tryAcquire(5, TimeUnit.SECONDS)
                """{"thinking_display_mode":"visit $visit","chat_overview_section_order":[]}"""
            }) { 200 to newest }
            withTimeout(6000) {
                val job = launch { feed.run() }
                asked.receive()
                feed.view.first { it.preferences.overviewOrder != null }
                job.cancelAndJoin()
                val next = launch { feed.run() }
                asked.receive()
                val save = async(start = CoroutineStart.UNDISPATCHED) { feed.saveOverviewOrder(moved) }
                if (savedFirst) assertTrue(save.await())
                answers.release()
                feed.view.first { it.preferences.thinking == "visit 2" }
                assertEquals(moved, feed.view.value.preferences.overviewOrder)
                writes.release()
                assertTrue(save.await())
                assertEquals(moved, feed.view.value.preferences.overviewOrder)
                next.cancelAndJoin()
            }
        }
    }

    @Test fun `initial record 404 is missing and never starts either stream`() = runBlocking {
        val feed = feed(loadRecord = { 404 to "" }) { 200 to newest }
        withTimeout(3000) { feed.run() }
        assertEquals(LoadFailure.Missing, feed.view.value.failure)
        assertTrue(opened.tryReceive().isFailure)
        assertTrue(workspaces.tryReceive().isFailure)
    }

    @Test fun `active disconnect and malformed frames show distinct notices until reopening`() = runBlocking {
        val feed = feed { 200 to newest }
        withTimeout(7000) {
            val job = launch { feed.run() }
            val first = opened.receive()
            first.listener.onMessage(first, """[{"type":"status","status":{"status":"running"},"snapshot_version":9}]""")
            feed.view.first { it.active }
            first.listener.onFailure(first, IOException(), null)
            feed.view.first { it.notice == StreamNotice.Reconnecting && !it.composer.connected }
            val second = opened.receive()
            feed.view.first { it.notice == null && it.composer.connected }
            second.listener.onMessage(second, "{")
            feed.view.first { it.notice == StreamNotice.Malformed && !it.composer.connected }
            val third = opened.receive()
            assertEquals("snapshot_version=9", third.request().url.query)
            feed.view.first { it.notice == null && it.composer.connected }
            third.listener.onMessage(third, """[{"type":"error","error":{"message":"failed"}}]""")
            feed.view.first { it.status == ChatStatus.Error }
            third.listener.onFailure(third, IOException(), null)
            assertNull(feed.view.first { !it.composer.connected }.notice)
            job.cancelAndJoin()
        }
    }

    @Test fun `a reset without a queue update closes the history editor and restores the previous draft`() = runBlocking {
        val record = """{"id":"c","title":"Chat","status":"waiting","owner_id":"user","organization_id":"o"}"""
        val feed = feed(record) { 200 to """{"messages":[{"id":30,"role":"user",
            "content":[{"type":"text","text":"Original"}]}],"snapshot_version":4}""" }
        withTimeout(5000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            feed.view.first { it.editable && it.composer.connected }
            feed.edit { it.copy(text = "Unsent") }
            feed.editHistory(30)
            assertEquals(30L, feed.view.value.composer.editing?.historyId)
            assertEquals("Original", feed.view.value.composer.draft.text)
            socket.listener.onMessage(socket, """[{"type":"history_reset","snapshot_version":5,"history_reset":{"from_message_id":30}}]""")
            val reset = feed.view.first { it.history?.resetVersion == 5L }
            assertNull(reset.composer.editing)
            assertEquals("Unsent", reset.composer.draft.text)
            job.cancelAndJoin()
        }
    }

    @Test fun `history reset discards an old paging failure rather than offering a stale retry`() = runBlocking {
        val started = CompletableDeferred<Unit>()
        val release = CountDownLatch(1)
        val feed = feed { url ->
            if (url.queryParameter("before_id") == null) 200 to newest else {
                started.complete(Unit)
                check(release.await(4, TimeUnit.SECONDS))
                503 to ""
            }
        }
        withTimeout(6000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            feed.older()
            started.await()
            socket.listener.onMessage(socket, """[{"type":"history_reset","snapshot_version":7,"history_reset":{"from_message_id":31}}]""")
            feed.view.first { it.paging == Paging.Loading && it.history?.resetVersion == 7L }
            release.countDown()
            val reset = feed.view.first { it.paging != Paging.Loading }
            assertEquals(Paging.Ready, reset.paging)
            val history = reset.history!!
            assertEquals(listOf(30L), history.messages.map { it.id })
            assertTrue(history.hasMore)
            job.cancelAndJoin()
        }
    }

    @Test fun `record 404 on refresh clears history and closes the stream unlike an archive notification`() = runBlocking {
        val count = AtomicInteger()
        val feed = feed(loadRecord = { if (count.incrementAndGet() == 1) 200 to chat else 404 to "" }) { 200 to newest }
        withTimeout(5000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            feed.refresh()
            job.join()
            socket.cancelled.await()
            assertEquals(LoadFailure.Missing, feed.view.value.failure)
            assertNull(feed.view.value.history)
        }
    }

    @Test fun `never open without a usable snapshot`() = runBlocking {
        for (value in listOf("bad", """{"messages":[]}""", """{"messages":[],"snapshot_version":0}""")) {
            val feed = feed { 200 to value }
            withTimeout(3000) { feed.run() }
            assertEquals(LoadFailure.Failed, feed.view.value.failure)
            assertTrue(opened.tryReceive().isFailure)
        }
    }

    @Test fun `a rejected snapshot reloads the newest page and keeps the draft`() = runBlocking {
        val pages = AtomicInteger()
        val streams = AtomicInteger()
        val releasePage = CountDownLatch(1)
        val old = """{"messages":[{"id":30,"role":"user"}],"snapshot_version":4,"has_more":true}"""
        val replacement = """{"messages":[{"id":10,"role":"user"}],"snapshot_version":2,"has_more":false}"""
        val feed = feed(record = titled("Chat"), streamStatus = {
            if (streams.incrementAndGet() == 1) 400 else null
        }) { url ->
            if (url.encodedPath != "/api/v2/chats/c/messages") 404 to ""
            else if (pages.incrementAndGet() == 1) 200 to old else {
                check(releasePage.await(5, TimeUnit.SECONDS))
                200 to replacement
            }
        }
        withTimeout(6000) {
            val job = launch { feed.run() }
            feed.view.first { it.editable }
            feed.edit { it.copy(text = "keep") }
            releasePage.countDown()
            val reopened = opened.receive()
            assertEquals("snapshot_version=2", reopened.request().url.query)
            val view = feed.view.first { it.history?.version == 2L && it.composer.connected }
            assertEquals(listOf(10L), view.history!!.messages.map { it.id })
            assertEquals("keep", view.composer.draft.text)
            assertEquals("Chat", view.record?.title)
            assertEquals(2, pages.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `two rejected snapshots stop with a retryable failure`() = runBlocking {
        val pages = AtomicInteger()
        val streams = AtomicInteger()
        val rejectAgain = CountDownLatch(1)
        val feed = feed(record = titled("Chat"), streamStatus = {
            when (streams.incrementAndGet()) {
                2 -> {
                    check(rejectAgain.await(5, TimeUnit.SECONDS))
                    400
                }
                1 -> 400
                else -> null
            }
        }) { url ->
            if (url.encodedPath != "/api/v2/chats/c/messages") 404 to ""
            else if (pages.incrementAndGet() == 1) 200 to newest
            else 200 to """{"messages":[{"id":10,"role":"user"}],"snapshot_version":2}"""
        }
        withTimeout(5000) {
            val job = launch { feed.run() }
            feed.view.first { it.editable }
            feed.edit { it.copy(text = "keep") }
            rejectAgain.countDown()
            job.join()
            assertEquals(LoadFailure.Failed, feed.view.value.failure)
            assertNull(feed.view.value.history)
            assertEquals(2, streams.get())
            assertEquals(2, pages.get())
            assertTrue(opened.tryReceive().isFailure)

            val retry = launch { feed.run() }
            val reopened = opened.receive()
            assertEquals("snapshot_version=2", reopened.request().url.query)
            val view = feed.view.first { it.history?.version == 2L && it.composer.connected }
            assertEquals("keep", view.composer.draft.text)
            assertEquals(3, streams.get())
            assertEquals(3, pages.get())
            retry.cancelAndJoin()
        }
    }

    @Test fun `a failed recovery page uses backoff and the next rejection reloads again`() = runBlocking {
        val pages = AtomicInteger()
        val streams = AtomicInteger()
        val feed = feed(streamStatus = {
            if (streams.incrementAndGet() <= 2) 400 else null
        }) { url ->
            if (url.encodedPath != "/api/v2/chats/c/messages") 404 to ""
            else when (pages.incrementAndGet()) {
                1 -> 200 to newest
                2 -> 503 to ""
                else -> 200 to """{"messages":[{"id":10,"role":"user"}],"snapshot_version":2}"""
            }
        }
        withTimeout(7000) {
            val job = launch { feed.run() }
            val reopened = opened.receive()
            assertEquals("snapshot_version=2", reopened.request().url.query)
            val view = feed.view.first { it.history?.version == 2L && it.composer.connected }
            assertEquals(listOf(10L), view.history!!.messages.map { it.id })
            assertEquals(3, streams.get())
            assertEquals(3, pages.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `an older page requested before a lower replacement is discarded`() = runBlocking {
        val newestPages = AtomicInteger()
        val streams = AtomicInteger()
        val olderStarted = CountDownLatch(1)
        val releaseOlder = CountDownLatch(1)
        val olderAnswered = CountDownLatch(1)
        val rejected = CompletableDeferred<Unit>()
        val feed = feed(streamStatus = {
            when (streams.incrementAndGet()) {
                2 -> {
                    rejected.complete(Unit)
                    400
                }
                else -> null
            }
        }) { url ->
            if (url.queryParameter("before_id") != null) {
                olderStarted.countDown()
                check(releaseOlder.await(5, TimeUnit.SECONDS))
                olderAnswered.countDown()
                200 to """{"messages":[{"id":5,"role":"user"}],"has_more":false}"""
            } else if (newestPages.incrementAndGet() == 1) 200 to
                """{"messages":[{"id":30,"role":"user"}],"snapshot_version":2,"has_more":true}"""
            else 200 to """{"messages":[{"id":10,"role":"user"}],"snapshot_version":2,"has_more":false}"""
        }
        withTimeout(8000) {
            val job = launch { feed.run() }
            val first = opened.receive()
            feed.view.first { it.history?.version == 2L && it.composer.connected }
            first.listener.onMessage(first, """[{"type":"message","snapshot_version":10,"message":{"id":31,"role":"assistant"}}]""")
            feed.view.first { it.history?.version == 10L }
            feed.older()
            feed.view.first { it.paging == Paging.Loading }
            olderStarted.await()
            first.listener.onFailure(first, IOException(), null)
            rejected.await()
            feed.view.first { it.history?.version == 2L }
            releaseOlder.countDown()
            olderAnswered.await()
            feed.view.first { it.paging == Paging.Ready }
            assertEquals(listOf(10L), feed.view.value.history!!.messages.map { it.id })
            assertEquals(2L, feed.view.value.history!!.resetVersion)
            job.cancelAndJoin()
        }
    }

    @Test fun `retry earlier pages without losing live changes then close and resume without refetching`() = runBlocking {
        withTimeout(6000) {
            val loads = AtomicInteger()
            val earlier = AtomicInteger()
            val feed = feed { url ->
                when (url.query) {
                    "limit=50" -> { loads.incrementAndGet(); 200 to newest }
                    "before_id=30&limit=50" -> if (earlier.incrementAndGet() == 1) 503 to "" else
                        200 to """{"messages":[{"id":10,"role":"user"}],"has_more":false}"""
                    else -> 400 to ""
                }
            }
            val job = launch { feed.run() }
            val first = opened.receive()
            assertEquals("snapshot_version=4", first.request().url.query)
            val preferences = feed.view.first { it.workspaceName == "example" }.preferences
            assertEquals("always_expanded", preferences.thinking)
            assertTrue(preferences.modifierEnter)
            feed.older()
            feed.view.first { it.paging == Paging.Failed }
            first.listener.onMessage(first, """[{"type":"message","snapshot_version":9,"message":{"id":31,"role":"assistant"}}]""")
            feed.older()
            val loaded = feed.view.first { it.history?.messages?.size == 3 }
            assertEquals(listOf(10L, 30L, 31L), loaded.history!!.messages.map { it.id })
            job.cancelAndJoin()
            first.cancelled.await()
            assertEquals(loaded.history.messages, feed.view.value.history?.messages)
            assertFalse(feed.view.value.composer.connected)
            val next = launch { feed.run() }
            val second = opened.receive()
            assertEquals("snapshot_version=9", second.request().url.query)
            assertEquals(1, loads.get())
            assertEquals(2, earlier.get())
            next.cancelAndJoin()
        }
    }

    private fun titled(title: String) =
        """{"id":"c","title":"$title","status":"waiting","owner_id":"user","organization_id":"o"}"""

    @Test fun `a return shows the last view while the record is slow and keeps what is typed meanwhile`() = runBlocking {
        val reads = AtomicInteger()
        val release = CountDownLatch(1)
        val feed = feed(loadRecord = {
            if (reads.incrementAndGet() == 1) 200 to titled("Before")
            else {
                release.await(5, TimeUnit.SECONDS)
                200 to titled("After")
            }
        }) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.editable && it.composer.connected }
            feed.edit { it.copy(text = "typed") }
            job.cancelAndJoin()
            val between = feed.view.value
            assertEquals(listOf(30L), between.history?.messages?.map { it.id })
            assertEquals("Before", between.record?.title)
            assertFalse(between.canSend)
            val next = launch { feed.run() }
            opened.receive()
            feed.view.first { it.canSend }
            assertEquals("Before", feed.view.value.record?.title)
            feed.edit { it.copy(text = it.text + " more") }
            release.countDown()
            val current = feed.view.first { it.record?.title == "After" }
            assertEquals("typed more", current.composer.draft.text)
            assertNull(current.notice)
            next.cancelAndJoin()
        }
    }

    @Test fun `a return without a network keeps the chat and its models and recovers`() = runBlocking {
        val reads = AtomicInteger()
        val feed = feed(loadRecord = { 200 to titled(if (reads.incrementAndGet() == 1) "Before" else "After") }) { 200 to newest }
        withTimeout(8000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.editable && it.contextSettings != null }
            feed.edit { it.copy(text = "typed") }
            job.cancelAndJoin()
            offline = true
            val next = launch { feed.run() }
            val lost = feed.view.first { it.notice == StreamNotice.Reconnecting }
            assertNull(lost.failure)
            assertEquals(listOf(30L), lost.history?.messages?.map { it.id })
            assertEquals("typed", lost.composer.draft.text)
            assertTrue(lost.editable)
            assertFalse(lost.composer.catalogFailed)
            offline = false
            opened.receive()
            feed.refresh()
            val back = feed.view.first { it.record?.title == "After" && it.composer.connected && it.notice == null }
            assertEquals("typed", back.composer.draft.text)
            next.cancelAndJoin()
        }
    }

    @Test fun `an upload that runs while the app is away arrives in the draft`() = runBlocking {
        val asked = CompletableDeferred<Unit>()
        val release = CountDownLatch(1)
        val feed = feed(titled("Chat"), write = {
            asked.complete(Unit)
            release.await(5, TimeUnit.SECONDS)
            201 to """{"id":"attachment"}"""
        }) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.canAttach }
            val file = DraftFile(TestFile("text/plain"))
            feed.edit { it.copy(files = listOf(file)) }
            val upload = launch { feed.upload(file) }
            asked.await()
            job.cancelAndJoin()
            assertTrue(feed.view.value.composer.draft.files.single().uploading)
            release.countDown()
            upload.join()
            val next = launch { feed.run() }
            opened.receive()
            assertEquals(UploadedFile.Chat("attachment"), feed.view.value.composer.draft.files.single().result)
            next.cancelAndJoin()
        }
    }

    @Test fun `an upload that ends in another chat is there after this feed and the process are gone`() = runBlocking {
        val asked = CompletableDeferred<Unit>()
        val release = CountDownLatch(1)
        val drafts = mutableMapOf<String, Composer>()
        var disk: JSONObject? = null
        val feed = feed(titled("Chat"), write = {
            asked.complete(Unit)
            release.await(5, TimeUnit.SECONDS)
            201 to """{"id":"attachment"}"""
        }, drafts = drafts, savedDrafts = ChatDraftStore({ disk }, { disk = it?.let { row -> JSONObject(row.toString()) } })) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.canAttach }
            val file = DraftFile(TestFile("text/plain"))
            feed.edit { it.copy(files = listOf(file)) }
            val upload = launch { feed.upload(file) }
            asked.await()
            job.cancelAndJoin()
            assertTrue(drafts.getValue("c").draft.files.single().issue is UploadIssue.Failed)
            release.countDown()
            upload.join()
            val sent = UploadedFile.Chat("attachment")
            assertEquals(sent, drafts.getValue("c").draft.files.single().result)
            assertEquals(sent, ChatDraftStore({ disk }, {}).load("c")?.files?.single()?.result)
        }
    }

    @Test fun `two windows upload a file once, and it goes on when the first closes`() = runBlocking {
        val asked = Channel<Unit>(Channel.UNLIMITED)
        val release = Semaphore(0)
        val feed = feed(titled("Chat"), write = {
            asked.trySend(Unit)
            release.tryAcquire(5, TimeUnit.SECONDS)
            201 to """{"id":"attachment"}"""
        }) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.canAttach }
            val file = DraftFile(TestFile("text/plain"))
            feed.edit { it.copy(files = listOf(file)) }
            val first = launch { feed.upload(file) }
            asked.receive()
            val second = launch { feed.upload(file) }
            yield()
            assertNull(asked.tryReceive().getOrNull())
            first.cancelAndJoin()
            assertTrue(feed.uploading)
            release.release()
            second.join()
            feed.upload(file)
            assertEquals(UploadedFile.Chat("attachment"), feed.view.value.composer.draft.files.single().result)
            assertNull(asked.tryReceive().getOrNull())
            job.cancelAndJoin()
        }
    }

    @Test fun `a share joins the draft of a chat once it is ready, and its file uploads`() = runBlocking {
        val record = """{"id":"c","title":"Chat","status":"waiting","owner_id":"user","organization_id":"o"}"""
        val written = Channel<String>(Channel.UNLIMITED)
        val feed = feed(record, write = { request ->
            written.trySend(request.url.encodedPath)
            201 to """{"id":"sent"}"""
        }, drafts = mutableMapOf("c" to Composer(draft = ComposerDraft(text = "My draft")))) { 200 to newest }
        withTimeout(6000) {
            assertTrue(feed.takesShares())
            val file = TestFile("text/plain").let { DraftFile(it, it.describe(), deferred = true) }
            feed.share("https://coder.com", listOf(file))
            assertNull(written.tryReceive().getOrNull())
            val job = launch { feed.run() }
            opened.receive()
            val view = feed.view.first { view -> view.composer.draft.files.any { it.result != null } }
            assertEquals("My draft\nhttps://coder.com", view.composer.draft.text)
            assertEquals(UploadedFile.Chat("sent"), view.composer.draft.files.single().result)
            assertEquals("/api/v2/chats/files", written.receive())
            assertNull(written.tryReceive().getOrNull())
            job.cancelAndJoin()
        }
    }

    @Test fun `open chat shares remove hidden characters into empty and filled drafts`() = runBlocking {
        suspend fun check(initial: String, expected: String) {
            val record = """{"id":"c","title":"Chat","status":"waiting","owner_id":"user","organization_id":"o"}"""
            val drafts = if (initial.isEmpty()) mutableMapOf() else mutableMapOf("c" to Composer(draft = ComposerDraft(text = initial)))
            val feed = feed(record, drafts = drafts) { 200 to newest }
            withTimeout(6000) {
                assertTrue(feed.takesShares())
                val job = launch { feed.run() }
                opened.receive()
                feed.view.first { it.canAttach }
                feed.share("\uDB40\uDC78shared\u202E", emptyList())
                val shared = feed.view.first { it.composer.draft.text == expected }
                assertTrue(shared.composer.draft.sharedTextRemoved)
                feed.edit { it.changed(it.text + "!") }
                val edited = feed.view.first { it.composer.draft.text == "$expected!" }
                assertFalse(edited.composer.draft.sharedTextRemoved)
                job.cancelAndJoin()
            }
        }
        check("", "shared")
        check("My draft", "My draft\nshared")
    }

    @Test fun `an archived, foreign or missing chat takes no share`() = runBlocking {
        fun record(rest: String) = """{"id":"c","title":"Chat","status":"waiting","organization_id":"o",$rest}"""
        assertFalse(feed(record(""""owner_id":"user","archived":true""")) { 200 to newest }.takesShares())
        assertFalse(feed(record(""""owner_id":"someone"""")) { 200 to newest }.takesShares())
        assertFalse(feed(loadRecord = { 404 to "" }) { 200 to newest }.takesShares())
        assertFalse(feed(loadRecord = { 500 to "" }) { 200 to newest }.takesShares())
    }

    @Test fun `a file waits for the attached workspace and goes up when it connects`() = runBlocking {
        val record = """{"id":"c","title":"Chat","status":"waiting","owner_id":"user","organization_id":"o","workspace_id":"work"}"""
        val written = Channel<String>(Channel.UNLIMITED)
        val feed = feed(record, write = { request ->
            written.trySend(request.url.encodedPath)
            201 to """{"path":"/a.zip","name":"a.zip","media_type":"application/zip","size":7,"workspace_id":"work"}"""
        }) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            val workspace = workspaces.receive()
            fun show(status: String, transition: String, agents: String = "") = workspace.listener.onMessage(workspace, """{"type":"data","data":{
                "id":"work","name":"example","latest_build":{"status":"$status","transition":"$transition","template_version_id":"v",
                "resources":[{"agents":[$agents]}]}}}""")
            show("stopped", "stop")
            feed.view.first { it.canAttach && it.uploadGate == UploadGate.Stopped }
            val file = DraftFile(TestFile("application/zip"))
            feed.edit { it.copy(text = "Look", files = listOf(file)) }
            feed.upload(file)
            assertEquals(UploadIssue.NoWorkspace, feed.view.value.composer.draft.files.single().issue)
            feed.startWorkspace()
            assertEquals("/api/v2/workspaces/work/builds", written.receive())
            show("starting", "start")
            val waiting = feed.view.first { it.composer.draft.files.single().deferred && !it.starting }
            assertNull(waiting.composer.draft.files.single().issue)
            assertFalse(waiting.canSend)
            show("running", "start", """{"id":"root","status":"connected"}""")
            val ready = feed.view.first { it.composer.draft.files.single().uploading }.composer.draft.files.single()
            feed.upload(ready)
            assertEquals("/api/v2/chats/c/workspace-files", written.receive())
            assertTrue(feed.view.value.composer.draft.files.single().result is UploadedFile.Workspace)
            assertTrue(feed.view.value.canSend)
            job.cancelAndJoin()
        }
    }

    @Test fun `a file whose workspace connects during another request goes up after it`() = runBlocking {
        val record = """{"id":"c","title":"Chat","status":"running","owner_id":"user","organization_id":"o","workspace_id":"work"}"""
        val asked = CompletableDeferred<Unit>()
        val release = CountDownLatch(1)
        val feed = feed(record, write = { request ->
            if (request.url.encodedPath.endsWith("/workspace-files")) {
                201 to """{"path":"/a.zip","name":"a.zip","media_type":"application/zip","size":7,"workspace_id":"work"}"""
            } else {
                asked.complete(Unit)
                release.await(5, TimeUnit.SECONDS)
                500 to ""
            }
        }) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            val workspace = workspaces.receive()
            feed.view.first { it.canAttach && it.canInterrupt && it.workspace != null }
            fun show(status: String, agents: String = "") = workspace.listener.onMessage(workspace, """{"type":"data","data":{
                "id":"work","name":"example","latest_build":{"status":"$status","transition":"start","resources":[{"agents":[$agents]}]}}}""")
            show("starting")
            feed.view.first { it.workspace?.status == BuildStatus.Starting }
            val file = DraftFile(TestFile("application/zip"), FileInfo("a.zip", "application/zip"), issue = UploadIssue.NoWorkspace)
            feed.edit { it.copy(files = listOf(file)) }
            feed.view.first { it.composer.draft.files.single().deferred }
            feed.submit(Submission.Interrupt)
            asked.await()
            show("running", """{"id":"root","status":"connected"}""")
            val held = feed.view.first { it.uploadGate == UploadGate.Connected }
            assertFalse(held.canAttach)
            assertTrue(held.composer.draft.files.single().deferred)
            release.countDown()
            val ready = feed.view.first { it.composer.draft.files.single().uploading }.composer.draft.files.single()
            feed.upload(ready)
            assertTrue(feed.view.value.composer.draft.files.single().result is UploadedFile.Workspace)
            job.cancelAndJoin()
        }
    }

    @Test fun `detaching the workspace a file waits for does not hold the message back`() = runBlocking {
        fun record(workspace: String) = """{"id":"c","title":"Chat","status":"waiting","owner_id":"user","organization_id":"o"$workspace}"""
        val current = AtomicReference(record(""","workspace_id":"work""""))
        val feed = feed(loadRecord = { 200 to current.get() }) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            val workspace = workspaces.receive()
            // The first read of the workspace has no build yet and must not come after this.
            feed.view.first { it.canAttach && it.workspace != null }
            workspace.listener.onMessage(workspace, """{"type":"data","data":{"id":"work","name":"example",
                "latest_build":{"status":"starting","transition":"start"}}}""")
            feed.view.first { it.workspace?.status == BuildStatus.Starting }
            val file = DraftFile(TestFile("application/zip"), FileInfo("a.zip", "application/zip"), issue = UploadIssue.NoWorkspace)
            feed.edit { it.copy(text = "Look", files = listOf(file)) }
            assertFalse(feed.view.first { it.composer.draft.files.single().deferred }.canSend)
            current.set(record(""))
            feed.refresh()
            val view = feed.view.first { it.uploadGate == null && !it.composer.draft.files.single().deferred }
            assertEquals(UploadIssue.NoWorkspace, view.composer.draft.files.single().issue)
            assertTrue(view.canSend)
            job.cancelAndJoin()
        }
    }

    @Test fun `removing a file stops its upload`() = runBlocking {
        val asked = CompletableDeferred<Unit>()
        val release = CountDownLatch(1)
        val feed = feed(titled("Chat"), write = {
            asked.complete(Unit)
            release.await(5, TimeUnit.SECONDS)
            201 to """{"id":"attachment"}"""
        }) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.canAttach }
            val file = DraftFile(TestFile("text/plain"))
            feed.edit { it.copy(files = listOf(file)) }
            val upload = launch { feed.upload(file) }
            asked.await()
            feed.edit { it.copy(files = emptyList()) }
            upload.join()
            assertFalse(feed.uploading)
            assertTrue(feed.view.value.composer.draft.files.isEmpty())
            release.countDown()
            job.cancelAndJoin()
        }
    }

    @Test fun `a return to a deleted chat reports it missing`() = runBlocking {
        val reads = AtomicInteger()
        val feed = feed(loadRecord = { if (reads.incrementAndGet() == 1) 200 to titled("Before") else 404 to "" }) { 200 to newest }
        withTimeout(5000) {
            val job = launch { feed.run() }
            opened.receive()
            job.cancelAndJoin()
            assertNotNull(feed.view.value.history)
            feed.run()
            assertEquals(LoadFailure.Missing, feed.view.value.failure)
            assertNull(feed.view.value.history)
        }
    }

    @Test fun `a plan asked for between visits or cut off by leaving loads in the next one`() = runBlocking {
        // Leaving and loading race, so once proves little.
        repeat(200) { loadsAfterLeaving() }
    }

    private suspend fun loadsAfterLeaving() = coroutineScope {
        val plan = "11111111-1111-4111-8111-111111111111"
        val asked = Channel<Unit>(Channel.UNLIMITED)
        val release = CountDownLatch(1)
        val feed = feed { url ->
            if (url.encodedPath.endsWith(plan)) {
                asked.trySend(Unit)
                release.await(5, TimeUnit.SECONDS)
                200 to "# Plan"
            } else 200 to newest
        }
        withTimeout(6000) {
            feed.loadPlan(plan)
            val job = launch { feed.run() }
            asked.receive()
            job.cancelAndJoin()
            assertFalse(plan in feed.view.value.plans)
            val next = launch { feed.run() }
            asked.receive()
            release.countDown()
            assertEquals("# Plan", feed.view.first { plan in it.plans }.plans[plan])
            next.cancelAndJoin()
        }
    }

    @Test fun `a chat held for capacity says why until the record or the stream moves on`() = runBlocking {
        var queued = false
        val entitlements = AtomicInteger()
        val feed = feed(loadRecord = {
            200 to """{"id":"c","title":"Chat","status":"running","queued_for_capacity":$queued}"""
        }) { url ->
            if (url.encodedPath == "/api/v2/entitlements") {
                entitlements.incrementAndGet()
                200 to """{"has_license":true}"""
            } else 200 to newest
        }
        withTimeout(5000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            assertFalse(feed.view.value.queuedForCapacity)
            assertEquals(0, entitlements.get())
            queued = true
            feed.refresh()
            val held = feed.view.first { it.capacity != null }
            assertTrue(held.queuedForCapacity)
            assertEquals(CapacityNotice(CapacityLimit.License, CapacityAction.LearnMore), held.capacity)
            queued = false
            feed.refresh()
            feed.view.first { !it.queuedForCapacity }
            queued = true
            feed.refresh()
            feed.view.first { it.queuedForCapacity }
            socket.listener.onMessage(socket, """[{"type":"status","status":{"status":"waiting"}}]""")
            feed.view.first { !it.queuedForCapacity }
            job.cancelAndJoin()
        }
    }

    @Test fun `a deployment without entitlements names the Community limit`() = runBlocking {
        val feed = feed(loadRecord = {
            200 to """{"id":"c","title":"Chat","status":"running","queued_for_capacity":true}"""
        }) { url -> if (url.encodedPath == "/api/v2/entitlements") 404 to "" else 200 to newest }
        withTimeout(4000) {
            val job = launch { feed.run() }
            assertEquals(CapacityLimit.Community, feed.view.first { it.capacity != null }.capacity?.limit)
            job.cancelAndJoin()
        }
    }

    @Test fun `Git refresh targets only the active socket and a new binding forgets previous local files`() = runBlocking {
        val git = feed { 200 to newest }.git
        withTimeout(4000) {
            assertFalse(git.refresh())
            val job = launch { git.watch("one") }
            val first = opened.receive()
            git.working.first { it.connected }
            assertEquals("/api/v2/chats/c/stream/git", first.request().url.encodedPath)
            assertEquals("Bearer auth", first.request().header("Authorization"))
            assertTrue(git.refresh())
            assertEquals(listOf("""{"type":"refresh"}"""), first.sent)
            first.listener.onMessage(first, """{"type":"changes","repositories":[{"repo_root":"/project","unified_diff":"data"}]}""")
            assertEquals("data", git.working.first { it.received }.repositories.getValue("/project").diff)
            job.cancelAndJoin()
            first.cancelled.await()
            assertFalse(git.refresh())
            assertTrue(git.working.value.repositories.isEmpty())
            assertEquals(setOf("/project"), git.working.value.lastKnownRoots)
            val other = launch { git.watch("two") }
            val second = opened.receive()
            git.working.first { it.connected }
            assertTrue(git.working.value.lastKnownRoots.isEmpty())
            second.listener.onMessage(second, """{"type":"changes","repositories":[{"repo_root":"/project"}]}""")
            assertTrue(git.working.first { it.received }.repositories.isEmpty())
            other.cancelAndJoin()
        }
    }

    @Test fun `the remote diff belongs to the open chat and may legitimately be empty`() = runBlocking {
        val git = feed { url ->
            val id = if (url.queryParameter("branch") == "other") "b" else "c"
            200 to """{"chat_id":"$id"}"""
        }.git
        assertEquals(RemoteDiff(emptyList()), git.remote(DiffRef("", "")))
        val failure = runCatching { git.remote(DiffRef("", "other")) }.exceptionOrNull()
        assertTrue(failure is IOException)
    }

    @Test fun `Git events update the current ref without refetching the chat or replacing its workspace`() = runBlocking {
        val count = AtomicInteger()
        val record = """{"id":"c","title":"Chat","status":"waiting","updated_at":"2026-01-01T00:00:00Z",
            "diff_status":{"git_branch":"dev","head_branch":"dev","remote_origin":"upstream","commits":2}}"""
        val feed = feed(loadRecord = { count.incrementAndGet(); 200 to record }) { 200 to newest }
        withTimeout(3000) {
            val job = launch { feed.run() }
            opened.receive()
            val event = decodeWatch("""{"kind":"diff_status_change","chat":$record,"changed_diff_status":{"status":{
                "git_branch":"dev","remote_origin":"upstream","commits":3,"changed_files":7,"pull_request_draft":true,
                "base_branch":"main","head_branch":"patch"}}}""")!!
            feed.update(event)
            val summary = feed.view.value.actionSummary(null)!!
            assertEquals("patch", summary.headBranch)
            assertEquals(3, summary.primary?.commits)
            assertTrue(summary.diffs.single().draft)
            assertEquals("main", summary.primary?.baseBranch)
            assertEquals(7, summary.primary?.files)
            assertEquals(1, count.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `a chat whose turn ended with a question shows the status of its row`() = runBlocking {
        val waits = AtomicBoolean()
        val count = AtomicInteger()
        val feed = feed(loadRecord = {
            count.incrementAndGet()
            200 to """{"id":"c","title":"Chat","status":"waiting","updated_at":"2026-01-01T00:00:00Z",
                "fork_activity":{"waits_for_answer":${waits.get()}}}"""
        }) { 200 to newest }
        fun change(id: String) = decodeWatch("""{"kind":"fork_change","fork_change":{"activity":[
            {"chat_id":"$id","activity":{"waits_for_answer":${waits.get()}}}]}}""")!!
        withTimeout(5000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.shownStatus == ChatStatus.Waiting }
            val reads = count.get()
            feed.update(change("c"))
            waits.set(true)
            feed.update(change("other"))
            delay(100)
            assertEquals(reads, count.get())
            feed.update(change("c"))
            val asked = feed.view.first { it.shownStatus == ChatStatus.RequiresAction }
            assertEquals(ChatStatus.Waiting, asked.status)
            waits.set(false)
            feed.update(change("c"))
            feed.view.first { it.shownStatus == ChatStatus.Waiting }
            job.cancelAndJoin()
        }
    }

    @Test fun `a question that is answered during the read for it does not stay open`() = runBlocking {
        val hold = AtomicBoolean()
        val held = CountDownLatch(1)
        val answered = CountDownLatch(1)
        val waits = AtomicBoolean()
        val feed = feed(loadRecord = {
            val value = waits.get()
            if (hold.getAndSet(false)) {
                held.countDown()
                answered.await(5, TimeUnit.SECONDS)
            }
            200 to """{"id":"c","title":"Chat","status":"waiting","updated_at":"2026-01-01T00:00:00Z",
                "fork_activity":{"waits_for_answer":$value}}"""
        }) { 200 to newest }
        fun change() = decodeWatch("""{"kind":"fork_change","fork_change":{"activity":[
            {"chat_id":"c","activity":{"waits_for_answer":${waits.get()}}}]}}""")!!
        withTimeout(5000) {
            val shown = CopyOnWriteArrayList<ChatStatus?>()
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.shownStatus == ChatStatus.Waiting }
            val watch = launch(Dispatchers.Unconfined) { feed.view.collect { shown += it.shownStatus } }
            hold.set(true)
            waits.set(true)
            feed.update(change())
            withContext(Dispatchers.IO) { held.await() }
            waits.set(false)
            feed.update(change())
            answered.countDown()
            while (ChatStatus.RequiresAction !in shown || shown.last() != ChatStatus.Waiting) delay(10)
            watch.cancelAndJoin()
            job.cancelAndJoin()
        }
    }

    @Test fun `MCP load failure is visible and retry restores defaults without erasing the last good selection`() = runBlocking {
        val count = AtomicInteger()
        val record = """{"id":"c","title":"Chat","status":"waiting","owner_id":"user","organization_id":"o"}"""
        val feed = feed(record, mcp = {
            if (count.incrementAndGet() == 2) 200 to """[{"id":"a","enabled":true,"availability":"default_on"}]"""
            else 503 to ""
        }) { 200 to newest }
        withTimeout(4000) {
            val job = launch { feed.run() }
            assertFalse(feed.view.first { it.composer.mcpFailed }.composer.catalogFailed)
            feed.reloadCatalog()
            val loaded = feed.view.first { it.mcpIds == listOf("a") }
            assertFalse(loaded.composer.mcpFailed)
            feed.reloadCatalog()
            assertEquals(listOf("a"), feed.view.first { it.composer.mcpFailed }.mcpIds)
            job.cancelAndJoin()
        }
    }

    @Test fun `prompt history reloads after new user messages and resets but not replies or fresh visits`() = runBlocking {
        val calls = AtomicInteger()
        val record = """{"id":"c","title":"Chat","status":"waiting","owner_id":"user","organization_id":"o"}"""
        val feed = feed(record, prompts = {
            val n = calls.incrementAndGet()
            200 to """{"prompts":[{"id":$n,"text":"Prompt $n"}]}"""
        }) { 200 to newest }
        feed.loadPromptsAhead(true)
        withTimeout(6000) {
            val first = launch { feed.run() }
            val socket = opened.receive()
            feed.view.first { it.prompts == listOf("Prompt 1") }
            val update = """[{"type":"message","message":{"id":31,"role":"user"}}]"""
            socket.listener.onMessage(socket, update)
            feed.view.first { it.prompts == listOf("Prompt 2") }
            socket.listener.onMessage(socket, update)
            socket.listener.onMessage(socket, """[{"type":"message","message":{"id":32,"role":"assistant"}}]""")
            feed.view.first { it.history?.messages?.lastOrNull()?.id == 32L }
            first.cancelAndJoin()
            val again = launch { feed.run() }
            val reopened = opened.receive()
            feed.view.first { it.prompts.isNotEmpty() }
            assertEquals(2, calls.get())
            reopened.listener.onMessage(reopened, """[{"type":"history_reset","snapshot_version":10,"history_reset":{"from_message_id":31}}]""")
            val reset = feed.view.first { it.prompts == listOf("Prompt 3") }
            assertEquals(listOf(30L), reset.history!!.messages.map { it.id })
            again.cancelAndJoin()
        }
    }

    @Test fun `a failed spawn model read clears its marker so a later card can re-request it`() = runBlocking {
        val record = """{"id":"c","title":"Chat","status":"waiting","owner_id":"user","organization_id":"o"}"""
        val key = "o" to "m"
        val release = CountDownLatch(1)
        val attempts = AtomicInteger()
        val started = CompletableDeferred<Unit>()
        val feed = feed(record) { url ->
            if (url.encodedPath == "/api/v2/organizations/o/chats/models/m") {
                if (attempts.incrementAndGet() == 1) {
                    started.complete(Unit)
                    check(release.await(4, TimeUnit.SECONDS))
                    503 to ""
                } else 200 to """{"id":"m","display_name":"Demo"}"""
            } else 200 to newest
        }
        withTimeout(6000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            feed.loadSpawnModel("o", "m")
            started.await()
            feed.loadSpawnModel("o", "m")
            release.countDown()
            feed.view.first { key !in it.spawnModels }
            feed.loadSpawnModel("o", "m")
            feed.view.first { it.spawnModels[key]?.label == "Demo" }
            feed.loadSpawnModel("o", "m")
            assertEquals("Demo", feed.view.value.spawnModels[key]?.label)
            assertEquals(2, attempts.get())
            assertFalse(socket.cancelled.isCompleted)
            job.cancelAndJoin()
        }
    }

    @Test fun `prompt lookup failure leaves the editor and stream usable and retries on a user event`() = runBlocking {
        val record = """{"id":"c","title":"Chat","status":"waiting","owner_id":"user","organization_id":"o"}"""
        val refused = CompletableDeferred<Unit>()
        val feed = feed(record, prompts = {
            if (refused.complete(Unit)) 503 to "" else 200 to """{"prompts":[{"text":"Back"}]}"""
        }) { 200 to newest }
        feed.loadPromptsAhead(true)
        withTimeout(6000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            refused.await()
            feed.view.first { it.editable && it.composer.connected }
            feed.edit { it.copy(text = "Kept") }
            socket.listener.onMessage(socket, """[{"type":"message","message":{"id":31,"role":"user"}}]""")
            val updated = feed.view.first { it.prompts == listOf("Back") }
            assertEquals("Kept", updated.composer.draft.text)
            assertNull(updated.failure)
            job.cancelAndJoin()
        }
    }

    @Test fun `without a keyboard opening and a new user message do not request prompts`() = runBlocking {
        val calls = AtomicInteger()
        val feed = feed(ownedChat, prompts = {
            val n = calls.incrementAndGet()
            200 to """{"prompts":[{"id":$n,"text":"Prompt $n"}]}"""
        }) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            feed.view.first { it.editable }
            socket.listener.onMessage(socket, """[{"type":"message","message":{"id":31,"role":"user"}}]""")
            feed.view.first { it.history?.messages?.lastOrNull()?.id == 31L }
            assertEquals(0, calls.get())
            assertEquals(listOf("Prompt 1"), feed.earlierPrompts())
            assertEquals(1, calls.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `a connected keyboard loads prompt history at open`() = runBlocking {
        val calls = AtomicInteger()
        val feed = feed(ownedChat, prompts = {
            val n = calls.incrementAndGet()
            200 to """{"prompts":[{"id":$n,"text":"Prompt $n"}]}"""
        }) { 200 to newest }
        feed.loadPromptsAhead(true)
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.prompts == listOf("Prompt 1") }
            assertEquals(1, calls.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `connecting a keyboard in an open chat loads prompt history then`() = runBlocking {
        val calls = AtomicInteger()
        val feed = feed(ownedChat, prompts = {
            val n = calls.incrementAndGet()
            200 to """{"prompts":[{"id":$n,"text":"Prompt $n"}]}"""
        }) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            feed.view.first { it.editable }
            socket.listener.onMessage(socket, """[{"type":"message","message":{"id":31,"role":"user"}}]""")
            feed.view.first { it.history?.messages?.lastOrNull()?.id == 31L }
            assertEquals(0, calls.get())
            feed.loadPromptsAhead(true)
            feed.view.first { it.prompts == listOf("Prompt 1") }
            assertEquals(1, calls.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `the first arrow press loads prompts and later user messages reload them`() = runBlocking {
        val calls = AtomicInteger()
        val feed = feed(ownedChat, prompts = {
            val n = calls.incrementAndGet()
            200 to """{"prompts":[{"id":$n,"text":"Prompt $n"}]}"""
        }) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            feed.view.first { it.editable }
            assertEquals(listOf("Prompt 1"), feed.earlierPrompts())
            assertEquals(listOf("Prompt 1"), feed.view.value.prompts)
            assertEquals(1, calls.get())
            socket.listener.onMessage(socket, """[{"type":"message","message":{"id":31,"role":"user"}}]""")
            feed.view.first { it.prompts == listOf("Prompt 2") }
            assertEquals(2, calls.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `concurrent arrow presses share one prompt request`() = runBlocking {
        val calls = AtomicInteger()
        val requested = CountDownLatch(1)
        val release = CountDownLatch(1)
        val feed = feed(ownedChat, prompts = {
            calls.incrementAndGet()
            requested.countDown()
            check(release.await(4, TimeUnit.SECONDS))
            200 to """{"prompts":[{"text":"Shared"}]}"""
        }) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.editable }
            val first = async(start = CoroutineStart.UNDISPATCHED) { feed.earlierPrompts() }
            requested.await()
            val second = async(start = CoroutineStart.UNDISPATCHED) { feed.earlierPrompts() }
            release.countDown()
            assertEquals(listOf("Shared"), first.await())
            assertEquals(listOf("Shared"), second.await())
            assertEquals(1, calls.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `a failed arrow press changes nothing and the next press retries`() = runBlocking {
        val calls = AtomicInteger()
        val feed = feed(ownedChat, prompts = {
            if (calls.incrementAndGet() == 1) 503 to "" else 200 to """{"prompts":[{"text":"Back"}]}"""
        }) { 200 to newest }
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.editable }
            feed.edit { it.copy(text = "Kept") }
            assertNull(feed.earlierPrompts())
            assertEquals(emptyList<String>(), feed.view.value.prompts)
            assertEquals("Kept", feed.view.value.composer.draft.text)
            assertEquals(listOf("Back"), feed.earlierPrompts())
            assertEquals(2, calls.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `removing the keyboard and advancing the revision clears prompts without a request`() = runBlocking {
        val calls = AtomicInteger()
        val feed = feed(ownedChat, prompts = {
            val n = calls.incrementAndGet()
            200 to """{"prompts":[{"id":$n,"text":"Prompt $n"}]}"""
        }) { 200 to newest }
        feed.loadPromptsAhead(true)
        withTimeout(6000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            feed.view.first { it.prompts == listOf("Prompt 1") }
            feed.loadPromptsAhead(false)
            socket.listener.onMessage(socket, """[{"type":"message","message":{"id":31,"role":"user"}}]""")
            feed.view.first { it.history?.messages?.lastOrNull()?.id == 31L && it.prompts.isEmpty() }
            socket.listener.onMessage(socket, """[{"type":"message","message":{"id":32,"role":"assistant"}}]""")
            feed.view.first { it.history?.messages?.lastOrNull()?.id == 32L }
            assertEquals(1, calls.get())
            job.cancelAndJoin()
        }
    }

    private fun childRecord(parent: String) =
        """{"id":"c","title":"Child","status":"waiting","parent_chat_id":"$parent","updated_at":"2026-01-02T03:04:05Z"}"""

    @Test fun `parent title loads from one metadata get without a second socket and follows workspace changes`() = runBlocking {
        val parentGets = AtomicInteger()
        val feed = feed(childRecord("p")) { url ->
            if (url == origin.resolve("/api/v2/chats/p")) {
                parentGets.incrementAndGet()
                200 to """{"id":"p","title":"Parent","status":"waiting","updated_at":"2026-01-02T02:04:05Z"}"""
            } else 200 to newest
        }
        withTimeout(6000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            feed.view.first { it.parentTitle == "Parent" }
            assertEquals(1, parentGets.get())
            assertNull(opened.tryReceive().getOrNull())
            assertFalse(socket.cancelled.isCompleted)
            val view = feed.view.value
            val record = view.record!!
            val summary = record.summary!!
            assertEquals("p", summary.parentId)
            assertEquals("Parent", view.withWorkspace(record.copy(workspaceId = "elsewhere"), null).parentTitle)
            assertNull(view.withWorkspace(record.copy(summary = summary.copy(parentId = "q")), null).parentTitle)
            assertNull(view.withWorkspace(record.copy(summary = summary.copy(parentId = null)), null).parentTitle)
            job.cancelAndJoin()
        }
    }

    @Test fun `a refreshed parent id clears the stale title and replaces it only after the new parent get`() = runBlocking {
        val count = AtomicInteger()
        val requested = CompletableDeferred<HttpUrl>()
        val release = CountDownLatch(1)
        val feed = feed(loadRecord = {
            200 to childRecord(if (count.incrementAndGet() == 1) "p" else "q")
        }) { url ->
            when (url.encodedPath) {
                "/api/v2/chats/p" -> 200 to """{"id":"p","title":"Parent","status":"waiting","updated_at":"2026-01-02T02:04:05Z"}"""
                "/api/v2/chats/q" -> {
                    requested.complete(url)
                    check(release.await(4, TimeUnit.SECONDS))
                    200 to """{"id":"q","title":"Other","status":"waiting","updated_at":"2026-01-02T02:04:05Z"}"""
                }
                else -> 200 to newest
            }
        }
        withTimeout(6000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            feed.view.first { it.parentTitle == "Parent" }
            try {
                feed.refresh()
                assertEquals(origin.resolve("/api/v2/chats/q"), requested.await())
                assertEquals("q", feed.view.value.record?.summary?.parentId)
                assertNull(feed.view.value.parentTitle)
            } finally {
                release.countDown()
            }
            feed.view.first { it.parentTitle == "Other" }
            assertNull(opened.tryReceive().getOrNull())
            assertFalse(socket.cancelled.isCompleted)
            job.cancelAndJoin()
        }
    }

    @Test fun `a retry fetches the workspace again while its watch stays quiet`() = runBlocking {
        val asked = AtomicInteger()
        val feed = feed(loadRecord = {
            200 to """{"id":"c","title":"Chat","status":"waiting","workspace_id":"lab","agent_id":"a1"}"""
        }) { url ->
            when {
                url.encodedPath != "/api/v2/workspaces/lab" -> 200 to newest
                asked.incrementAndGet() > 2 -> 200 to """{"id":"lab","name":"lab","owner_name":"owner","latest_build":{"status":"stopped","resources":[]}}"""
                else -> 500 to "{}"
            }
        }
        withTimeout(6000) {
            val job = launch { feed.run() }
            // The first load and the one after the watch opens both fail.
            while (asked.get() < 2) delay(10)
            feed.view.first { it.workspaceFailed }
            delay(100)
            assertNull(feed.view.value.workspace)
            feed.retryWorkspace()
            assertFalse(feed.view.first { it.workspace != null }.workspaceFailed)
            job.cancelAndJoin()
        }
    }

    private fun nestedHistory() = """{"snapshot_version":1,"messages":[
        {"id":1,"role":"user","content":[{"type":"text","text":"Set up"}]},
        {"id":2,"role":"assistant","content":[{"type":"tool-call","tool_call_id":"call-bash",
            "tool_name":"bash","args":{"command":"coder tool ask_user_question"}}]},
        {"id":3,"role":"tool","content":[{"type":"tool-result","tool_call_id":"call-bash",
            "tool_name":"bash","result":{}}]}]}"""

    private fun nestedJournal(
        messageId: Long = 2,
        bashId: String = "call-bash",
        requestId: String = "00000000-0000-4000-8000-000000000001",
        question: String = "Nested question?",
    ) = """{"calls":[{
        "key":{"chat_id":"c","assistant_message_id":$messageId,"provider_call_id":"$bashId",
            "request_id":"$requestId"},
        "tool_id":"builtin:ask_user_question","state":"completed","seq":1,
        "input":{"questions":[{"question":"$question","options":[{"label":"Yes"}]}]},
        "user_result":{"questions":[{"question":"$question","options":[{"label":"Yes"}]}]},
        "result":{"status":"completed"}}]}"""

    private fun twoCallNestedHistory(secondEnded: Boolean = false): String {
        val second = if (secondEnded) """,{"id":4,"role":"tool","content":[
            {"type":"tool-result","tool_call_id":"call-bash-2",
                "tool_name":"bash","result":{}}]}""" else ""
        return """{"snapshot_version":1,"messages":[
        {"id":1,"role":"user","content":[{"type":"text","text":"Set up"}]},
        {"id":2,"role":"assistant","content":[
            {"type":"tool-call","tool_call_id":"call-bash",
                "tool_name":"bash","args":{"command":"coder tool ask_user_question"}},
            {"type":"tool-call","tool_call_id":"call-bash-2",
                "tool_name":"bash","args":{"command":"coder tool ask_user_question"}}]},
        {"id":3,"role":"tool","content":[{"type":"tool-result","tool_call_id":"call-bash",
            "tool_name":"bash","result":{}}]}$second]}"""
    }

    private fun manyOlderNestedHistory(): String {
        val messages = JSONArray()
        repeat(51) { index ->
            val userId = index * 3L + 1
            val assistantId = userId + 1
            val resultId = userId + 2
            val bashId = "call-$assistantId"
            messages.put(JSONObject()
                .put("id", userId).put("role", "user")
                .put("content", JSONArray().put(JSONObject()
                    .put("type", "text").put("text", "Older"))))
            messages.put(JSONObject()
                .put("id", assistantId).put("role", "assistant")
                .put("content", JSONArray().put(JSONObject()
                    .put("type", "tool-call").put("tool_call_id", bashId)
                    .put("tool_name", "bash")
                    .put("args", JSONObject().put("command", "coder tool ask_user_question")))))
            messages.put(JSONObject()
                .put("id", resultId).put("role", "tool")
                .put("content", JSONArray().put(JSONObject()
                    .put("type", "tool-result").put("tool_call_id", bashId)
                    .put("tool_name", "bash").put("result", JSONObject()))))
        }
        messages.put(JSONObject().put("id", 154).put("role", "user"))
        return JSONObject().put("snapshot_version", 1).put("messages", messages).toString()
    }

    @Test fun `a chat without a bash question sends no nested request`() = runBlocking {
        val requested = AtomicInteger()
        val feed = feed(history = { url ->
            if (url.encodedPath.endsWith("/nested-calls")) requested.incrementAndGet()
            200 to newest
        })
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.history != null }
            delay(100)
            assertEquals(0, requested.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `a missing nested journal is silent and is not asked again in the visit`() = runBlocking {
        val requested = AtomicInteger()
        val feed = feed(history = { url ->
            if (url.encodedPath.endsWith("/nested-calls")) {
                requested.incrementAndGet()
                404 to ""
            } else 200 to nestedHistory()
        })
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            while (requested.get() == 0) delay(10)
            feed.refresh()
            delay(100)
            assertEquals(1, requested.get())
            assertNull(feed.view.value.failure)
            assertNull(feed.view.value.history?.openQuestions())
            val history = requireNotNull(feed.view.value.history)
            assertTrue(history.nestedUnavailable)
            assertFalse(history.hasOpenNestedReadForLastTurn())
            assertTrue(history.copy(nestedUnavailable = false).retainNested(history).nestedUnavailable)
            assertFalse(history.nextVisit().nestedUnavailable)
            job.cancelAndJoin()
        }
    }

    @Test fun `a failed nested read retries and shows the question`() = runBlocking {
        val requested = AtomicInteger()
        val feed = feed(history = { url ->
            if (url.encodedPath.endsWith("/nested-calls")) {
                if (requested.incrementAndGet() == 1) 503 to ""
                else 200 to nestedJournal()
            } else 200 to nestedHistory()
        })
        withTimeout(8000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.history?.openQuestions() != null }
            assertTrue(requested.get() >= 2)
            assertEquals("Nested question?", feed.view.value.history?.openQuestions()?.questions?.single()?.question)
            job.cancelAndJoin()
        }
    }

    @Test fun `retry ends a nested read backoff without starting it twice`() = runBlocking {
        val requested = AtomicInteger()
        val feed = feed(history = { url ->
            if (url.encodedPath.endsWith("/nested-calls")) {
                if (requested.incrementAndGet() == 1) 503 to "" else 200 to nestedJournal()
            } else 200 to nestedHistory()
        })
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            while (requested.get() == 0) delay(10)
            delay(100)
            feed.retryNestedCalls()
            withTimeout(1000) {
                feed.view.first { it.history?.openQuestions() != null }
            }
            assertEquals(2, requested.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `retry restarts an exhausted last turn read with fresh retries`() = runBlocking {
        val requested = AtomicInteger()
        val feed = feed(history = { url ->
            if (url.encodedPath.endsWith("/nested-calls")) {
                val attempt = requested.incrementAndGet()
                if (attempt <= 5) 503 to "" else 200 to nestedJournal()
            } else 200 to nestedHistory()
        })
        withTimeout(40_000) {
            val job = launch { feed.run() }
            opened.receive()
            while (requested.get() < 4) delay(10)
            while (requested.get() < 5) {
                feed.retryNestedCalls()
                delay(10)
            }
            feed.retryNestedCalls()
            feed.view.first { it.history?.openQuestions() != null }
            assertEquals(6, requested.get())
            assertEquals("Nested question?", feed.view.value.history?.openQuestions()?.questions?.single()?.question)
            job.cancelAndJoin()
        }
    }

    @Test fun `retry during a failed request starts the next request without a delay`() = runBlocking {
        val requested = AtomicInteger()
        val firstStarted = CountDownLatch(1)
        val finishFirst = CountDownLatch(1)
        val feed = feed(history = { url ->
            if (url.encodedPath.endsWith("/nested-calls")) {
                if (requested.incrementAndGet() == 1) {
                    firstStarted.countDown()
                    check(finishFirst.await(4, TimeUnit.SECONDS))
                    503 to ""
                } else 200 to nestedJournal()
            } else 200 to nestedHistory()
        })
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            try {
                assertTrue(firstStarted.await(4, TimeUnit.SECONDS))
                feed.retryNestedCalls()
            } finally {
                finishFirst.countDown()
            }
            withTimeout(1000) {
                feed.view.first { it.history?.openQuestions() != null }
            }
            assertEquals(2, requested.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `retry does not restart an older nested read after its delays`() = runBlocking {
        val requested = AtomicInteger()
        val fourthFailed = CountDownLatch(1)
        val history = JSONObject(nestedHistory())
        history.getJSONArray("messages").put(JSONObject().put("id", 4).put("role", "user"))
        val feed = feed(history = { url ->
            if (url.encodedPath.endsWith("/nested-calls")) {
                if (requested.incrementAndGet() == 4) fourthFailed.countDown()
                503 to ""
            } else 200 to history.toString()
        })
        withTimeout(30_000) {
            val job = launch { feed.run() }
            opened.receive()
            assertTrue(fourthFailed.await(25, TimeUnit.SECONDS))
            delay(100)
            feed.retryNestedCalls()
            delay(100)
            assertEquals(4, requested.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `a newer question is read while an older read waits for retry`() = runBlocking {
        val olderRequested = AtomicInteger()
        val olderFailed = CountDownLatch(1)
        val feed = feed(history = { url ->
            if (url.encodedPath.endsWith("/nested-calls")) {
                when (url.queryParameter("min_message_id")) {
                    "2" -> {
                        if (olderRequested.incrementAndGet() == 1) {
                            olderFailed.countDown()
                            503 to ""
                        } else 200 to nestedJournal()
                    }
                    "4" -> 200 to nestedJournal(4, "call-new", "00000000-0000-4000-8000-000000000002",
                        "Newer question?")
                    else -> 404 to ""
                }
            } else 200 to nestedHistory()
        })
        withTimeout(6000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            olderFailed.await()
            delay(100)
            socket.listener.onMessage(socket, """[
                {"type":"message","snapshot_version":2,"message":{"id":4,"role":"assistant","content":[
                    {"type":"tool-call","tool_call_id":"call-new","tool_name":"bash",
                        "args":{"command":"coder tool ask_user_question"}}]}},
                {"type":"message","snapshot_version":2,"message":{"id":5,"role":"tool","content":[
                    {"type":"tool-result","tool_call_id":"call-new","tool_name":"bash","result":{}}]}}
            ]""")
            withTimeout(1000) {
                feed.view.first { view ->
                    view.history?.openQuestions()?.questions?.singleOrNull()?.question == "Newer question?"
                }
            }
            assertEquals("Newer question?", feed.view.value.history?.openQuestions()?.questions?.single()?.question)
            job.cancelAndJoin()
        }
    }

    @Test fun `an older read limit does not hold back a new turn`() = runBlocking {
        val requested = ConcurrentHashMap.newKeySet<Long>()
        val feed = feed(history = { url ->
            if (url.encodedPath.endsWith("/nested-calls")) {
                val messageId = requireNotNull(url.queryParameter("min_message_id")).toLong()
                requested.add(messageId)
                if (messageId == 156L) 200 to nestedJournal(156, "call-new",
                    "00000000-0000-4000-8000-000000000003", "New question?")
                else 200 to """{"calls":[]}"""
            } else 200 to manyOlderNestedHistory()
        })
        withTimeout(15000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            feed.view.first { it.history?.nested?.size == 50 }
            assertEquals(50, requested.size)
            assertFalse(requested.contains(2L))
            assertTrue(requested.contains(5L))
            socket.listener.onMessage(socket, """[
                {"type":"message","snapshot_version":2,"message":{"id":155,"role":"user",
                    "content":[{"type":"text","text":"Next"}]}},
                {"type":"message","snapshot_version":2,"message":{"id":156,"role":"assistant","content":[
                    {"type":"tool-call","tool_call_id":"call-new","tool_name":"bash",
                        "args":{"command":"coder tool ask_user_question"}}]}},
                {"type":"message","snapshot_version":2,"message":{"id":157,"role":"tool","content":[
                    {"type":"tool-result","tool_call_id":"call-new","tool_name":"bash","result":{}}]}}
            ]""")
            feed.view.first { view ->
                view.history?.openQuestions()?.questions?.singleOrNull()?.question == "New question?"
            }
            assertTrue(requested.contains(156L))
            assertEquals(51, requested.size)
            assertFalse(requested.contains(2L))
            job.cancelAndJoin()
        }
    }

    @Test fun `a second bash result starts a new nested read`() = runBlocking {
        val requested = AtomicInteger()
        val secondEnded = AtomicInteger()
        val feed = feed(history = { url ->
            if (url.encodedPath.endsWith("/nested-calls")) {
                if (requested.incrementAndGet() == 1) 200 to nestedJournal()
                else 200 to nestedJournal(bashId = "call-bash-2",
                    requestId = "00000000-0000-4000-8000-000000000002", question = "Second question?")
            } else 200 to twoCallNestedHistory(secondEnded.get() == 1)
        })
        withTimeout(6000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            feed.view.first { view ->
                view.history?.openQuestions()?.questions?.any { it.question == "Nested question?" } == true
            }
            secondEnded.set(1)
            socket.listener.onMessage(socket, """[
                {"type":"message","snapshot_version":2,"message":{"id":4,"role":"tool","content":[
                    {"type":"tool-result","tool_call_id":"call-bash-2","tool_name":"bash","result":{}}]}}
            ]""")
            feed.view.first { view ->
                view.history?.openQuestions()?.questions?.any { it.question == "Second question?" } == true
            }
            assertEquals(2, requested.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `a rejected snapshot keeps reads that were already merged`() = runBlocking {
        val pages = AtomicInteger()
        val streams = AtomicInteger()
        val replacement = nestedHistory().replace("\"snapshot_version\":1", "\"snapshot_version\":2")
        val feed = feed(streamStatus = {
            if (streams.incrementAndGet() == 2) 400 else null
        }) { url ->
            when {
                url.encodedPath.endsWith("/nested-calls") -> 200 to nestedJournal()
                url.encodedPath == "/api/v2/chats/c/messages" && pages.incrementAndGet() == 1 ->
                    200 to nestedHistory()
                url.encodedPath == "/api/v2/chats/c/messages" -> 200 to replacement
                else -> 404 to ""
            }
        }
        withTimeout(8000) {
            val job = launch { feed.run() }
            val socket = opened.receive()
            feed.view.first { it.history?.openQuestions() != null }
            socket.listener.onFailure(socket, IOException(), null)
            val view = feed.view.first { it.history?.version == 2L }
            assertEquals("Nested question?", view.history?.openQuestions()?.questions?.single()?.question)
            assertEquals(1, view.history?.nested?.size)
            job.cancelAndJoin()
        }
    }
}
