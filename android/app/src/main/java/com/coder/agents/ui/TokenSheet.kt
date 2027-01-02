package com.coder.agents.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.auth.displayHost
import com.coder.agents.ui.theme.CoderTheme
import okhttp3.HttpUrl

/** The backup for the browser sign-in (DECISIONS O18): paste the session token that the deployment shows for `coder login`. */
@Composable
internal fun TokenSheet(
    origin: HttpUrl,
    busy: Boolean,
    onOpenPage: (HttpUrl) -> Unit,
    onToken: (HttpUrl, String, onFailure: (Int) -> Unit) -> Unit,
    dismiss: () -> Unit,
) {
    val context = LocalContext.current
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    // Not saved with the activity's state, which the system can write to disk.
    var token by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<Int?>(null) }
    fun edit(text: String) {
        token = text
        error = null
    }
    fun submit() {
        if (busy || token.isBlank()) return
        error = null
        onToken(origin, token) { error = it }
    }
    val title = stringResource(R.string.token_title)
    val label = stringResource(R.string.token_label)
    AgentSheet(onDismissRequest = dismiss, modifier = Modifier.semantics { paneTitle = title }, canHide = { !busy }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(top = 12.dp, bottom = 32.dp)) {
            Text(title, Modifier.semantics { heading() }, style = type.heading)
            Text(stringResource(R.string.token_body, origin.displayHost), Modifier.padding(top = 12.dp, bottom = 16.dp),
                style = type.body, color = colors.contentSecondary)
            CoderButton(stringResource(R.string.token_open), onClick = { onOpenPage(origin) }, outlined = true, enabled = !busy)
            Text(label, Modifier.padding(top = 24.dp, bottom = 8.dp).clearAndSetSemantics {}, style = type.bodySmall)
            OutlinedTextField(
                value = token,
                onValueChange = ::edit,
                modifier = Modifier.fillMaxWidth().semantics { contentDescription = label },
                enabled = !busy,
                singleLine = true,
                isError = error != null,
                visualTransformation = @Suppress("DEPRECATION") PasswordVisualTransformation(),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false, imeAction = ImeAction.Go),
                keyboardActions = KeyboardActions(onGo = { submit() }),
                shape = RoundedCornerShape(6.dp),
                colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = colors.contentLink,
                    unfocusedBorderColor = colors.borderDefault, cursorColor = colors.contentLink),
                trailingIcon = {
                    if (busy) CoderSpinner() else TextButton(onClick = { context.clipboardText()?.let { edit(it.trim()) } }) {
                        Text(stringResource(R.string.token_paste), color = colors.contentLink)
                    }
                },
            )
            Text(stringResource(error ?: R.string.token_hint),
                Modifier.padding(top = 6.dp, bottom = 24.dp).semantics { liveRegion = LiveRegionMode.Polite },
                style = type.caption, color = if (error != null) colors.contentDestructive else colors.contentSecondary)
            CoderButton(stringResource(R.string.token_sign_in), onClick = ::submit, enabled = !busy && token.isNotBlank())
        }
    }
}
