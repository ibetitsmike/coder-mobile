package com.coder.agents.auth

import android.app.KeyguardManager
import android.content.Context
import android.os.Build
import android.security.KeyStoreException
import android.security.keystore.*
import android.util.Log
import java.io.*
import java.nio.ByteBuffer
import java.nio.file.*
import java.security.*
import java.util.concurrent.ConcurrentHashMap
import javax.crypto.*
import javax.crypto.spec.*
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.*
import kotlinx.coroutines.flow.*
import okio.ByteString.Companion.encodeUtf8
import okio.ByteString.Companion.toByteString

internal data class SavedCopy(val bytes: ByteArray, val confirmedAt: Long)

internal class CopyKeyLostException : GeneralSecurityException()
internal class CopyKeyLockedException : GeneralSecurityException()

internal interface CopyKeyStore {
    fun wrap(dataKey: ByteArray, alias: String): ByteArray
    fun unwrap(wrapped: ByteArray, alias: String): ByteArray
    fun delete(alias: String)
}

internal class SavedCopies(
    private val directory: File, private val keyStore: CopyKeyStore,
    private val locked: () -> Boolean = { false },
    private val clock: () -> Long = { System.currentTimeMillis() },
    private val log: (String) -> Unit = {},
) {
    private val lock = Mutex()
    private val random = SecureRandom()
    private val alias = KEY_ALIAS_PREFIX + directory.name
    @Volatile private var dataKey: ByteArray? = null
    private var nameKey: ByteArray? = null
    @Volatile private var unlocked = false
    private var tried = false
    // Names that were deleted while no key was there. File names need the key.
    private val undeleted = mutableSetOf<String>()
    private val failed = MutableStateFlow(false)
    /** A key could not be made or opened for a reason other than a locked key. */
    val unavailable: StateFlow<Boolean> get() = failed
    private val keyLockFailed = MutableStateFlow(false)
    val keyLocked: StateFlow<Boolean> get() = keyLockFailed
    private val refused = MutableStateFlow(false)
    val attemptRefused: StateFlow<Boolean> get() = refused
    private val reopenCount = MutableStateFlow(0)
    val reopened: StateFlow<Int> get() = reopenCount
    private val seen = CopySeen(directory, clock)

    constructor(context: Context, account: Account) : this(
        File(File(context.noBackupFilesDir, "copies"), copiesFolderName(account)), AndroidCopyKeyStore(),
        locked = { context.getSystemService(KeyguardManager::class.java).isDeviceLocked },
        log = { Log.i("SavedCopies", it) },
    )

    fun open() {
        tried = false
        unlocked = true
        failed.value = false
        refused.value = false
    }

    suspend fun close() {
        // Clear unlocked on the caller's thread so a direct open cannot be undone.
        unlocked = false
        refused.value = false
        withContext(Dispatchers.IO) { lock.withLock { if (!unlocked) clearKey() } }
    }

    suspend fun read(name: String): SavedCopy? = withContext(Dispatchers.IO) { lock.withLock {
        if (!ready()) return@withLock null
        readLocked(name, dataKey!!, nameKey!!)
    } }

    suspend fun write(name: String, bytes: ByteArray, confirmedAt: Long? = null): Boolean = withContext(Dispatchers.IO) { lock.withLock {
        if (!ready()) return@withLock false
        try { writeLocked(name, bytes, dataKey!!, nameKey!!, confirmedAt) } catch (_: IOException) { false }
    } }

    /** Those of [names] that have a file. */
    suspend fun kept(names: Collection<String>): Set<String> = withContext(Dispatchers.IO) { lock.withLock {
        if (!ready()) return@withLock emptySet()
        val time = seen.current()
        if (time.hidden) return@withLock emptySet()
        names.filterTo(mutableSetOf()) { fileFor(it, nameKey!!).isFile }
    } }

    suspend fun delete(name: String) = withContext(Dispatchers.IO) { lock.withLock {
        if (!ready()) { undeleted += name; return@withLock }
        attempt { fileFor(name, nameKey!!).delete() }
    } }

    suspend fun prune() =
        withContext(Dispatchers.IO) { lock.withLock { pruneLocked() } }

    suspend fun deleteAll() {
        // Clear unlocked on the caller's thread so a direct open cannot be undone.
        unlocked = false
        refused.value = false
        withContext(Dispatchers.IO) { lock.withLock {
            deleteAllLocked()
            keyLockFailed.value = false
        } }
    }

    suspend fun retry() = withContext(Dispatchers.IO) {
        val shouldRetry = lock.withLock {
            unlocked && dataKey == null && (keyLockFailed.value || refused.value)
        }
        if (!shouldRetry) return@withContext
        if (locked()) {
            withTimeoutOrNull(5_000) {
                while (locked() && unlocked && dataKey == null) delay(250)
            }
        }
        if (!unlocked || dataKey != null) return@withContext
        lock.withLock {
            if (!unlocked || dataKey != null ||
                (!keyLockFailed.value && !refused.value) || locked()) return@withLock
            tried = true
            openLocked()
        }
    }

    private fun ready(): Boolean {
        if (!unlocked) return false
        if (dataKey == null && !tried) {
            if (locked()) {
                refused.value = true
                return false
            }
            tried = true
            openLocked()
        }
        if (dataKey != null) {
            undeleted.forEach { attempt { fileFor(it, nameKey!!).delete() } }
            undeleted.clear()
        }
        return dataKey != null
    }

    private fun openLocked() {
        if (locked()) { clearKey(); return }
        clearKey()
        temporaryFiles().forEach { attempt { it.delete() } }
        val keyFile = File(directory, KEY_FILE)
        val wrapped = try { if (keyFile.exists()) keyFile.readBytes() else null } catch (_: IOException) { return }
        if (wrapped == null) {
            if (dataFiles().isNotEmpty()) deleteAllLocked()
            createKey()
        } else try {
            if (wrapped.size < IV_BYTES + TAG_BYTES) throw CopyKeyLostException()
            setKey(keyStore.unwrap(wrapped, alias))
        } catch (e: Exception) {
            if (locked()) clearKey()
            else if (e is CopyKeyLostException || e is AEADBadTagException) {
                deleteAllLocked(); createKey()
            } else failKey(e)
        }
        pruneLocked()
    }

    private fun createKey() {
        val key = ByteArray(DATA_KEY_BYTES).also(random::nextBytes)
        try {
            writeFile(File(directory, KEY_FILE), keyStore.wrap(key, alias))
            setKey(key)
        } catch (e: Exception) {
            failKey(e, deleteKey = true)
        }
    }

    private fun failKey(error: Exception, deleteKey: Boolean = false) {
        clearKey()
        if (locked()) return
        val lockedFailure = generateSequence<Throwable>(error) { it.cause }.any { it is CopyKeyLockedException }
        if (keyLockFailed.value || lockedFailure) {
            failed.value = false
            if (!keyLockFailed.value) {
                keyLockFailed.value = true
                log("The key for saved chats is locked while the phone is unlocked")
            }
        } else {
            if (deleteKey) attempt { keyStore.delete(alias) }
            failed.value = true
        }
    }

    private fun setKey(key: ByteArray) {
        if (key.size != DATA_KEY_BYTES) throw CopyKeyLostException()
        val derivation = Mac.getInstance(HMAC_ALGORITHM)
        derivation.init(SecretKeySpec(key, HMAC_ALGORITHM))
        val wasLocked = keyLockFailed.value
        val wasRefused = refused.value
        dataKey = key
        nameKey = derivation.doFinal(NAME_KEY_LABEL.toByteArray(Charsets.UTF_8))
        failed.value = false
        keyLockFailed.value = false
        refused.value = false
        if (wasLocked || wasRefused) {
            reopenCount.value++
            if (wasLocked) log("The key for saved chats opened again")
        }
    }

    private fun readLocked(name: String, key: ByteArray, nameKey: ByteArray): SavedCopy? {
        val time = seen.current()
        if (time.hidden) return null
        val file = fileFor(name, nameKey)
        val bytes = try { if (!file.isFile) return null else file.readBytes() } catch (_: IOException) { return null }
        if (bytes.size < MIN_FILE_BYTES) { deleteAllLocked(); tried = false; return null }
        val header = bytes.copyOf(HEADER_BYTES)
        if (ByteBuffer.wrap(header).getInt() != FORMAT) { attempt { file.delete() }; return null }
        return try {
            val confirmedAt = ByteBuffer.wrap(header, FORMAT_BYTES, CONFIRMED_BYTES).getLong()
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"),
                GCMParameterSpec(TAG_BITS, bytes, HEADER_BYTES, IV_BYTES))
            cipher.updateAAD(additionalData(name, header))
            val plain = cipher.doFinal(bytes, HEADER_BYTES + IV_BYTES, bytes.size - HEADER_BYTES - IV_BYTES)
            if (confirmedAt < time.effective - MAX_AGE_MILLIS) {
                attempt { file.delete() }
                return null
            }
            file.setLastModified(clock())
            SavedCopy(plain, confirmedAt)
        } catch (_: GeneralSecurityException) { deleteAllLocked(); tried = false; null }
    }

    private fun writeLocked(name: String, bytes: ByteArray, key: ByteArray, nameKey: ByteArray, confirmedAt: Long?): Boolean {
        val now = clock()
        val time = seen.current()
        if (time.hidden && confirmedAt != null) return false
        if (confirmedAt == null && time.stored != null && now < time.stored) {
            seen.reset(now)
            storedFiles().filter { it.confirmedAt > now + CLOCK_BEHIND_MILLIS }.forEach {
                attempt { it.file.delete() }
            }
        }
        val header = ByteBuffer.allocate(HEADER_BYTES).putInt(FORMAT).putLong(confirmedAt ?: now).array()
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"))
        cipher.updateAAD(additionalData(name, header))
        val encrypted = cipher.doFinal(bytes)
        val output = ByteBuffer.allocate(HEADER_BYTES + IV_BYTES + encrypted.size)
            .put(header).put(cipher.iv).put(encrypted).array()
        val file = fileFor(name, nameKey)
        writeFile(file, output)
        file.setLastModified(now)
        pruneLocked()
        return true
    }

    private fun pruneLocked() {
        val time = seen.current()
        if (time.hidden) return
        val entries = storedFiles()
        val cutoff = time.effective - MAX_AGE_MILLIS
        val (expired, remaining) = entries.partition { it.confirmedAt <= cutoff }
        expired.forEach { attempt { it.file.delete() } }
        var count = remaining.size
        var bytes = remaining.sumOf { it.size }
        for (entry in remaining.sortedBy { it.file.lastModified() }) {
            if (count <= MAX_CHAT_FILES && bytes <= MAX_ACCOUNT_BYTES) break
            attempt { entry.file.delete() }
            count--
            bytes -= entry.size
        }
    }

    private fun storedFiles(): List<StoredFile> = dataFiles().mapNotNull { file ->
        val header = readHeader(file) ?: return@mapNotNull null
        if (ByteBuffer.wrap(header).getInt() != FORMAT) {
            attempt { file.delete() }
            return@mapNotNull null
        }
        StoredFile(file, ByteBuffer.wrap(header, FORMAT_BYTES, CONFIRMED_BYTES).getLong(), file.length())
    }

    private fun readHeader(file: File): ByteArray? = try {
        DataInputStream(file.inputStream()).use {
            val header = ByteArray(HEADER_BYTES)
            it.readFully(header)
            header
        }
    } catch (_: IOException) { null }

    private fun deleteAllLocked() {
        undeleted.clear()
        clearKey()
        attempt { keyStore.delete(alias) }
        attempt { File(directory, KEY_FILE).delete() }
        directory.listFiles().orEmpty().forEach { child -> attempt { child.deleteRecursively() } }
        attempt { directory.delete() }
        seen.clear()
    }

    private fun clearKey() { dataKey?.fill(0); nameKey?.fill(0); dataKey = null; nameKey = null }

    private fun writeFile(file: File, bytes: ByteArray) {
        if (!directory.isDirectory && !directory.mkdirs() && !directory.isDirectory) throw IOException()
        val temporary = File(file.parentFile, ".${file.name}.tmp")
        FileOutputStream(temporary).use { it.write(bytes); it.fd.sync() }
        Files.move(temporary.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING)
    }

    private fun temporaryFiles() = directory.listFiles().orEmpty().filter {
        it.name != SEEN_FILE && it.name.startsWith(".") && it.name.endsWith(".tmp")
    }

    private fun dataFiles() = directory.listFiles().orEmpty().filter {
        it.isFile && it.name != KEY_FILE && it.name != SEEN_FILE && !it.name.startsWith(".")
    }

    private fun fileFor(name: String, key: ByteArray): File {
        val mac = Mac.getInstance(HMAC_ALGORITHM)
        mac.init(SecretKeySpec(key, HMAC_ALGORITHM))
        return File(directory, mac.doFinal(name.toByteArray(Charsets.UTF_8)).toByteString().hex())
    }

    private fun additionalData(name: String, header: ByteArray): ByteArray {
        val folder = directory.name.toByteArray(Charsets.UTF_8)
        val logicalName = name.toByteArray(Charsets.UTF_8)
        return ByteBuffer.allocate(header.size + 8 + folder.size + logicalName.size)
            .put(header).putInt(folder.size).put(folder).putInt(logicalName.size).put(logicalName).array()
    }

    private data class StoredFile(val file: File, val confirmedAt: Long, val size: Long)

    companion object {
        const val MAX_CHAT_FILES = 100
        const val MAX_ACCOUNT_BYTES = 50L * 1024 * 1024
        const val MAX_AGE_MILLIS = 30L * 24 * 60 * 60 * 1000
        private val cleanupLock = Mutex()
        private val stores = ConcurrentHashMap<String, SavedCopies>()

        fun of(context: Context, account: Account): SavedCopies {
            val folder = copiesFolderName(account)
            return stores.computeIfAbsent(folder) { SavedCopies(context.applicationContext, account) }
        }

        suspend fun cleanup(context: Context, accounts: List<Account>) {
            // The app may have been killed before deleteAll() ran.
            val retained = accounts.filter { context.preferences(it).getBoolean(keepChatsKey, true) }
                .mapTo(mutableSetOf(), ::copiesFolderName)
            cleanup(File(context.noBackupFilesDir, "copies"), retained, AndroidCopyKeyStore())
        }

        suspend fun cleanup(root: File, retained: Set<String>, keyStore: CopyKeyStore,
            clock: () -> Long = { System.currentTimeMillis() }) =
            withContext(Dispatchers.IO) { cleanupLock.withLock {
                root.listFiles().orEmpty().filter { it.isDirectory }.forEach {
                    // Deleting an account's copies must also take the key from the store its chats use.
                    val copies = stores[it.name] ?: SavedCopies(it, keyStore, clock = clock)
                    if (it.name in retained) copies.prune() else copies.deleteAll()
                }
            } }
    }
}

