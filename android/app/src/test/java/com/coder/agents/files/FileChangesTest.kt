package com.coder.agents.files

import java.io.IOException
import java.io.InputStream
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okio.ByteString.Companion.decodeBase64
import okio.ByteString.Companion.encodeUtf8
import okio.ByteString.Companion.toByteString
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class FileChangesTest {
    private val nonce = "0123456789abcdef"
    private val folder = "/work/app".encodeUtf8()
    private val name = "file".encodeUtf8()

    private fun TestScope.settle() {
        repeat(8) { runCurrent() }
    }

    private fun TestScope.capture(block: suspend () -> Unit): Deferred<Throwable?> = async {
        try {
            block()
            null
        } catch (e: Throwable) {
            e
        }
    }

    private fun requests(server: FileServer): List<String> = server.sockets.flatMap { it.data() }
        .filter { it.startsWith("$nonce-") }

    private fun uploadedParts(socket: FakeFileSocket): List<ByteArray> {
        val result = mutableListOf<ByteArray>()
        var current: StringBuilder? = null
        fun finish() {
            current?.let { result += it.toString().decodeBase64()!!.toByteArray() }
            current = null
        }
        for (frame in socket.data()) {
            if (frame.startsWith("$nonce-")) {
                finish()
                if (fields(frame)[1] == "part") current = StringBuilder()
            } else if (frame != "script" && frame != "q quit\n") {
                current?.append(frame)
            }
        }
        finish()
        return result
    }

    private fun uploadResponses(
        server: FileServer,
        checksum: String,
        saveEnds: MutableList<FileEnd> = mutableListOf(),
    ) {
        server.onRequest = { _, request ->
            val id = fields(request)[0]
            when (fields(request)[1]) {
                "new" -> listOf(end(id))
                "part" -> listOf("$id go", end(id))
                "check" -> sumResponse(request, checksum)
                "save" -> listOf(end(id, if (saveEnds.isEmpty()) FileEnd.Ok else saveEnds.removeAt(0)))
                else -> emptyList()
            }
        }
    }

    @Test fun `count distinguishes an exact limit from more entries`() = runTest {
        val cases = listOf(
            Triple(2, 1, Counted(1, false)),
            Triple(2, 2, Counted(2, false)),
            Triple(2, 3, Counted(2, true)),
            Triple(1_000, 1_000, Counted(1_000, false)),
            Triple(1_000, 1_001, Counted(1_000, true)),
        )
        for ((limit, actual, expected) in cases) {
            val server = FileServer(this)
            server.onRequest = { _, request ->
                val fields = fields(request)
                val probe = fields[4].toInt()
                assertEquals(limit + 2, probe)
                val id = fields[0]
                listOf("$id count ${minOf(actual, probe - 1)}", end(id))
            }
            val changes = FileChanges(server::open)
            val result = async { changes.count(folder, name, limit) }
            settle()
            assertEquals(expected, result.await())
            assertEquals(1, requests(server).size)
            changes.close()
        }
    }

    @Test fun `delete and new folder preserve every failure`() = runTest {
        for (operation in listOf("rm", "mkdir")) {
            for (ending in FileEnd.entries.filter { it != FileEnd.Ok }) {
                val server = FileServer(this)
                server.onRequest = { _, request -> listOf(end(fields(request)[0], ending, "why")) }
                val changes = FileChanges(server::open)
                val failure = capture {
                    if (operation == "rm") changes.delete(folder, name, all = false) else changes.newFolder(folder, name)
                }
                settle()
                val error = failure.await()
                assertTrue(error is FileFailure)
                assertEquals(ending, (error as FileFailure).end)
                assertEquals("why", error.detail)
                assertEquals(operation, fields(requests(server).single())[1])
                changes.close()
            }
        }
    }

    @Test fun `a lost deletion is unknown and is not repeated`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request ->
            if (fields(request)[1] == "rm") listOf("LOSE") else emptyList()
        }
        val changes = FileChanges(server::open)
        val failure = capture { changes.delete(folder, name, all = false) }
        settle()
        assertTrue(failure.await() is ChangeUnknown)
        assertEquals(1, requests(server).count { fields(it)[1] == "rm" })
        assertEquals(1, server.sockets.size)
        changes.close()
    }

    @Test fun `a closed session is replaced before a new deletion`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request -> listOf(end(fields(request)[0])) }
        val changes = FileChanges(server::open)
        val first = async { changes.delete(folder, name, all = false) }
        settle()
        first.await()
        server.sockets.single().close(4000)
        settle()
        val second = async { changes.delete(folder, name, all = false) }
        settle()
        second.await()
        assertEquals(2, server.sockets.size)
        assertEquals(2, requests(server).count { fields(it)[1] == "rm" })
        changes.close()
    }

    @Test fun `a startup failure is not an unknown deletion`() = runTest {
        val server = FileServer(this)
        server.startupMissing = true
        val changes = FileChanges(server::open)
        val failure = capture { changes.delete(folder, name, all = false) }
        settle()
        assertTrue(failure.await() is FilesUnavailable)
        assertFalse(failure.await() is ChangeUnknown)
        assertEquals(0, requests(server).size)
        changes.close()
    }

    @Test fun `change names preserve newlines dashes and non UTF bytes`() = runTest {
        val names = listOf(
            "new\nline".encodeUtf8(),
            "-leading".encodeUtf8(),
            byteArrayOf(0xff.toByte(), 0xfe.toByte()).toByteString(),
        )
        for ((index, rawName) in names.withIndex()) {
            val server = FileServer(this)
            server.onRequest = { _, request -> listOf(end(fields(request)[0])) }
            val changes = FileChanges(server::open)
            val result = async {
                if (index % 2 == 0) changes.delete(folder, rawName, all = false) else changes.newFolder(folder, rawName)
            }
            settle()
            result.await()
            val request = requests(server).single()
            assertEquals(rawName, fields(request)[3].decodeBase64())
            changes.close()
        }
    }

    @Test fun `user file names are validated without changing text`() {
        assertNull(fileName(""))
        assertNull(fileName("."))
        assertNull(fileName(".."))
        assertNull(fileName("a/b"))
        assertNull(fileName("a\u0000b"))
        assertEquals(" x ".encodeUtf8(), fileName(" x "))
        assertEquals("new\nline".encodeUtf8(), fileName("new\nline"))
        assertEquals("-leading".encodeUtf8(), fileName("-leading"))
    }

    @Test fun `upload sends every block and reports file bytes`() = runTest {
        val block = 192_000
        for (size in listOf(0, 1, block, block * 2, block * 2 + 17)) {
            val bytes = ByteArray(size) { (it % 251).toByte() }
            val server = FileServer(this)
            uploadResponses(server, Cksum().apply { update(bytes) }.result())
            val changes = FileChanges(server::open)
            val progress = mutableListOf<Long>()
            val uploading = async {
                changes.upload(folder, name, bytes.inputStream()) { progress += it }
            }
            settle()
            val pending = uploading.await()
            val parts = uploadedParts(server.sockets.single())
            val expectedProgress = mutableListOf<Long>()
            var total = 0L
            for (part in parts) {
                total += part.size
                expectedProgress += total
            }
            assertEquals(expectedProgress, progress)
            assertEquals(size, parts.sumOf { it.size })
            assertTrue(bytes.contentEquals(parts.fold(ByteArray(0)) { all, part -> all + part }))
            assertEquals(if (size == 0) 0 else (size + block - 1) / block, parts.size)
            val partRequests = requests(server).filter { fields(it)[1] == "part" }
            assertEquals(parts.size, partRequests.size)
            for ((part, request) in parts.zip(partRequests)) {
                assertEquals(part.toByteString().base64().length, fields(request)[3].toInt())
            }
            pending.discard()
            changes.close()
        }
    }

    @Test fun `upload rejects a wrong checksum and quits`() = runTest {
        val bytes = "upload".encodeUtf8().toByteArray()
        val server = FileServer(this)
        uploadResponses(server, "1 0")
        val changes = FileChanges(server::open)
        val failure = capture { changes.upload(folder, name, bytes.inputStream()) { } }
        settle()
        assertTrue(failure.await() is FileChanged)
        assertTrue(server.sockets.single().data().contains("q quit\n"))
        changes.close()
    }

    @Test fun `a source failure in the second block quits`() = runTest {
        val source = object : InputStream() {
            var reads = 0
            override fun read(): Int = 1
            override fun read(bytes: ByteArray, offset: Int, length: Int): Int {
                reads++
                if (reads > 1) throw IOException("source failed")
                for (index in 0 until length) bytes[offset + index] = 1
                return length
            }
        }
        val server = FileServer(this)
        uploadResponses(server, "unused")
        val changes = FileChanges(server::open)
        val failure = capture { changes.upload(folder, name, source) { } }
        settle()
        val error = failure.await()
        assertTrue(error is SourceFailed)
        assertEquals("source failed", (error as SourceFailed).cause?.message)
        assertEquals(1, requests(server).count { fields(it)[1] == "part" })
        assertEquals(0, requests(server).count { fields(it)[1] == "check" })
        assertTrue(server.sockets.single().data().contains("q quit\n"))
        changes.close()
    }

    @Test fun `save retries another name and replace after failures`() = runTest {
        for ((firstEnd, replace) in listOf(FileEnd.Exists to false, FileEnd.Link to true)) {
            val bytes = "upload".encodeUtf8().toByteArray()
            val server = FileServer(this)
            uploadResponses(server, Cksum().apply { update(bytes) }.result(),
                mutableListOf(firstEnd, FileEnd.Ok))
            val changes = FileChanges(server::open)
            val uploading = async { changes.upload(folder, name, bytes.inputStream()) { } }
            settle()
            val pending = uploading.await()
            val first = capture { pending.save(name, replace) }
            settle()
            assertEquals(firstEnd, (first.await() as FileFailure).end)
            val other = "other".encodeUtf8()
            val second = async { pending.save(other, replace) }
            settle()
            second.await()
            val saves = requests(server).filter { fields(it)[1] == "save" }
            assertEquals(2, saves.size)
            assertEquals(other, fields(saves[1])[3].decodeBase64())
            assertEquals(if (replace) "replace" else "new", fields(saves[1])[4])
            assertEquals(1, server.sockets.size)
            pending.discard()
            changes.close()
        }
    }

    @Test fun `a lost save is unknown without opening another session`() = runTest {
        val bytes = "upload".encodeUtf8().toByteArray()
        val server = FileServer(this)
        uploadResponses(server, Cksum().apply { update(bytes) }.result())
        val changes = FileChanges(server::open)
        val uploading = async { changes.upload(folder, name, bytes.inputStream()) { } }
        settle()
        val pending = uploading.await()
        server.onRequest = { _, request ->
            if (fields(request)[1] == "save") listOf("LOSE") else emptyList()
        }
        val failure = capture { pending.save(name, false) }
        settle()
        assertTrue(failure.await() is ChangeUnknown)
        assertEquals(1, server.sockets.size)
        assertEquals(1, requests(server).count { fields(it)[1] == "save" })
        changes.close()
    }

    @Test fun `a connection lost before save is a plain IO failure`() = runTest {
        val bytes = "upload".encodeUtf8().toByteArray()
        val server = FileServer(this)
        uploadResponses(server, Cksum().apply { update(bytes) }.result())
        val changes = FileChanges(server::open)
        val uploading = async { changes.upload(folder, name, bytes.inputStream()) { } }
        settle()
        val pending = uploading.await()
        server.sockets.single().lose()
        settle()
        val failure = capture { pending.save(name, false) }
        settle()
        val error = failure.await()
        assertTrue(error is IOException)
        assertFalse(error is ChangeUnknown)
        assertEquals(1, server.sockets.size)
        changes.close()
    }

    @Test fun `cancellation finishes a part answer before quitting`() = runTest {
        val bytes = ByteArray(192_000) { 1 }
        val server = FileServer(this)
        val partStarted = CompletableDeferred<Unit>()
        var partId = ""
        server.onRequest = { _, request ->
            val id = fields(request)[0]
            when (fields(request)[1]) {
                "new" -> listOf(end(id))
                "part" -> {
                    partId = id
                    partStarted.complete(Unit)
                    listOf("$id go")
                }
                else -> emptyList()
            }
        }
        val changes = FileChanges(server::open)
        val uploading = launch { changes.upload(folder, name, bytes.inputStream()) { } }
        partStarted.await()
        uploading.cancel()
        settle()
        server.sockets.single().bytes("$partId end ok \n")
        settle()
        uploading.join()
        assertTrue(uploading.isCancelled)
        assertEquals(1, requests(server).count { fields(it)[1] == "part" })
        assertEquals(0, requests(server).count { fields(it)[1] == "check" })
        assertTrue(server.sockets.single().data().contains("q quit\n"))
        changes.close()
    }

    @Test fun `cancellation without a part answer closes after five seconds`() = runTest {
        val bytes = ByteArray(192_000) { 1 }
        val server = FileServer(this)
        val partStarted = CompletableDeferred<Unit>()
        server.onRequest = { _, request ->
            val id = fields(request)[0]
            when (fields(request)[1]) {
                "new" -> listOf(end(id))
                "part" -> {
                    partStarted.complete(Unit)
                    listOf("$id go")
                }
                else -> emptyList()
            }
        }
        val changes = FileChanges(server::open)
        val uploading = launch { changes.upload(folder, name, bytes.inputStream()) { } }
        partStarted.await()
        uploading.cancel()
        settle()
        testScheduler.advanceTimeBy(5_001)
        settle()
        uploading.join()
        assertTrue(uploading.isCancelled)
        assertTrue(server.sockets.single().cancellations > 0)
        assertEquals(1, requests(server).count { fields(it)[1] == "part" })
        assertEquals(0, requests(server).count { fields(it)[1] == "check" })
        changes.close()
    }

    @Test fun `a lost count is a plain IO failure`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request ->
            if (fields(request)[1] == "count") listOf("LOSE") else emptyList()
        }
        val changes = FileChanges(server::open)
        val failure = capture { changes.count(folder, name, 1_000) }
        settle()
        val error = failure.await()
        assertTrue(error is IOException)
        assertFalse(error is ChangeUnknown)
        assertEquals(1, requests(server).size)
        changes.close()
    }

    @Test fun `cancellation during new finishes the request and quits`() = runTest {
        val server = FileServer(this)
        val started = CompletableDeferred<Unit>()
        var requestId = ""
        server.onRequest = { _, request ->
            if (fields(request)[1] == "new") {
                requestId = fields(request)[0]
                started.complete(Unit)
            }
            emptyList()
        }
        val changes = FileChanges(server::open)
        val uploading = launch { changes.upload(folder, name, "upload".byteInputStream()) { } }
        started.await()
        uploading.cancel()
        settle()
        assertEquals(0, server.sockets.single().cancellations)
        server.sockets.single().bytes(end(requestId) + "\n")
        settle()
        uploading.join()
        assertTrue(uploading.isCancelled)
        assertEquals(1, requests(server).count { fields(it)[1] == "new" })
        assertEquals("q quit\n", server.sockets.single().data().last())
        assertEquals(0, server.sockets.single().cancellations)
        changes.close()
    }

    @Test fun `cancellation during check finishes the request and quits`() = runTest {
        val server = FileServer(this)
        val started = CompletableDeferred<Unit>()
        var requestId = ""
        server.onRequest = { _, request ->
            val id = fields(request)[0]
            when (fields(request)[1]) {
                "new" -> listOf(end(id))
                "part" -> listOf("$id go", end(id))
                "check" -> {
                    requestId = id
                    started.complete(Unit)
                    emptyList()
                }
                else -> emptyList()
            }
        }
        val changes = FileChanges(server::open)
        val uploading = launch { changes.upload(folder, name, "upload".byteInputStream()) { } }
        started.await()
        uploading.cancel()
        settle()
        assertEquals(0, server.sockets.single().cancellations)
        server.sockets.single().bytes(end(requestId) + "\n")
        settle()
        uploading.join()
        assertTrue(uploading.isCancelled)
        assertEquals(1, requests(server).count { fields(it)[1] == "check" })
        assertEquals(0, requests(server).count { fields(it)[1] == "save" })
        assertEquals("q quit\n", server.sockets.single().data().last())
        assertEquals(0, server.sockets.single().cancellations)
        changes.close()
    }

    @Test fun `cancellation during save finishes the request and quits`() = runTest {
        val bytes = "upload".encodeUtf8().toByteArray()
        val server = FileServer(this)
        uploadResponses(server, Cksum().apply { update(bytes) }.result())
        val changes = FileChanges(server::open)
        val uploading = async { changes.upload(folder, name, bytes.inputStream()) { } }
        settle()
        val pending = uploading.await()
        val started = CompletableDeferred<Unit>()
        var requestId = ""
        server.onRequest = { _, request ->
            if (fields(request)[1] == "save") {
                requestId = fields(request)[0]
                started.complete(Unit)
            }
            emptyList()
        }
        val saving = launch { pending.save(name, false) }
        started.await()
        saving.cancel()
        settle()
        assertEquals(0, server.sockets.single().cancellations)
        server.sockets.single().bytes(end(requestId) + "\n")
        settle()
        saving.join()
        assertTrue(saving.isCancelled)
        assertEquals(1, requests(server).count { fields(it)[1] == "save" })
        assertEquals("q quit\n", server.sockets.single().data().last())
        assertEquals(0, server.sockets.single().cancellations)
        changes.close()
    }

    @Test fun `discard quits the upload session`() = runTest {
        val bytes = "upload".encodeUtf8().toByteArray()
        val server = FileServer(this)
        uploadResponses(server, Cksum().apply { update(bytes) }.result())
        val changes = FileChanges(server::open)
        val uploading = async { changes.upload(folder, name, bytes.inputStream()) { } }
        settle()
        val pending = uploading.await()
        pending.discard()
        settle()
        assertEquals("q quit\n", server.sockets.single().data().last())
        changes.close()
    }
    @Test fun `change functions replay the mutating fixture requests`() = runTest {
        val fixture = JSONObject(javaClass.getResourceAsStream("/contracts/workspace-files.json")!!
            .bufferedReader().use { it.readText() })
        val cases = fixture.getJSONArray("cases")
        val wanted = setOf(
            "the content of a folder is counted",
            "the home folder is refused",
            "a path that leads through a link",
            "a name that is a path",
            "a name that is not text",
            "a folder is deleted",
            "a folder that the app did not show as one",
            "a folder is created",
            "a taken name",
        )
        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            if (case.getString("case") !in wanted) continue
            val requestFields = case.getString("request").split(' ')
            val operation = requestFields[1]
            val rawName = requestFields[3].decodeBase64()
            if (rawName == null) continue
            val server = FileServer(this)
            server.onRequest = { _, request -> fixtureResponse(case, request) }
            val changes = FileChanges(server::open)
            val path = requestFields[2].decodeBase64()!!
            when (operation) {
                "count" -> {
                    val result = async { changes.count(path, rawName, requestFields[4].toInt() - 2) }
                    settle()
                    assertEquals(1, result.await().value)
                }
                "rm" -> {
                    val failure = capture { changes.delete(path, rawName, all = requestFields.getOrNull(4) == "folder") }
                    settle()
                    assertFixtureEnd(case, failure.await())
                }
                "mkdir" -> {
                    val failure = capture { changes.newFolder(path, rawName) }
                    settle()
                    assertFixtureEnd(case, failure.await())
                }
            }
            assertFixtureRequest(case, requests(server).single())
            changes.close()
        }
    }

    @Test fun `upload functions replay the fixture requests and data`() = runTest {
        val fixture = JSONObject(javaClass.getResourceAsStream("/contracts/workspace-files.json")!!
            .bufferedReader().use { it.readText() })
        val cases = fixture.getJSONArray("cases")
        val wanted = listOf("an upload starts", "a part of an upload", "the checksum of the upload",
            "the upload gets its name")
        val uploadCases = wanted.map { wantedCase ->
            (0 until cases.length()).asSequence().map { cases.getJSONObject(it) }
                .single { it.getString("case") == wantedCase }
        }
        val server = FileServer(this)
        val remaining = java.util.ArrayDeque(uploadCases)
        server.onRequest = { _, request -> fixtureResponse(remaining.removeFirst(), request) }
        val changes = FileChanges(server::open)
        val first = uploadCases.first().getString("request").split(' ')
        val folder = first[2].decodeBase64()!!
        val name = first[3].decodeBase64()!!
        val uploading = async {
            changes.upload(folder, name, "upload".byteInputStream()) { }
        }
        settle()
        val pending = uploading.await()
        val saving = async { pending.save(name, false) }
        settle()
        saving.await()
        val requests = requests(server)
        assertEquals(uploadCases.size, requests.size)
        for ((case, request) in uploadCases.zip(requests)) assertFixtureRequest(case, request)
        assertEquals("dXBsb2Fk", uploadedParts(server.sockets.single()).single().toByteString().base64())
        pending.discard()
        changes.close()
    }

    private fun fixtureResponse(case: JSONObject, request: String): List<String> {
        val id = fields(request)[0]
        val answer = case.getJSONArray("answer")
        return (0 until answer.length()).map { index ->
            val line = answer.getString(index)
            id + line.substring(line.indexOf(' '))
        }
    }

    private fun assertFixtureRequest(case: JSONObject, request: String) {
        val expected = case.getString("request").split(' ').drop(1)
        assertEquals(expected, fields(request).drop(1))
    }

    private fun assertFixtureEnd(case: JSONObject, failure: Throwable?) {
        val expected = FileEnd.fromWord(case.getJSONObject("result").getString("end"))
        if (expected == FileEnd.Ok) {
            assertNull(failure)
        } else {
            assertTrue(failure is FileFailure)
            assertEquals(expected, (failure as FileFailure).end)
        }
    }

}
