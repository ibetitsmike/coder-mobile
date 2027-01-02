package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import kotlin.math.roundToInt

internal class PageSearch(
    val text: String,
    val onText: (String) -> Unit,
    val placeholder: Int,
    val open: Boolean,
    val onOpen: (Boolean) -> Unit,
    val trailing: @Composable () -> Unit = {},
)

internal class PageFilter(val label: Int, val active: Boolean, val onOpen: () -> Unit)

/** The head of a list in a wide window. [onRail] brings back the closed rail, and [onJump] searches everywhere. */
internal class WideHeader(val onRail: (() -> Unit)?, val onJump: ((String) -> Unit)?,
    /** How much of the button for [onRail] shows while the rail moves. */
    val railButton: () -> Float = { 1f })

private val titleStart = 12.dp
private val headHeight = 60.dp
private val logoWidth = 35.dp
private val logoGap = 14.dp

internal val LocalWideHeader = compositionLocalOf<WideHeader?> { null }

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
    val wide = LocalWideHeader.current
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
            Modifier.fillMaxWidth().height(if (wide != null) 74.dp else headHeight).padding(horizontal = 16.dp),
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
                wide?.onJump?.let { jump ->
                    IconButton(onClick = {
                        val text = search.text
                        closeSearch()
                        jump(text)
                    }) { Icon(painterResource(R.drawable.ic_jump), stringResource(R.string.jump_title)) }
                }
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
    val exitDemo = LocalExitDemo.current
    val buttons: @Composable () -> Unit = {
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
    }
    val count = listOfNotNull(search, filter).size
    if (wide != null) return WideHead(stringResource(title), CoderTheme.type.heading.copy(fontSize = 24.sp, lineHeight = 30.sp),
        wide, count, buttons)
    val style = CoderTheme.type.heading
    Row(
        Modifier.fillMaxWidth().heightIn(min = headHeight).padding(start = 24.dp, end = 14.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (exitDemo != null) DemoTitle(stringResource(title), style, exitDemo, Modifier.weight(1f))
        else LogoTitle(stringResource(title), style, Modifier.weight(1f))
        if (count > 0) Box(contentAlignment = Alignment.Center) {
            Box(Modifier.matchParentSize().padding(vertical = 2.dp).background(CoderTheme.colors.surfaceRaised, CircleShape)
                .border(1.dp, CoderTheme.colors.borderDefault, CircleShape))
            Row { buttons() }
        }
        LocalPageAccount.current()
    }
}

/** A title without room first loses the logo, and then gets smaller. */
@Composable
private fun LogoTitle(title: String, style: TextStyle, modifier: Modifier) {
    val measurer = rememberTextMeasurer()
    BoxWithConstraints(modifier) {
        val text = with(LocalDensity.current) { measurer.measure(title, style, softWrap = false, maxLines = 1).size.width.toDp() }
        val logo = text + logoWidth + logoGap <= maxWidth
        // A little less, or rounding could still cut the title.
        val scale = if (text > maxWidth) maxWidth / text * 0.99f else 1f
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(logoGap)) {
            if (logo) {
                Icon(painterResource(R.drawable.ic_coder_short), null, tint = CoderTheme.colors.contentPrimary)
            }
            Text(title, Modifier.semantics { heading() }, style = style.scaled(scale, LocalDensity.current), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** A title that has no room beside the [count] buttons goes below them, and gets smaller before it is cut. */
@Composable
private fun WideHead(title: String, style: TextStyle, wide: WideHeader, count: Int, buttons: @Composable () -> Unit) {
    val exitDemo = LocalExitDemo.current
    val measurer = rememberTextMeasurer()
    BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 13.dp)) {
        val text = with(LocalDensity.current) { measurer.measure(title, style, softWrap = false, maxLines = 1).size.width.toDp() }
        val room = maxWidth - titleStart
        val below = text > room - 48.dp * count - if (wide.onRail != null) 48.dp * wide.railButton() else 0.dp
        // A little less, or rounding could still cut the title.
        val scale = if (text > room) room / text * 0.99f else 1f
        val name: @Composable (Modifier) -> Unit = { modifier ->
            val place = modifier.padding(start = titleStart)
            if (exitDemo != null) DemoTitle(title, style, exitDemo, place)
            else Text(title, place.semantics { heading() }, maxLines = 1,
                style = style.scaled(scale, LocalDensity.current))
        }
        Column {
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                wide.onRail?.let {
                    Box(Modifier.graphicsLayer { alpha = wide.railButton() }.layout { measurable, constraints ->
                        val button = measurable.measure(constraints)
                        layout((button.width * wide.railButton()).roundToInt(), button.height) { button.placeRelative(0, 0) }
                    }) { RoundButton(R.drawable.ic_menu, stringResource(R.string.rail_open), onClick = it) }
                }
                if (below) Spacer(Modifier.weight(1f)) else name(Modifier.weight(1f))
                if (count > 0) Row(Modifier.border(1.dp, CoderTheme.colors.borderDefault, CircleShape)) { buttons() }
            }
            if (below) name(Modifier)
        }
    }
}

@Composable
internal fun Modifier.pageInsets() = windowInsetsPadding(WindowInsets.safeDrawing)
