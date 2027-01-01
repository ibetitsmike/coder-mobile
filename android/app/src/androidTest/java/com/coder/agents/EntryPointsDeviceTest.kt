package com.coder.agents

import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class EntryPointsDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    private fun entry(intent: Intent): AppEntry? {
        var entry: AppEntry? = null
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            entry = AppEntries().apply { dispatch(intent) { null } }.pending
        }
        return entry
    }

    @Test fun onlyTheAppItselfNamesAPlaceInside() {
        for (shortcut in Shortcut.entries) {
            val internal = context.internalIntent(shortcut.action)
            assertFalse(context.packageManager.getActivityInfo(internal.component!!, 0).exported)
            assertEquals(shortcut, entry(internal))
            assertNull(entry(Intent(context, MainActivity::class.java).setAction(shortcut.action)))
        }
        assertFalse(context.packageManager.getActivityInfo(
            ComponentName(context, ShortcutActivity::class.java), 0).exported)
    }

    @Test fun aSharedTextStillOpensANewChat() {
        val share = Intent(context, MainActivity::class.java).setAction(Intent.ACTION_SEND).setType("text/plain")
            .putExtra(Intent.EXTRA_TEXT, "Fix the build")
        assert(entry(share) is IncomingShare)
    }

    @Test fun theAssistantServiceNeedsAndroid16() {
        val service = ComponentName(context, "com.coder.agents.assistant.AssistantFunctionService")
        val info = context.packageManager.getServiceInfo(service, PackageManager.MATCH_DISABLED_COMPONENTS)
        assertEquals(Build.VERSION.SDK_INT >= 36, info.enabled)
    }
}
