package com.coder.agents.auth

import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.file.Files
import java.security.GeneralSecurityException
import java.security.SecureRandom
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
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

    private fun store(folder: String = "folder", log: (String) -> Unit = {}) = SavedCopies(File(root, folder), keys,
        locked = { locked }, clock = { now }, log = log)

    private fun accountDir(folder: String = "folder") = File(root, folder)

    private fun dataFiles(folder: String = "folder") = accountDir(folder).listFiles().orEmpty()
        .filter { it.isFile && it.name != "key" && it.name != "seen" && !it.name.startsWith(".") }

    private fun seenFile(folder: String = "folder") = File(accountDir(folder), "seen")
    private fun seenTime(folder: String = "folder") = ByteBuffer.wrap(seenFile(folder).readBytes()).getLong()

    private suspend fun lockedKeyStore(): SavedCopies {
        val copies = store()
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        copies.close()
        keys.keyLocked = true
        copies.open()
        assertNull(copies.read("chat:one"))
        assertTrue(copies.keyLocked.value)
        return copies
    }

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
        copies.read("chat:any")
        assertFalse(File(accountDir(), ".leftover.tmp").exists())
        now = 4_000
        val copy = copies.read("chat:secret")!!
        assertArrayEquals(bytes, copy.bytes)
        assertEquals(2_000, copy.confirmedAt)
    }

    @Test fun `write keeps a supplied confirmation time`() = runBlocking {
        val copies = store()
        copies.open()
        now = 2_000
        copies.write("chat:secret", "payload".toByteArray(), confirmedAt = 500)
        assertEquals(2_000, dataFiles().single().lastModified())
        assertEquals(500, copies.read("chat:secret")!!.confirmedAt)
    }

    @Test fun `a new store reads a copy after open`() = runBlocking {
        val older = store()
        older.open()
        older.write("chat:secret", "payload".toByteArray())
        older.close()

        val reopened = store()
        reopened.open()
        assertArrayEquals("payload".toByteArray(), reopened.read("chat:secret")!!.bytes)
    }

    @Test fun `a key that cannot be made is tried once per unlock`() = runBlocking {
        keys.failWrap = true
        val copies = store()
        copies.open()
        assertNull(copies.read("chat:one"))
        copies.write("chat:one", "payload".toByteArray())
        assertNull(copies.read("chat:one"))
        assertEquals(1, keys.wrapCalls)

        copies.open()
        assertNull(copies.read("chat:one"))
        assertEquals(2, keys.wrapCalls)
    }

    @Test fun `a busy key store keeps the files`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        val oldFiles = dataFiles()
        val keyFile = File(accountDir(), "key")
        copies.close()
        keys.busy = true
        copies.open()

        assertNull(copies.read("chat:any"))
        assertTrue(copies.unavailable.value)
        assertTrue(oldFiles.all { it.exists() })
        assertTrue(keyFile.isFile)
        assertTrue(keys.deleted.isEmpty())

        keys.busy = false
        copies.open()
        assertArrayEquals("payload".toByteArray(), copies.read("chat:one")!!.bytes)
        assertFalse(copies.unavailable.value)
    }

    @Test fun `a delete while the key store is busy happens after the next open`() = runBlocking {
        val copies = store()
        val kept = "kept payload".toByteArray()
        copies.open()
        copies.write("chat:gone", "gone payload".toByteArray())
        copies.write("chat:kept", kept)
        copies.close()
        keys.busy = true
        copies.open()
        copies.delete("chat:gone")
        copies.close()
        keys.busy = false
        copies.open()

        assertNull(copies.read("chat:gone"))
        assertArrayEquals(kept, copies.read("chat:kept")!!.bytes)
    }

    @Test fun `a new copy after a late delete stays`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:gone", "old payload".toByteArray())
        copies.write("chat:kept", "kept payload".toByteArray())
        copies.close()
        keys.busy = true
        copies.open()
        copies.delete("chat:gone")
        copies.close()
        keys.busy = false
        copies.open()
        val replacement = "new payload".toByteArray()
        copies.write("chat:gone", replacement)

        assertArrayEquals(replacement, copies.read("chat:gone")!!.bytes)
    }

    @Test fun `a key that cannot be made is reported`() = runBlocking {
        val copies = store()
        keys.failWrap = true
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        assertTrue(copies.unavailable.value)

        keys.failWrap = false
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        assertArrayEquals("payload".toByteArray(), copies.read("chat:one")!!.bytes)
        assertFalse(copies.unavailable.value)
    }

    @Test fun `close prevents a later read from reopening`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        copies.close()
        assertNull(copies.read("chat:one"))
    }

    @Test fun `open after close starts keeps the store usable`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:old", "old".toByteArray())
        val closing = launch(start = CoroutineStart.UNDISPATCHED) { copies.close() }
        copies.open()
        closing.join()
        val bytes = "new payload".toByteArray()
        copies.write("chat:new", bytes)
        assertArrayEquals(bytes, copies.read("chat:new")!!.bytes)
    }

    @Test fun `open during a waiting close keeps the store usable`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:old", "old".toByteArray())
        copies.close()
        keys.lost = true
        val deleting = CountDownLatch(1)
        val release = CountDownLatch(1)
        keys.onDelete = {
            deleting.countDown()
            check(release.await(5, TimeUnit.SECONDS))
        }
        copies.open()
        val opening = launch(Dispatchers.IO) { copies.read("chat:any") }
        check(deleting.await(5, TimeUnit.SECONDS))

        val closing = launch(Dispatchers.IO, start = CoroutineStart.UNDISPATCHED) { copies.close() }
        copies.open()
        release.countDown()
        opening.join()
        closing.join()
        keys.onDelete = null
        keys.lost = true
        keys.failWrap = true

        val bytes = "new payload".toByteArray()
        copies.write("chat:new", bytes)
        assertArrayEquals(bytes, copies.read("chat:new")!!.bytes)
    }

    @Test fun `write after deleteAll does not recreate the folder`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        copies.deleteAll()
        copies.write("chat:one", "payload".toByteArray())
        assertFalse(accountDir().exists())
    }

    @Test fun `open after deleteAll starts keeps the store usable`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:old", "old".toByteArray())
        val deleting = launch(start = CoroutineStart.UNDISPATCHED) { copies.deleteAll() }
        copies.open()
        deleting.join()
        val bytes = "new payload".toByteArray()
        copies.write("chat:new", bytes)
        assertArrayEquals(bytes, copies.read("chat:new")!!.bytes)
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
            val changed = output.read() xor 1
            output.seek(last)
            output.write(changed)
        }

        assertNull(copies.read("chat:one"))
        assertFalse(accountDir().exists())
        assertEquals(1, keys.deleted.size)

        val replacement = "new payload".toByteArray()
        assertTrue(copies.write("chat:two", replacement))
        assertArrayEquals(replacement, copies.read("chat:two")!!.bytes)
    }

    @Test fun `a truncated file deletes the account and allows a new copy`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        val file = dataFiles().single()
        RandomAccessFile(file, "rw").use { it.setLength(4) }

        assertNull(copies.read("chat:one"))
        assertFalse(accountDir().exists())
        assertEquals(1, keys.deleted.size)

        val replacement = "new payload".toByteArray()
        assertTrue(copies.write("chat:two", replacement))
        assertArrayEquals(replacement, copies.read("chat:two")!!.bytes)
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
        copies.close()

        copies.open()
        copies.read("chat:any")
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
        copies.close()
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

        now = base + SavedCopies.MAX_AGE_MILLIS - 1
        assertEquals(base, copies.read("chat:old")!!.confirmedAt)
        assertEquals(now, oldFile.lastModified())
        now += 1
        copies.prune()
        assertNull(copies.read("chat:old"))
        assertArrayEquals("fresh".toByteArray(), copies.read("chat:fresh")!!.bytes)
    }

    @Test fun `expired copies disappear on reopen and on read`() = runBlocking {
        val base = 1_000_000L
        now = base
        val closed = store("closed")
        closed.open()
        closed.write("chat:old", "old".toByteArray())
        closed.close()
        now = base + SavedCopies.MAX_AGE_MILLIS + 1
        val reopened = store("closed")
        reopened.open()
        assertNull(reopened.read("chat:old"))

        now = base
        val open = store("open")
        open.open()
        open.write("chat:old", "old".toByteArray())
        now = base + SavedCopies.MAX_AGE_MILLIS + 1
        assertNull(open.read("chat:old"))
    }

    @Test fun `a clock behind the stored time hides copies until it returns`() = runBlocking {
        val base = 1_000_000L
        val day = 24L * 60 * 60 * 1000
        now = base
        val copies = store()
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        now = base + 2 * day
        copies.prune()

        now -= 23 * 60 * 60 * 1000
        assertArrayEquals("payload".toByteArray(), copies.read("chat:one")!!.bytes)
        now = base
        assertNull(copies.read("chat:one"))
        assertTrue(copies.kept(listOf("chat:one")).isEmpty())

        now = base + 2 * day
        assertArrayEquals("payload".toByteArray(), copies.read("chat:one")!!.bytes)
    }

    @Test fun `a new server write corrects a future confirmation`() = runBlocking {
        val base = 1_000_000L
        val day = 24L * 60 * 60 * 1000
        now = base + 60 * day
        val copies = store()
        copies.open()
        copies.write("chat:future", "future".toByteArray(), confirmedAt = now)
        assertArrayEquals("future".toByteArray(), copies.read("chat:future")!!.bytes)

        now = base
        assertNull(copies.read("chat:future"))
        assertFalse(copies.write("chat:other", "other".toByteArray(), confirmedAt = base))
        assertTrue(copies.write("chat:fresh", "fresh".toByteArray()))
        assertArrayEquals("fresh".toByteArray(), copies.read("chat:fresh")!!.bytes)
        assertNull(copies.read("chat:future"))
        assertTrue(copies.write("chat:other", "other".toByteArray(), confirmedAt = base))
        assertArrayEquals("other".toByteArray(), copies.read("chat:other")!!.bytes)
    }

    @Test fun `a future copy without a seen file is pruned and not read`() = runBlocking {
        val base = 1_000_000L
        val day = 24L * 60 * 60 * 1000
        now = base + 60 * day
        val copies = store()
        copies.open()
        copies.write("chat:future", "future".toByteArray(), confirmedAt = now)
        assertEquals(1, dataFiles().size)
        assertTrue(seenFile().delete())

        now = base
        copies.prune()
        assertTrue(dataFiles().isEmpty())
        assertNull(copies.read("chat:future"))
    }

    @Test fun `a supplied confirmation never moves the stored time back`() = runBlocking {
        val base = 1_000_000L
        val day = 24L * 60 * 60 * 1000
        now = base
        val copies = store()
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        now = base + 2 * day
        copies.prune()
        assertEquals(base + 2 * day, seenTime())

        now -= 23 * 60 * 60 * 1000
        assertTrue(copies.write("chat:one", "payload".toByteArray(), confirmedAt = base))
        assertEquals(base + 2 * day, seenTime())
    }

    @Test fun `missing and broken seen files are harmless and deleteAll removes them`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        val seen = seenFile()
        seen.writeBytes(byteArrayOf(1, 2, 3))
        now += 1_000
        assertArrayEquals("payload".toByteArray(), copies.read("chat:one")!!.bytes)

        assertTrue(seen.delete())
        assertArrayEquals("payload".toByteArray(), copies.read("chat:one")!!.bytes)
        copies.deleteAll()
        assertFalse(seen.exists())
        assertFalse(accountDir().exists())
    }

    @Test fun `the seen file is written at most once an hour`() = runBlocking {
        val base = 1_000_000L
        now = base
        val copies = store()
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        val seen = seenFile()
        val first = seen.readBytes()
        assertEquals(8, seen.length())

        now += 1_000
        copies.read("chat:one")
        assertArrayEquals(first, seen.readBytes())
        now += 3_600_000
        copies.prune()
        assertEquals(now, seenTime())
    }

    @Test fun `start cleanup removes only unlisted accounts`() = runBlocking {
        val keep = store("keep")
        val remove = store("remove")
        keep.open()
        remove.open()
        keep.write("chat:keep", "keep".toByteArray())
        remove.write("chat:remove", "remove".toByteArray())

        SavedCopies.cleanup(root, setOf("keep"), keys, clock = { now })
        assertTrue(accountDir("keep").exists())
        assertFalse(accountDir("remove").exists())
        assertEquals(1, keys.deleted.size)
        assertTrue(keys.deleted.single().endsWith("remove"))
        assertArrayEquals("keep".toByteArray(), keep.read("chat:keep")!!.bytes)
    }

    @Test fun `cleanup prunes a retained closed store without its key`() = runBlocking {
        val base = 1_000_000L
        now = base
        val copies = store("keep")
        copies.open()
        copies.write("chat:old", "old".toByteArray())
        val oldFile = dataFiles("keep").single()
        now = base + 100
        copies.write("chat:new", "new".toByteArray())
        val newFile = dataFiles("keep").single { it != oldFile }
        copies.close()
        now = base + SavedCopies.MAX_AGE_MILLIS + 50

        SavedCopies.cleanup(root, setOf("keep"), keys, clock = { now })

        assertFalse(oldFile.exists())
        assertTrue(newFile.exists())
        assertTrue(File(accountDir("keep"), "key").isFile)
        copies.open()
        assertArrayEquals("new".toByteArray(), copies.read("chat:new")!!.bytes)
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

    @Test fun `a locked key keeps every file and retry reopens it`() = runBlocking {
        val copies = store()
        val bytes = "payload".toByteArray()
        copies.open()
        assertTrue(copies.write("chat:one", bytes))
        copies.close()
        val keyFile = File(accountDir(), "key")
        val keyBytes = keyFile.readBytes()
        val dataBytes = dataFiles().single().readBytes()
        val wraps = keys.wrapCalls
        keys.keyLocked = true
        copies.open()

        assertNull(copies.read("chat:one"))
        assertFalse(copies.write("chat:two", "other".toByteArray()))
        assertTrue(copies.keyLocked.value)
        assertFalse(copies.unavailable.value)
        assertArrayEquals(keyBytes, keyFile.readBytes())
        assertArrayEquals(dataBytes, dataFiles().single().readBytes())
        assertEquals(wraps, keys.wrapCalls)
        assertTrue(keys.deleted.isEmpty())

        keys.keyLocked = false
        copies.retry()
        assertArrayEquals(bytes, copies.read("chat:one")!!.bytes)
        assertFalse(copies.keyLocked.value)
        assertEquals(1, copies.reopened.value)
    }

    @Test fun `an open key reads and writes while the phone is locked`() = runBlocking {
        val copies = store()
        copies.open()
        val original = "payload".toByteArray()
        assertTrue(copies.write("chat:one", original))
        locked = true

        assertArrayEquals(original, copies.read("chat:one")!!.bytes)
        val replacement = "replacement".toByteArray()
        assertTrue(copies.write("chat:two", replacement))
        assertArrayEquals(replacement, copies.read("chat:two")!!.bytes)

        copies.close()
        assertNull(copies.read("chat:one"))
        assertFalse(copies.write("chat:three", original))
    }

    @Test fun `open while the phone is locked keeps an open key`() = runBlocking {
        val copies = store()
        copies.open()
        val bytes = "payload".toByteArray()
        assertTrue(copies.write("chat:one", bytes))
        locked = true

        copies.open()

        assertArrayEquals(bytes, copies.read("chat:one")!!.bytes)
        assertTrue(copies.write("chat:two", "other".toByteArray()))
    }

    @Test fun `prune removes expired files while the key is locked`() = runBlocking {
        val base = 1_000_000L
        now = base
        val copies = store()
        copies.open()
        copies.write("chat:old", "old".toByteArray(), confirmedAt = base)
        val oldFile = dataFiles().single()
        now = base + 100
        copies.write("chat:new", "new".toByteArray(), confirmedAt = now)
        val newFile = dataFiles().single { it != oldFile }
        copies.close()
        keys.keyLocked = true
        copies.open()
        assertNull(copies.read("chat:any"))
        assertTrue(copies.keyLocked.value)

        now = base + SavedCopies.MAX_AGE_MILLIS + 50
        copies.prune()

        assertFalse(oldFile.exists())
        assertTrue(newFile.exists())
        assertTrue(copies.keyLocked.value)
    }

    @Test fun `a lost key replaces copies after a locked key`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:old", "old".toByteArray())
        val oldFiles = dataFiles()
        copies.close()
        keys.keyLocked = true
        copies.open()
        assertNull(copies.read("chat:any"))
        assertTrue(copies.keyLocked.value)

        keys.keyLocked = false
        keys.lost = true
        copies.retry()

        assertFalse(copies.keyLocked.value)
        assertTrue(keys.deleted.isNotEmpty())
        assertTrue(oldFiles.all { !it.exists() })
        assertTrue(File(accountDir(), "key").isFile)
        val replacement = "new payload".toByteArray()
        assertTrue(copies.write("chat:new", replacement))
        assertArrayEquals(replacement, copies.read("chat:new")!!.bytes)
        assertNull(copies.read("chat:old"))
    }

    @Test fun `open and failed retries keep the locked state until a key opens`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        copies.close()
        keys.keyLocked = true
        copies.open()
        assertNull(copies.read("chat:one"))
        copies.open()
        assertTrue(copies.keyLocked.value)
        repeat(3) {
            copies.retry()
            assertTrue(copies.keyLocked.value)
        }

        keys.keyLocked = false
        copies.open()
        assertArrayEquals("payload".toByteArray(), copies.read("chat:one")!!.bytes)
        assertFalse(copies.keyLocked.value)
        assertEquals(1, copies.reopened.value)
    }

    @Test fun `a locked key without a key file leaves no files and retry creates them`() = runBlocking {
        keys.keyLocked = true
        val copies = store()
        copies.open()
        assertFalse(copies.write("chat:one", "payload".toByteArray()))
        assertNull(copies.read("chat:one"))
        assertFalse(File(accountDir(), "key").exists())
        assertTrue(dataFiles().isEmpty())
        assertTrue(keys.deleted.isEmpty())

        keys.keyLocked = false
        copies.retry()
        assertTrue(copies.write("chat:one", "payload".toByteArray()))
        assertTrue(File(accountDir(), "key").isFile)
        assertEquals(1, dataFiles().size)
        assertEquals(1, copies.reopened.value)
    }

    @Test fun `a nonlock failure during retry keeps the locked state`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        copies.close()
        keys.keyLocked = true
        copies.open()
        assertNull(copies.read("chat:one"))

        keys.keyLocked = false
        keys.busy = true
        copies.retry()
        assertTrue(copies.keyLocked.value)
        assertFalse(copies.unavailable.value)
        assertEquals(0, copies.reopened.value)

        keys.busy = false
        copies.retry()
        assertArrayEquals("payload".toByteArray(), copies.read("chat:one")!!.bytes)
        assertEquals(1, copies.reopened.value)
    }

    @Test fun `a locked phone clears both failure flags`() = runBlocking {
        keys.keyLocked = true
        locked = true
        val copies = store()
        copies.open()
        assertNull(copies.read("chat:one"))
        assertFalse(copies.write("chat:one", "payload".toByteArray()))
        assertFalse(copies.keyLocked.value)
        assertFalse(copies.unavailable.value)
        assertFalse(accountDir().exists())

        locked = false
        keys.keyLocked = false
        copies.open()
        assertTrue(copies.write("chat:one", "payload".toByteArray()))
    }

    @Test fun `a read retries after the phone unlocks`() = runBlocking {
        val copies = store()
        copies.open()
        copies.write("chat:one", "payload".toByteArray())
        copies.close()
        locked = true
        copies.open()
        assertNull(copies.read("chat:one"))

        locked = false

        assertArrayEquals("payload".toByteArray(), copies.read("chat:one")!!.bytes)
    }

    @Test fun `a phone refusal retries without showing a locked key`() = runBlocking {
        val lines = mutableListOf<String>()
        val copies = store(log = { lines += it })
        copies.open()
        assertTrue(copies.write("chat:one", "payload".toByteArray()))
        copies.close()
        locked = true
        copies.open()
        assertNull(copies.read("chat:one"))
        assertTrue(copies.attemptRefused.value)
        assertFalse(copies.keyLocked.value)

        val retry = launch(Dispatchers.IO) { copies.retry() }
        delay(100)
        locked = false
        retry.join()

        assertArrayEquals("payload".toByteArray(), copies.read("chat:one")!!.bytes)
        assertEquals(1, copies.reopened.value)
        assertFalse(copies.keyLocked.value)
        assertTrue(lines.isEmpty())
    }

    @Test fun `retry without a refused attempt does not call the key store`() = runBlocking {
        val copies = store()
        copies.open()
        assertTrue(copies.write("chat:one", "payload".toByteArray()))
        copies.close()
        copies.open()
        val wrapCalls = keys.wrapCalls

        copies.retry()

        assertEquals(0, keys.unwrapCalls)
        assertEquals(wrapCalls, keys.wrapCalls)
    }

    @Test fun `open close and deleteAll forget a phone refusal`() = runBlocking {
        val copies = store()
        copies.open()
        assertTrue(copies.write("chat:one", "payload".toByteArray()))
        copies.close()
        locked = true
        copies.open()
        assertNull(copies.read("chat:one"))
        assertTrue(copies.attemptRefused.value)

        copies.open()
        assertFalse(copies.attemptRefused.value)
        assertNull(copies.read("chat:one"))
        assertTrue(copies.attemptRefused.value)

        copies.close()
        assertFalse(copies.attemptRefused.value)
        copies.open()
        assertNull(copies.read("chat:one"))
        assertTrue(copies.attemptRefused.value)

        copies.deleteAll()
        assertFalse(copies.attemptRefused.value)
    }

    @Test fun `retry waits for the phone to unlock`() = runBlocking {
        val copies = lockedKeyStore()
        locked = true
        val retry = launch(Dispatchers.IO) { copies.retry() }
        delay(300)
        keys.keyLocked = false
        locked = false
        retry.join()

        assertArrayEquals("payload".toByteArray(), copies.read("chat:one")!!.bytes)
        assertFalse(copies.keyLocked.value)
        assertEquals(1, copies.reopened.value)
    }

    @Test fun `a locked retry wait leaves a later read able to reopen`() = runBlocking {
        val copies = lockedKeyStore()
        copies.open()
        locked = true
        copies.retry()

        keys.keyLocked = false
        locked = false

        assertArrayEquals("payload".toByteArray(), copies.read("chat:one")!!.bytes)
        assertFalse(copies.keyLocked.value)
        assertEquals(1, copies.reopened.value)
    }

    @Test fun `close stops a retry waiting for the phone`() = runBlocking {
        val copies = lockedKeyStore()
        locked = true
        val retry = launch(Dispatchers.IO) { copies.retry() }
        delay(100)
        assertTrue(retry.isActive)

        copies.close()
        keys.keyLocked = false
        locked = false
        retry.join()

        assertNull(copies.read("chat:one"))
        assertFalse(copies.write("chat:two", "other".toByteArray()))
        assertEquals(0, copies.reopened.value)
    }

    @Test fun `a write proceeds while retry waits for the phone`() = runBlocking {
        val copies = lockedKeyStore()
        locked = true
        val retry = launch(Dispatchers.IO) { copies.retry() }
        delay(100)
        assertTrue(retry.isActive)
        val write = async(Dispatchers.IO) { copies.write("chat:two", "other".toByteArray()) }

        withTimeout(2_000) { assertFalse(write.await()) }
        copies.close()
        retry.join()
    }

    @Test fun `locked key logs enter once and leave once`() = runBlocking {
        val lines = mutableListOf<String>()
        keys.keyLocked = true
        val copies = store(log = { lines += it })
        copies.open()
        assertNull(copies.read("chat:one"))
        repeat(3) { copies.retry() }
        assertEquals(listOf("The key for saved chats is locked while the phone is unlocked"), lines)

        keys.keyLocked = false
        copies.retry()
        assertEquals(listOf(
            "The key for saved chats is locked while the phone is unlocked",
            "The key for saved chats opened again",
        ), lines)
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
    var busy = false
    var failWrap = false
    var failDelete = false
    var keyLocked = false
    var wrapCalls = 0
    var unwrapCalls = 0
    var onDelete: (() -> Unit)? = null

    override fun wrap(dataKey: ByteArray, alias: String): ByteArray {
        wrapCalls++
        if (keyLocked) throw CopyKeyLockedException()
        if (failWrap) throw IOException()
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
        unwrapCalls++
        if (keyLocked) throw CopyKeyLockedException()
        if (busy) throw IOException()
        if (lost) throw CopyKeyLostException()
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
