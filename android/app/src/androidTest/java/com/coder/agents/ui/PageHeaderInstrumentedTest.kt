package com.coder.agents.ui

import android.app.Activity
import android.content.Intent
import android.graphics.Rect
import android.os.SystemClock
import android.provider.Settings
import android.view.KeyEvent
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.platform.app.InstrumentationRegistry
import com.coder.agents.DesignActivity
import com.coder.agents.R
import java.io.FileInputStream
import org.junit.After
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class PageHeaderInstrumentedTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val automation = instrumentation.uiAutomation
    private var activity: Activity? = null
    private var previousFontScale = 1f

    @Before fun saveFontScale() {
        previousFontScale = Settings.System.getFloat(instrumentation.targetContext.contentResolver,
            Settings.System.FONT_SCALE, 1f)
    }

    @After fun restoreFontScale() {
        activity?.finish()
        activity = null
        setFontScale(previousFontScale)
        instrumentation.waitForIdleSync()
    }

    @Test fun headerActionsStayInsideANarrowWindow() {
        for (scale in listOf(1.3f, 2.0f)) {
            setFontScale(scale)
            launch()
            val root = await("active window") { automation.rootInActiveWindow }
            val window = bounds(root)
            for (label in listOf(
                instrumentation.targetContext.getString(R.string.toolbar_search),
                instrumentation.targetContext.getString(R.string.page_filter_chats),
                instrumentation.targetContext.getString(R.string.toolbar_account, "coder.example.com"),
            )) {
                val node = await("accessibility node for $label") { find(label) }
                val bounds = bounds(node)
                val density = instrumentation.targetContext.resources.displayMetrics.density
                val leftInset = (bounds.left - window.left) / density
                val rightInset = (window.right - bounds.right) / density
                assertTrue(leftInset >= 0 && rightInset >= 0)
            }
            activity?.finish()
            activity = null
            instrumentation.waitForIdleSync()
        }
    }

    @Test fun searchOpensAFieldAndBackClosesIt() {
        launch()
        val label = instrumentation.targetContext.getString(R.string.toolbar_search)
        click(await("search button") { nodes(label).firstOrNull { !it.isEditable } })
        await("search field") { editable() }
        // The first Back can close only the keyboard. One Back too many leaves the app, so each gets time to show.
        for (press in 1..2) {
            instrumentation.sendKeySync(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_BACK))
            instrumentation.sendKeySync(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_BACK))
            val deadline = SystemClock.elapsedRealtime() + 2_000
            while (editable() != null && SystemClock.elapsedRealtime() < deadline) Thread.sleep(50)
            if (editable() == null) break
        }
        await("search button after Back") { nodes(label).firstOrNull { !it.isEditable } }
        assertNull(editable())
    }

    private fun launch() {
        activity?.finish()
        instrumentation.waitForIdleSync()
        val intent = Intent(instrumentation.targetContext, DesignActivity::class.java)
            .putExtra("CoderScreen", "04-chats")
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val launched = instrumentation.startActivitySync(intent)
        activity = launched
        instrumentation.runOnMainSync {
            val density = launched.resources.displayMetrics.density
            launched.window.setLayout((412 * density).toInt(), (915 * density).toInt())
        }
        instrumentation.waitForIdleSync()
        await("chat screen") {
            find(instrumentation.targetContext.getString(R.string.toolbar_search))
        }
    }

    private fun setFontScale(scale: Float) {
        val output = automation.executeShellCommand("settings put system font_scale $scale")
        val _ = output.use { descriptor ->
            FileInputStream(descriptor.fileDescriptor).bufferedReader().use { it.readText() }
        }
    }

    private fun <T> await(description: String, block: () -> T?): T {
        val deadline = SystemClock.elapsedRealtime() + 10_000
        while (true) {
            block()?.let { return it }
            if (SystemClock.elapsedRealtime() >= deadline) {
                throw AssertionError("Timed out waiting for $description")
            }
            Thread.sleep(50)
        }
    }

    private fun click(node: AccessibilityNodeInfo) {
        val clickable = generateSequence(node) { it.parent }.firstOrNull { it.isClickable } ?: node
        assertTrue(clickable.performAction(AccessibilityNodeInfo.ACTION_CLICK))
        instrumentation.waitForIdleSync()
    }

    private fun find(text: String): AccessibilityNodeInfo? = nodes(text).firstOrNull()

    private fun editable(): AccessibilityNodeInfo? = flatten(automation.rootInActiveWindow).firstOrNull { it.isEditable }

    private fun nodes(text: String): List<AccessibilityNodeInfo> = flatten(automation.rootInActiveWindow)
        .filter { node ->
            node.text?.toString()?.contains(text) == true ||
                node.contentDescription?.toString()?.contains(text) == true
        }

    private fun bounds(node: AccessibilityNodeInfo): Rect = Rect().also { node.getBoundsInScreen(it) }

    private fun flatten(root: AccessibilityNodeInfo?): List<AccessibilityNodeInfo> {
        if (root == null) return emptyList()
        val result = mutableListOf(root)
        for (index in 0 until root.childCount) result += flatten(root.getChild(index))
        return result
    }
}
