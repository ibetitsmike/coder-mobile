package com.coder.agents.auth

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.*
import org.junit.Test

class SavedSessionsTest {
    private fun account(host: String): Account {
        val origin = "https://$host.example.com/".toHttpUrl()
        return Account(origin, "client", origin.resolve("token")!!, origin.resolve("revoke")!!,
            "same-user", "me", Tokens("first", "refresh"))
    }

    private var disk = Deployments(account("active"), listOf(account("other"))).encode()
    private val removed = mutableListOf<Account>()
    private val saved = SavedSessions(OAuth(OkHttpClient.Builder().addInterceptor { chain ->
        val request = chain.request()
        val refresh = request.url.encodedPath == "/token"
        val body = if (refresh) """{"access_token":"new","refresh_token":"newer","token_type":"Bearer"}""" else "{}"
        val status = if (request.header("Authorization") == "Bearer first") 401 else 200
        Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(status).message("")
            .body(body.toResponseBody()).build()
    }.build()), { disk }, { disk = it }, { removed.add(it) })

    @Test fun `worker rotates only its own credentials and shares the next UI session`() = runBlocking {
        val accounts = saved.load()
        val other = accounts.others.single()
        val worker = saved.session(other)
        worker.get(other.origin)
        val restored = Deployments.decode(disk)
        assertEquals("first", restored.active!!.tokens.access)
        assertEquals("newer", restored.others.single().tokens.refresh)
        assertSame(accounts.active, saved.deployments.active)
        saved.select(other, existing = true)
        assertSame(worker, saved.session(other))
        assertTrue(removed.isEmpty())
    }

    @Test fun `sign out during read invalidates the original account even after another login`() = runBlocking {
        val accounts = saved.load()
        val other = accounts.others.single()
        val worker = saved.session(other)
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val late = async {
            worker.authorized(other.origin) {
                started.complete(Unit)
                release.await()
            }
            other in saved.deployments.accounts
        }
        started.await()
        worker.signOut()
        saved.select(account("other"), existing = false)
        release.complete(Unit)
        assertFalse(late.await())
        assertEquals(listOf(other), removed)
        assertThrows(SessionExpired::class.java) { runBlocking { saved.session(other) } }
        assertThrows(SessionExpired::class.java) { runBlocking { saved.select(other, existing = true) } }
        assertSame(accounts.active, saved.deployments.others.single())
    }

    @Test fun `switching retires only the old session and does not cancel account checks`() = runBlocking {
        val accounts = saved.load()
        val account = accounts.active!!
        val old = saved.session(account)
        saved.detach(old)
        saved.select(accounts.others.single(), existing = true)
        assertNotSame(old, saved.session(account))
        assertThrows(SessionExpired::class.java) { runBlocking { old.get(account.origin) } }
        assertTrue(removed.isEmpty())
    }
}
