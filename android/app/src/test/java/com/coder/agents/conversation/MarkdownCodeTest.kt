package com.coder.agents.conversation

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class MarkdownCodeTest {
    private fun code(markdown: String) = parseChatMarkdown(markdown).firstChild.markdownCode()

    @Test fun `leading blank lines and indentation stay in the content`() {
        assertEquals(MarkdownCode("kotlin", "\n\n  val a = 1\n\n\ndo it"), code("```kotlin\n\n\n  val a = 1\n\n\ndo it\n```"))
        assertEquals(MarkdownCode("text", "  indented\n  code"), code("\n\n      indented\n      code\n\nnext"))
    }

    @Test fun `trailing JS whitespace is trimmed but Java file separators are kept`() {
        assertEquals(MarkdownCode("js", "let a = 1"), code("```js\nlet a = 1\n\n\uFEFF \n```"))
        assertEquals(MarkdownCode("js", "let a = 1\n\u001C"), code("```js\nlet a = 1\n\u001C\n```"))
        assertNull(code("```text\n\n\uFEFF\n\u00A0\n```"))
    }

    @Test fun `info strings keep the first word and its case and drop metadata`() {
        assertEquals("Mermaid", code("```Mermaid config theme=dark\ngraph TD\n```")!!.language)
        assertEquals("mermaid", code("```mermaid\ngraph TD\n```")!!.language)
        assertEquals("C#", code("```C# file.cs\nx\n```")!!.language)
        assertEquals("text", code("```\nplain\n```")!!.language)
        assertEquals("text", code("``` \nplain\n```")!!.language)
    }

    @Test fun `incomplete fences yield the content collected so far`() {
        assertEquals(MarkdownCode("python", "print(1)"), code("```python\nprint(1)\n"))
        assertEquals(MarkdownCode("text", "partial"), code("```\npartial"))
    }

    @Test fun `raw literals keep HTML and markers as typed`() {
        assertEquals(
            MarkdownCode("md", "<script>alert(1)</script>\n``` nested\n<b>bold</b>"),
            code("````md\n<script>alert(1)</script>\n``` nested\n<b>bold</b>\n````"),
        )
        assertEquals(MarkdownCode("text", "`code` and **bold**"), code("```text\n`code` and **bold**\n```"))
    }

    @Test fun `empty content and other nodes return null`() {
        assertNull(code("```\n```"))
        assertNull(parseChatMarkdown("plain text").markdownCode())
        assertNull(parseChatMarkdown("`inline`").firstChild.markdownCode())
    }
}
