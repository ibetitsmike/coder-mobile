package com.coder.agents.conversation

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import okhttp3.HttpUrl.Companion.toHttpUrl

class BareLinksTest {
    private fun urls(text: String) = bareLinks(text).map { it.url.toString() }
    private fun ranges(text: String) = bareLinks(text).map { it.start to it.end }

    private fun span(text: String, part: String) = text.indexOf(part) to text.indexOf(part) + part.length

    @Test fun `exact ranges match the source with start inclusive and end exclusive`() {
        val text = "see https://example.com/a?b=1 now"
        val url = "https://example.com/a?b=1"
        assertEquals(listOf(span(text, url)), ranges(text))
        assertEquals(listOf(url), urls(text))
    }

    @Test fun `punctuation after the url stays out of the link`() {
        val text = "open https://example.com/x, then (https://example.com/y) done."
        assertEquals(listOf("https://example.com/x", "https://example.com/y"), urls(text))
        assertEquals(listOf(span(text, "https://example.com/x"), span(text, "https://example.com/y")), ranges(text))
    }

    @Test fun `a repeated url is found twice`() {
        val text = "https://a.example.io/x one https://a.example.io/x two"
        val url = "https://a.example.io/x"
        assertEquals(listOf(span(text, url), text.indexOf(url, 1) to text.indexOf(url, 1) + url.length), ranges(text))
        assertEquals(listOf(url, url), urls(text))
    }

    @Test fun `unicode before a url does not shift the offsets`() {
        val text = "先看 🌎 https://example.com/独 then"
        val url = "https://example.com/独"
        val links = bareLinks(text)
        assertEquals(1, links.size)
        assertEquals(text.indexOf(url), links[0].start)
        assertEquals(text.indexOf(url) + url.length, links[0].end)
        assertEquals(url, text.substring(links[0].start, links[0].end))
    }

    @Test fun `localhost port url is kept and www gets the http prefix`() {
        assertEquals(listOf("http://localhost:3000/health"), urls("try http://localhost:3000/health"))
        assertEquals(listOf("http://www.example.dev/page"), urls("at www.example.dev/page ok"))
        val text = "at www.example.dev/page ok"
        assertEquals(listOf(span(text, "www.example.dev/page")), ranges(text))
    }

    @Test fun `mixed case www prefixes link like on web`() {
        val upper = "see WWW.EXAMPLE.COM/page now"
        assertEquals(listOf(span(upper, "WWW.EXAMPLE.COM/page")), ranges(upper))
        assertEquals(listOf("http://www.example.com/page"), urls(upper))
        val mixed = "(Www.Example.Com)"
        assertEquals(listOf(span(mixed, "Www.Example.Com")), ranges(mixed))
        assertEquals(listOf("http://www.example.com/"), urls(mixed))
        assertEquals(listOf("http://www.example.com/"), urls("WWW.example.com."))
        assertTrue(bareLinks("awww.example.com").isEmpty())
        assertTrue(bareLinks("wwww.example.com").isEmpty())
    }

    @Test fun `underscores in the final two host labels stay plain text`() {
        assertTrue(bareLinks("try www.a_b.com or https://a_b.com:8080/p today").isEmpty())
        val early = "open https://a_b.example.com/x now"
        assertEquals(listOf(span(early, "https://a_b.example.com/x")), ranges(early))
        assertEquals(listOf("https://a_b.example.com/x"), urls(early))
        assertEquals(listOf("http://www.a_b.example.com/"), urls("see www.a_b.example.com"))
        assertEquals(listOf("https://example.com/a_b/c"), urls("path https://example.com/a_b/c ok"))
        assertEquals(listOf("https://example.com/?a_b=1"), urls("query https://example.com/?a_b=1 ?"))
    }

    @Test fun `a nested url in the query does not change the host under test`() {
        val text = "www.example.org/path?ref=https://a_b.org x"
        assertEquals(listOf(span(text, "www.example.org/path?ref=https://a_b.org")), ranges(text))
        assertEquals(listOf("http://www.example.org/path?ref=https://a_b.org"), urls(text))
        assertTrue(bareLinks("x www.a_b.org/path?ref=https://example.org y").isEmpty())
    }

    @Test fun `a trailing DNS dot does not count as a label`() {
        assertTrue(bareLinks("https://a_b.com./path").isEmpty())
        assertEquals(listOf("https://example.com./path"), urls("x https://example.com./path y"))
    }

