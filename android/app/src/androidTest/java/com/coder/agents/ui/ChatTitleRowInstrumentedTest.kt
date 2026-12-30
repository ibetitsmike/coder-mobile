package com.coder.agents.ui

import android.app.Activity
import android.content.Intent
import android.graphics.Rect
import android.provider.Settings
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.platform.app.InstrumentationRegistry
import com.coder.agents.DesignActivity
import com.coder.agents.R
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class ChatTitleRowInstrumentedTest {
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

    @Test fun largeTitleOpensTheScopeMenu() {
        launch(project = "Platform API")
        val titleBounds = Rect()
        requireNotNull(find("Platform API")).getBoundsInScreen(titleBounds)
        click("Platform API")
        val firstBounds = Rect()
        requireNotNull(find(instrumentation.targetContext.getString(R.string.toolbar_all_chats)))
            .getBoundsInScreen(firstBounds)
        val density = instrumentation.targetContext.resources.displayMetrics.density
        assertTrue((firstBounds.top - titleBounds.bottom) / density < 80)
        assertNotNull(find(instrumentation.targetContext.getString(R.string.scope_manage_projects)))
    }

    @Test fun largeTitleChevronIsSquare() {
        launch(project = "Platform API")
        val bounds = Rect()
        requireNotNull(findTag("scope-chevron")).getBoundsInScreen(bounds)
        assertEquals(bounds.width(), bounds.height())
    }

    @Test fun smallTitleOpensTheMenuAndRingsLeaveSemanticsAfterScrolling() {
        launch(project = "Platform API", rings = 2)
        scrollForward()
        assertNotNull(find("Platform API"))
        assertNull(find(instrumentation.targetContext.getString(R.string.usage_ai_spend_title)))
        assertNull(find(instrumentation.targetContext.getString(R.string.usage_quota_title)))
        click("Platform API")
        assertNotNull(find(instrumentation.targetContext.getString(R.string.scope_manage_projects)))
        assertNotNull(find(instrumentation.targetContext.getString(R.string.scope_project_settings)))
    }

    @Test fun smallTitleWithoutProjectOmitsProjectSettings() {
        launch()
        scrollForward()
        click(instrumentation.targetContext.getString(R.string.toolbar_all_chats))
        assertNull(find(instrumentation.targetContext.getString(R.string.scope_project_settings)))
    }

    @Test fun longProjectNameKeepsBarActionsInsideANarrowWindow() {
        for (scale in listOf(1.3f, 2.0f)) {
            setFontScale(scale)
            launch(project = "x".repeat(80), narrow = true)
            val root = requireNotNull(automation.rootInActiveWindow)
            val window = Rect()
            root.getBoundsInScreen(window)
            for (label in listOf(
                instrumentation.targetContext.getString(R.string.toolbar_search),
                instrumentation.targetContext.getString(R.string.filter_agents),
                instrumentation.targetContext.getString(R.string.settings_notifications),
            )) {
                val node = requireNotNull(find(label))
                val bounds = Rect()
                node.getBoundsInScreen(bounds)
                assertTrue(bounds.left >= window.left && bounds.right <= window.right)
            }
            activity?.finish()
            activity = null
            instrumentation.waitForIdleSync()
        }
    }

    private fun launch(project: String? = null, rings: Int = 0, narrow: Boolean = false) {
        activity?.finish()
        instrumentation.waitForIdleSync()
        val intent = Intent(instrumentation.targetContext, DesignActivity::class.java)
            .putExtra("CoderScreen", "04-chats")
            .putExtra("rings", rings.toString())
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        project?.let { intent.putExtra("project", it) }
        val launched = instrumentation.startActivitySync(intent)
        activity = launched
        if (narrow) instrumentation.runOnMainSync {
            val density = launched.resources.displayMetrics.density
            launched.window.setLayout((412 * density).toInt(), (915 * density).toInt())
        }
        instrumentation.waitForIdleSync()
    }

    private fun setFontScale(scale: Float) {
        automation.executeShellCommand("settings put system font_scale $scale")
    }

    private fun find(text: String): AccessibilityNodeInfo? = flatten(automation.rootInActiveWindow)
        .firstOrNull { node ->
            node.text?.toString()?.contains(text) == true ||
                node.contentDescription?.toString()?.contains(text) == true
        }

    private fun findTag(tag: String): AccessibilityNodeInfo? = flatten(automation.rootInActiveWindow)
        .firstOrNull { node ->
            node.extras.getCharSequence("androidx.compose.ui.semantics.testTag")?.toString() == tag
        }

    private fun click(text: String) {
        val node = find(text) ?: throw AssertionError("Missing accessibility node: $text")
        val clickable = generateSequence(node) { it.parent }.firstOrNull { it.isClickable } ?: node
        assertTrue(clickable.performAction(AccessibilityNodeInfo.ACTION_CLICK))
        instrumentation.waitForIdleSync()
    }

    private fun scrollForward() {
        val scrollable = flatten(automation.rootInActiveWindow).firstOrNull { it.isScrollable }
            ?: throw AssertionError("Missing scrollable chat list")
        assertTrue(scrollable.performAction(AccessibilityNodeInfo.ACTION_SCROLL_FORWARD))
        instrumentation.waitForIdleSync()
    }

    private fun flatten(root: AccessibilityNodeInfo?): List<AccessibilityNodeInfo> {
        if (root == null) return emptyList()
        val result = mutableListOf(root)
        for (index in 0 until root.childCount) result += flatten(root.getChild(index))
        return result
    }
}
