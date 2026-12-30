package com.coder.agents.ui

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.webLink
import okhttp3.HttpUrl

internal class LinkQuestion {
    var url by mutableStateOf<HttpUrl?>(null)

    companion object {
        val saver = Saver<LinkQuestion, String>(
            save = { it.url?.toString().orEmpty() },
            restore = { value -> LinkQuestion().apply { url = value.takeIf { it.isNotEmpty() }?.webLink() } },
        )
    }
}

// A screen outside LinkQuestions opens no such link.
internal val LocalLinkQuestion = staticCompositionLocalOf<LinkQuestion?> { null }

@Composable
internal fun LinkQuestionDialog(question: LinkQuestion) {
    val url = question.url ?: return
    val context = LocalContext.current
    AlertDialog(
        onDismissRequest = { question.url = null },
        title = { Text(stringResource(R.string.link_question_title), style = CoderTheme.type.heading) },
        text = {
            Text(url.toString(), Modifier.fillMaxWidth().verticalScroll(rememberScrollState()), style = CoderTheme.type.mono)
        },
        confirmButton = {
            TextButton(onClick = {
                context.openWebLink(url)
                question.url = null
            }) { Text(stringResource(R.string.link_question_open)) }
        },
        dismissButton = {
            TextButton(onClick = { question.url = null }) { Text(stringResource(android.R.string.cancel)) }
        },
    )
}

@Composable
internal fun LinkQuestions(content: @Composable () -> Unit) {
    val question = rememberSaveable(saver = LinkQuestion.saver) { LinkQuestion() }
    CompositionLocalProvider(LocalLinkQuestion provides question) {
        content()
        LinkQuestionDialog(question)
    }
}
