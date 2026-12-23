package com.coder.agents.ui

import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class DeploymentIconFilterTest {
    private val darkMonochrome = "grayscale(100%) contrast(0%) brightness(250%)"
    private val lightMonochrome = "grayscale(100%) contrast(0%) brightness(40%)"
    private val invert = "invert(1) hue-rotate(180deg)"

    @Test fun `builtin icons use the pin's modes in both themes`() {
        assertEquals(darkMonochrome, "/icon/widgets.svg".icon(dark = true))
        assertEquals(lightMonochrome, "/icon/widgets.svg".icon(dark = false))
        assertEquals(invert, "/icon/github-copilot.svg".icon(dark = false))
        assertEquals(invert, "/icon/copyparty.svg".icon(dark = true))
        assertNull("/icon/github-copilot.svg".icon(dark = true))
        assertNull("/icon/copyparty.svg".icon(dark = false))
    }

    @Test fun `aws builtin icons tune brightness only for the inverted theme`() {
        assertEquals("$invert brightness(1.5)", "/icon/aws.svg".icon(dark = false))
        assertEquals("$invert brightness(1.5)", "/icon/aws.png".icon(dark = false))
        assertNull("/icon/aws.svg".icon(dark = true))
        assertNull("/icon/aws.png".icon(dark = true))
    }

    @Test fun `explicit query overrides the builtin map`() {
        assertEquals(darkMonochrome, "/icon/widgets.svg?".icon(dark = true))
        assertNull("/icon/widgets.svg?v=1".icon(dark = true))
        assertNull("/icon/widgets.svg?fullcolor".icon(dark = true))
        assertNull("/icon/widgets.svg?fullcolor".icon(dark = false))
        assertEquals(darkMonochrome, "/icon/github-copilot.svg?monochrome".icon(dark = true))
    }

    @Test fun `mode precedence is monochrome then whiteWithColor then blackWithColor`() {
        assertEquals(darkMonochrome, "/icon/any.svg?monochrome&blackWithColor".icon(dark = true))
        assertNull("/icon/any.svg?whiteWithColor&blackWithColor&brightness=1.5".icon(dark = true))
        assertEquals("$invert brightness(1.5)", "/icon/any.svg?whiteWithColor&blackWithColor&brightness=1.5".icon(dark = false))
    }

    @Test fun `brightness keeps the first occurrence and draws valid values verbatim`() {
        assertEquals("$invert brightness(1.5)", "/icon/any.svg?blackWithColor&brightness=1.5&brightness=9".icon(dark = true))
        assertEquals("$invert brightness(150%)", "/icon/any.svg?whiteWithColor&brightness=150%".icon(dark = false))
        assertEquals(darkMonochrome, "/icon/any.svg?monochrome&brightness=1.5".icon(dark = true))
    }

    @Test fun `malformed brightness is ignored`() {
        for (value in listOf("1)%20blur(2px", "1.5.5", "-1", ".5", "1_5", " ", "1e3", "1%0A", "２")) {
            assertEquals(invert, "/icon/any.svg?blackWithColor&brightness=$value".icon(dark = true))
        }
    }

    @Test fun `empty brightness value is ignored`() {
        assertEquals(invert, "/icon/any.svg?blackWithColor&brightness=".icon(dark = true))
        assertEquals(invert, "/icon/any.svg?blackWithColor&brightness".icon(dark = true))
        assertEquals(invert, "/icon/any.svg?blackWithColor&brightness&brightness=1.5".icon(dark = true))
    }

    @Test fun `unrecognized or empty queries draw the icon as it is`() {
        assertNull("/icon/any.svg?unknown".icon(dark = true))
        assertNull("/icon/any.svg?&".icon(dark = false))
        assertNull("/icon/any.svg".icon(dark = true))
        assertNull("/icon/not-a-builtin.svg".icon(dark = false))
    }

    @Test fun `another host's icon follows its query but never the builtin map`() {
        val icon = "https://cdn.example.net/icon/widgets.svg".toHttpUrl()
        assertNull(deploymentIconFilter(icon, true, origin))
        assertEquals(darkMonochrome, deploymentIconFilter(icon.newBuilder().query("monochrome").build(), true, origin))
        assertNull(deploymentIconFilter("https://coder.example.com:8443/icon/widgets.svg".toHttpUrl(), true, origin))
    }

    private val origin = "https://coder.example.com".toHttpUrl()

    private fun String.icon(dark: Boolean): String? = deploymentIconFilter("https://coder.example.com$this".toHttpUrl(), dark, origin)
}
