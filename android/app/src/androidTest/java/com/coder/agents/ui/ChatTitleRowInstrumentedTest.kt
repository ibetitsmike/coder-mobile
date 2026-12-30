package com.coder.agents.ui

import android.app.Activity
import android.content.Intent
import android.graphics.Rect
import android.os.SystemClock
import android.provider.Settings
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
        val title = awaitLargeTitle("Platform API")
        val titleBounds = bounds(title)
        click(title)
        val first = await("All chats menu item") {
            find(instrumentation.targetContext.getString(R.string.toolbar_all_chats))
        }
        val firstBounds = bounds(first)
        val density = instrumentation.targetContext.resources.displayMetrics.density
        assertTrue((firstBounds.top - titleBounds.bottom) / density < 80)
        await("Manage projects menu item") {
            find(instrumentation.targetContext.getString(R.string.scope_manage_projects))
        }
    }

    @Test fun largeTitleIsClearlyTallerThanSmallTitle() {
        launch(project = "Platform API", heightDp = 480)
        val largeBounds = bounds(awaitLargeTitle("Platform API"))
        scrollForward()
        val smallBounds = bounds(awaitSmallTitle("Platform API"))
        val density = instrumentation.targetContext.resources.displayMetrics.density
        assertTrue(largeBounds.height() / density >= smallBounds.height() / density * 1.5f)
    }

    @Test fun smallTitleOpensTheMenuAndRingsLeaveSemanticsAfterScrolling() {
        launch(project = "Platform API", rings = 2, heightDp = 480)
        scrollForward()
        awaitSmallTitle("Platform API")
        val spend = instrumentation.targetContext.getString(R.string.usage_ai_spend_title)
        val quota = instrumentation.targetContext.getString(R.string.usage_quota_title)
        await("usage rings to leave the title bar") {
            if (find(spend) == null && find(quota) == null) true else null
        }
        assertNull(find(spend))
        assertNull(find(quota))
        click(awaitSmallTitle("Platform API"))
        await("Manage projects menu item") {
            find(instrumentation.targetContext.getString(R.string.scope_manage_projects))
        }
        await("Project settings menu item") {
            find(instrumentation.targetContext.getString(R.string.scope_project_settings))
        }
    }

    @Test fun smallTitleWithoutProjectOmitsProjectSettings() {
        launch(heightDp = 480)
        scrollForward()
        val allChats = instrumentation.targetContext.getString(R.string.toolbar_all_chats)
        awaitSmallTitle(allChats)
        click(awaitSmallTitle(allChats))
        await("Manage projects menu item") {
            find(instrumentation.targetContext.getString(R.string.scope_manage_projects))
        }
        assertNull(find(instrumentation.targetContext.getString(R.string.scope_project_settings)))
    }

    @Test fun longProjectNameKeepsBarActionsInsideANarrowWindow() {
        for (scale in listOf(1.3f, 2.0f)) {
            setFontScale(scale)
            launch(project = "x".repeat(80), narrow = true)
            val root = await("active window") { automation.rootInActiveWindow }
            val window = bounds(root)
            for (label in listOf(
                instrumentation.targetContext.getString(R.string.toolbar_search),
                instrumentation.targetContext.getString(R.string.filter_agents),
                instrumentation.targetContext.getString(R.string.settings_notifications),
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

    private fun launch(
        project: String? = null,
        rings: Int = 0,
        narrow: Boolean = false,
        heightDp: Int = 915,
    ) {
        activity?.finish()
        instrumentation.waitForIdleSync()
        val intent = Intent(instrumentation.targetContext, DesignActivity::class.java)
            .putExtra("CoderScreen", "04-chats")
            .putExtra("rings", rings.toString())
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        project?.let { intent.putExtra("project", it) }
        val launched = instrumentation.startActivitySync(intent)
        activity = launched
        if (narrow || heightDp != 915) instrumentation.runOnMainSync {
            val density = launched.resources.displayMetrics.density
            launched.window.setLayout((412 * density).toInt(), (heightDp * density).toInt())
        }
        instrumentation.waitForIdleSync()
        await("chat screen") {
            find(instrumentation.targetContext.getString(R.string.toolbar_search))
        }
    }

    private fun setFontScale(scale: Float) {
        val output = automation.executeShellCommand("settings put system font_scale $scale")
        output.use { descriptor ->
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

    private fun awaitLargeTitle(text: String): AccessibilityNodeInfo = await("large title $text below the title bar") {
        val barBottom = titleBarBottom() ?: return@await null
        nodes(text).firstOrNull { node ->
            val titleBounds = bounds(node)
            titleBounds.height() > 0 && titleBounds.top >= barBottom
        }
    }

    private fun awaitSmallTitle(text: String): AccessibilityNodeInfo = await("small title $text in the title bar") {
        val barBottom = titleBarBottom() ?: return@await null
        nodes(text).firstOrNull { node ->
            val titleBounds = bounds(node)
            titleBounds.height() > 0 && titleBounds.bottom <= barBottom
        }
    }

    private fun titleBarBottom(): Int? {
        val search = find(instrumentation.targetContext.getString(R.string.toolbar_search)) ?: return null
        val button = generateSequence(search) { it.parent }.firstOrNull { it.isClickable } ?: search
        return bounds(button).bottom
    }

    private fun click(node: AccessibilityNodeInfo) {
        val clickable = generateSequence(node) { it.parent }.firstOrNull { it.isClickable } ?: node
        assertTrue(clickable.performAction(AccessibilityNodeInfo.ACTION_CLICK))
        instrumentation.waitForIdleSync()
    }

    private fun scrollForward() {
        val scrollable = await("scrollable chat list") {
            flatten(automation.rootInActiveWindow).firstOrNull { it.isScrollable }
        }
        assertTrue(scrollable.performAction(AccessibilityNodeInfo.ACTION_SCROLL_FORWARD))
        instrumentation.waitForIdleSync()
    }

    private fun find(text: String): AccessibilityNodeInfo? = nodes(text).firstOrNull()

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
