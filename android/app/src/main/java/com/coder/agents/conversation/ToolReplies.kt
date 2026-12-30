package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONObject

internal data class ToolQuestion(
    val header: String,
    val question: String,
    val options: List<AnswerOption>,
    val secret: Boolean = false,
)
internal data class AnswerOption(val label: String, val description: String)

private fun JSONObject.text(field: String) = (opt(field) as? String).orEmpty().trim()
private fun JSONObject.isSecret() = opt("secret") == true || opt("secret") as? String == "[REDACTED]"

private fun resultQuestionObject(result: JSONObject?): JSONObject? {
    if (result?.optJSONArray("questions") != null) return result
    return sequenceOf("output", "content", "text").mapNotNull { key ->
        when (val value = result?.opt(key)) {
            is JSONObject -> value
            is String -> Payload(value, false).fields()
            else -> null
        }
    }.firstOrNull { it.optJSONArray("questions") != null }
}

private fun questionObject(args: JSONObject?, result: JSONObject?): JSONObject? {
    if (args.objects("questions").isNotEmpty()) return args
    return resultQuestionObject(result)
}

private fun hasSecretQuestion(source: JSONObject?) = source.objects("questions").any { it.isSecret() }

internal fun toolQuestions(args: JSONObject?, result: JSONObject?): List<ToolQuestion> {
    val questions = questionObject(args, result).objects("questions")
    val secret = hasSecretQuestion(args) || hasSecretQuestion(resultQuestionObject(result))
    return questions.map { question ->
        val options = question.objects("options").map { AnswerOption(it.text("label"), it.text("description")) }
            .filterNot { it.label.equals("other", ignoreCase = true) }
        ToolQuestion(question.text("header"), question.text("question"), options, secret || question.isSecret())
    }
}

internal fun toolQuestionAsync(args: JSONObject?, result: JSONObject?): Boolean {
    val source = resultQuestionObject(result) ?: result?.takeIf { it.has("async") } ?: questionObject(args, null)
    return source?.optBoolean("async") == true
}

internal data class QuestionAnswer(val option: Int?, val other: String = "") {
    val valid get() = option != null || other.isNotBlank()
}

internal fun formatAnswers(headers: List<String>, answers: List<String>): String {
    require(headers.size == answers.size && answers.isNotEmpty() && answers.none { it.isBlank() })
    if (answers.size == 1) return answers.single()
    return answers.indices.joinToString("\n") { i -> "${i + 1}. ${headers[i]}: ${answers[i]}" }
}

private const val answerPrefix = "Answer to ask_user_question call "
private val answerLineRegex = Regex("^Answer to ask_user_question call ([^:\\r\\n]+):(?:\\r?\\n|$)")

private data class AnswerLine(val id: String, val end: Int)

private fun parseAnswerLine(text: String): AnswerLine? {
    val match = answerLineRegex.find(text) ?: return null
    val id = match.groupValues[1].takeIf { it.isNotBlank() } ?: return null
    return AnswerLine(id, match.range.last + 1)
}

internal fun isQuestionAnswer(text: String): Boolean = parseAnswerLine(text) != null

/** The call named by the first text part and a copy without its answer line. */
internal fun answerParts(parts: JSONArray): Pair<String, JSONArray>? {
    for (index in 0 until parts.length()) {
        val origin = parts.optJSONObject(index)?.opt("origin")
        if (origin != null && origin != JSONObject.NULL && origin != "user") return null
    }
    val first = parts.optJSONObject(0) ?: return null
    if (first.opt("type") != "text") return null
    val text = first.opt("text") as? String ?: return null
    val line = parseAnswerLine(text) ?: return null
    val replacement = JSONObject(first.toString()).put("text", text.substring(line.end))
    val copy = JSONArray()
    for (index in 0 until parts.length()) {
        copy.put(if (index == 0) replacement else parts.opt(index) ?: JSONObject.NULL)
    }
    return line.id to copy
}

private data class OpenQuestion(val id: String, val async: Boolean)

