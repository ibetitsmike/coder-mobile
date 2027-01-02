package com.coder.agents.auth

import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class DeploymentsTest {
    private fun account(port: Int, user: String = "demo"): Account {
        val origin = "https://coder.example.com:$port/".toHttpUrl()
        return Account(origin, "client", origin.resolve("token")!!, origin.resolve("revoke")!!,
            user, user, Tokens("access-$port", "refresh-$port"))
    }

    private fun Deployments.restore() = Deployments.decode(encode()?.let { JSONObject(it.toString()) })

    @Test fun `legacy login survives adding a second origin and switching back after rotation`() {
        val first = account(443)
        val second = account(8443)
        val initial = Deployments.decode(first.encode())
        assertEquals(first.preferenceKey, initial.active?.preferenceKey)
        val added = initial.select(second).restore()
        assertEquals(second.preferenceKey, added.active?.preferenceKey)
        assertEquals(first.preferenceKey, added.others.single().preferenceKey)
        added.active!!.tokens = Tokens("new", "rotated")
        val switched = added.select(added.others.single()).restore()
        assertEquals("access-443", switched.active?.tokens?.access)
        assertEquals("rotated", switched.others.single().tokens.refresh)
    }

    @Test fun `one login per origin and no duplicate when reselecting`() {
        val updated = Deployments(account(443)).select(account(443, "other")).restore()
        assertEquals("other", updated.active?.id)
        assertEquals(emptyList<Account>(), updated.others)
    }

    @Test fun `a deactivated session cannot make requests or revoke saved credentials`() {
        val account = account(443)
        val session = Session(account, OAuth()) { error("unexpected write") }
        runBlocking {
            session.deactivate()
            session.signOut()
        }
        assertThrows(SessionExpired::class.java) { runBlocking { session.get(account.origin) } }
    }

    @Test fun `a session has the same saved state key in the next process but is never another session`() {
        fun session(port: Int, user: String = "demo") = Session(account(port, user), OAuth()) { error("unexpected write") }
        val session = session(443)
        // Literal, because two objects of one process cannot show what the next one gets.
        assertEquals("https://coder.example.com/demo".hashCode(), session.hashCode())
        assertNotEquals(session, session(443))
        assertNotEquals(session.hashCode(), session(443, "other").hashCode())
        assertNotEquals(session.hashCode(), session(444).hashCode())
    }
}
