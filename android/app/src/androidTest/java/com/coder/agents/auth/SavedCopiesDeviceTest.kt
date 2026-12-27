package com.coder.agents.auth

import androidx.test.platform.app.InstrumentationRegistry
import java.security.KeyStore
import java.util.UUID
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

class SavedCopiesDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val origin = "https://${UUID.randomUUID()}.invalid/".toHttpUrl()
    private val account = Account(origin, "client", origin.resolve("token")!!, origin.resolve("revoke")!!,
        "user", "tester", Tokens("first", "refresh"))
    private val alias = "coder.saved_copies." + copiesFolderName(account)

    @Test fun realKeyStoreRoundTripDeleteAndRecovery() = runBlocking {
        val copies = SavedCopies(context, account)
        copies.deleteAll()
        try {
            val original = "private device payload".toByteArray()
            copies.open()
            copies.write("chat:secret", original)
            copies.close()

            val reopened = SavedCopies(context, account)
            reopened.open()
            assertArrayEquals(original, reopened.read("chat:secret")!!.bytes)
            reopened.deleteAll()
            assertFalse(keyStore().containsAlias(alias))
            assertNull(reopened.read("chat:secret"))

            reopened.open()
            reopened.write("chat:old", "old payload".toByteArray())
            keyStore().deleteEntry(alias)
            val recovered = SavedCopies(context, account)
            recovered.open()
            assertNull(recovered.read("chat:old"))
            val replacement = "new payload".toByteArray()
            recovered.write("chat:new", replacement)
            assertArrayEquals(replacement, recovered.read("chat:new")!!.bytes)
        } finally {
            copies.deleteAll()
        }
    }

    private fun keyStore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
}
