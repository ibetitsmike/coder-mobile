package com.coder.agents.conversation

import java.io.IOException
import java.io.InputStream
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Buffer
import org.json.JSONException
import org.junit.Assert.*
import org.junit.Test

class AttachmentRequestsTest {
    private val origin = "https://coder.example.com:8443/".toHttpUrl()
    private val requests = ConversationRequests(origin, "c")

    @Test fun `snapshot accepts the last available byte but refuses one byte over budget`() {
        val file = TestFile("image/jpeg")
        assertArrayEquals("example".encodeToByteArray(), file.readBounded(7))
        assertNull(file.readBounded(6))
    }

    @Test fun `only unknown and registered media types go to chat storage`() {
        for (type in listOf("application/json", "application/pdf", "image/gif", "image/jpeg", "image/png", "image/svg+xml",
                "image/webp", "text/csv", "text/markdown", "text/plain", "application/octet-stream", "")) {
            assertFalse(type.routesToWorkspace)
        }
        assertTrue("image/bmp".routesToWorkspace)
        assertTrue("application/zip".routesToWorkspace)
        assertFalse("image/svg+xml".rasterImage)
        assertTrue("image/gif".rasterImage)
        assertEquals(5226496, imageBudget(" Anthropic "))
        assertEquals(5226496, imageBudget("bedrock"))
        assertEquals(10469376, imageBudget("other"))
    }

    @Test fun `a missing provider keeps the default image budget`() {
        assertEquals(10469376, imageBudget(null))
        assertEquals(10469376, imageBudget(""))
        assertEquals(10469376, imageBudget("   "))
    }

    @Test fun `raw post uses safe UTF-8 disposition without multipart or charset`() {
        assertEquals("file", uploadName(".\\/\n_*$"))
        assertEquals("foo_final_.pdf", uploadName("foo (final).pdf"))
        val bytes = byteArrayOf(-1, 0, 1)
        val request = origin.uploadFile("a b", "..\r\n\"+雪 &__100%~!.txt", "", bytes)
        assertEquals("POST", request.method)
        assertEquals("${origin}api/v2/chats/files?organization=a%20b", request.url.toString())
        assertEquals("attachment; filename=\"file\"; filename*=UTF-8''%2B%E9%9B%AA_100%25~!.txt", request.header("Content-Disposition"))
        assertEquals("application/octet-stream", request.body!!.contentType().toString())
        assertArrayEquals(bytes, Buffer().apply { request.body!!.writeTo(this) }.readByteArray())
        assertThrows(IllegalArgumentException::class.java) { origin.uploadFile("o", "test", "", ByteArray(10485761)) }
        assertThrows(IllegalArgumentException::class.java) { origin.uploadFile("o", "test", "application/zip", bytes) }
    }

    @Test fun `workspace upload reopens the stream for auth replay and handles revoked read grants`() {
        var count = 0
        val file = object : LocalFile {
            override var sent = 0L
            override fun describe() = FileInfo("file.zip", "application/zip")
            override fun open(): InputStream {
                if (++count == 3) throw SecurityException()
                return "data".byteInputStream()
            }
        }
        val request = requests.uploadWorkspace(file.describe(), file)
        assertEquals("${origin}api/v2/chats/c/workspace-files", request.url.toString())
        assertEquals(0, count)
        assertEquals("application/zip", request.body!!.contentType().toString())
        repeat(2) {
            file.sent = 0
            assertEquals("data", Buffer().apply { request.body!!.writeTo(this) }.readUtf8())
            assertEquals(4L, file.sent)
        }
        assertThrows(IOException::class.java) { request.body!!.writeTo(Buffer()) }
    }

    @Test fun `chat parts precede workspace references and can stand alone`() {
        val file = UploadedFile.decode("""{"id":"a"}""")
        val response = """{"path":"/a","name":"a","size":4294967296,"media_type":"","workspace_id":"w"}"""
        val workspace = UploadedFile.decode(response, "w")
        requests.send(TurnInput(" ", files = listOf(workspace, file)), emptyList()).assertBody(
            """{"content":[{"type":"file","file_id":"a"},{"type":"workspace-file-reference","workspace_file_path":"/a",
                "workspace_file_name":"a","workspace_file_size":4294967296,"workspace_file_media_type":"application/octet-stream",
                "workspace_file_workspace_id":"w"}],"mcp_server_ids":[]}""")
        requests.send(TurnInput("ok", files = listOf(file)), emptyList()).assertBody(
            """{"content":[{"type":"text","text":"ok"},{"type":"file","file_id":"a"}],"mcp_server_ids":[]}""")
        assertThrows(JSONException::class.java) { UploadedFile.decode(response, "other") }
        assertThrows(JSONException::class.java) { UploadedFile.decode("""{"id":null}""") }
    }
}