internal fun copiesFolderName(account: Account): String =
    "${account.preferenceKey}:${account.clientId}".encodeUtf8().sha256().hex()

private class AndroidCopyKeyStore : CopyKeyStore {
    override fun wrap(dataKey: ByteArray, alias: String): ByteArray {
        fun encrypt(key: SecretKey): ByteArray = Cipher.getInstance(TRANSFORMATION).run {
            init(Cipher.ENCRYPT_MODE, key)
            updateAAD(alias.toByteArray(Charsets.UTF_8))
            iv + doFinal(dataKey)
        }
        fun wrapWith(strongBox: Boolean) = encrypt(generate(alias, strongBox))
        try { return wrapWith(strongBox = true) } catch (e: Exception) {
            if (lockedFailure(e)) throw CopyKeyLockedException()
        }
        try { return wrapWith(strongBox = false) } catch (e: Exception) {
            if (lockedFailure(e)) throw CopyKeyLockedException()
            throw e
        }
    }

    override fun unwrap(wrapped: ByteArray, alias: String): ByteArray = try {
        val key = key(alias) ?: throw CopyKeyLostException()
        if (wrapped.size < IV_BYTES + TAG_BYTES) throw CopyKeyLostException()
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(TAG_BITS, wrapped, 0, IV_BYTES))
        cipher.updateAAD(alias.toByteArray(Charsets.UTF_8))
        cipher.doFinal(wrapped, IV_BYTES, wrapped.size - IV_BYTES)
    } catch (e: Exception) {
        if (lockedFailure(e)) throw CopyKeyLockedException()
        if (generateSequence<Throwable>(e) { it.cause }.any { it is KeyPermanentlyInvalidatedException }) throw CopyKeyLostException()
        throw e
    }

    override fun delete(alias: String) { keyStore().deleteEntry(alias) }

    private fun key(alias: String): SecretKey? = keyStore().getKey(alias, null) as? SecretKey

    private fun generate(alias: String, strongBox: Boolean): SecretKey {
        val builder = KeyGenParameterSpec.Builder(alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256)
        if (strongBox) builder.setIsStrongBoxBacked(true)
        if (Build.VERSION.SDK_INT >= 35) builder.setUnlockedDeviceRequired(true)
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(builder.build()); generateKey()
        }
    }

    private fun keyStore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun lockedFailure(error: Throwable): Boolean = error is CopyKeyLockedException ||
        generateSequence<Throwable>(error) { it.cause }.any {
            it is UserNotAuthenticatedException ||
                it is KeyStoreException && it.requiresUserAuthentication()
        }
}

