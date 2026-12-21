package com.coder.agents.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.ModelCatalog
import com.coder.agents.conversation.ModelSetup
import com.coder.agents.ui.theme.CoderDarkPalette
import com.coder.agents.ui.theme.CoderTheme
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl

internal sealed interface AgentSetupNotice {
    data object Unavailable : AgentSetupNotice
    data class Unsupported(val names: List<String>, val providers: HttpUrl?) : AgentSetupNotice
    data class AdminSetup(val providers: HttpUrl?, val models: HttpUrl?) : AgentSetupNotice
}

internal fun agentSetupNotice(catalog: ModelCatalog?, setup: ModelSetup?): AgentSetupNotice? {
    if (catalog == null || setup == null) return null
    val admin = setup as? ModelSetup.Admin
    val needsProvider = admin?.providerCount == 0
    val needsModel = catalog.options.isEmpty()
    if (!needsProvider && !needsModel) return null
    if (catalog.unsupportedProviders.isNotEmpty()) {
        return AgentSetupNotice.Unsupported(catalog.unsupportedProviders, admin?.providers)
    }
    if (admin == null) return AgentSetupNotice.Unavailable
    return AgentSetupNotice.AdminSetup(admin.providers.takeIf { needsProvider }, admin.models.takeIf { needsModel })
}

@Composable
private fun formatProviderList(names: List<String>): String = when (names.size) {
    1 -> names.first()
    2 -> stringResource(R.string.agent_setup_pair, names.first(), names.last())
    else -> stringResource(R.string.agent_setup_list, names.dropLast(1).joinToString(", "), names.last())
}

@Composable
internal fun AgentSetupNotice(notice: AgentSetupNotice?, open: (HttpUrl) -> Unit) {
    if (notice == null) return
    val colors = CoderTheme.colors
    val background = if (colors == CoderDarkPalette) colors.surfaceTertiary else colors.surfaceSecondary
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp), color = background) {
        Column(Modifier.padding(horizontal = 16.dp)) {
            when (notice) {
                AgentSetupNotice.Unavailable -> Text(stringResource(R.string.agent_setup_unavailable),
                    Modifier.padding(vertical = 10.dp), style = CoderTheme.type.bodySmall, color = colors.contentPrimary)
                is AgentSetupNotice.Unsupported -> {
                    val prefix = if (notice.names.size == 1) R.string.agent_setup_single else R.string.agent_setup_multiple
                    SetupLink(stringResource(prefix, formatProviderList(notice.names)),
                        stringResource(R.string.agent_setup_link_docs),
                        if (notice.providers == null) stringResource(R.string.agent_setup_unsupported_member) else ".",
                    ) { open("https://coder.com/docs/coder-agents/models#providers".toHttpUrl()) }
                    if (notice.providers != null) {
                        SetupLink(stringResource(R.string.agent_setup_unsupported_admin),
                            stringResource(R.string.agent_setup_link_provider),
                            " " + stringResource(R.string.agent_setup_unsupported_tail),
                        ) { open(notice.providers) }
                    }
                }
                is AgentSetupNotice.AdminSetup -> {
                    val prefix = stringResource(R.string.agent_setup_provider_prefix)
                    if (notice.providers != null) {
                        SetupLink(prefix, stringResource(R.string.agent_setup_link_provider),
                            if (notice.models == null) "." else "",
                        ) { open(notice.providers) }
                    }
                    if (notice.models != null) {
                        SetupLink(if (notice.providers == null) prefix else stringResource(R.string.agent_setup_then_model),
                            stringResource(R.string.agent_setup_link_model), ".",
                        ) { open(notice.models) }
                    }
                }
            }
        }
    }
}

@Composable
internal fun ModelKeyHelp(catalog: ModelCatalog?, apiKeys: HttpUrl, open: (HttpUrl) -> Unit) {
    if (catalog?.showKeyHelp != true) return
    SetupLink(stringResource(R.string.agent_setup_keys_prefix), stringResource(R.string.agent_setup_keys_link),
        " " + stringResource(R.string.agent_setup_keys_tail), secondary = true,
    ) { open(apiKeys) }
}

@Composable
private fun SetupLink(prefix: String, label: String, suffix: String, secondary: Boolean = false, onClick: () -> Unit) {
    val colors = CoderTheme.colors
    val message = buildAnnotatedString {
        append(prefix)
        append(' ')
        withStyle(SpanStyle(color = colors.contentLink, textDecoration = TextDecoration.Underline)) { append(label) }
        append(suffix)
    }
    TextButton(onClick, modifier = Modifier.heightIn(min = 48.dp), contentPadding = PaddingValues(vertical = 4.dp)) {
        Text(message, Modifier.fillMaxWidth(), style = CoderTheme.type.bodySmall,
            color = if (secondary) colors.contentSecondary else colors.contentPrimary)
    }
}
