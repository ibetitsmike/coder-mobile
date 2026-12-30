package com.coder.agents.auth

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okio.ByteString.Companion.encodeUtf8
import org.json.JSONObject

internal fun credentialFileName(name: String): String = name.encodeUtf8().sha256().hex()

internal fun registrationKey(origin: HttpUrl): String = "registration:$origin"

internal class CredentialStore(context: Context) {
    private val directory = context.noBackupFilesDir
    private val key: SecretKey by lazy {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        store.getKey(alias, null) as? SecretKey ?: KeyGenerator.getInstance("AES", "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build())
            generateKey()
        }
    }

    private fun file(name: String) = AtomicFile(File(directory, credentialFileName(name)))

    suspend fun read(name: String): JSONObject? = withContext(Dispatchers.IO) {
        val file = file(name)
        if (!file.baseFile.exists()) return@withContext null
        val bytes = file.readFully()
        val cipher = Cipher.getInstance(transformation)
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, bytes, 0, ivSize))
        cipher.updateAAD(name.encodeToByteArray())
        JSONObject(cipher.doFinal(bytes, ivSize, bytes.size - ivSize).decodeToString())
    }

    suspend fun write(name: String, data: JSONObject?) = withContext(Dispatchers.IO) {
        val file = file(name)
        if (data == null) {
            file.delete()
            check(!file.baseFile.exists())
            return@withContext
        }
        val cipher = Cipher.getInstance(transformation)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        check(cipher.iv.size == ivSize)
        cipher.updateAAD(name.encodeToByteArray())
        val bytes = cipher.doFinal(data.toString().encodeToByteArray())
        val stream = file.startWrite()
        try {
            stream.write(cipher.iv)
            stream.write(bytes)
            file.finishWrite(stream)
        } catch (e: Exception) {
            file.failWrite(stream)
            throw e
        }
    }

    private companion object {
        const val alias = "coder.oauth"
        const val transformation = "AES/GCM/NoPadding"
        const val ivSize = 12
    }
}
