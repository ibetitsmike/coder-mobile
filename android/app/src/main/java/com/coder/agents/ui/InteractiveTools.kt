package com.coder.agents.ui

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.PersistableBundle
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.optional
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import org.json.JSONObject

internal class QuestionDraft(val id: String, val questions: List<ToolQuestion>) {
    var index by mutableIntStateOf(0)
    val answers = questions.map { QuestionAnswer(if (it.options.isEmpty()) null else 0) }.toMutableStateList()
}

internal val LocalQuestionDraft = staticCompositionLocalOf<MutableState<QuestionDraft?>?> { null }

@Composable
internal fun Questions(
    id: String,
    questions: List<ToolQuestion>,
    timeline: QuestionHistory,
    running: Boolean,
    view: ConversationView,
    feed: ConversationFeed?,
) {
    val state = view.composer
    val type = CoderTheme.type
    val colors = CoderTheme.colors
    if (running) Text(stringResource(R.string.tool_asking), style = type.bodySmall)
    if (questions.isEmpty()) {
        if (!running) Text(stringResource(R.string.question_empty), style = type.bodySmall)
        return
    }
    val pending = (state.pending as? ToolReply)?.toolId == id
    val slot = LocalQuestionDraft.current?.takeIf { feed != null }
    if (timeline.answered(id) && !pending) {
        if (slot != null) SideEffect { if (slot.value?.id == id) slot.value = null }
        questions.forEach { question ->
            val text = question.question.ifBlank { stringResource(R.string.question_missing) }
            Text(stringResource(R.string.tool_asked, text), style = type.bodySmall, color = colors.contentSecondary)
        }
        return
    }
    val enabled = feed != null && view.editable && state.connected && state.pending == null && !running &&
        view.history?.live?.blocks?.isEmpty() == true && timeline.latest == id
    val active = slot?.takeIf { timeline.latest == id || pending }
    val draft = remember(active, id, questions) {
        active?.value?.takeIf { it.id == id && it.questions == questions } ?: QuestionDraft(id, questions)
    }
    if (active != null) SideEffect { active.value = draft }
    val index = draft.index
    val answers = draft.answers
    val headers = questions.mapIndexed { i, question -> question.header.ifEmpty { stringResource(R.string.question_number, i + 1) } }
    val texts = questions.mapIndexed { i, question ->
        val answer = answers[i]
        if (answer.option == null) stringResource(R.string.question_other_answer, answer.other.trim())
        else question.options[answer.option].label.ifEmpty { stringResource(R.string.question_option, answer.option + 1) }
    }
    val wizard = (enabled || pending) && questions.size > 1
    if (wizard) Text(stringResource(R.string.question_progress, index + 1, questions.size), style = type.caption)
    for (i in if (wizard) index..index else questions.indices) {
        val question = questions[i]
        val prompt = question.question.ifEmpty { stringResource(R.string.question_missing) }
        Text(stringResource(R.string.question_asking, prompt), style = type.bodySmall)
        Column(Modifier.fillMaxWidth().selectableGroup(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            val answer = answers[i]
            var focusOther by remember(draft, i) { mutableStateOf(question.options.isEmpty() && answer.other.isEmpty()) }
            question.options.forEachIndexed { n, option ->
                AnswerRow(option.label.ifEmpty { stringResource(R.string.question_option, n + 1) },
                    option.description.ifEmpty { stringResource(R.string.question_description) }, answer.option == n, enabled) {
                    answers[i] = answer.copy(option = n)
                }
            }
            AnswerRow(stringResource(R.string.question_other), stringResource(R.string.question_other_description),
                answer.option == null, enabled) {
                answers[i] = answer.copy(option = null)
                focusOther = true
            }
            if (answer.option == null) {
                val name = stringResource(R.string.question_other_label, headers[i])
                val focus = remember { FocusRequester() }
                if (focusOther) LaunchedEffect(focus) {
                    focusOther = false
                    if (enabled) focus.requestFocus()
                }
                OutlinedTextField(answer.other, onValueChange = { answers[i] = answer.copy(other = it) },
                    modifier = Modifier.fillMaxWidth().focusRequester(focus).semantics { contentDescription = name },
                    placeholder = { Text(stringResource(R.string.question_other_hint), style = type.bodySmall) },
                    enabled = enabled, singleLine = true, textStyle = type.body)
            }
        }
    }
    val error = state.error
    if ((error?.action as? ToolReply)?.toolId == id) {
        Text(error?.message ?: stringResource(R.string.question_submit_failed), style = type.bodySmall, color = colors.contentDestructive)
    }
    if (enabled || pending) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (index > 0) TextButton(onClick = { draft.index-- }, enabled = enabled) { Text(stringResource(R.string.back)) }
        if (index < questions.lastIndex) {
            OutlinedButton(onClick = { draft.index++ }, enabled = enabled && answers[index].valid) { Text(stringResource(R.string.question_next)) }
        } else OutlinedButton(onClick = { feed?.submit(ToolReply(id, formatAnswers(headers, texts))) },
            enabled = enabled && answers.all { it.valid }) {
            Text(stringResource(if (pending) R.string.question_submitting else R.string.question_submit))
        }
    }
}

