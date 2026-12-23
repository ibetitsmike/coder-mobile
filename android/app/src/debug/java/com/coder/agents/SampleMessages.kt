package com.coder.agents

import com.coder.agents.chats.ChatStatus
import com.coder.agents.conversation.*

private val markdownSample = """
# Heading one

A paragraph that was hard wrapped
in the source with **bold**, *italic*, ~~struck~~, `inline code`, ~5 min and a [link](https://example.com).

## Two columns of prose

| Only on its own | Allowed in scripts |
| --- | --- |
| Asking you a question, proposing a plan, waiting for agents or workflows | Reading, writing and editing files |
| Creating, starting or stopping a workspace | Viewing and signaling processes |
| Automations, wake-ups and notifications | Viewing images |
| Project memory | **All server and workspace MCP tools, for now** |

### Aligned numbers

| Package | Tests | Time |
| :--- | ---: | :---: |
| `api` | 128 | 4.2s |
| `web` | 9 | 11s |

| ID | Owner | Status | Region | Last build | Notes |
| - | - | - | - | - | - |
| 1 | ada | Running | eu-west | 2 hours ago | Uses the `large` template<br>and a second disk |
| 2 | grace | Stopped | us-east | yesterday | |

1. First item, long enough to wrap onto a second line so the hanging indent shows
2. Second item
   - Nested bullet, also long enough to wrap onto a second line of text
     - Third level
   - [x] Done
   - [ ] Open

   A second paragraph in item two.

   ```go
   deadline := time.Now().Add(r.timeout)
   ```
9. Nine
10. Ten

> A quote that is long enough to wrap onto a second line, with **bold** text.
>
> - A bullet in the quote
>
> > A nested quote

---

A footnote[^1], raw <b>HTML</b> and an escaped \*star\*.

```kotlin
fun main() = println("A code line that is much longer than the width of the phone screen")
```

[^1]: The note, with a [link](https://example.com/note).
""".trimIndent()

private fun text(value: String) = MessageContent(listOf(MessageBlock.Text(value, false, false)))

internal fun sampleMarkdown() = ConversationView(
    history = ConversationState("2", listOf(
        ChatMessage(1, "user", text("Show me everything.\nOne line per kind.")),
        ChatMessage(2, "assistant", text(markdownSample)),
    ), emptyList(), false, 1),
    record = ChatRecord("Markdown", ChatStatus.Waiting, false, "work", null, owned = true),
)

internal fun sampleQuestions(): ConversationView {
    fun ask(id: Long, questions: String) = ChatMessage(id, "assistant", MessageContent(
        listOf(MessageBlock.Tool("$id", "ask_user_question", Payload("""{"questions":[$questions]}""", false), false)),
        mapOf("$id" to ToolResult(Payload("{}", false), false, false, ""))))
    val models = listOf(ChatModel("Opus", "Opus 5.5", "anthropic", "Anthropic", listOf("high"), "high"))
    return ConversationView(
        history = ConversationState("2", listOf(
            ChatMessage(1, "user", text("Build #722.")),
            ask(2, """{"header":"Access","question":"Should the chat ID decide what a script may do?\nA script that impersonates another chat in the same workspace could still get through.","options":[
                {"label":"Yes, build it with the chat ID plus those checks (recommended)"},
                {"label":"Yes, but let scripts call only read-only MCP tools","description":"Writes stay behind a single command."},
                {"label":"No, require full isolation between chats first"}]}"""),
            ask(3, """{"header":"Rollout","question":"Who gets it first?","options":[{"label":"Everyone"},{"label":"Admins"}]}"""),
            ChatMessage(4, "assistant", text("Sensitive actions are tools that reach beyond the chat and its workspace.")),
        ), emptyList(), false, 1),
        record = ChatRecord("Fork maintainer", ChatStatus.Waiting, false, "work", null, owned = true),
        workspace = BoundWorkspace("fork-maintainer"),
        composer = Composer(catalog = ModelCatalog(models, "Opus", false), connected = true),
    )
}
