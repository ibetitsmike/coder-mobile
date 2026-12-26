package com.coder.agents.conversation

import com.coder.agents.TestSocket
import com.coder.agents.answer
import com.coder.agents.testSession
import java.io.IOException
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout
import okhttp3.Request
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.junit.Assert.assertEquals
import org.junit.Test

class PreviewWatchTest {
    private val session = testSession { request ->
        answer(request, 200, """{"access_token":"next","refresh_token":"rotated","token_type":"Bearer"}""")
    }
    private val target = AppPreviewTarget("Docs", "workspace", "main", "preview--docs")

    @Test fun `watch uses the preview query and stops on close 4004`() = runTest {
        val requests = mutableListOf<Request>()
        val sockets = object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                requests += request
                val socket = TestSocket(request)
                listener.onOpen(socket, answer(request, 101, ""))
                listener.onMessage(socket, """{"revision":"a"}""")
                listener.onClosing(socket, PreviewAutoRefresh.unavailableCloseCode, "")
                return socket
            }
        }
        val refresh = PreviewAutoRefresh()
        val job = launch { session.watchPreview(target, refresh, sockets) }
        withTimeout(3000) { job.join() }
        assertEquals(1, requests.size)
        val url = requests.single().url
        assertEquals("/api/experimental/workspaces/workspace/app-previews/watch", url.encodedPath)
        assertEquals("main", url.queryParameter("agent_name"))
        assertEquals("preview--docs", url.queryParameter("preview_slug"))
        assertEquals(PreviewAutoRefresh.Status.Unavailable, refresh.status)
        assertEquals(false, refresh.shouldWatch)
    }

    @Test fun `a missing watch route stops without retrying`() = runTest {
        var connections = 0
        val sockets = object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                connections++
                val socket = TestSocket(request)
                listener.onFailure(socket, IOException(), answer(request, 404, ""))
                return socket
            }
        }
        val refresh = PreviewAutoRefresh()
        val job = launch { session.watchPreview(target, refresh, sockets) }
        withTimeout(3000) { job.join() }
        assertEquals(1, connections)
        assertEquals(PreviewAutoRefresh.Status.Unavailable, refresh.status)
        assertEquals(false, refresh.shouldWatch)
    }
}
