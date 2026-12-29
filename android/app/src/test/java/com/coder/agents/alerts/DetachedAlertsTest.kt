package com.coder.agents.alerts

import com.coder.agents.answer
import com.coder.agents.testAccount
import com.coder.agents.testClient
import com.coder.agents.auth.Deployments
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.SavedSessions
import com.coder.agents.auth.SessionExpired
import kotlinx.coroutines.runBlocking
import okhttp3.Request
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class DetachedAlertsTest {
    private val account = testAccount()
    private var disk = Deployments(account).encode()
    private val requests = mutableListOf<Request>()
    private val saved = SavedSessions(
        OAuth(testClient { request ->
            requests += request
            answer(request, 200, "answer")
        }),
        { disk },
        { disk = it },
        {},
    )

    @Test fun `a detached request uses a new session after the old one is retired`() = runBlocking {
        val savedAccount = saved.load().accounts.single()
        val ready = DetachedSession.Ready(savedAccount, saved)
        val old = saved.session(savedAccount)
        assertEquals("answer", ready.get(savedAccount.origin))
        saved.detach(old)
        val request = Request.Builder().url(savedAccount.origin).build()
        assertEquals("answer", ready.request(request))
        assertEquals(2, requests.size)
    }

    @Test fun `a detached request throws when its account is removed`() {
        val savedAccount = runBlocking { saved.load().accounts.single() }
        val ready = DetachedSession.Ready(savedAccount, saved)
        runBlocking { saved.remove(savedAccount) }
        assertThrows(SessionExpired::class.java) { runBlocking { ready.get(savedAccount.origin) } }
        assertTrue(requests.isEmpty())
    }
}
