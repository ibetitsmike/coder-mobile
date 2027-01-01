package com.coder.agents.auth

import androidx.core.content.edit
import androidx.test.platform.app.InstrumentationRegistry
import com.coder.agents.attachmentShareDirectory
import com.coder.agents.logShareDirectory
import com.coder.agents.workspaceShareDirectory
import java.io.File
import java.util.UUID
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AccountCleanupDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val origin = "https://${UUID.randomUUID()}.invalid/".toHttpUrl()
    private val otherOrigin = "https://${UUID.randomUUID()}.invalid/".toHttpUrl()
    private val account = Account(origin, "client", origin.resolve("token")!!, origin.resolve("revoke")!!,
        "user", "tester", Tokens("first", "refresh"))

    @Test fun `forget account clears transient state and shared files`() = runBlocking {
        val prefs = context.preferences(account)
        val store = CredentialStore(context)
        val files = workspaceShareDirectory(context, account.origin)
        val otherFiles = workspaceShareDirectory(context, otherOrigin)
        val logs = logShareDirectory(context, account.origin)
        val otherLogs = logShareDirectory(context, otherOrigin)
        val attachments = attachmentShareDirectory(context, account.origin)
        try {
            prefs.edit {
                putBoolean(appLockKey, true)
                putString("project-scope.name", "Project")
                putString("workspaces.pending-starts", "[]")
            }
            store.write(draftsKey(account), JSONObject().put("draft", "value"))
            File(files, "old.txt").apply {
                parentFile?.mkdirs()
                writeText("old")
            }
            File(otherFiles, "other.txt").apply {
                parentFile?.mkdirs()
                writeText("other")
            }
            File(logs, "old.log").apply {
                parentFile?.mkdirs()
                writeText("old")
            }
            File(attachments, "copy/old.png").apply {
                parentFile?.mkdirs()
                writeText("old")
            }
            File(otherLogs, "other.log").apply {
                parentFile?.mkdirs()
                writeText("other")
            }

            forgetAccount(context, store, account)

            assertEquals(setOf(appLockKey), prefs.all.keys)
            assertTrue(prefs.getBoolean(appLockKey, false))
            assertFalse(prefs.contains("project-scope.name"))
            assertNull(store.read(draftsKey(account)))
            assertFalse(files.exists())
            assertTrue(File(otherFiles, "other.txt").exists())
            assertFalse(logs.exists())
            assertFalse(attachments.exists())
            assertTrue(File(otherLogs, "other.log").exists())
        } finally {
            prefs.edit { clear() }
            store.write(draftsKey(account), null)
            files.deleteRecursively()
            attachments.deleteRecursively()
            otherFiles.deleteRecursively()
            logs.deleteRecursively()
            otherLogs.deleteRecursively()
            RecentDeployments(context).remove(account.host)
        }
    }
}
