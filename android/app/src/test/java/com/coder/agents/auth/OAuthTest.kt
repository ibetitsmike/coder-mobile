package com.coder.agents.auth

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import com.coder.agents.answer
import com.coder.agents.testAccount
import com.coder.agents.testClient
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.FormBody
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class OAuthTest {
    private val origin = "https://coder.example.com/".toHttpUrl()
    private val endpoints = Endpoints(origin, origin.resolve("authorize")!!, origin.resolve("tokens")!!,
        origin.resolve("revoke")!!, origin.resolve("register")!!)
    private val issued = """{"access_token":"second","refresh_token":"rotated","token_type":"Bearer"}"""
    private val account = testAccount(origin, tokenUrl = endpoints.token, revokeUrl = endpoints.revoke)

    private fun oauth(reply: (Request) -> Pair<Int, String>) = OAuth(testClient { request ->
        val (code, body) = reply(request)
        answer(request, code, body)
    })

    private fun Request.form(): Map<String, String> {
        val form = body as FormBody
        return (0 until form.size).associate { form.name(it) to form.value(it) }
    }

    @Test fun `register a public install once and check it before reuse`() = runBlocking {
        val requests = mutableListOf<Request>()
        val api = oauth { request ->
            requests.add(request)
            if (request.url == endpoints.register) {
                201 to """{"client_id":"client","token_endpoint_auth_method":"none",
                    "registration_client_uri":"${origin}clients/client","registration_access_token":"management"}"""
            } else 200 to "{}"
        }
        val saved = api.register(endpoints, null)
        api.register(endpoints, saved)
        assertEquals(listOf("POST /register", "GET /clients/client"), requests.map { "${it.method} ${it.url.encodedPath}" })
        val json = JSONObject(Buffer().apply { requests.first().body!!.writeTo(this) }.readUtf8())
        assertEquals("none", json.getString("token_endpoint_auth_method"))
        assertEquals("com.coder.mobile://oauth2/callback", json.getJSONArray("redirect_uris").getString(0))
        assertEquals("Bearer management", requests.last().header("Authorization"))
    }

    @Test fun `a tunneled registration saves and reuses only the public HTTPS client URL`() = runBlocking {
        val metadata = requireNotNull(javaClass.getResourceAsStream("/well-known-oauth-authorization-server/captured-local.json"))
            .bufferedReader().use { JSONObject(it.readText()) }
        val tunnel = Endpoints.parse(origin, metadata)
        val requests = mutableListOf<Request>()
        var clientUri = "http://127.0.0.1:3000/oauth2/clients/client"
        val api = oauth { request ->
            requests.add(request)
            201 to """{"client_id":"client","token_endpoint_auth_method":"none",
                "registration_client_uri":"$clientUri","registration_access_token":"management"}"""
        }
        val saved = api.register(tunnel, null)
        val publicUri = "${origin}oauth2/clients/client"
        assertEquals(publicUri, saved.getString("registration_client_uri"))
        api.register(tunnel, saved)
        assertEquals(listOf("${origin}oauth2/register", publicUri), requests.map { it.url.toString() })
        assertEquals("Bearer management", requests.last().header("Authorization"))

        assertThrows(JSONException::class.java) { runBlocking { api.register(endpoints, null) } }
        clientUri = "https://other.example.com/oauth2/clients/client"
        assertThrows(JSONException::class.java) { runBlocking { api.register(tunnel, null) } }
        assertEquals(4, requests.size)
    }

    @Test fun `exchange sends the verifier but no secret then loads identity with bearer only`() = runBlocking {
        val requests = mutableListOf<Request>()
        val api = oauth { request ->
            requests.add(request)
            200 to if (request.url == endpoints.token) issued else """{"id":"abc","username":"tester"}"""
        }
        val result = api.exchange(endpoints, "client", "a+b", "verifier")
        assertEquals(mapOf("grant_type" to "authorization_code", "client_id" to "client", "code" to "a+b",
            "code_verifier" to "verifier", "redirect_uri" to callbackUri), requests.first().form())
        assertEquals("${origin}api/v2/users/me", requests.last().url.toString())
        assertEquals("Bearer second", requests.last().header("Authorization"))
        assertEquals("abc", result.id)
    }

    @Test fun `avatar is optional identity metadata and not a bearer request`() = runBlocking {
        val user = JSONObject().put("id", "abc").put("username", "tester")
        val api = oauth { request ->
            200 to if (request.url == endpoints.token) issued else user.toString()
        }
        suspend fun login(value: Any): Account {
            user.put("avatar_url", value)
            return api.exchange(endpoints, "client", "code", "verifier")
        }
        val local = login("/photo.png?v=2")
        val request = Account.decode(local.encode()).avatar!!.request(consented = false)!!
        assertEquals(origin.resolve("/photo.png?v=2"), request.url)
        assertEquals(0, request.headers.size)
        val external = login("https://example.com/a.png")
        val avatar = Account.decode(external.encode()).avatar!!
        assertNull(avatar.request(consented = false))
        assertEquals(0, avatar.request(consented = true)!!.headers.size)
        assertNull(Account.decode(account.encode()).avatar)
        for (invalid in listOf(JSONObject.NULL, 1, "  ", "http://example.com/", "https://user@example.com/",
            "data:image/png;base64,AQI=", "/" + "a".repeat(4096), "/" + "é".repeat(700))) {
            assertNull(login(invalid).avatar)
            assertNull(Account.decode(account.encode().put("avatar_url", invalid)).avatar)
        }
    }

    @Test fun `a pasted token loads its user and survives a restart without a client`() = runBlocking<Unit> {
        val requests = mutableListOf<Request>()
        val api = oauth { requests.add(it); 200 to """{"id":"abc","username":"tester"}""" }
        val pasted = api.paste(origin, "id-secret")
        assertEquals("GET /api/v2/users/me", requests.single().let { "${it.method} ${it.url.encodedPath}" })
        assertEquals("Bearer id-secret", requests.single().header("Authorization"))
        val restored = Account.decode(JSONObject(pasted.encode().toString()))
        assertEquals("abc", restored.id)
        assertEquals("id-secret", restored.tokens.access)
        assertNull(restored.tokens.refresh)
        assertEquals("${origin}api/v2/users/logout", restored.revokeUrl.toString())
        // An OAuth account must keep its refresh token, or it would sign out at the first 401.
        assertThrows(JSONException::class.java) { Account.decode(account.encode().apply { remove("refresh_token") }) }
    }

    @Test fun `a pasted token ends its session at the first 401 without a refresh`() = runBlocking {
        val requests = mutableListOf<String>()
        var saves = 0
        val api = oauth { request ->
            requests.add(request.url.encodedPath)
            if (requests.size == 1) 200 to """{"id":"abc","username":"tester"}""" else 401 to "{}"
        }
        val session = Session(api.paste(origin, "id-secret"), api) { assertNull(it); saves++ }
        assertThrows(SessionExpired::class.java) { runBlocking { session.get(origin.resolve("/api/v2/chats")!!) } }
        assertEquals(listOf("/api/v2/users/me", "/api/v2/chats"), requests)
        assertEquals(1, saves)
    }

    @Test fun `signing out of a pasted token logs it out and accepts that it was gone`() = runBlocking {
        for (status in listOf(200, 401, 500)) {
            val requests = mutableListOf<Request>()
            val api = oauth { request ->
                requests.add(request)
                if (requests.size == 1) 200 to """{"id":"abc","username":"tester"}""" else status to "{}"
            }
            var removed = false
            val session = Session(api.paste(origin, "id-secret"), api) { removed = it == null }
            val result = runCatching { session.signOut() }
            assertEquals(status != 500, result.isSuccess)
            assertTrue(removed)
            assertEquals("POST /api/v2/users/logout", requests.last().let { "${it.method} ${it.url.encodedPath}" })
            assertEquals("Bearer id-secret", requests.last().header("Authorization"))
            assertEquals(0, (requests.last().body as FormBody).size)
        }
    }

    @Test fun `pasted text is trimmed and must fit in a header`() {
        assertEquals("id-secret", sessionToken("  id-secret\n"))
        for (text in listOf("", " \n", "two words", "tok\u00e9n", "a\nb")) assertNull(text, sessionToken(text))
        assertEquals("${origin}cli-auth", tokenPage(origin).toString())
    }

    @Test fun `two simultaneous rejections rotate once and sign-out revokes the replacement`() = runBlocking {
        val waiting = CountDownLatch(2)
        val rotations = AtomicInteger()
        var saved: JSONObject? = null
        var revoked: Map<String, String>? = null
        val api = oauth { request ->
            when {
                request.url == endpoints.token -> {
                    rotations.incrementAndGet()
                    200 to issued
                }
                request.url == endpoints.revoke -> {
                    revoked = request.form()
                    200 to ""
                }
                request.header("Authorization") == "Bearer first" -> {
                    waiting.countDown()
                    if (waiting.await(4, TimeUnit.SECONDS)) 401 to "" else 408 to ""
                }
                request.header("Authorization") == "Bearer second" -> 200 to "ok"
                else -> 403 to ""
            }
        }
        val session = Session(account, api) { saved = it }
        val calls = List(2) { async { session.get(origin) } }
        assertEquals(listOf("ok", "ok"), calls.map { it.await() })
        assertEquals(1, rotations.get())
        assertEquals("rotated", Account.decode(saved!!).tokens.refresh)
        session.signOut()
        assertNull(saved)
        assertEquals(mapOf("token" to "rotated", "client_id" to "client"), revoked)
    }

    @Test fun `switching waits for rotated credentials without revoking the prior account`() = runBlocking {
        val writing = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val api = oauth { request ->
            when {
                request.url == endpoints.token -> 200 to issued
                request.header("Authorization") == "Bearer first" -> 401 to ""
                request.header("Authorization") == "Bearer second" -> 200 to "ok"
                else -> error("unexpected request")
            }
        }
        val session = Session(account, api) { saved ->
            writing.complete(Unit)
            withTimeout(5_000) { release.await() }
            assertEquals("rotated", Account.decode(requireNotNull(saved)).tokens.refresh)
        }
        val request = async { session.get(origin) }
        withTimeout(5_000) { writing.await() }
        val switching = async(start = CoroutineStart.UNDISPATCHED) { session.deactivate() }
        try {
            assertFalse(switching.isCompleted)
        } finally {
            release.complete(Unit)
        }
        switching.await()
        assertEquals("ok", request.await())
        assertEquals("rotated", account.tokens.refresh)
    }

    @Test fun `mutations keep their payload across one 401 and never replay a rejected send`() {
        val sent = mutableListOf<String>()
        val api = oauth { request ->
            if (request.url == endpoints.token) 200 to issued else {
                sent += "${request.method} ${request.header("Authorization")} ${request.body?.contentLength()}"
                if (sent.size == 1) 401 to "" else 403 to """{"message":"Denied","detail":"Blocked","validations":[{"field":"name","detail":"Missing"}]}"""
            }
        }
        val session = Session(account, api) {}
        val request = Request.Builder().url(origin.resolve("/api/v2/chats/c/messages")!!).post("{}".toRequestBody()).build()
        val error = assertThrows(HttpFailure::class.java) { runBlocking { session.request(request) } }
        assertEquals(403, error.status)
        assertEquals("Denied", error.apiMessage)
        assertEquals("Blocked", error.detail)
        assertEquals(1, error.validations)
        assertNull(error.message)
        val project = request.newBuilder().url(origin.resolve("/api/experimental/organizations/o/chats/projects")!!).build()
        val rejected = assertThrows(HttpFailure::class.java) { runBlocking { session.request(project) } }
        assertEquals("Denied", rejected.apiMessage)
        assertEquals(mapOf("name" to "Missing"), rejected.fields)
        for (url in listOf("http://coder.example.com", "https://coder.example.com:8443", "https://elsewhere.example.com")) {
            assertThrows(IllegalArgumentException::class.java) { runBlocking { session.request(request.newBuilder().url(url).build()) } }
        }
        assertEquals(listOf("POST Bearer first 2", "POST Bearer second 2", "POST Bearer second 2"), sent)
    }

    @Test fun `downloads preserve arbitrary bytes through a single refresh and never leave the origin`() = runBlocking {
        val url = origin.resolve("/api/v2/chats/files/report")!!
        val bytes = byteArrayOf(0, -1, -128, 13, 10)
        val calls = mutableListOf<String?>()
        val client = testClient { request ->
            if (request.url == endpoints.token) answer(request, 200, issued)
            else {
                assertEquals(url, request.url)
                assertEquals("GET", request.method)
                assertNull(request.header("Accept"))
                calls += request.header("Authorization")
                val payload = bytes.toResponseBody()
                Response.Builder().request(request).protocol(Protocol.HTTP_1_1).message("")
                    .code(if (calls.size == 1) 401 else 200).body(payload).build()
            }
        }
        val session = Session(account, OAuth(client)) {}
        assertArrayEquals(bytes, session.download(url, bytes.size))
        for (other in listOf("https://elsewhere.example.com/", "http://coder.example.com/", "https://coder.example.com:8443/")) {
            assertThrows(IllegalArgumentException::class.java) { runBlocking { session.download(other.toHttpUrl(), 10) } }
        }
        assertEquals(listOf("Bearer first", "Bearer second"), calls)
    }

    @Test fun `streaming media uses a same origin GET and writes only the authorized response after refresh`() = runBlocking {
        val url = origin.resolve("/api/v2/chats/files/media")!!
        val text = "test".repeat(24_000)
        val target = ByteArrayOutputStream()
        val calls = mutableListOf<String?>()
        val session = Session(account, oauth { request ->
            if (request.url == endpoints.token) 200 to issued
            else {
                assertEquals(url, request.url)
                assertEquals("GET", request.method)
                calls += request.header("Authorization")
                if (calls.size == 1) 401 to "Unauthorized" else 200 to text
            }
        }) {}
        session.downloadTo(url, text.length.toLong(), target)
        assertArrayEquals(text.toByteArray(), target.toByteArray())
        assertThrows(IllegalArgumentException::class.java) {
            runBlocking { session.downloadTo("https://other.example.com/".toHttpUrl(), 1, target) }
        }
        assertEquals(listOf("Bearer first", "Bearer second"), calls)
    }

    @Test fun `streaming media refuses empty oversized and rejected bodies without writing them`() {
        val url = origin.resolve("/api/v2/chats/files/video")!!
        for ((code, body) in listOf(200 to "", 200 to "12345", 302 to "elsewhere", 404 to "expired")) {
            val target = ByteArrayOutputStream()
            val session = Session(account, oauth { code to body }) {}
            val error = assertThrows(IOException::class.java) { runBlocking { session.downloadTo(url, 4, target) } }
            if (code != 200) assertEquals(code, (error as HttpFailure).status)
            else if (body.isNotEmpty()) assertEquals(ResponseTooLarge::class.java, error.javaClass)
            assertEquals(0, target.size())
        }
    }

    @Test fun `unknown content length cannot bypass the streaming cap`() {
        val url = origin.resolve("/api/v2/chats/files/video")!!
        val client = testClient { request ->
            val body = object : okhttp3.ResponseBody() {
                override fun contentLength() = -1L
                override fun contentType() = null
                override fun source() = Buffer().write(ByteArray(70_000))
            }
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(200).message("").body(body).build()
        }
        val target = ByteArrayOutputStream()
        val session = Session(account, OAuth(client)) {}
        assertThrows(ResponseTooLarge::class.java) { runBlocking { session.downloadTo(url, 65_536, target) } }
        assertEquals(65_536, target.size())
    }

    @Test fun `binary responses enforce the byte limit and distinguish expired files from other failures`() {
        val url = origin.resolve("/api/v2/chats/files/text")!!
        var status = 200
        val session = Session(account, oauth { status to "abcde" }) {}
        assertThrows(ResponseTooLarge::class.java) { runBlocking { session.download(url, 4) } }
        for (code in listOf(302, 403, 404, 503)) {
            status = code
            assertEquals(code, assertThrows(HttpFailure::class.java) { runBlocking { session.download(url, 4) } }.status)
        }
    }

    @Test fun `invalid refresh retires the session but a server outage does not`() {
        var retired = false
        var status = 503
        val api = oauth { (if (it.url == endpoints.token) status else 401) to "" }
        val session = Session(account, api) { retired = it == null }
        assertThrows(HttpFailure::class.java) { runBlocking { session.get(origin) } }
        assertFalse(retired)
        status = 400
        assertThrows(SessionExpired::class.java) { runBlocking { session.get(origin) } }
        assertEquals(true, retired)
    }

    @Test fun `expiry ends the work that needed the session without failing its scope`() = runBlocking {
        val session = Session(account, oauth { (if (it.url == endpoints.token) 400 else 401) to "" }) {}
        val work = launch {
            session.get(origin)
            fail("used an expired session")
        }
        work.join()
        assertTrue(work.isCancelled)
        assertTrue(isActive)
    }

    @Test fun `a second 401 retires the session rather than refreshing on every retry`() {
        var rotations = 0
        var retired = false
        val api = oauth { request ->
            if (request.url == endpoints.token) {
                rotations++
                200 to issued
            } else 401 to ""
        }
        val session = Session(account, api) { retired = it == null }
        repeat(2) { assertThrows(SessionExpired::class.java) { runBlocking { session.get(origin) } } }
        assertEquals(1, rotations)
        assertEquals(true, retired)
    }

    @Test fun `a local deletion error must not skip server revocation`() {
        var revoked = false
        val api = oauth { request ->
            revoked = request.url == endpoints.revoke
            200 to ""
        }
        val session = Session(account, api) { throw java.io.IOException() }
        assertThrows(java.io.IOException::class.java) { runBlocking { session.signOut() } }
        assertEquals(true, revoked)
    }
}
