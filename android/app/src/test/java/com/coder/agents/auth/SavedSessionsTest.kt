package com.coder.agents.auth

import com.coder.agents.answer
import com.coder.agents.testAccount
import com.coder.agents.testClient
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test

class SavedSessionsTest {
    private fun account(host: String): Account {
        val origin = "https://$host.example.com/".toHttpUrl()
        return testAccount(origin, id = "same-user", username = "me")
    }

    private var disk = Deployments(account("active"), listOf(account("other"))).encode()
    private val removed = mutableListOf<Account>()
    private val saved = SavedSessions(OAuth(testClient { request ->
        val refresh = request.url.encodedPath == "/token"
        val body = if (refresh) """{"access_token":"new","refresh_token":"newer","token_type":"Bearer"}""" else "{}"
        answer(request, if (request.header("Authorization") == "Bearer first") 401 else 200, body)
    }), { disk }, { disk = it }, removed = { removed.add(it) })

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
        assertThrows(IllegalStateException::class.java) { runBlocking { saved.select(other, existing = true) } }
        assertSame(accounts.active, saved.deployments.others.single())
    }

    @Test fun `sign out removes only the active deployment without silently selecting another`() = runBlocking {
        val accounts = saved.load()
        val other = accounts.others.single()
        saved.session(accounts.active!!).signOut()
        assertEquals(listOf(accounts.active), removed)
        assertNull(saved.deployments.active)
        val restored = Deployments.decode(disk)
        assertNull(restored.active)
        assertEquals(other.preferenceKey, restored.others.single().preferenceKey)
        saved.select(other, existing = true)
        saved.session(other).signOut()
        assertNull(disk)
    }

    @Test fun `removing a deployment that is not open leaves the open one signed in`() = runBlocking<Unit> {
        val accounts = saved.load()
        val active = accounts.active!!
        val session = saved.session(active)
        val other = accounts.others.single()
        saved.session(other).signOut()
        assertEquals(listOf(other), removed)
        assertSame(active, saved.deployments.active)
        assertTrue(saved.deployments.others.isEmpty())
        assertEquals(active.preferenceKey, Deployments.decode(disk).accounts.single().preferenceKey)
        assertSame(session, saved.session(active))
        assertThrows(SessionExpired::class.java) { runBlocking { saved.session(other) } }
    }

    @Test fun `a cleanup failure does not keep the removed session`() = runBlocking {
        val initialActive = account("active")
        val initialOther = account("other")
        var disk = Deployments(initialActive, listOf(initialOther)).encode()
        var ended = false
        val failing = SavedSessions(OAuth(testClient { error("Unexpected request") }), { disk }, { disk = it },
            removed = { throw IllegalStateException("cleanup failed") }, ended = { ended = true })
        val accounts = failing.load()
        val active = accounts.active!!
        val other = accounts.others.single()

        assertThrows(IllegalStateException::class.java) { runBlocking { failing.remove(active) } }

        assertEquals(listOf(other.preferenceKey), Deployments.decode(disk).accounts.map { it.preferenceKey })
        assertTrue(ended)
    }

    @Test fun `ended runs after removal with the file lock free`() = runBlocking {
        var ended = false
        val events = mutableListOf<String>()
        lateinit var sessions: SavedSessions
        sessions = SavedSessions(OAuth(), { disk }, { disk = it },
            removed = { events += "removed" }, ended = {
                ended = true
                events += "ended"
                val remaining = withTimeout(1_000) { sessions.load() }
                assertNull(remaining.active)
                assertEquals(1, remaining.others.size)
            })
        val accounts = sessions.load()
        val active = accounts.active!!

        sessions.remove(active)

        assertTrue(ended)
        assertEquals(listOf("removed", "ended"), events)
    }

    @Test fun `ended does not run for an account that is not saved`() = runBlocking {
        var ended = false
        val sessions = SavedSessions(OAuth(), { disk }, { disk = it },
            removed = { error("Unexpected cleanup") }, ended = { ended = true })
        sessions.load()

        sessions.remove(account("missing"))

        assertFalse(ended)
    }

    @Test fun `ended runs when the caller is cancelled during non cancellable cleanup`() = runBlocking {
        val initial = account("active")
        var disk = Deployments(initial).encode()
        val cleanupStarted = CompletableDeferred<Unit>()
        val finishCleanup = CompletableDeferred<Unit>()
        var ended = false
        val sessions = SavedSessions(OAuth(), { disk }, { disk = it }, removed = {
            cleanupStarted.complete(Unit)
            finishCleanup.await()
        }, ended = { ended = true })
        val savedAccount = sessions.load().accounts.single()
        val job = launch {
            withContext(NonCancellable) {
                sessions.remove(savedAccount)
            }
        }
        cleanupStarted.await()

        job.cancel()
        finishCleanup.complete(Unit)

        withTimeout(5_000) { job.join() }
        assertTrue(ended)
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
