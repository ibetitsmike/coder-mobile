package com.coder.agents.conversation

import com.coder.agents.R
import org.commonmark.ext.footnotes.FootnoteDefinition
import org.commonmark.ext.gfm.tables.TableBlock
import org.commonmark.node.Code
import org.commonmark.node.FencedCodeBlock
import org.commonmark.node.HardLineBreak
import org.commonmark.node.Heading
import org.commonmark.node.Image
import org.commonmark.node.IndentedCodeBlock
import org.commonmark.node.ListItem
import org.commonmark.node.Node
import org.commonmark.node.Paragraph
import org.commonmark.node.SoftLineBreak
import org.commonmark.node.Text
import org.json.JSONException
import org.json.JSONObject

/** The app's strings, outside a composition. */
internal interface VoiceText {
    fun text(id: Int, vararg args: Any): String
    fun count(id: Int, count: Int): String
}

/** What voice mode reads when a turn ends, and the question it leaves open. */
internal data class VoiceTurn(val lines: List<String>, val question: PendingQuestion?)

private val interactiveTools = setOf("ask_user_question", "propose_plan")
private val space = Regex("\\s+")

// The turn is everything after the last user message. The answer is the text
// after its last tool call: the narration before it was the agent thinking
// aloud (iOS VoiceTurn.swift).
internal fun ConversationState.voiceTurn(text: VoiceText): VoiceTurn {
    val messages = shownMessages
    val turn = messages.drop(messages.indexOfLast { it.startsTurn } + 1).filter { it.role == "assistant" }
    val blocks = turn.flatMap { it.content.blocks }
    val answer = blocks.drop(blocks.indexOfLast { it is MessageBlock.Tool } + 1)
        .filterIsInstance<MessageBlock.Text>().filterNot { it.reasoning }
    val tools = blocks.filterIsInstance<MessageBlock.Tool>().distinctBy { it.id }
    val results = buildMap { messages.forEach { putAll(it.content.results) } }
    fun failed(tool: MessageBlock.Tool) = results[tool.id]?.failed == true
    val steps = tools.filterNot { it.name in interactiveTools }
    val lines = speechLines(answer.joinToString("\n\n") { it.value }, text).toMutableList()
    if (steps.isNotEmpty()) {
        val files = steps.filterNot(::failed).flatMap { it.changedPaths() }.distinct().size
        val ran = text.count(R.plurals.voice_summary_steps, steps.size)
        lines += if (files == 0) "$ran." else "$ran, ${text.count(R.plurals.voice_summary_files, files)}."
    }
    if (tools.any { it.name == "propose_plan" && !failed(it) }) lines += text.text(R.string.voice_plan_ready)
    return VoiceTurn(lines, openQuestions())
}

internal fun MessageBlock.Tool.changedPaths(): List<String> = when (name) {
    "write_file" -> listOf(args.fields().string("path"))
    "edit_files" -> args.fields().objects("files").map { it.string("path") }
    else -> emptyList()
}.map { it.trim() }.filter { it.isNotEmpty() }

/** The tool that runs now, other than a question or a plan. */
internal fun ConversationState.runningStep(): MessageBlock.Tool? {
    val messages = shownMessages
    val turn = messages.drop(messages.indexOfLast { it.startsTurn } + 1).map { it.content } + shownLive
    val results = buildMap { turn.forEach { putAll(it.results) } }
    return turn.flatMap { it.blocks }.filterIsInstance<MessageBlock.Tool>()
        .lastOrNull { results[it.id]?.streaming != false && it.name !in interactiveTools }
}

// A command is named by its leading words ("go test"), not read out whole.
internal fun MessageBlock.Tool.spokenCommand(): String = args.fields().string("command").trim().split(space)
    .takeWhile { !it.startsWith("-") && '/' !in it && '=' !in it }.take(3).joinToString(" ")

/** What a `bash` call says it does, or null while its arguments still arrive. */
internal fun MessageBlock.Tool.spokenDescription(): String? = try {
    JSONObject(args?.raw.orEmpty()).string("description").trim()
} catch (_: JSONException) {
    null
}

/** One line per paragraph, heading, list item or placeholder. */
internal fun speechLines(markdown: String, text: VoiceText): List<String> =
    parseChatMarkdown(markdown).blockLines(markdown, text).filter { it.isNotEmpty() }

private fun Node.children() = generateSequence(firstChild) { it.next }

private fun Node.blockLines(source: String, text: VoiceText): List<String> = when (this) {
    is Paragraph, is Heading -> listOf(children().joinToString("") { it.inlineText(text) }.trim().replace(space, " "))
    is Text -> listOf(literal.trim())
    is FencedCodeBlock -> listOf(codeLine(literal, text))
    is IndentedCodeBlock -> listOf(codeLine(literal, text))
    is TableBlock -> listOf(text.text(R.string.voice_speech_table))
    is FootnoteDefinition -> emptyList()
    else -> {
        if (this is ListItem) takeTaskMarker(source)
        children().flatMap { it.blockLines(source, text) }.toList()
    }
}

private fun codeLine(code: String, text: VoiceText) =
    text.count(R.plurals.voice_speech_code, code.trimEnd('\n').lines().count())

private fun Node.inlineText(text: VoiceText): String = when (this) {
    is Text -> literal
    is Code -> literal
    is Image -> " ${text.text(R.string.voice_speech_image)} "
    is SoftLineBreak, is HardLineBreak -> " "
    else -> children().joinToString("") { it.inlineText(text) }
}
