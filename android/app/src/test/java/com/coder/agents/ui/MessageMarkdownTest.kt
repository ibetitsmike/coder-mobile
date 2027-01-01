package com.coder.agents.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import com.coder.agents.conversation.PortForwardHost
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class MessageMarkdownTest {
    private fun blocks(source: String, preserveBreaks: Boolean = false) =
        formatMarkdown(source, SpanStyle(), Color.Blue, preserveBreaks = preserveBreaks)

    private fun leaves(block: MarkdownBlock): List<MarkdownBlock.Section> = when (block) {
        is MarkdownBlock.Section -> listOf(block)
        is MarkdownBlock.Items -> block.items.flatMap { it.blocks.flatMap(::leaves) }
        is MarkdownBlock.Quote -> block.blocks.flatMap(::leaves)
        is MarkdownBlock.Table -> block.rows.flatten().flatten()
        MarkdownBlock.Rule -> emptyList()
    }

    private fun sections(source: String, code: SpanStyle = SpanStyle(), host: PortForwardHost? = null, streaming: Boolean = false,
        ask: (HttpUrl) -> Unit = {}) = formatMarkdown(source, code, Color.Blue, host, streaming, ask = ask).flatMap(::leaves)

    private fun prose(source: String, code: SpanStyle = SpanStyle(), host: PortForwardHost? = null) =
        sections(source, code, host).single().text

    /** The structure as text: markers, quote bars and cell borders are drawn by the view. */
    private fun outline(blocks: List<MarkdownBlock>): String = blocks.joinToString("\n") { block ->
        when (block) {
            is MarkdownBlock.Section -> block.text.text
            is MarkdownBlock.Items -> block.items.joinToString("\n") { item ->
                val marker = when (item.checked) { true -> "[x]"; false -> "[ ]"; null -> item.marker }
                "$marker ${outline(item.blocks).replace("\n", "\n  ")}"
            }
            is MarkdownBlock.Quote -> outline(block.blocks).prependIndent("> ")
            is MarkdownBlock.Table -> block.rows.joinToString("\n") { row -> row.joinToString(" | ") { outline(it) } }
            MarkdownBlock.Rule -> "---"
        }
    }

    @Test fun `code blocks split prose without losing adjacent styles and marker order`() {
        val source = "**first**\n\n```Kotlin title\n  <tag>\n\n```\n\n    second\n\n- [ ] *after*"
        val parts = sections(source)
        assertEquals(listOf("first", "  <tag>", "second", "after"), parts.map { it.text.text })
        assertEquals(listOf(null, "Kotlin", "text", null), parts.map { it.language })
        assertEquals(FontWeight.SemiBold, parts.first().text.spanStyles.single().item.fontWeight)
        assertEquals(FontStyle.Italic, parts.last().text.spanStyles.single().item.fontStyle)
        assertEquals(false, (blocks(source).last() as MarkdownBlock.Items).items.single().checked)
    }

    @Test fun `code in a list and a quote stays inside them and keeps only its source`() {
        val source = "3. A\n\n   ```js\n   first\n   ```\n4. B\n\n> C\n>\n>     second\n\nD"
        assertEquals("3. A\n  first\n4. B\n> C\n> second\nD", outline(blocks(source)))
        assertEquals(listOf(null, "js", null, null, "text", null), sections(source).map { it.language })
    }

    @Test fun `only nonblank block contents get copy controls`() {
        val parts = sections("`inline`\n\n```\n  \n```\n\n~~~text\npartial")
        assertEquals(listOf(null, null, "text"), parts.map { it.language })
        assertEquals(listOf("inline", "  ", "partial"), parts.map { it.text.text })
    }

    @Test fun `read only tasks replace bullets but not adjacent list numbering or inline styling`() {
        val list = blocks("3. [X] **Build**\n4. [ ] Verify\n5. Ship")
        assertEquals("[x] Build\n[ ] Verify\n5. Ship", outline(list))
        val bold = list.flatMap(::leaves).first().text
        assertEquals("Build", bold.text)
        assertEquals(FontWeight.SemiBold, bold.spanStyles.single().item.fontWeight)
    }

    @Test fun `nested task lists stay indented without moving following siblings`() {
        assertEquals("• parent\n  [ ] child\n    [x] done\n• end",
            outline(blocks("- parent\n  - [ ] child\n    - [x] done\n- end")))
    }

    @Test fun `task marker recognition verifies raw source rather than decoded text`() {
        val source = "- \\[x] text\n- &#91;X] entity\n- [x]&#32;not a task\n\n> - [X] &#65;"
        assertEquals("• [x] text\n• [X] entity\n• [x] not a task\n> [x] A", outline(blocks(source)))
        assertEquals(listOf(null, null, null), (blocks(source).first() as MarkdownBlock.Items).items.map { it.checked })
    }

    @Test fun `task syntax in code or a link does not create a checkbox`() {
        val list = blocks("- `[x] literal`\n- [x](https://example.com) link\n- plain [ ] text")
        assertEquals("• [x] literal\n• x link\n• plain [ ] text", outline(list))
        assertEquals(listOf(null, null, null), (list.single() as MarkdownBlock.Items).items.map { it.checked })
        assertEquals(1, list.flatMap(::leaves).sumOf { it.text.getLinkAnnotations(0, it.text.length).size })
    }

    @Test fun `native text styles render lists and preserve code and literal html`() {
        val code = SpanStyle(fontFamily = FontFamily.Monospace)
        val source = "**one**\n\n3. `two`\n4. *three*\n\n<div>raw</div>"
        assertEquals("one\n3. two\n4. three\n<div>raw</div>", outline(blocks(source)))
        assertEquals(listOf("one" to SpanStyle(fontWeight = FontWeight.SemiBold), "two" to code,
            "three" to SpanStyle(fontStyle = FontStyle.Italic)),
            sections(source, code).flatMap { part -> part.text.spanStyles.map { part.text.text.substring(it.start, it.end) to it.item } })
    }

    @Test fun `only an open fence during a stream defers diagram rendering`() {
        val body = "flowchart LR\n  A --> B"
        val partial = "````mermaid\n$body\n```"
        fun diagram(source: String, streaming: Boolean) =
            sections(source, streaming = streaming).single()
        val pending = MarkdownBlock.Section(AnnotatedString("$body\n```"), "mermaid", incomplete = true)
        assertEquals(pending, diagram(partial, true))
        assertEquals(pending.copy(incomplete = false), diagram(partial, false))
        assertEquals(MarkdownBlock.Section(AnnotatedString(body), "mermaid"), diagram("$partial`", true))
        val two = "~~~mermaid\n$body\n~~~\n\n~~~mermaid\n$body"
        assertEquals(listOf(false, true), sections(two, streaming = true).map { it.incomplete })
    }

    @Test fun `diagrams over the preview budget still have their code for reading and copying`() {
        val source = List(5) { "```mermaid\ngraph LR\nA --> B$it\n```" }.joinToString("\n\n")
        val parts = sections(source)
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
        val text = prose(input, host = host)
        assertEquals(input.replace("**", ""), text.text)
        val links = text.getLinkAnnotations(0, text.length)
        assertEquals(listOf("www.example.com", "http://localhost:3000/a_(b)?q=4"), links.map { text.text.substring(it.start, it.end) })
        assertEquals(listOf("http://www.example.com/", "https://3000--worker--lab--owner.apps.example.com/a_(b)?q=4"),
            links.map { (it.item as LinkAnnotation.Url).url })
        assertEquals(FontWeight.SemiBold, text.spanStyles.single().item.fontWeight)
    }

    @Test fun `bare URLs never nest inside existing links, code, image descriptions or unfinished destinations`() {
        val text = prose("[https://example.com](https://example.com) `https://code.example.com` " +
            "[**www.blocked.example.com**](intent:local) [unfinished](https://example.com/partial")
        val link = text.getLinkAnnotations(0, text.length).single()
        assertEquals("https://example.com/", (link.item as LinkAnnotation.Url).url)
        assertEquals("https://example.com", text.text.substring(link.start, link.end))
        val image = sections("![www.example.com](/a.png)").single()
        assertEquals(AnnotatedString("www.example.com"), image.text)
    }

    @Test fun `workspace forwarding changes link destinations not prose or code`() {
        val host = PortForwardHost("*.apps.example.com", "worker", "lab", "owner")
        val source = "[open](https://localhost:3000/a%20b?k=x%26y#old) `http://localhost` [stay](https://example.com/)"
        fun links(forward: PortForwardHost?): List<String> {
            val text = prose(source, host = forward)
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

    @Test fun `a misleading styled label asks for the destination`() {
        val asked = mutableListOf<HttpUrl>()
        val text = sections("[**github.com**](https://example.org/x)", ask = asked::add).single().text
        val link = text.getLinkAnnotations(0, text.length).single().item
        assertTrue(link is LinkAnnotation.Clickable)
        val clickable = link as LinkAnnotation.Clickable
        assertEquals("github.com", clickable.tag)
        clickable.linkInteractionListener!!.onClick(clickable)
        assertEquals(listOf("https://example.org/x".toHttpUrl()), asked)

        val ordinary = sections("[open](https://example.org/x)", ask = asked::add).single().text
        assertTrue(ordinary.getLinkAnnotations(0, ordinary.length).single().item is LinkAnnotation.Url)
    }

    @Test fun `inline code shows hidden characters without changing prose`() {
        val code = SpanStyle(fontFamily = FontFamily.Monospace)
        for ((source, shown) in listOf(
            "ad\u200bmin" to "ad\ufffdmin", "a\u202eb" to "a\ufffdb",
            "\ufeffmain" to "\ufffdmain", "ad\u200cmin" to "ad\ufffdmin",
        )) {
            val text = sections("`$source`", code).single().text
            assertEquals(shown, text.text)
            assertEquals(source.length, text.length)
            val style = text.spanStyles.single()
            assertEquals(code, style.item)
            assertEquals(0, style.start)
            assertEquals(text.length, style.end)
        }

        val text = prose("before `ad\u200bmin` after a\u202eb", code)
        assertEquals("before ad\ufffdmin after a\u202eb", text.text)
        val style = text.spanStyles.single()
        assertEquals(code, style.item)
        assertEquals("ad\ufffdmin", text.text.substring(style.start, style.end))
    }

    @Test fun `inline code keeps permitted Persian and emoji separators`() {
        val code = SpanStyle(fontFamily = FontFamily.Monospace)
        for (source in listOf("\u0645\u06cc\u200c\u062e\u0648\u0627\u0647\u0645",
            "\ud83d\udc68\u200d\ud83d\udc69\u200d\ud83d\udc67")) {
            assertEquals(source, sections("`$source`", code).single().text.text)
        }
    }

    @Test fun `link safety uses the raw label while inline code shows marks`() {
        val asked = mutableListOf<HttpUrl>()
        val text = sections("[`ad\u200bmin`](https://example.org/x)", ask = asked::add).single().text
        assertEquals("ad\ufffdmin", text.text)
        val link = text.getLinkAnnotations(0, text.length).single().item
        assertTrue(link is LinkAnnotation.Clickable)
        val clickable = link as LinkAnnotation.Clickable
        assertEquals("ad\u200bmin", clickable.tag)
        clickable.linkInteractionListener!!.onClick(clickable)
        assertEquals(listOf("https://example.org/x".toHttpUrl()), asked)

        val ordinary = sections("[`docs`](https://example.org/x)", ask = asked::add).single().text
        assertEquals("docs", ordinary.text)
        assertTrue(ordinary.getLinkAnnotations(0, ordinary.length).single().item is LinkAnnotation.Url)
        assertEquals(1, asked.size)
    }

    @Test fun `misleading labels ask in tables lists and forwarded links`() {
        val asked = mutableListOf<HttpUrl>()
        fun click(source: String, host: PortForwardHost? = null) {
            val text = sections(source, host = host, ask = asked::add).map { it.text }.single { "github.com" in it.text }
            val link = text.getLinkAnnotations(0, text.length).single().item
            assertTrue(link is LinkAnnotation.Clickable)
            val clickable = link as LinkAnnotation.Clickable
            clickable.linkInteractionListener!!.onClick(clickable)
        }
        click("| A |\n| --- |\n| [github.com](https://example.org/x) |")
        click("- [**github.com**](https://example.org/x)")
        val host = PortForwardHost("*.apps.example.com", "worker", "lab", "owner")
        click("[github.com](http://localhost:3000/a)", host)
        assertEquals(listOf(
            "https://example.org/x".toHttpUrl(),
            "https://example.org/x".toHttpUrl(),
            "https://3000--worker--lab--owner.apps.example.com/a".toHttpUrl(),
        ), asked)
    }

    @Test fun `incomplete or invalid bare addresses never activate`() {
        val source = "WWW alone, https:// alone, ahttp://x.com and user@example.co1 stay"
        val text = prose(source)
        assertEquals(source, text.text)
        assertEquals(0, text.getLinkAnnotations(0, text.length).size)
    }

    @Test fun `only browser links are active and image slots carry unstyled alt text`() {
        val parts = sections("[ok](https://example.com) [no](intent:local) ![**image**](https://example.com/i)")
        assertEquals(listOf("ok no", "image"), parts.map { it.text.text })
        assertEquals(listOf(null, "https://example.com/i"), parts.map { it.image })
        assertEquals(1, parts.first().text.getLinkAnnotations(0, parts.first().text.length).size)
        assertEquals(AnnotatedString("image"), parts.last().text)
    }

    @Test fun `images preserve order without following nested links or treating code as markup`() {
        val source = "**A ![![inner](/no)](/outer) B**\n\n![](/empty)\n\n```text\n![c](/code)\n```\n\nC"
        val parts = sections(source)
        assertEquals(listOf("A", "inner", "B", "", "![c](/code)", "C"), parts.map { it.text.text })
        assertEquals(listOf(null, "/outer", null, "/empty", null, null), parts.map { it.image })
        for (index in listOf(0, 2)) assertEquals(FontWeight.SemiBold, parts[index].text.spanStyles.single().item.fontWeight)
    }

    @Test fun `excess image slots leave alt text but no load targets`() {
        val parts = sections("![x](/same)".repeat(16) + "![end](/last)")
        assertEquals(16, parts.count { it.image != null })
        assertEquals(MarkdownBlock.Section(AnnotatedString("end")), parts.last())
    }

    @Test fun `tables keep their shape with empty cells and missing cells`() {
        fun table(source: String) = blocks(source).last() as MarkdownBlock.Table
        assertEquals(" | b\nc | d", outline(listOf(table("| | b |\n| --- | --- |\n| c | d |"))))
        assertEquals(" | b\nc | d", outline(listOf(table("```kotlin\nval a = 1\n```\n\n| | b |\n| --- | --- |\n| c | d |"))))
        assertEquals(" |  | c\n | d | ", outline(listOf(table("| | | c |\n| --- | --- | --- |\n| | d | |"))))
        assertEquals("\nc", outline(listOf(table("| |\n| --- |\n| c |"))))
        assertEquals("A | B\n1 | ", outline(listOf(table("A | B\n--- | ---\n1"))))
    }

    @Test fun `table columns keep their alignment, formatting and references`() {
        val code = SpanStyle(fontFamily = FontFamily.Monospace)
        val source = """
            Job | State | N
            :--- | ---: | :-:
            `Build` | ~~old~~ | 1
            Test | ok[^1] | 2

            [^1]: Check **logs**.
        """.trimIndent()
        val (table, note) = formatMarkdown(source, code, Color.Blue)
        assertEquals(listOf(TextAlign.Start, TextAlign.End, TextAlign.Center), (table as MarkdownBlock.Table).alignments)
        assertEquals("Job | State | N\nBuild | old | 1\nTest | ok[^1] | 2", outline(listOf(table)))
        assertEquals(code, table.rows[1][0].single().text.spanStyles.single().item)
        assertEquals(TextDecoration.LineThrough, table.rows[1][1].single().text.spanStyles.single().item.textDecoration)
        assertEquals("[^1]: Check logs.", outline(listOf(note)))
    }

    @Test fun `cells keep escaped pipes and images but never activate unsafe links`() {
        val table = blocks("""
            A | B | C
            --- | --- | ---
            <b>a</b> | one<br>two<br/>three | [ok](https://example.com)
            a\|b | ~~[no](intent:local)~~ | ![image](https://example.com/i)
        """.trimIndent()).single() as MarkdownBlock.Table
        assertEquals("A | B | C\n<b>a</b> | one\ntwo\nthree | ok\na|b | no | image", outline(listOf(table)))
        assertEquals("https://example.com/i", table.rows[2][2].single().image)
        val links = leaves(table).flatMap { it.text.getLinkAnnotations(0, it.text.length) }
        assertEquals(listOf("https://example.com/"), links.map { (it.item as LinkAnnotation.Url).url })
        assertEquals("a<br>b", prose("a<br>b").text)
    }

    @Test fun `a table in a list or a quote stays inside it`() {
        val source = "- first\n\n  | a | b |\n  | - | - |\n  | 1 | 2 |\n- second\n\n> | c |\n> | - |\n> | 3 |"
        assertEquals("• first\n  a | b\n  1 | 2\n• second\n> c\n> 3", outline(blocks(source)))
    }

    @Test fun `a table that is still streaming gains rows without changing kind`() {
        val source = "| a | b |\n| - | - |\n| 1 | 2 |\n| 3 | 4 |"
        val start = source.indexOf("| 1")
        for (end in start..source.length) {
            val parts = formatMarkdown(source.take(end), SpanStyle(), Color.Blue, streaming = true)
            assertTrue(source.take(end), parts.single() is MarkdownBlock.Table)
        }
    }

    @Test fun `large tables become one text and oversized ones keep their source`() {
        val rows = maxTableCells / 2
        val large = "| a | b |\n| - | - |\n" + "| x | ![y](https://example.com/i) |\n".repeat(rows)
        val flat = blocks(large).single() as MarkdownBlock.Section
        assertEquals("a │ b" + "\nx │ y".repeat(rows), flat.text.text)
        assertEquals("a │ b", flat.text.spanStyles.single().let { flat.text.text.substring(it.start, it.end) })
        val source = "| a".repeat(128) + "|\n" + "| ---".repeat(128) + "|\n" + "| x |\n".repeat(128) + "\nend"
        assertEquals(source, prose(source).text)
    }

    @Test fun `quotes, rules and headings keep their structure`() {
        val source = "# One\n\n> a\n> b\n>\n> > c\n>\n> - d\n\n---\n\n###### Six"
        val parts = blocks(source)
        assertEquals("One\n> a b\n> > c\n> • d\n---\nSix", outline(parts))
        assertEquals(listOf(1, 6), listOf(parts.first(), parts.last()).map { (it as MarkdownBlock.Section).heading })
    }

    @Test fun `line breaks in the source join lines except in user messages`() {
        val source = "one\ntwo  \nthree\\\nfour"
        assertEquals("one two\nthree\nfour", outline(blocks(source)))
        assertEquals("one\ntwo\nthree\nfour", outline(blocks(source, preserveBreaks = true)))
    }

    @Test fun `only double tildes strike text`() {
        val text = prose("takes ~5 min, so 10~15, ~~gone~~")
        assertEquals("takes ~5 min, so 10~15, gone", text.text)
        val strike = text.spanStyles.single()
        assertEquals("gone", text.text.substring(strike.start, strike.end))
        assertEquals("~x~", prose("~x~").text)
    }

    @Test fun `ordered lists keep written numbers that skip and count repeated ones`() {
        assertEquals("1. a\n3. b\n2. c", outline(blocks("1. a\n3. b\n2. c")))
        assertEquals("1. a\n2. b\n3. c", outline(blocks("1. a\n1. b\n1. c")))
        assertEquals("> 2. a\n> 5. b", outline(blocks("> 2. a\n> 5. b")))
        assertEquals("• x\n  10. a\n  12. b", outline(blocks("- x\n\n  10. a\n  12. b")))
        assertEquals("1. a\n  more\n2. b", outline(blocks("1. a\n\n   more\n\n2. b")))
    }

    @Test fun `extreme nesting keeps its text`() {
        assertEquals("x", sections("> ".repeat(40) + "x").single().text.text)
        assertEquals("x", sections((0 until 30).joinToString("\n") { "  ".repeat(it) + "- " + if (it == 29) "x" else "" }).last().text.text)
    }

    @Test fun `columns shrink the widest first, wrap within limits and then overflow`() {
        fun widths(available: Int, vararg columns: Pair<Int, Int>) = columnWidths(
            IntArray(columns.size) { columns[it].first }, IntArray(columns.size) { columns[it].second }, available, 88, 240).toList()
        assertEquals(listOf(100, 200), widths(300, 100 to 50, 200 to 50))
        assertEquals(listOf(40, 260), widths(300, 40 to 40, 900 to 60))
        assertEquals(listOf(150, 151), widths(301, 900 to 60, 800 to 60).sorted())
        assertEquals(listOf(170, 130), widths(300, 900 to 170, 800 to 60))
        assertEquals(listOf(240, 240, 40), widths(150, 900 to 60, 800 to 500, 40 to 40))
    }

    @Test fun `the end of a very large message shows as it was written`() {
        fun format(text: String) = formatMarkdown(text, SpanStyle(), Color.Blue)
        val many = "**a**\n\n".repeat(1_200)
        val blocks = format(many).map { it as MarkdownBlock.Section }
        assertEquals(1_001, blocks.size)
        assertEquals("a", blocks[999].text.text)
        assertEquals("**a**\n\n".repeat(200).trimEnd(), blocks.last().text.text)
        // One block that is too large shows as it was written from its start.
        val list = "- [x] a\n".repeat(1_200).trimEnd()
        val before = format("# Title\n\n$list").map { it as MarkdownBlock.Section }
        assertEquals(listOf("Title", list), before.map { it.text.text })
        val hidden = (format("$many`a\u202Eb`").last() as MarkdownBlock.Section).text.text
        assertTrue(hidden, hidden.endsWith("`a\uFFFDb`"))
    }

    @Test fun `links after the first 500 are plain text`() {
        val text = "https://a.example/b ".repeat(600).trimEnd()
        val section = formatMarkdown(text, SpanStyle(), Color.Blue).single() as MarkdownBlock.Section
        assertEquals(text, section.text.text)
        assertEquals(500, section.text.getLinkAnnotations(0, text.length).size)
    }
}
