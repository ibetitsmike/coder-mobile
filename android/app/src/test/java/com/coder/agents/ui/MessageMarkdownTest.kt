package com.coder.agents.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import com.coder.agents.conversation.PortForwardHost
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class MessageMarkdownTest {
    private fun prose(source: String, code: SpanStyle = SpanStyle()) =
        formatMarkdown(source, code, Color.Blue).single().text

    @Test fun `code blocks split prose without losing adjacent styles and marker order`() {
        val source = "**first**\n\n```Kotlin title\n  <tag>\n\n```\n\n    second\n\n- [ ] *after*"
        val parts = formatMarkdown(source, SpanStyle(), Color.Blue)
        assertEquals(listOf("first", "  <tag>", "second", "[ ] after"), parts.map { it.text.text })
        assertEquals(listOf(null, "Kotlin", "text", null), parts.map { it.language })
        assertEquals(FontWeight.SemiBold, parts.first().text.spanStyles.single().item.fontWeight)
        assertEquals(FontStyle.Italic, parts.last().text.spanStyles.single().item.fontStyle)
        assertEquals("[ ]", parts.last().text.getStringAnnotations(0, parts.last().text.length).single().item)
    }

    @Test fun `code in a list and a quote keeps source but not container syntax`() {
        val source = "3. A\n\n   ```js\n   first\n   ```\n4. B\n\n> C\n>\n>     second\n\nD"
        val parts = formatMarkdown(source, SpanStyle(), Color.Blue)
        assertEquals(listOf("3. A", "first", "4. B\n\n│ C", "second", "D"), parts.map { it.text.text })
        assertEquals(listOf(null, "js", null, "text", null), parts.map { it.language })
    }

    @Test fun `only nonblank block contents get copy controls`() {
        val parts = formatMarkdown("`inline`\n\n```\n  \n```\n\n~~~text\npartial", SpanStyle(), Color.Blue)
        assertEquals(listOf(null, "text"), parts.map { it.language })
        assertEquals("inline\n\n  ", parts.first().text.text)
        assertEquals("partial", parts.last().text.text)
    }

    @Test fun `read only tasks replace bullets but not adjacent list numbering or inline styling`() {
        val rendered = prose("3. [X] **Build**\n4. [ ] Verify\n5. Ship")
        assertEquals("[x] Build\n[ ] Verify\n5. Ship", rendered.text)
        assertEquals(listOf("[x]", "[ ]"), rendered.getStringAnnotations(0, rendered.length).map { it.item })
        val bold = rendered.spanStyles.single()
        assertEquals("Build", rendered.text.substring(bold.start, bold.end))
        assertEquals(FontWeight.SemiBold, bold.item.fontWeight)
    }

    @Test fun `nested task lists stay indented without moving following siblings`() {
        val rendered = prose("- parent\n  - [ ] child\n    - [x] done\n- end")
        assertEquals("• parent\n\u2003[ ] child\n\u2003\u2003[x] done\n• end", rendered.text)
    }

    @Test fun `task marker recognition verifies raw source rather than decoded text`() {
        val source = "- \\[x] text\n- &#91;X] entity\n- [x]&#32;not a task\n\n> - [X] &#65;"
        val rendered = prose(source)
        assertEquals("• [x] text\n• [X] entity\n• [x] not a task\n\n│ [x] A", rendered.text)
        assertEquals(listOf("[x]"), rendered.getStringAnnotations(0, rendered.length).map { it.item })
    }

    @Test fun `task syntax in code or a link does not create a checkbox`() {
        val rendered = prose("- `[x] literal`\n- [x](https://example.com) link\n- plain [ ] text")
        assertEquals("• [x] literal\n• x link\n• plain [ ] text", rendered.text)
        assertEquals(0, rendered.getStringAnnotations(0, rendered.length).size)
        assertEquals(1, rendered.getLinkAnnotations(0, rendered.length).size)
    }

    @Test fun `native text styles render lists and preserve code and literal html`() {
        val code = SpanStyle(fontFamily = FontFamily.Monospace)
        val rendered = prose("**one**\n\n3. `two`\n4. *three*\n\n<div>raw</div>", code)
        assertEquals("one\n\n3. two\n4. three\n\n<div>raw</div>", rendered.text)
        assertEquals(listOf("one" to SpanStyle(fontWeight = FontWeight.SemiBold), "two" to code,
            "three" to SpanStyle(fontStyle = FontStyle.Italic)),
            rendered.spanStyles.map { rendered.text.substring(it.start, it.end) to it.item })
    }

    @Test fun `only an open fence during a stream defers diagram rendering`() {
        val body = "flowchart LR\n  A --> B"
        val partial = "````mermaid\n$body\n```"
        fun diagram(source: String, streaming: Boolean) =
            formatMarkdown(source, SpanStyle(), Color.Blue, streaming = streaming).single()
        val pending = MarkdownSection(AnnotatedString("$body\n```"), "mermaid", incomplete = true)
        assertEquals(pending, diagram(partial, true))
        assertEquals(pending.copy(incomplete = false), diagram(partial, false))
        assertEquals(MarkdownSection(AnnotatedString(body), "mermaid"), diagram("$partial`", true))
        val two = "~~~mermaid\n$body\n~~~\n\n~~~mermaid\n$body"
        assertEquals(listOf(false, true), formatMarkdown(two, SpanStyle(), Color.Blue, streaming = true).map { it.incomplete })
    }

    @Test fun `diagrams over the preview budget still have their code for reading and copying`() {
        val source = List(5) { "```mermaid\ngraph LR\nA --> B$it\n```" }.joinToString("\n\n")
        val parts = formatMarkdown(source, SpanStyle(), Color.Blue)
        assertEquals(List(4) { "mermaid" } + "text", parts.map { it.language })
        assertEquals("graph LR\nA --> B4", parts.last().text.text)
    }

    @Test fun `incomplete link markers render the label but never launch a URL`() {
        val text = prose("[https://example.org](streamdown:incomplete-link)")
        assertEquals("https://example.org", text.text)
        assertTrue(text.getLinkAnnotations(0, text.length).isEmpty())
    }

    @Test fun `bare web addresses retain punctuation and style while routing workspace ports`() {
        val host = PortForwardHost("*.apps.example.com", "worker", "lab", "owner")
        val input = "See **www.example.com** or (http://localhost:3000/a_(b)?q=4)."
        val text = formatMarkdown(input, SpanStyle(), Color.Blue, host).single().text
        assertEquals(input.replace("**", ""), text.text)
        val links = text.getLinkAnnotations(0, text.length)
        assertEquals(listOf("www.example.com", "http://localhost:3000/a_(b)?q=4"), links.map { text.text.substring(it.start, it.end) })
        assertEquals(listOf("http://www.example.com/", "https://3000--worker--lab--owner.apps.example.com/a_(b)?q=4"),
            links.map { (it.item as LinkAnnotation.Url).url })
        assertEquals(FontWeight.SemiBold, text.spanStyles.single().item.fontWeight)
    }

    @Test fun `bare URLs never nest inside existing links, code, image descriptions or unfinished destinations`() {
        val text = prose("[https://label.example.com](https://example.com) `https://code.example.com` " +
            "[**www.blocked.example.com**](intent:local) [unfinished](https://example.com/partial")
        val link = text.getLinkAnnotations(0, text.length).single()
        assertEquals("https://example.com/", (link.item as LinkAnnotation.Url).url)
        assertEquals("https://label.example.com", text.text.substring(link.start, link.end))
        val image = formatMarkdown("![www.example.com](/a.png)", SpanStyle(), Color.Blue).single()
        assertEquals(AnnotatedString("www.example.com"), image.text)
    }

    @Test fun `workspace forwarding changes link destinations not prose or code`() {
        val host = PortForwardHost("*.apps.example.com", "worker", "lab", "owner")
        val source = "[open](https://localhost:3000/a%20b?k=x%26y#old) `http://localhost` [stay](https://example.com/)"
        fun links(forward: PortForwardHost?): List<String> {
            val text = formatMarkdown(source, SpanStyle(), Color.Blue, forward).single().text
            assertEquals("open http://localhost stay", text.text)
            return text.getLinkAnnotations(0, text.length).map { (it.item as LinkAnnotation.Url).url }
        }
        assertEquals(listOf("https://localhost:3000/a%20b?k=x%26y#old", "https://example.com/"), links(null))
        assertEquals(listOf("https://3000s--worker--lab--owner.apps.example.com/a%20b?k=x%26y", "https://example.com/"), links(host))
        assertEquals(listOf("https://example.com/"), links(host.copy(wildcard = "bad/*")))
    }

    @Test fun `mixed case bare addresses keep the typed label and a case sensitive destination`() {
        val text = prose("Docs at WWW.Example.COM/Docs?Q=K, done")
        assertEquals("Docs at WWW.Example.COM/Docs?Q=K, done", text.text)
        val link = text.getLinkAnnotations(0, text.length).single()
        assertEquals("WWW.Example.COM/Docs?Q=K", text.text.substring(link.start, link.end))
        assertEquals("http://www.example.com/Docs?Q=K", (link.item as LinkAnnotation.Url).url)
        val scheme = prose("Open HTTPS://X.COM/Y now")
        val upper = scheme.getLinkAnnotations(0, scheme.length).single()
        assertEquals("HTTPS://X.COM/Y", scheme.text.substring(upper.start, upper.end))
        assertEquals("https://x.com/Y", (upper.item as LinkAnnotation.Url).url)
    }

    @Test fun `emphasis and a unicode symbol prefix keep the typed label around a bare address`() {
        val bold = prose("**Docs at WWW.Example.COM/docs**.")
        assertEquals("Docs at WWW.Example.COM/docs.", bold.text)
        val styled = bold.getLinkAnnotations(0, bold.length).single()
        assertEquals("WWW.Example.COM/docs", bold.text.substring(styled.start, styled.end))
        assertEquals("http://www.example.com/docs", (styled.item as LinkAnnotation.Url).url)
        val emphasis = bold.spanStyles.single()
        assertEquals("Docs at WWW.Example.COM/docs", bold.text.substring(emphasis.start, emphasis.end))
        val arrow = prose("→WWW.Example.COM, done")
        assertEquals("→WWW.Example.COM, done", arrow.text)
        val bare = arrow.getLinkAnnotations(0, arrow.length).single()
        assertEquals(1, bare.start)
        assertEquals("WWW.Example.COM", arrow.text.substring(bare.start, bare.end))
        assertEquals("http://www.example.com/", (bare.item as LinkAnnotation.Url).url)
    }

    @Test fun `underscore hosts stay inert while deeper labels and path underscores keep linking`() {
        val inert = prose("Not www.a_b.com or https://a_b.com here")
        assertEquals("Not www.a_b.com or https://a_b.com here", inert.text)
        assertTrue(inert.getLinkAnnotations(0, inert.length).isEmpty())
        val kept = prose("Try https://a_b.c.com and https://x.com/a_b*c link")
        val links = kept.getLinkAnnotations(0, kept.length)
        assertEquals(listOf("https://a_b.c.com", "https://x.com/a_b*c"), links.map { kept.text.substring(it.start, it.end) })
        assertEquals(listOf("https://a_b.c.com/", "https://x.com/a_b*c"), links.map { (it.item as LinkAnnotation.Url).url })
    }

    @Test fun `trailing underscore tilde and star markers leave the bare link`() {
        val source = "Docs at www.example.com_, done; WWW.Example.COM~ too; www.example.com* as well"
        val text = prose(source)
        assertEquals(source, text.text)
        val links = text.getLinkAnnotations(0, text.length)
        assertEquals(listOf("www.example.com", "WWW.Example.COM", "www.example.com"),
            links.map { text.text.substring(it.start, it.end) })
        assertEquals(List(3) { "http://www.example.com/" }, links.map { (it.item as LinkAnnotation.Url).url })
    }

    @Test fun `code and email spans stay inert around bare addresses`() {
        val guarded = prose("Code `WWW.Example.COM` plus person@www.example.com stay")
        assertEquals("Code WWW.Example.COM plus person@www.example.com stay", guarded.text)
        assertTrue(guarded.getLinkAnnotations(0, guarded.length).isEmpty())
        val neighbors = prose("Email first a@b.com then WWW.c.io both")
        val link = neighbors.getLinkAnnotations(0, neighbors.length).single()
        assertEquals("WWW.c.io", neighbors.text.substring(link.start, link.end))
        assertEquals("http://www.c.io/", (link.item as LinkAnnotation.Url).url)
    }

    @Test fun `incomplete or invalid bare addresses never activate`() {
        val source = "WWW alone, https:// alone, ahttp://x.com and user@example.co1 stay"
        val text = prose(source)
        assertEquals(source, text.text)
        assertEquals(0, text.getLinkAnnotations(0, text.length).size)
    }

    @Test fun `only browser links are active and image slots carry unstyled alt text`() {
        val parts = formatMarkdown("[ok](https://example.com) [no](intent:local) ![**image**](https://example.com/i)",
            SpanStyle(), Color.Blue)
        assertEquals(listOf("ok no ", "image"), parts.map { it.text.text })
        assertEquals(listOf(null, "https://example.com/i"), parts.map { it.image })
        assertEquals(1, parts.first().text.getLinkAnnotations(0, parts.first().text.length).size)
        assertEquals(AnnotatedString("image"), parts.last().text)
    }

    @Test fun `images preserve order without following nested links or treating code as markup`() {
        val source = "**A ![![inner](/no)](/outer) B**\n\n![](/empty)\n\n```text\n![c](/code)\n```\n\nC"
        val parts = formatMarkdown(source, SpanStyle(), Color.Blue)
        assertEquals(listOf("A ", "inner", " B", "", "![c](/code)", "C"), parts.map { it.text.text })
        assertEquals(listOf(null, "/outer", null, "/empty", null, null), parts.map { it.image })
        for (index in listOf(0, 2)) assertEquals(FontWeight.SemiBold, parts[index].text.spanStyles.single().item.fontWeight)
    }

    @Test fun `excess image slots leave alt text but no load targets`() {
        val parts = formatMarkdown("![x](/same)".repeat(16) + "![end](/last)", SpanStyle(), Color.Blue)
        assertEquals(16, parts.count { it.image != null })
        assertEquals(MarkdownSection(AnnotatedString("end")), parts.last())
    }

    @Test fun `empty leading cells keep column boundaries at the start of prose`() {
        val rendered = prose("""
            | | b |
            | --- | --- |
            | c | d |
        """.trimIndent())
        assertEquals(" │ b\nc │ d", rendered.text)
    }

    @Test fun `empty leading cells keep column boundaries right after code`() {
        val parts = formatMarkdown("""
            ```kotlin
            val a = 1
            ```

            | | b |
            | --- | --- |
            | c | d |
        """.trimIndent(), SpanStyle(), Color.Blue)
        assertEquals(2, parts.size)
        assertEquals("val a = 1", parts.first().text.text)
        assertEquals("kotlin", parts.first().language)
        assertEquals(" │ b\nc │ d", parts.last().text.text)
    }

    @Test fun `several empty cells keep every column boundary`() {
        val rendered = prose("""
            | | | c |
            | --- | --- | --- |
            | | d | |
        """.trimIndent())
        assertEquals(" │  │ c\n │ d │ ", rendered.text)
        assertEquals(listOf(
            " │  │ c" to SpanStyle(fontWeight = FontWeight.SemiBold),
        ), rendered.spanStyles.map { rendered.text.substring(it.start, it.end) to it.item })
    }

    @Test fun `a wholly empty row keeps the row separator before later cells`() {
        val rendered = prose("""
            | |
            | --- |
            | c |
        """.trimIndent())
        assertEquals("\nc", rendered.text)
    }

    @Test fun `table rows separate cells and retain formatting and references`() {
        val code = SpanStyle(fontFamily = FontFamily.Monospace)
        val rendered = prose("""
            Job | State
            :--- | ---:
            `Build` | ~~old~~
            Test | ok[^1]

            [^1]: Check **logs**.
        """.trimIndent(), code)
        assertEquals("Job │ State\nBuild │ old\nTest │ ok[^1]\n\n[^1]: Check logs.", rendered.text)
        assertEquals(listOf(
            "Job │ State" to SpanStyle(fontWeight = FontWeight.SemiBold),
            "Build" to code,
            "old" to SpanStyle(textDecoration = TextDecoration.LineThrough),
            "logs" to SpanStyle(fontWeight = FontWeight.SemiBold),
        ), rendered.spanStyles.map { rendered.text.substring(it.start, it.end) to it.item })
    }

    @Test fun `missing cells stay separate and nested markup never activates unsafe links`() {
        val parts = formatMarkdown("""
            A | B | C
            --- | --- | ---
            <b>a</b> | | [ok](https://example.com)
            a\|b | ~~[no](intent:local)~~ | ![image](https://example.com/i)
        """.trimIndent(), SpanStyle(), Color.Blue)
        assertEquals("https://example.com/i", parts.last().image)
        val rendered = parts.first().text
        assertEquals("A │ B │ C\n<b>a</b> │  │ ok\na|b │ no │ image", parts.joinToString("") { it.text.text })
        val only = rendered.getLinkAnnotations(0, rendered.length).single()
        assertEquals("ok", rendered.text.substring(only.start, only.end))
    }

    @Test fun `oversized sparse table falls back to literal source without dropping the tail`() {
        val source = "| a".repeat(128) + "|\n" + "| ---".repeat(128) + "|\n" + "| x |\n".repeat(128) + "\nend"
        assertEquals(source, prose(source).text)
    }
}
