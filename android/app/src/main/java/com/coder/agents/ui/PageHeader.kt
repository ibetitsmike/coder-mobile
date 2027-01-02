package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

internal class PageSearch(
    val text: String,
    val onText: (String) -> Unit,
    val placeholder: Int,
    val open: Boolean,
    val onOpen: (Boolean) -> Unit,
    val trailing: @Composable () -> Unit = {},
)

internal class PageFilter(val label: Int, val active: Boolean, val onOpen: () -> Unit)

@Composable
internal fun compactWindow(): Boolean = with(LocalDensity.current) {
    LocalWindowInfo.current.containerSize.width.toDp() < railThreshold
}

@Composable
internal fun PageHeader(
    title: Int,
    search: PageSearch? = null,
    filter: PageFilter? = null,
    preview: Boolean = false,
) {
    val field = remember { FocusRequester() }
    if (search != null && !preview) KeyShortcuts {
        if (it != KeyShortcut.Find) return@KeyShortcuts false
        if (search.open) field.requestFocus() else search.onOpen(true)
        true
    }
    fun closeSearch() {
        search?.let {
            it.onText("")
            it.onOpen(false)
        }
    }
    if (search?.open == true) {
        if (!preview) BackHandler(onBack = ::closeSearch)
        Row(
            Modifier.fillMaxWidth().height(74.dp).padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            SearchField(
                search.text,
                search.onText,
                stringResource(search.placeholder),
                Modifier.weight(1f),
                autofocus = !preview,
                requester = field,
            ) {
                search.trailing()
                IconButton(onClick = ::closeSearch) {
                    Icon(
                        painterResource(R.drawable.ic_queue_remove),
                        stringResource(R.string.personal_instructions_clear),
                    )
                }
            }
        }
        return
    }
    val style = CoderTheme.type.heading.copy(fontSize = 24.sp, lineHeight = 30.sp)
    val exitDemo = LocalExitDemo.current
    Row(
        Modifier.fillMaxWidth().heightIn(min = 74.dp).padding(end = 15.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (exitDemo != null) DemoTitle(stringResource(title), style, exitDemo, Modifier.weight(1f).padding(start = 16.dp))
        else Text(
            stringResource(title),
            Modifier.weight(1f).padding(start = 30.dp).semantics { heading() },
            style = style,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.CenterVertically) {
            search?.let {
                IconButton(onClick = { it.onOpen(true) }, modifier = Modifier.size(48.dp)) {
                    Icon(painterResource(R.drawable.ic_search), stringResource(it.placeholder))
                }
            }
            filter?.let {
                val filterState = stringResource(R.string.page_filter_on)
                IconButton(onClick = it.onOpen, modifier = Modifier.size(48.dp)) {
                    Icon(
                        painterResource(R.drawable.ic_filter),
                        stringResource(it.label),
                        Modifier.semantics {
                            if (it.active) stateDescription = filterState
                        },
                        tint = if (it.active) CoderTheme.colors.contentLink else CoderTheme.colors.contentPrimary,
                    )
                }
            }
            LocalPageAccount.current()
        }
    }
}

@Composable
internal fun Modifier.pageInsets() = windowInsetsPadding(WindowInsets.safeDrawing)
