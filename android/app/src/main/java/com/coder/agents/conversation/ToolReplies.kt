package com.coder.agents.conversation

import org.json.JSONObject

internal data class ToolQuestion(val header: String, val question: String, val options: List<AnswerOption>)
internal data class AnswerOption(val label: String, val description: String)

private fun JSONObject.text(field: String) = (opt(field) as? String).orEmpty().trim()

internal fun toolQuestions(args: JSONObject?, result: JSONObject?): List<ToolQuestion> {
    val questions = args.objects("questions").ifEmpty {
        val source = if (result?.optJSONArray("questions") != null) result else {
            sequenceOf("output", "content", "text").mapNotNull { key ->
                when (val value = result?.opt(key)) {
                    is JSONObject -> value
                    is String -> Payload(value, false).fields()
                    else -> null
                }
            }.firstOrNull { it.optJSONArray("questions") != null }
        }
        source.objects("questions")
    }
    return questions.map { question ->
        val options = question.objects("options").map { AnswerOption(it.text("label"), it.text("description")) }
            .filterNot { it.label.equals("other", ignoreCase = true) }
        ToolQuestion(question.text("header"), question.text("question"), options)
    }
}

internal data class QuestionAnswer(val option: Int?, val other: String = "") {
    val valid get() = option != null || other.isNotBlank()
}

internal fun formatAnswers(headers: List<String>, answers: List<String>): String {
    require(headers.size == answers.size && answers.isNotEmpty() && answers.none { it.isBlank() })
    if (answers.size == 1) return answers.single()
    return answers.indices.joinToString("\n") { i -> "${i + 1}. ${headers[i]}: ${answers[i]}" }
}

internal class QuestionHistory(messages: List<ChatMessage>) {
    private val answered = mutableSetOf<String>()

    /** Every call since the last user message. One message answers them all. */
    val pending: List<String>
    val latest get() = pending.lastOrNull()

    init {
        val open = mutableListOf<String>()
        for (message in messages) {
            for (block in message.content.blocks) {
                if (block is MessageBlock.Tool && block.name == "ask_user_question") open.add(block.id)
            }
            if (message.role == "user") {
                answered.addAll(open)
                open.clear()
            }
        }
        pending = open
    }

    fun answered(id: String) = id in answered
}

/** The questions of several calls, answered together. [id] is the newest call. */
internal data class PendingQuestion(val id: String, val questions: List<ToolQuestion>) {
    val choices = questions.singleOrNull()?.options.orEmpty().map { it.label }.filter { it.isNotBlank() }.distinct()
}

internal fun ConversationState.openQuestions(
    pending: List<String> = QuestionHistory(shownMessages).pending,
): PendingQuestion? {
    var newest: String? = null
    val questions = pending.flatMap { id ->
        val (call, result) = completedTool(id, "ask_user_question") ?: return@flatMap emptyList()
        toolQuestions(call.args.fields(), result.value.fields()).also { if (it.isNotEmpty()) newest = id }
    }.distinct()
    return newest?.let { PendingQuestion(it, questions) }
}

/** A plan the user has not answered yet. */
internal fun ConversationState.openPlan(): Boolean = shownMessages.takeLastWhile { it.role != "user" }.any { message ->
    message.content.blocks.any { it is MessageBlock.Tool && it.name == "propose_plan" && completedTool(it.id, it.name) != null }
}

internal data class ToolReply(val toolId: String, val text: String, val implement: Boolean = false) : Submission

internal fun ConversationView.accepts(reply: ToolReply): Boolean {
    if (!editable || !composer.connected || composer.pending != null || reply.text.isBlank()) return false
    val history = history ?: return false
    if (!reply.implement && (history.live.blocks.isNotEmpty() || reply.toolId !in QuestionHistory(history.shownMessages).pending)) return false
    return history.completedTool(reply.toolId, if (reply.implement) "propose_plan" else "ask_user_question") != null
}

internal fun ConversationState.completedTool(id: String, name: String): Pair<MessageBlock.Tool, ToolResult>? {
    val tool = messages.asReversed().firstNotNullOfOrNull { message ->
        message.content.blocks.find { it is MessageBlock.Tool && it.id == id } as? MessageBlock.Tool
    } ?: return null
    if (tool.name != name) return null
    val result = messages.asReversed().firstNotNullOfOrNull { it.content.results[id] } ?: live.results[id] ?: return null
    return if (result.streaming || result.failed) null else tool to result
}