internal class QuestionHistory(
    messages: List<ChatMessage>,
    results: Map<String, ToolResult> = emptyMap(),
) {
    private val answered = mutableSetOf<String>()
    private val allResults = buildMap {
        messages.forEach { putAll(it.content.results) }
        putAll(results)
    }

    val pending: List<String>
    val latest get() = pending.lastOrNull()

    init {
        val open = mutableListOf<OpenQuestion>()
        val closedBoundaries = mutableSetOf<String>()
        for (message in messages) {
            for (block in message.content.blocks) {
                if (block !is MessageBlock.Tool) continue
                when (block.name) {
                    "ask_user_question" -> {
                        val result = allResults[block.id] ?: continue
                        if (result.streaming || result.failed) continue
                        val async = toolQuestionAsync(block.args.fields(), result.value.fields())
                        if (async) {
                            open.clear()
                            open.add(OpenQuestion(block.id, true))
                        } else {
                            open.removeAll { it.async || it.id == block.id }
                            open.add(OpenQuestion(block.id, false))
                        }
                    }
                    "chat_cleared", "chat_summarized" -> {
                        val result = allResults[block.id] ?: continue
                        if (result.streaming || result.failed || !closedBoundaries.add(block.id)) continue
                        if (block.name == "chat_cleared") {
                            answered.addAll(open.map { it.id })
                            open.clear()
                        } else {
                            answered.addAll(open.filterNot { it.async }.map { it.id })
                            open.removeAll { !it.async }
                        }
                    }
                }
            }
            if (message.role == "user") {
                val answerTo = message.answerTo
                if (answerTo != null) {
                    answered.add(answerTo)
                    open.removeAll { it.async && it.id == answerTo }
                } else {
                    answered.addAll(open.filterNot { it.async }.map { it.id })
                    open.removeAll { !it.async }
                }
            }
        }
        pending = open.map { it.id }
    }

    fun answered(id: String) = id in answered
}

/** The questions of several calls, answered together. [id] is the newest call. */
internal data class PendingQuestion(
    val id: String,
    val questions: List<ToolQuestion>,
    val async: Boolean = false,
) {
    val secret get() = questions.any { it.secret }
    val choices get() = if (secret) emptyList() else questions.singleOrNull()?.options.orEmpty()
        .map { it.label }.filter { it.isNotBlank() }.distinct()

    fun reply(text: String): ToolReply = ToolReply(id,
        if (async) "$answerPrefix$id:\n$text" else text)
}

private data class FoundQuestion(val id: String, val questions: List<ToolQuestion>, val async: Boolean)

internal fun ConversationState.openQuestions(
    pending: List<String> = QuestionHistory(shownMessages, live.results).pending,
): PendingQuestion? {
    val found = pending.mapNotNull { id ->
        val (call, result) = completedTool(id, "ask_user_question") ?: return@mapNotNull null
        val args = call.args.fields()
        val fields = result.value.fields()
        val questions = toolQuestions(args, fields)
        if (questions.isEmpty()) null else FoundQuestion(id, questions, toolQuestionAsync(args, fields))
    }
    val newest = found.lastOrNull() ?: return null
    val selected = if (newest.async) listOf(newest) else found
    return PendingQuestion(newest.id, selected.flatMap { it.questions }.distinct(), newest.async)
}

/** An async question is announced only in the turn that asked it. */
internal fun ConversationState.freshQuestion(): PendingQuestion? {
    val asked = openQuestions() ?: return null
    if (!asked.async) return asked
    val rows = shownMessages
    val lastTurn = rows.indexOfLast { it.startsTurn }
    val questionRow = rows.indexOfLast { row ->
        row.content.blocks.any { it is MessageBlock.Tool && it.name == "ask_user_question" && it.id == asked.id }
    }
    return asked.takeIf { questionRow > lastTurn }
}

/** A plan the user has not answered yet. */
internal fun ConversationState.openPlan(): Boolean = shownMessages.takeLastWhile { it.role != "user" }.any { message ->
    message.content.blocks.any { it is MessageBlock.Tool && it.name == "propose_plan" && completedTool(it.id, it.name) != null }
}

internal data class ToolReply(val toolId: String, val text: String, val implement: Boolean = false) : Submission

internal fun ConversationView.accepts(reply: ToolReply): Boolean {
    if (!editable || !composer.connected || composer.pending != null || reply.text.isBlank()) return false
    val history = history ?: return false
    if (reply.implement) return history.completedTool(reply.toolId, "propose_plan") != null
    val timeline = QuestionHistory(history.shownMessages, history.live.results)
    if (reply.toolId !in timeline.pending) return false
    val (call, result) = history.completedTool(reply.toolId, "ask_user_question") ?: return false
    val args = call.args.fields()
    val fields = result.value.fields()
    if (toolQuestions(args, fields).any { it.secret }) return false
    return toolQuestionAsync(args, fields) || history.live.blocks.isEmpty()
}

internal fun ConversationState.completedTool(id: String, name: String): Pair<MessageBlock.Tool, ToolResult>? {
    val tool = messages.asReversed().firstNotNullOfOrNull { message ->
        message.content.blocks.find { it is MessageBlock.Tool && it.id == id } as? MessageBlock.Tool
    } ?: return null
    if (tool.name != name) return null
    val result = messages.asReversed().firstNotNullOfOrNull { it.content.results[id] } ?: live.results[id] ?: return null
    return if (result.streaming || result.failed) null else tool to result
}
