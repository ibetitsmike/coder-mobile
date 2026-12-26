package com.coder.agents.auth

import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.file.Files
import java.security.GeneralSecurityException
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class SavedCopiesTest {
    private lateinit var root: File
    private lateinit var keys: JvmCopyKeyStore
    private var locked = false
    private var now = 1_000L

    @Before fun setUp() {
        root = Files.createTempDirectory("saved-copies").toFile()
        keys = JvmCopyKeyStore()
        locked = false
        now = 1_000L
    }

    @After fun tearDown() {
        root.deleteRecursively()
    }

    private fun store(folder: String = "folder") = SavedCopies(File(root, folder), keys,
        locked = { locked }, clock = { now })

    private fun accountDir(folder: String = "folder") = File(root, folder)

    private fun dataFiles(folder: String = "folder") = accountDir(folder).listFiles().orEmpty()
        .filter { it.isFile && it.name != "key" && !it.name.startsWith(".") }

    @Test fun `round trip survives close and open`() = runBlocking {
        val copies = store()
        val bytes = "private chat payload".toByteArray()
        copies.open()
        now = 2_000
        copies.write("chat:secret", bytes)
        File(accountDir(), ".leftover.tmp").writeText("old temporary write")
        copies.close()
        assertNull(copies.read("chat:secret"))
        now = 3_000
        copies.open()
        assertFalse(File(accountDir(), ".leftover.tmp").exists())
        now = 4_000
        val copy = copies.read("chat:secret")!!
        assertArrayEquals(bytes, copy.bytes)
        assertEquals(2_000, copy.confirmedAt)
    }

    @Test fun `closed store ignores reads and writes`() = runBlocking {
        val copies = store()
        val first = "first".toByteArray()
        copies.write("chat:one", first)
        assertNull(copies.read("chat:one"))
        assertFalse(accountDir().exists())

        copies.open()
        now = 2_000
        copies.write("chat:one", first)
        copies.close()
        now = 3_000
        copies.write("chat:one", "second".toByteArray())
        assertNull(copies.read("chat:one"))
        now = 4_000
        copies.open()
        assertArrayEquals(first, copies.read("chat:one")!!.bytes)
    }

    @Test fun `file names and bytes do not reveal the logical name or content`() = runBlocking {
        val copies = store()
        val id = "20000000-0000-4000-8000-000000000244"
        val name = "chat:$id"
        val secret = "a sensitive chat body that must not be readable"
        copies.open()
        now = 2_000
        copies.write(name, secret.toByteArray())

        assertTrue(dataFiles().all { it.name.matches(Regex("[0-9a-f]{64}")) })
        for (file in accountDir().walkTopDown().filter { it.isFile }) {
            assertFalse(file.name.contains(id))
            val text = String(file.readBytes(), Charsets.ISO_8859_1)
            assertFalse(text.contains(id))
            assertFalse(text.contains(name))
            assertFalse(text.contains(secret))
        }
    }

    @Test fun `swapped files delete the account instead of returning another chat`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:first", "first payload".toByteArray())
        val firstFile = dataFiles().single()
        now = 2_000
        copies.write("chat:second", "second payload".toByteArray())
        val secondFile = dataFiles().single { it != firstFile }
        val firstBytes = firstFile.readBytes()
        firstFile.writeBytes(secondFile.readBytes())
        secondFile.writeBytes(firstBytes)

        assertNull(copies.read("chat:first"))
        assertFalse(accountDir().exists())
        assertEquals(1, keys.deleted.size)
    }

    @Test fun `a changed ciphertext byte deletes the account`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        val file = dataFiles().single()
        RandomAccessFile(file, "rw").use { output ->
            val last = output.length() - 1
            output.seek(last)
            output.write(output.read() xor 1)
        }

        assertNull(copies.read("chat:one"))
        assertFalse(accountDir().exists())
        assertEquals(1, keys.deleted.size)
    }

    @Test fun `a changed confirmation time deletes the account`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        val file = dataFiles().single()
        val bytes = file.readBytes()
        ByteBuffer.wrap(bytes).putLong(4, 999)
        file.writeBytes(bytes)

        assertNull(copies.read("chat:one"))
        assertFalse(accountDir().exists())
        assertEquals(1, keys.deleted.size)
    }

    @Test fun `a lost wrapping key deletes the old account`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        val oldFiles = dataFiles()
        keys.lost = true

        copies.open()
        assertTrue(keys.deleted.isNotEmpty())
        assertTrue(oldFiles.all { !it.exists() })
        assertTrue(dataFiles().isEmpty())
        assertTrue(File(accountDir(), "key").isFile)
    }

    @Test fun `store works again right after a lost wrapping key`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:old", "old".toByteArray())
        keys.lost = true
        copies.open()

        val bytes = "new payload".toByteArray()
        copies.write("chat:new", bytes)
        assertArrayEquals(bytes, copies.read("chat:new")!!.bytes)
        assertNull(copies.read("chat:old"))
    }

    @Test fun `another format deletes only that file`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:first", "first".toByteArray())
        val firstFile = dataFiles().single()
        now = 2_000
        copies.write("chat:second", "second".toByteArray())
        RandomAccessFile(firstFile, "rw").use { it.writeInt(2) }

        assertNull(copies.read("chat:first"))
        assertFalse(firstFile.exists())
        assertTrue(accountDir().exists())
        assertArrayEquals("second".toByteArray(), copies.read("chat:second")!!.bytes)
        assertTrue(keys.deleted.isEmpty())
    }

    @Test fun `deleteAll uses the required order`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:first", "first".toByteArray())
        now = 2_000
        copies.write("chat:second", "second".toByteArray())
        val names = accountDir().listFiles().orEmpty().map { it.name }
        var duringDelete: List<String>? = null
        keys.onDelete = { duringDelete = accountDir().listFiles().orEmpty().map { it.name } }

        copies.deleteAll()
        assertEquals(1, keys.deleted.size)
        assertTrue(duringDelete!!.containsAll(names))
        assertFalse(accountDir().exists())
    }

    @Test fun `deleteAll continues after individual failures`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:first", "first".toByteArray())
        now = 2_000
        copies.write("chat:second", "second".toByteArray())
        val keyFile = File(accountDir(), "key")
        assertTrue(keyFile.delete())
        assertTrue(keyFile.mkdir())
        File(keyFile, "child").writeText("cannot delete a nonempty directory directly")
        keys.failDelete = true

        copies.deleteAll()
        assertTrue(keys.deleted.isNotEmpty())
        assertFalse(accountDir().exists())
    }

    @Test fun `the chat count limit removes the least recently used copy`() = runBlocking {
        val copies = store()
        now = 0
        copies.open()
        for (index in 0..SavedCopies.MAX_CHAT_FILES) {
            now = 1_000L + index
            copies.write("chat:$index", byteArrayOf(index.toByte()))
        }

        assertEquals(SavedCopies.MAX_CHAT_FILES, dataFiles().size)
        assertNull(copies.read("chat:0"))
        assertArrayEquals(byteArrayOf(SavedCopies.MAX_CHAT_FILES.toByte()),
            copies.read("chat:${SavedCopies.MAX_CHAT_FILES}")!!.bytes)
    }

    @Test fun `the account size limit removes the least recently used copy`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:large", "large".toByteArray())
        val large = dataFiles().single()
        RandomAccessFile(large, "rw").use { it.setLength(SavedCopies.MAX_ACCOUNT_BYTES.toLong()) }
        large.setLastModified(1_000)

        now = 2_000
        copies.write("chat:small", "small".toByteArray())
        assertFalse(large.exists())
        assertEquals(1, dataFiles().size)
        assertArrayEquals("small".toByteArray(), copies.read("chat:small")!!.bytes)
    }

    @Test fun `age uses confirmation time and a read updates recency`() = runBlocking {
        val base = 1_000_000L
        now = base
        val copies = store()
        copies.open()
        copies.write("chat:old", "old".toByteArray())
        val oldFile = dataFiles().single()
        now = base + 100
        copies.write("chat:fresh", "fresh".toByteArray())

        now = base + SavedCopies.MAX_AGE_MILLIS
        assertEquals(base, copies.read("chat:old")!!.confirmedAt)
        assertEquals(now, oldFile.lastModified())
        now += 1
        copies.prune()
        assertNull(copies.read("chat:old"))
        assertArrayEquals("fresh".toByteArray(), copies.read("chat:fresh")!!.bytes)
    }

    @Test fun `start cleanup removes only unlisted accounts`() = runBlocking {
        val keep = store("keep")
        val remove = store("remove")
        keep.open()
        remove.open()
        keep.write("chat:keep", "keep".toByteArray())
        remove.write("chat:remove", "remove".toByteArray())

        SavedCopies.cleanup(root, setOf("keep"), keys)
        assertTrue(accountDir("keep").exists())
        assertFalse(accountDir("remove").exists())
        assertEquals(1, keys.deleted.size)
        assertTrue(keys.deleted.single().endsWith("remove"))
        assertArrayEquals("keep".toByteArray(), keep.read("chat:keep")!!.bytes)
    }

    @Test fun `an unreadable file does not delete the others`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:first", "first".toByteArray())
        val unreadable = dataFiles().single()
        now = 2_000
        copies.write("chat:second", "second".toByteArray())
        assertTrue(unreadable.delete())
        assertTrue(unreadable.mkdir())

        copies.prune()
        assertNull(copies.read("chat:first"))
        assertArrayEquals("second".toByteArray(), copies.read("chat:second")!!.bytes)
        assertTrue(accountDir().exists())
        assertTrue(keys.deleted.isEmpty())
    }

    @Test fun `a locked phone leaves the store closed`() = runBlocking {
        val copies = store()
        locked = true
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        assertNull(copies.read("chat:one"))
        assertFalse(accountDir().exists())

        locked = false
        now = 2_000
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        assertArrayEquals("payload".toByteArray(), copies.read("chat:one")!!.bytes)
    }
}