    @Test fun `a trailing _ tilde or asterisk run stays out of the link like on web`() {
        val text = "x https://example.com_ y"
        assertEquals(listOf(span(text, "https://example.com")), ranges(text))
        assertEquals(listOf("https://example.com/"), urls(text))
        assertEquals(listOf("https://example.com/a"), urls("x https://example.com/a~ y"))
        assertEquals(listOf("https://example.com/a"), urls("x https://example.com/a* y"))
        assertTrue(bareLinks("x https://a_b.com_ y").isEmpty())
        assertTrue(bareLinks("x https://example.com_a y").isEmpty())
        assertTrue(bareLinks("x www.example_com.org y").isEmpty())
    }

    @Test fun `an email address stays plain text`() {
        assertTrue(bareLinks("mail me at person@example.com or person@www.example.com today").isEmpty())
    }

    @Test fun `userinfo and non web schemes are not links`() {
        assertTrue(bareLinks("https://user:pass@example.com/x").isEmpty())
        assertTrue(bareLinks("ftp://files.example.com/pub").isEmpty())
        assertTrue(bareLinks("file:///etc/hosts").isEmpty())
    }

    @Test fun `plain text without a scheme or www is empty`() {
        assertTrue(bareLinks("nothing linkable here").isEmpty())
        assertTrue(bareLinks("").isEmpty())
    }

    @Test fun `an emoji joiner in a label does not ask`() {
        val destination = "https://example.org/x".toHttpUrl()
        assertFalse(misleadingLabel("\ud83d\udc68\u200d\ud83d\udc69", destination))
        assertTrue(misleadingLabel("ad\u200dmin", destination))
    }

    @Test fun `a non joiner asks except in a script that needs it`() {
        val destination = "https://example.org/x".toHttpUrl()
        val cases = listOf(
            "\u0645\u06cc\u200c\u062e\u0648\u0627\u0647\u0645" to false,
            "ad\u200cmin" to true,
            "git\u200chub.com" to true,
            "github\u200c.com" to true,
            "github.com\u200c" to true,
            "https://git\u200chub.com" to true,
            "exam\u200cple.org" to true,
        )
        assertEquals(
            cases,
            cases.map { (label, _) -> label to misleadingLabel(label, destination) },
        )
    }

    @Test fun `labels that only name files code or the destination stay ordinary`() {
        val destination = "https://example.org/x".toHttpUrl()
        val labels = listOf(
            "README.md", "main.rs", "setup.py", "install.sh", "Node.js", "ASP.NET", "v1.2.3", "1.2.3.4",
            "React.memo", "asyncio.gather", "Object.is", "docs/index.html", "config.in", "the docs", "",
            "README.md.", "(main.rs)", "https://example.org.",
        )
        for (label in labels) assertFalse(label, misleadingLabel(label, destination))
        for (label in listOf("https://example.org", "www.example.org", "example.org/other")) {
            assertFalse(label, misleadingLabel(label, destination))
        }
        val local = "http://localhost:3000/a".toHttpUrl()
        assertFalse(misleadingLabel("http://localhost:3000", local))
    }

    @Test fun `labels that name another address or hide text ask first`() {
        val destination = "https://example.org/x".toHttpUrl()
        val labels = listOf(
            "https://github.com/a", "github.com", "github.com/a/b", "GitHub.com", "see https://github.com now",
            "www.github.com", "docs.example.org", "github.com.", "(github.com)", "github.com,", "“github.com”",
            "https://name@github.com", "https://name@example.org", "https://", "HTTP://name@example.org",
            "\ufeffgithub.com", "\ufeffdocs",
        )
        for (label in labels) assertTrue(label, misleadingLabel(label, destination))
        assertTrue(misleadingLabel("the \u202Edocs", destination))
    }

    @Test fun `saved deployment hosts make their bare domains ask first`() {
        val destination = "https://example.org/x".toHttpUrl()
        val known = setOf("coder.internal")
        assertTrue(misleadingLabel("coder.internal", destination, known))
        assertFalse(misleadingLabel("coder.internal", destination))
        assertFalse(misleadingLabel("coder.internal", "https://coder.internal/x".toHttpUrl(), known))
        assertFalse(misleadingLabel("coder.internal", "https://www.coder.internal/x".toHttpUrl(), known))
        assertTrue(misleadingLabel("Coder.Internal", destination, known))
        assertTrue(misleadingLabel("coder.internal", destination, setOf("WWW.CODER.INTERNAL")))
        assertFalse(misleadingLabel("coder", destination, setOf("coder")))
        assertFalse(misleadingLabel("README.md", destination, known))
    }
}
