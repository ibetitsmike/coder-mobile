package com.coder.agents.auth

import androidx.core.content.edit
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.security.KeyStore
import java.util.UUID
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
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

    @Test fun cleanupDeletesAnAccountWhoseSettingIsOff() = runBlocking {
        val copies = SavedCopies(context, account)
        val folder = File(context.noBackupFilesDir, "copies/" + copiesFolderName(account))
        copies.deleteAll()
        try {
            copies.open()
            copies.write("chat:secret", "private device payload".toByteArray())
            copies.close()
            context.preferences(account).edit(commit = true) { putBoolean(keepChatsKey, false) }
            val root = File(context.noBackupFilesDir, "copies")
            assumeTrue(root.listFiles().orEmpty().filter { it.isDirectory }
                .all { it.name == copiesFolderName(account) })
            assertTrue(folder.isDirectory)

            SavedCopies.cleanup(context, listOf(account))

            assertFalse(folder.exists())
            assertFalse(keyStore().containsAlias(alias))
        } finally {
            context.preferences(account).edit(commit = true) { remove(keepChatsKey) }
            copies.deleteAll()
        }
    }

    private fun keyStore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
}
