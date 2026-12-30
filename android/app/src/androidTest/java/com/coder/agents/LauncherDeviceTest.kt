package com.coder.agents

import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import androidx.test.platform.app.InstrumentationRegistry
import com.coder.agents.auth.SavedSessions
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

class LauncherDeviceTest {
    @Test fun `account ended disables the shortcut from a cancelled caller`() = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val manager = context.getSystemService(ShortcutManager::class.java)
        assumeTrue(SavedSessions.get(context).load().accounts.isEmpty())
        val shortcut = ShortcutInfo.Builder(context, needsYouId)
            .setShortLabel(context.getString(R.string.shortcut_needs_you, 1))
            .setIcon(Icon.createWithResource(context, R.drawable.shortcut_needs_you))
            .setIntent(context.chatIntent("0".repeat(64)))
            .build()
        try {
            manager.pushDynamicShortcut(shortcut)
            assertTrue(manager.dynamicShortcuts.any { it.id == needsYouId && it.isEnabled })
            val job = launch(start = CoroutineStart.UNDISPATCHED) {
                coroutineContext.cancel()
                Launcher.accountEnded(context)
            }
            job.join()

            assertFalse(manager.getShortcuts(ShortcutManager.FLAG_MATCH_DYNAMIC)
                .any { it.id == needsYouId && it.isEnabled })
        } finally {
            manager.removeDynamicShortcuts(listOf(needsYouId))
            manager.disableShortcuts(listOf(needsYouId))
        }
    }
}
