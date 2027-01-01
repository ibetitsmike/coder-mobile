package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.snapshots.SnapshotStateList
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme

private val composerRoom = 124.dp

/** Keeps the answers of [previous] to the questions that are still open. */
internal class QuestionDraft(val id: String, val questions: List<ToolQuestion>, previous: QuestionDraft? = null) {
    var collapsed by mutableStateOf(false)
    var index: Int by mutableIntStateOf(previous?.index?.takeIf { previous.questions.getOrNull(it) == questions.getOrNull(it) } ?: 0)
    // A queued answer is no user message yet, so the card hides until the queue sends or drops it.
    var submitted by mutableStateOf(false)
    val answers: SnapshotStateList<QuestionAnswer> = questions.map { question ->
        previous?.answers?.getOrNull(previous.questions.indexOf(question))
            ?: QuestionAnswer(if (question.options.isEmpty()) null else 0)
    }.toMutableStateList()
    val canGoToNextQuestion get() = index < questions.lastIndex &&
        (questions.any { it.secret } || answers[index].valid)
}

/** The unanswered questions, held above the composer until a message answers them. */
@Composable
internal fun PinnedQuestions(view: ConversationView, submit: (ToolReply) -> Unit, slot: MutableState<QuestionDraft?>) {
    val history = view.history ?: return
    val open = remember(history.messages, history.pending) {
        QuestionHistory(history.shownMessages).pending
    }
    val asked = remember(open, history.messages, history.live.results, history.queue) {
        history.openQuestions(open)
    } ?: return
    val state = view.composer
    val draft = remember(asked) {
        slot.value?.takeIf { it.id == asked.id && it.questions == asked.questions }
            ?: QuestionDraft(asked.id, asked.questions, slot.value?.takeIf { it.id in open })
    }
    val failure = state.error?.takeIf { (it.action as? ToolReply)?.toolId == asked.id }
    val replying = (state.pending as? ToolReply)?.toolId == asked.id
    SideEffect { slot.value = draft }
    val queued = questionHiddenByQueue(asked, draft.submitted, failure != null, history.shownQueue)
    if (!view.editable || replying || queued) return

    val headers = asked.questions.mapIndexed { i, question -> questionHeader(question, i) }
    val texts = asked.questions.mapIndexed { i, question ->
        val answer = draft.answers[i]
        if (answer.option == null) stringResource(R.string.question_other_answer, answer.other.trim())
        else optionLabel(question.options[answer.option], answer.option)
    }
    val answer = {
        draft.submitted = true
        submit(asked.reply(formatAnswers(headers, texts)))
    }
    val ready = state.connected && state.pending == null && (asked.async || history.live.blocks.isEmpty())
    val actions = !asked.secret || asked.questions.size > 1
    val short = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.height.toDp() } < 480.dp
    var typing by remember { mutableStateOf(false) }
    BoxWithConstraints(Modifier.fillMaxWidth().padding(start = 8.dp, end = 8.dp, top = 8.dp).onFocusChanged { typing = it.hasFocus }) {
        val limit = when {
            !short -> (maxHeight * 0.55f).coerceAtMost(460.dp)
            // In landscape the keyboard leaves room for one text field, so the one in use gets it.
            typing -> maxHeight
            else -> maxHeight - composerRoom
        }
        // Fixed buttons would leave the question no room.
        val tight = limit < 200.dp
        Column(Modifier.fillMaxWidth().heightIn(max = limit.coerceAtLeast(48.dp)).questionCard()) {
            if (!typing || limit > 112.dp) PinnedHeader(draft, headers)
            if (draft.collapsed) return@Column
            key(draft.index) {
                Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())) {
                    QuestionStep(draft.questions[draft.index], headers[draft.index], draft.answers[draft.index], enabled = true) {
                        draft.answers[draft.index] = it
                    }
                    if (!asked.secret) {
                        if (failure != null) Text(failure.message ?: stringResource(R.string.question_submit_failed),
                            Modifier.padding(start = 14.dp, end = 14.dp, bottom = 8.dp), style = CoderTheme.type.bodySmall,
                            color = CoderTheme.colors.contentDestructive)
                    }
                    if (tight && actions) QuestionActions(draft, ready, answer)
                }
            }
            if (!tight && actions) {
                HorizontalDivider(color = CoderTheme.colors.borderDefault)
                QuestionActions(draft, ready, answer)
            }
        }
    }
}

