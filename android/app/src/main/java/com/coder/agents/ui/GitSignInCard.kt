package com.coder.agents.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.coder.agents.R
import com.coder.agents.git.GitSignIn
import com.coder.agents.ui.theme.CoderTheme

/** Diffs use the chat owner's sign-in, so only the owner gets the button. */
@Composable
internal fun GitSignInCard(auth: GitSignIn, owned: Boolean, onReturn: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val context = LocalContext.current
    var left by remember { mutableStateOf(false) }
    LifecycleResumeEffect(Unit) {
        if (left) onReturn()
        left = false
        onPauseOrDispose { left = true }
    }
    Surface(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), shape = RoundedCornerShape(16.dp),
        color = colors.surfacePrimary, border = BorderStroke(1.dp, colors.contentWarning.copy(alpha = 0.5f))) {
        Row(Modifier.padding(12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(painterResource(R.drawable.ic_error), null, Modifier.size(20.dp), tint = colors.contentWarning)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(stringResource(R.string.git_sign_in_title, auth.provider), Modifier.semantics { heading() },
                    style = type.listTitle)
                Text(stringResource(if (owned) R.string.git_sign_in_owner else R.string.git_sign_in_viewer, auth.provider),
                    style = type.bodySmall, color = colors.contentSecondary)
                if (auth.failed) Text(stringResource(R.string.git_refresh_failed), style = type.bodySmall,
                    color = colors.contentDestructive)
                if (owned && auth.url != null) Button(onClick = { context.openWebLink(auth.url) }) {
                    Text(stringResource(R.string.git_sign_in, auth.provider))
                }
            }
        }
    }
}
