package com.coder.agents

import org.junit.Assert.assertEquals
import org.junit.Test

class SupportLinksTest {
    private fun link(name: String, target: String) = """{"name":"$name","target":"$target","icon":"docs"}"""
    private fun decode(vararg links: String) =
        decodeSupportLinks("""{"support_links":[${links.joinToString(",")}]}""").map { it.name to it.url.toString() }
    private val docs = listOf<Pair<String?, String>>(null to "https://coder.com/docs")

    @Test fun `the deployment's links keep their order, and the first of a name counts`() {
        assertEquals(listOf("Wiki" to "https://wiki.example.com/coder", "Chat" to "http://chat.example.com/"),
            decode(link("Wiki", "https://wiki.example.com/coder"), link(" Chat ", "http://chat.example.com"),
                link("Wiki", "https://other.example.com")))
    }

    @Test fun `only web addresses without a sign-in stay`() {
        assertEquals(listOf("Help" to "https://help.example.com/"), decode(
            link("Script", "javascript:alert(1)"), link("App", "intent://scan/#Intent;end"), link("Mail", "mailto:help@example.com"),
            link("File", "file:///etc/hosts"), link("Trick", "https://coder.com@evil.example"), link("", "https://nameless.example.com"),
            "null", link("Help", "https://help.example.com")))
    }

    @Test fun `the docs stand in where no link is left`() {
        assertEquals(docs, decode())
        assertEquals(docs, decode(link("Mail", "mailto:help@example.com")))
        assertEquals(docs, decodeSupportLinks("{}").map { it.name to it.url.toString() })
        assertEquals(docs, decodeSupportLinks("""{"support_links":null}""").map { it.name to it.url.toString() })
    }

    @Test fun `the deployment's own docs come before Coder's`() {
        fun docs(url: String) = decodeSupportLinks("""{"support_links":[],"docs_url":"$url"}""").map { it.url.toString() }
        assertEquals(listOf("https://docs.example.com/coder"), docs("https://docs.example.com/coder"))
        assertEquals(listOf("https://coder.com/docs"), docs(""))
        assertEquals(listOf("https://coder.com/docs"), docs("javascript:alert(1)"))
    }
}