/** The latest clock value observed for an account, persisted without its chat keys. */
private class CopySeen(private val directory: File, private val clock: () -> Long) {
    private val file get() = File(directory, SEEN_FILE)
    private var lastWrite: Long? = null

    data class Time(val stored: Long?, val effective: Long, val hidden: Boolean)

    fun current(): Time {
        val now = clock()
        val stored = read()
        if (stored != null && now < stored && stored - now > CLOCK_BEHIND_MILLIS) {
            return Time(stored, stored, hidden = true)
        }
        if (stored == null || now > stored) write(now)
        return Time(stored, maxOf(now, stored ?: now), hidden = false)
    }

    fun reset(now: Long) = write(now, force = true)

    fun clear() { lastWrite = null }

    private fun read(): Long? = try {
        val bytes = file.readBytes()
        if (bytes.size == CONFIRMED_BYTES) ByteBuffer.wrap(bytes).getLong() else null
    } catch (_: Exception) { null }

    private fun write(value: Long, force: Boolean = false) {
        val now = clock()
        val modified = file.lastModified()
        val previous = lastWrite ?: modified.takeIf { it > 0 && it <= now }
        if (!force && previous != null && now - previous < SEEN_WRITE_INTERVAL) return
        try {
            val parent = file.parentFile ?: return
            if (!parent.isDirectory && !parent.mkdirs() && !parent.isDirectory) return
            FileOutputStream(file).use {
                it.write(ByteBuffer.allocate(CONFIRMED_BYTES).putLong(value).array())
                it.fd.sync()
            }
            file.setLastModified(value)
            lastWrite = value
        } catch (_: Exception) { }
    }
}

private inline fun attempt(block: () -> Unit) = try { block() } catch (_: Exception) { }

private const val KEY_FILE = "key"
private const val SEEN_FILE = "seen"
private const val KEY_ALIAS_PREFIX = "coder.saved_copies."
private const val HMAC_ALGORITHM = "HmacSHA256"
private const val TRANSFORMATION = "AES/GCM/NoPadding"
private const val NAME_KEY_LABEL = "coder.saved_copies.file_names"
private const val FORMAT = 1
private const val FORMAT_BYTES = 4
private const val CONFIRMED_BYTES = 8
private const val CLOCK_BEHIND_MILLIS = 24L * 60 * 60 * 1000
private const val SEEN_WRITE_INTERVAL = 60L * 60 * 1000
private const val HEADER_BYTES = FORMAT_BYTES + CONFIRMED_BYTES
private const val IV_BYTES = 12
private const val TAG_BITS = 128
private const val TAG_BYTES = TAG_BITS / 8
private const val MIN_FILE_BYTES = HEADER_BYTES + IV_BYTES + TAG_BYTES
private const val DATA_KEY_BYTES = 32