@Composable
private fun PinnedHeader(draft: QuestionDraft, headers: List<String>) {
    val colors = CoderTheme.colors
    val focus = LocalFocusManager.current
    val collapsed = draft.collapsed
    val action = stringResource(if (collapsed) R.string.question_expand else R.string.question_collapse)
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(onClickLabel = action, role = Role.Button) {
        focus.clearFocus()
        draft.collapsed = !collapsed
    }.padding(horizontal = 14.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        ToolIcon("ask_user_question")
        val wizard = draft.questions.size > 1
        Text(if (wizard) stringResource(R.string.question_progress, draft.index + 1, draft.questions.size) else headers.single(),
            if (wizard && collapsed) Modifier else Modifier.weight(1f, fill = !collapsed),
            style = CoderTheme.type.listTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (collapsed) Text(questionText(draft.questions[draft.index]).lineSequence().first(), Modifier.weight(1f),
            style = CoderTheme.type.bodySmall, color = colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Icon(painterResource(R.drawable.ic_conversation_chevron), null,
            Modifier.size(20.dp).rotate(if (collapsed) -90f else 90f), tint = colors.contentSecondary)
    }
}

@Composable
private fun QuestionActions(draft: QuestionDraft, ready: Boolean, submit: () -> Unit) {
    val index = draft.index
    val secret = draft.questions.any { it.secret }
    FlowRow(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp), Arrangement.spacedBy(8.dp)) {
        if (draft.questions.size > 1) OutlinedButton(onClick = { draft.index-- }, enabled = index > 0) {
            Text(stringResource(R.string.back))
        }
        if (index < draft.questions.lastIndex) {
            OutlinedButton(onClick = { draft.index++ }, enabled = draft.canGoToNextQuestion) {
                Text(stringResource(R.string.question_next))
            }
        } else if (!secret) OutlinedButton(onClick = submit, enabled = ready && draft.answers.all { it.valid }) {
            Text(stringResource(R.string.question_submit))
        }
    }
}

/** What the transcript shows for a call: its state while [pinned], then only what was asked. */
@Composable
internal fun QuestionRecord(id: String, questions: List<ToolQuestion>, timeline: QuestionHistory, running: Boolean, pinned: Boolean) {
    val type = CoderTheme.type
    @Composable
    fun Line(text: String) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Box(Modifier.height(20.dp), contentAlignment = Alignment.Center) { ToolIcon("ask_user_question", running) }
            Text(text, style = type.bodySmall, color = CoderTheme.colors.contentSecondary)
        }
    }
    when {
        running || pinned && questions.isNotEmpty() && id in timeline.pending -> Line(stringResource(R.string.tool_asking))
        questions.isEmpty() -> Text(stringResource(R.string.question_empty), style = type.bodySmall)
        timeline.answered(id) -> questions.forEach { Line(stringResource(R.string.tool_asked, questionText(it))) }
        else -> Column(Modifier.fillMaxWidth().questionCard()) {
            questions.forEachIndexed { i, question ->
                val header = questionHeader(question, i)
                Text(header, Modifier.padding(start = 14.dp, end = 14.dp, top = 14.dp), style = type.label,
                    color = CoderTheme.colors.contentSecondary)
                QuestionStep(question, header, QuestionAnswer(if (question.options.isEmpty()) null else 0), enabled = false) {}
            }
        }
    }
}

@Composable
private fun QuestionStep(question: ToolQuestion, header: String, answer: QuestionAnswer, enabled: Boolean, choose: (QuestionAnswer) -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    QuestionPrompt(question)
    if (question.secret) {
        Text(stringResource(R.string.question_secret), Modifier.padding(start = 14.dp, end = 14.dp, bottom = 12.dp),
            style = type.bodySmall, color = colors.contentSecondary)
        return
    }
    QuestionChoices(question, header, answer, enabled, choose)
}

@Composable
private fun QuestionPrompt(question: ToolQuestion) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val prompt = questionText(question)
    val detail = prompt.substringAfter('\n', "").trim()
    Column(Modifier.padding(start = 14.dp, end = 14.dp, top = 2.dp, bottom = 10.dp), Arrangement.spacedBy(6.dp)) {
        Text(prompt.substringBefore('\n'), Modifier.semantics { heading() }, style = type.listTitle)
        if (detail.isNotEmpty()) Text(detail, style = type.bodySmall, color = colors.contentSecondary)
    }
}

@Composable
private fun QuestionChoices(question: ToolQuestion, header: String, answer: QuestionAnswer, enabled: Boolean,
    choose: (QuestionAnswer) -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Column(Modifier.fillMaxWidth().selectableGroup()) {
        var focusOther by remember { mutableStateOf(false) }
        question.options.forEachIndexed { n, option ->
            AnswerRow(optionLabel(option, n), option.description, answer.option == n, enabled) { choose(answer.copy(option = n)) }
            HorizontalDivider(color = colors.borderDefault)
        }
        AnswerRow(stringResource(R.string.question_other), stringResource(R.string.question_other_description),
            answer.option == null, enabled) {
            choose(answer.copy(option = null))
            focusOther = true
        }
        if (answer.option == null && enabled) {
            val name = stringResource(R.string.question_other_label, header)
            val focus = remember { FocusRequester() }
            if (focusOther) LaunchedEffect(focus) {
                focusOther = false
                focus.requestFocus()
            }
            OutlinedTextField(answer.other, onValueChange = { choose(answer.copy(other = it)) },
                modifier = Modifier.fillMaxWidth().padding(start = 46.dp, end = 14.dp, bottom = 12.dp).focusRequester(focus)
                    .semantics { contentDescription = name },
                placeholder = { Text(stringResource(R.string.question_other_hint), style = type.bodySmall) },
                maxLines = 4, textStyle = type.body)
        }
    }
}

@Composable
private fun AnswerRow(label: String, detail: String, selected: Boolean, enabled: Boolean, choose: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .selectable(selected, enabled = enabled, role = Role.RadioButton, onClick = choose)
        .padding(horizontal = 14.dp, vertical = 10.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        RadioButton(selected, onClick = null, enabled = enabled)
        Column {
            Text(label, style = CoderTheme.type.listTitle)
            if (detail.isNotEmpty()) Text(detail, style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
        }
    }
}

@Composable
internal fun Modifier.questionCard(): Modifier {
    val shape = RoundedCornerShape(12.dp)
    return clip(shape).background(CoderTheme.colors.surfaceSecondary).border(1.dp, CoderTheme.colors.borderDefault, shape)
}

@Composable
private fun questionText(question: ToolQuestion) = question.question.ifEmpty { stringResource(R.string.question_missing) }

@Composable
private fun questionHeader(question: ToolQuestion, index: Int) =
    question.header.ifEmpty { stringResource(R.string.question_number, index + 1) }

@Composable
private fun optionLabel(option: AnswerOption, index: Int) =
    option.label.ifEmpty { stringResource(R.string.question_option, index + 1) }
