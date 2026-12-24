package com.coder.agents.chats

import com.coder.agents.answer
import com.coder.agents.auth.HttpFailure
import com.coder.agents.testSession
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.test.runTest
import okhttp3.Request
import okhttp3.Response
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ArchiveAndDeleteTest {
    private val id = "11111111-1111-4111-8111-111111111111"
    private val owner = "22222222-2222-4222-8222-222222222222"
    private val prebuilds = "c42fdf75-3097-471c-8c33-fb52454d81c0"
    private val sent = mutableListOf<String>()

    private fun build(number: Int, initiator: String, created: String, transition: String = "start") = JSONObject()
        .put("id", "33333333-3333-4333-8333-33333333333$number").put("workspace_id", id).put("build_number", number)
        .put("workspace_owner_name", "me").put("workspace_name", "api").put("status", "running")
        .put("transition", transition).put("initiator_id", initiator).put("created_at", created)

    private fun workspace(created: String) = JSONObject().put("id", id).put("name", "api").put("owner_id", owner)
        .put("owner_name", "me").put("template_id", "44444444-4444-4444-8444-444444444444").put("template_name", "docker")
        .put("created_at", created).put("latest_build", build(1, owner, created))

    private fun chats(created: String = "2026-12-24T10:00:00Z", builds: List<JSONObject>? = listOf(build(1, owner, created)),
        fail: (Request) -> Response? = { null }) = DeploymentChats(testSession { request ->
        val body = request.body?.let { body -> Buffer().also(body::writeTo).readUtf8() }.orEmpty()
        sent += listOf(request.method, request.url.encodedPath.substringAfter("/v2/"), body).filter { it.isNotEmpty() }.joinToString(" ")
        fail(request) ?: when {
            request.method == "PATCH" -> answer(request, 204, "")
            request.method == "POST" -> answer(request, 201, build(2, owner, created, "delete").toString())
            request.url.encodedPath.endsWith("/builds") ->
                if (request.url.query != null) answer(request, 400, "{}") else if (builds == null) answer(request, 404, "{}") else answer(request, 200, JSONArray(builds).toString())
            else -> answer(request, 200, workspace(created).toString())
        }
    }, { _, _ -> })

    private fun chat(created: String?) = ChatSummary("chat", "Chat", ChatStatus.Waiting, Instant.EPOCH, workspaceId = id,
        createdAt = created?.let(Instant::parse))

    private suspend fun DeploymentChats.confirms(created: String?) = archivePlan(chat(created)).also { assertEquals("api", it.workspace?.name) }.confirm

    @Test fun `only a workspace as new as the chat goes without a question`() = runTest {
        assertEquals(false, chats().confirms("2026-12-24T10:00:00.000900Z"))
        assertEquals(false, chats().confirms("2026-12-24T09:59:00Z"))
        assertEquals(true, chats().confirms("2026-12-24T10:00:01Z"))
        assertEquals(true, chats().confirms(null))
    }

    @Test fun `a prebuild counts from its claim`() = runTest {
        val first = build(1, prebuilds, "2026-12-24T08:00:00Z")
        val claim = build(2, owner, "2026-12-24T10:00:00Z")
        assertEquals(false, chats("2026-12-24T08:00:00Z", listOf(claim, first)).confirms("2026-12-24T09:59:00Z"))
        assertEquals(true, chats("2026-12-24T08:00:00Z", listOf(claim, first)).confirms("2026-12-24T10:01:00Z"))
        assertEquals(true, chats("2026-12-24T08:00:00Z", listOf(first)).confirms("2026-12-24T07:00:00Z"))
    }

    @Test fun `a workspace that is gone leaves only the archive, and another failure stops`() = runTest {
        assertEquals(ArchivePlan(null, confirm = false), chats(builds = null).archivePlan(chat("2026-12-24T09:59:00Z")))
        assertEquals(ArchivePlan(null, confirm = false), chats { answer(it, 410, "{}") }.archivePlan(chat(null)))
        val failure = runCatching { chats { answer(it, 500, "{}") }.archivePlan(chat(null)) }.exceptionOrNull()
        assertEquals(500, (failure as HttpFailure).status)
    }

    private suspend fun DeploymentChats.archive(gone: Boolean = false): Exception? {
        val row = if (gone) null else archivePlan(chat(null)).workspace
        sent.clear()
        val scope = CoroutineScope(Dispatchers.Unconfined)
        writes.submit(scope, "chat", ChatEdit.ArchiveAndDelete(row))
        return writes.pending.getValue("chat").result.await()
    }

    private val archived = """PATCH chats/chat {"archived":true}"""

    @Test fun `the chat is archived before its workspace is deleted`() = runTest {
        assertNull(chats().archive())
        assertEquals(archived, sent.first())
        val (method, path, body) = sent.last().split(" ")
        assertEquals("POST workspaces/$id/builds", "$method $path")
        assertEquals("delete", JSONObject(body).getString("transition"))
        assertEquals(2, sent.size)
        assertNull(chats().archive(gone = true))
        assertEquals(listOf(archived), sent)
    }

    @Test fun `a delete that no provisioner can run is reported`() = runTest {
        for ((count, stalled) in listOf(0 to true, 2 to false)) {
            val chats = chats { request ->
                if (request.method != "POST") null
                else answer(request, 201, build(2, owner, "2026-12-24T10:00:00Z", "delete")
                    .put("matched_provisioners", JSONObject().put("count", count)).toString())
            }
            assertNull(chats.archive())
            assertEquals(stalled, chats.writes.pending.getValue("chat").stalled)
        }
        assertEquals(false, chats().apply { archive() }.writes.pending.getValue("chat").stalled)
    }

    @Test fun `a failure says which half it was`() = runTest {
        val refused = chats { if (it.method == "PATCH") answer(it, 409, """{"message":"Busy"}""") else null }.archive()
        assertEquals("Busy", (refused as HttpFailure).apiMessage)
        assertEquals(listOf(archived), sent)
        val kept = chats { if (it.method == "POST") answer(it, 403, """{"message":"No"}""") else null }.archive()
        assertTrue(kept is WorkspaceDeleteFailure)
        assertEquals("No", (kept?.cause as HttpFailure).apiMessage)
        assertNull(chats { if (it.method == "POST") answer(it, 404, "{}") else null }.archive())
    }
}