@Composable
private fun AnswerRow(label: String, detail: String, selected: Boolean, enabled: Boolean, choose: () -> Unit) {
    val colors = CoderTheme.colors
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .border(1.dp, if (selected) colors.borderSecondary else colors.borderDefault, RoundedCornerShape(8.dp))
        .selectable(selected, enabled = enabled, role = Role.RadioButton, onClick = choose).padding(10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        RadioButton(selected, onClick = null, enabled = enabled)
        Column {
            Text(label, style = CoderTheme.type.listTitle)
            Text(detail, style = CoderTheme.type.bodySmall, color = colors.contentSecondary)
        }
    }
}

@Composable
internal fun ProposedPlan(id: String, output: JSONObject?, running: Boolean, view: ConversationView, feed: ConversationFeed?) {
    val file = output?.optional("file_id")?.takeIf(::validResourceId)
    val inline = output?.optional("content")?.takeIf { it.isNotBlank() }
    val text = inline ?: view.plans[file]
    val type = CoderTheme.type
    if (file != null && inline == null && feed != null && !view.plans.containsKey(file)) {
        LaunchedEffect(feed, file) { feed.loadPlan(file) }
        Text(stringResource(R.string.plan_loading), style = type.bodySmall)
        return
    }
    if (text.isNullOrBlank()) {
        if (file != null && view.plans.containsKey(file) && text == null) {
            Text(stringResource(R.string.plan_load_failed), color = CoderTheme.colors.contentDestructive, style = type.bodySmall)
            if (feed != null) TextButton(onClick = { feed.loadPlan(file) }) { Text(stringResource(R.string.chat_retry)) }
        } else if (!running) Text(stringResource(R.string.plan_empty), style = type.bodySmall)
        return
    }
    MessageMarkdown(text)
    val context = LocalContext.current
    val pending = (view.composer.pending as? ToolReply)?.toolId == id
    FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        val copy = stringResource(R.string.plan_copy)
        TextButton(onClick = {
            context.copySensitive(copy, text)
        }) { Text(copy) }
        if (!running && feed != null && view.editable && view.composer.connected && (pending || view.composer.pending == null)) {
            val implement = stringResource(R.string.plan_implement_label)
            val message = stringResource(R.string.plan_prompt)
            OutlinedButton(onClick = { feed.submit(ToolReply(id, message, implement = true)) }, enabled = !pending,
                modifier = Modifier.semantics { contentDescription = implement }) {
                Text(stringResource(if (pending) R.string.plan_implementing else R.string.plan_implement))
            }
        }
    }
}

internal fun Context.copySensitive(label: String, text: String) {
    val clip = ClipData.newPlainText(label, text)
    clip.description.extras = PersistableBundle().apply { putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true) }
    getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
}