internal class JvmCopyKeyStore : CopyKeyStore {
    private var wrappingKey = SecretKeySpec(ByteArray(32) { (it + 1).toByte() }, "AES")
    private val random = SecureRandom()
    val deleted = mutableListOf<String>()
    var lost = false
    var failDelete = false
    var onDelete: (() -> Unit)? = null

    override fun wrap(dataKey: ByteArray, alias: String): ByteArray {
        if (lost) {
            wrappingKey = SecretKeySpec(ByteArray(32).also(random::nextBytes), "AES")
            lost = false
        }
        val iv = ByteArray(12).also(random::nextBytes)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, wrappingKey, GCMParameterSpec(128, iv))
        cipher.updateAAD(alias.toByteArray())
        return iv + cipher.doFinal(dataKey)
    }

    override fun unwrap(wrapped: ByteArray, alias: String): ByteArray {
        if (lost) throw IOException()
        if (wrapped.size < 28) throw GeneralSecurityException()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, wrappingKey, GCMParameterSpec(128, wrapped, 0, 12))
        cipher.updateAAD(alias.toByteArray())
        return cipher.doFinal(wrapped, 12, wrapped.size - 12)
    }

    override fun delete(alias: String) {
        deleted += alias
        onDelete?.invoke()
        if (failDelete) throw IOException()
    }
}
