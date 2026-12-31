package com.coder.agents.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderDarkPalette
import com.coder.agents.ui.theme.CoderTheme

internal enum class HomeTab(val label: Int, val icon: Int, val weight: Float) {
    Chats(R.string.home_chats, R.drawable.ic_tab_chats, 1f),
    Projects(R.string.projects_title, R.drawable.ic_tab_projects, 1.15f),
    Automate(R.string.home_automate, R.drawable.ic_tab_automate, 1.3f),
    Workspaces(R.string.workspaces_title, R.drawable.ic_workspaces, 1.45f),
}

@Composable
internal fun HomeBar(
    tabs: List<HomeTab>,
    selected: HomeTab?,
    onSelect: (HomeTab) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = CoderTheme.colors
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))
            .padding(horizontal = 16.dp, vertical = 8.dp)
            .heightIn(min = 72.dp),
        shape = RoundedCornerShape(16.dp),
        color = colors.surfaceSecondary,
        contentColor = colors.contentPrimary,
        border = if (colors == CoderDarkPalette) null else BorderStroke(1.dp, colors.borderDefault),
        tonalElevation = 0.dp,
        shadowElevation = 0.dp,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth().heightIn(min = 72.dp)
                .padding(start = 8.dp, end = 8.dp).selectableGroup(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            tabs.forEach { tab ->
                HomeBarItem(
                    tab = tab,
                    selected = selected == tab,
                    modifier = Modifier.weight(tab.weight),
                    onSelect = { onSelect(tab) },
                )
            }
        }
    }
}

@Composable
private fun HomeBarItem(
    tab: HomeTab,
    selected: Boolean,
    modifier: Modifier,
    onSelect: () -> Unit,
) {
    val colors = CoderTheme.colors
    val color = selectionColor(selected, colors.contentPrimary, colors.contentSecondary)
    Column(
        modifier = modifier.heightIn(min = 72.dp).selectable(
            selected = selected,
            role = Role.Tab,
            interactionSource = null,
            indication = null,
            onClick = onSelect,
        ),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically),
    ) {
        Icon(
            painterResource(tab.icon),
            contentDescription = null,
            modifier = Modifier.size(22.dp),
            tint = color,
        )
        Text(
            stringResource(tab.label),
            modifier = Modifier.fillMaxWidth(),
            color = color,
            style = CoderTheme.type.label.copy(
                fontSize = 11.sp,
                lineHeight = 13.sp,
                fontWeight = FontWeight.SemiBold,
            ),
            textAlign = TextAlign.Center,
            maxLines = 1,
            softWrap = false,
            overflow = TextOverflow.Visible,
            autoSize = TextAutoSize.StepBased(minFontSize = 9.sp, maxFontSize = 11.sp),
        )
    }
}
