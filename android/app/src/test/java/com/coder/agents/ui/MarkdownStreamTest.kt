package com.coder.agents.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.SpanStyle
import kotlin.random.Random
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class MarkdownStreamTest {
    private val code = SpanStyle(background = Color.Gray)
    private fun stream(preserveBreaks: Boolean = false) = MarkdownStream(code, Color.Blue, null, preserveBreaks)
    private fun full(text: String, preserveBreaks: Boolean = false) =
        formatMarkdown(text, code, Color.Blue, streaming = true, preserveBreaks = preserveBreaks)

    private fun assertPrefixes(text: String, preserveBreaks: Boolean = false) = runBlocking {
        // A longer step brings a line break together with the start of the next line.
        for (step in listOf(1, 2, 3, 7)) {
            val stream = stream(preserveBreaks)
            for (end in (0..text.length step step) + text.length) {
                val prefix = text.substring(0, end)
                assertEquals(prefix, full(prefix, preserveBreaks), stream.render(prefix))
            }
        }
    }

    private val answer = """
        ## How a job reaches a provisioner

        Each provisioner daemon opens a stream to coderd and asks for work. See https://coder.com/docs. 🚀

        1. The daemon calls `AcquireJob` with its organization and tags.
        2. coderd runs `AcquireProvisionerJob`, which locks one row.

        ```sql
        UPDATE provisioner_jobs
        SET started_at = @started_at

        WHERE id = 1;
        ```

        | Tag | Daemon |
        |:---|---:|
        | `a` | 1 |

        ### Canceled and stale jobs

        - [x] Pending jobs wait in **created** order.
        - [ ] A daemon takes one job at a time.

        That is the whole queue.
    """.trimIndent()

    @Test fun `every prefix of an answer matches the full parse`() {
        assertPrefixes(answer)
        assertPrefixes(answer, preserveBreaks = true)
    }

    // Shapes whose blocks change as a line grows, from MarkdownStreamBlocksTests on iOS.
    @Test fun `every prefix of an edge case matches the full parse`() = listOf(
        "para one\n#x continues\n\nnext",
        "1. one\n2. two\n\n3. three\npara",
        "| a | b |\n| - | - |\n| 1 | 2 |\n\ntext",
        "para\n# heading\nafter",
        "para\n---\n\nmore",
        "para\n===\nx",
        "para\n* * *\nx",
        "- a\n- b\n\n  still b\n\n- c\n\nout",
        "- a\n\n      indented code in item\n\nb",
        "para\n  1. nested\n2. top",
        "1) x\n2) y\n\n- z",
        "> quote\nlazy\n\n> again\n\nafter",
        "intro\na | b\n--|--\n1|2",
        "```sql\nselect 1;\n\n\nselect 2;\n```\n\nafter",
        "~~~\ncode\n~~~~\nafter",
        "````mermaid\nA\n```\nB\n````\n\nend",
        "<details>\n<summary>x</summary>\n\nbody\n\n</details>\n\nend",
        "text\n    not code\n\n    code\n\nafter",
        "a  \nb\\\nc\n\nd",
        "\tTab start\n\n\t\tcode",
        "emoji 🚀 first\n\n## Ünïcode heading\n\nlast",
        "note[^1]\n\nmore\n\n[^1]: https://coder.com\n",
        "see [docs]\n\n[docs]: /u\n\nend",
        "```go\nm[k]: v\n```\n\npara\n\nnext",
        "a\r\nb\r\n\r\n# c\r\nd",
    ).forEach(::assertPrefixes)

    @Test fun `every prefix of random documents matches the full parse`() {
        val lines = listOf("para text", "more words here", "# h", "#", "#x", "## sub", "- item", "* item", "1. one", "2. two", "3)",
            "  indented", "    code", "> q", ">", "```", "```sql", "~~~", "| a | b |", "|---|---|", "--|--", "| 1 | 2 |",
            "---", "===", "* * *", "<div>", "</div>", "<!-- c -->", "", "", "", "  - nested", "     deep", "\tTab",
            "a | b", "**bold", "text**", "`code`", "[link](u)", "1.", "-", "+ plus", ">> deep q", "> - q item", "- > item q",
            "|", "- [x] done", "![alt](https://a.b/c.png)", "[docs]: /u")
        val random = Random(98)
        repeat(System.getenv("MARKDOWN_STREAM_DOCUMENTS")?.toInt() ?: 500) {
            assertPrefixes(List(random.nextInt(3, 15)) { lines.random(random) }.joinToString("\n"))
        }
    }

    @Test fun `images and diagrams keep one limit for the whole message`() {
        val image = "![a](https://a.b/c.png)\n\n"
        assertPrefixes("```mermaid\nA\n```\n\n".repeat(6) + image.repeat(18))
    }

    @Test fun `each render repairs and parses only the end that still changes`() = runBlocking {
        val text = (answer + "\n\n").repeat(3)
        val stream = stream()
        var longest = 0
        for (end in 1..text.length) stream.render(text.substring(0, end)) { tail, _ ->
            longest = maxOf(longest, tail.length)
            tail
        }
        assertTrue("$longest", longest <= text.split("\n\n").maxOf { it.length } * 2 + 2)
        assertTrue(stream.finishedLength > text.length * 0.9)
    }

    @Test fun `a finished block keeps the escapes of the repair and is not closed like the end`() = runBlocking {
        val comparison = Regex("(?m)^(\\s*(?:[-*+]|\\d+[.)]) +)>(=?\\s*[$]?\\d)")
        val tilde = Regex("(?<=\\w)~(?=\\w)")
        fun repair(text: String, finished: Boolean) = text.replace(comparison, "$1\\\\>$2").replace(tilde, "\\\\~") + if (finished) "" else "END"
        val text = "- >10 requests\n- >= 5 errors\n\nNext 20~25 and 30~35.\n\n1. > 3 more\n\nLast\n\nMore"
        val stream = stream()
        for (end in 1..text.length) {
            val prefix = text.substring(0, end)
            assertEquals(prefix, full(repair(prefix, false)), stream.render(prefix, ::repair))
        }
        assertTrue(stream.finishedLength > text.length / 2)
    }

    @Test fun `inline code keeps hidden character marks while streaming`() = runBlocking {
        val source = "before `ad\u200bmin` after"
        val stream = stream(preserveBreaks = true)
        val closingBacktick = source.indexOf('`', source.indexOf('`') + 1)
        val arriving = source.substring(0, closingBacktick + 1)
        assertEquals(full("before `ad\ufffdmin`", preserveBreaks = true), stream.render(arriving))
        assertEquals(full("before `ad\ufffdmin` after", preserveBreaks = true), stream.render(source))
    }

    @Test fun `text that does not extend the last one is parsed again`() = runBlocking {
        val stream = stream()
        for (text in listOf("# One\n\nfirst para\n\nsecond", "# Two\n\nfirst para\n\nsecond", "# One\n\nfirst", "", "# One\n\nfirst\n\nthird")) {
            assertEquals(full(text), stream.render(text))
        }
    }

    @Test fun `a very large answer keeps its blocks and all of its text`() = runBlocking {
        val stream = stream()
        val text = "**a**\n\n".repeat(1_500)
        var blocks = emptyList<MarkdownBlock>()
        for (end in (0..text.length step 700) + text.length) blocks = stream.render(text.substring(0, end))
        // Only the part that arrived together with the limit stays apart from the rest.
        assertTrue(blocks.size in 1_001..1_002)
        assertEquals(1_500, blocks.sumOf { block -> (block as MarkdownBlock.Section).text.count { it == 'a' } })
    }
}
