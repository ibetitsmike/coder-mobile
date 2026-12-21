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
    val latest: String?

    init {
        var pending: String? = null
        for (message in messages) {
            for (block in message.content.blocks) {
                if (block is MessageBlock.Tool && block.name == "ask_user_question") pending = block.id
            }
            if (message.role == "user" && pending != null) {
                answered.add(pending)
                pending = null
            }
        }
        latest = pending
    }

    fun answered(id: String) = id in answered
}

internal data class ToolReply(val toolId: String, val text: String, val implement: Boolean = false) : Submission

internal fun ConversationView.accepts(reply: ToolReply): Boolean {
    if (!editable || !composer.connected || composer.pending != null || reply.text.isBlank()) return false
    val history = history ?: return false
    if (!reply.implement && (history.live.blocks.isNotEmpty() || QuestionHistory(history.shownMessages).latest != reply.toolId)) return false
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
