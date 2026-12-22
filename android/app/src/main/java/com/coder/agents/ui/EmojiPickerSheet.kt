package com.coder.agents.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.chats.EmojiCategory
import com.coder.agents.chats.EmojiPickerModel
import com.coder.agents.chats.PickerItem
import com.coder.agents.chats.SkinTone
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.launch

// The icon field's picker (IconField/EmojiPicker.tsx): the category bar, the
// search field with the skin-tone button, and the grid of emoji and Coder's
// icons. Emoji draw from the system font; icons load through the
// deployment's icon store.
@Composable
internal fun EmojiPickerSheet(model: EmojiPickerModel, onPick: (String) -> Unit, onDismiss: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val gridLabel = stringResource(R.string.projects_picker_grid)
    val categoriesLabel = stringResource(R.string.projects_picker_categories)
    val grid = rememberLazyGridState()
    val scope = rememberCoroutineScope()
    val itemIDs = remember(model) { model.data.entries.map { it.emoji }.toSet() }
    LaunchedEffect(grid, model) {
        snapshotFlow { grid.layoutInfo.visibleItemsInfo.firstOrNull()?.key }.collect { key ->
            val id = key as? String
            if (id != null && id in itemIDs) model.showVisibleItems(listOf(id))
        }
    }
    fun jump(category: EmojiCategory) {
        val first = model.showCategory(category.index)
        scope.launch {
            var offset = 0
            var target = -1
            for (section in model.sections) {
                if (first != null && section.items.firstOrNull()?.id == first) {
                    target = offset
                    break
                }
                offset += 1 + section.items.size
            }
            if (target >= 0) grid.scrollToItem(target)
        }
    }
    AgentSheet(onDismissRequest = onDismiss,
        modifier = Modifier.semantics { paneTitle = gridLabel }) {
        Column(Modifier.fillMaxWidth().height(480.dp)) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp),
                verticalAlignment = Alignment.Bottom) {
                for (category in model.data.categories) {
                    val current = model.currentCategory == category.index
                    Box(
                        Modifier.weight(1f).heightIn(min = 48.dp)
                            .clickable(onClickLabel = category.label) { jump(category) }
                            .semantics {
                                contentDescription = category.label
                                selected = current
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            if (category.index == iconCategory) {
                                Icon(painterResource(R.drawable.ic_folder), null, Modifier.size(16.dp),
                                    tint = if (current) colors.contentPrimary else colors.contentSecondary)
                            } else {
                                Text(categorySymbol(category.index), fontSize = 15.sp, maxLines = 1)
                            }
                            if (current) {
                                Box(Modifier.padding(top = 2.dp).width(20.dp).height(2.dp)
                                    .background(colors.contentLink, RoundedCornerShape(1.dp)))
                            }
                        }
                    }
                }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                val search = stringResource(R.string.projects_picker_search)
                OutlinedTextField(
                    model.query,
                    onValueChange = { model.query = it },
                    modifier = Modifier.weight(1f).heightIn(min = 48.dp),
                    placeholder = { Text(search, style = type.body, color = colors.contentSecondary) },
                    singleLine = true,
                    textStyle = type.body,
                    shape = RoundedCornerShape(12.dp),
                    colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = colors.borderControl,
                        focusedBorderColor = colors.contentLink, focusedLabelColor = colors.contentLink),
                )
                if (model.query.isNotEmpty()) {
                    TextButton(onClick = { model.query = "" }, Modifier.heightIn(min = 48.dp)) {
                        Text(stringResource(R.string.projects_picker_clear), style = type.body)
                    }
                }
                val defaultTone = stringResource(R.string.projects_picker_skin_tone_default)
                val toneName = if (model.skinTone == SkinTone.None) defaultTone else model.skinTone.raw
                val toneDescription = stringResource(R.string.projects_picker_skin_tone, toneName)
                TextButton(onClick = { model.cycleSkinTone() }, Modifier.heightIn(min = 48.dp)) {
                    Text(model.skinToneSample, fontSize = 18.sp, modifier = Modifier.semantics {
                        contentDescription = toneDescription
                    })
                }
            }
            BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
                // Nine at the default size, as the web's grid (EmojiPicker.tsx:70-74);
                // larger text sizes drop columns.
                val columns = minOf(9, maxOf(3, (maxWidth.value / 36f).toInt().coerceAtLeast(1)))
                LazyVerticalGrid(
                    columns = GridCells.Fixed(columns),
                    state = grid,
                    modifier = Modifier.fillMaxSize().semantics { contentDescription = gridLabel },
                    contentPadding = PaddingValues(start = 8.dp, end = 8.dp, bottom = 8.dp),
                ) {
                    for (section in model.sections) {
                        item(key = "category-${section.category.index}", span = { GridItemSpan(maxLineSpan) }) {
                            Text(section.category.label, style = type.caption, color = colors.contentSecondary,
                                maxLines = 1, overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 4.dp, start = 4.dp)
                                    .semantics { heading() })
                        }
                        items(section.items, key = { it.id }) { cell -> PickerCell(cell, onPick) }
                    }
                }
                if (model.sections.isEmpty()) {
                    Text(stringResource(R.string.projects_picker_empty), Modifier.align(Alignment.Center),
                        style = type.body, color = colors.contentSecondary)
                }
            }
        }
    }
}

@Composable
private fun PickerCell(item: PickerItem, onPick: (String) -> Unit) {
    Box(
        Modifier.fillMaxWidth().height(48.dp)
            .clickable(onClickLabel = item.label) { onPick(item.value) }
            .semantics { contentDescription = item.label },
        contentAlignment = Alignment.Center,
    ) {
        if (item.isIcon) {
            IconTile(item.label, item.emoji, size = 28.dp)
        } else {
            Text(item.emoji, fontSize = 24.sp, maxLines = 1)
        }
    }
}

// The categories the data ships, with the glyph each button draws. The
// icons category uses the folder glyph.
private const val iconCategory = 100

private val categoryGlyphs = mapOf(
    0 to "\uD83D\uDE00", 1 to "\uD83D\uDC4B", 3 to "\uD83D\uDC3B", 4 to "\uD83C\uDF4E",
    5 to "\uD83D\uDE97", 6 to "\u26BD", 7 to "\uD83D\uDCA1", 8 to "\u2764\uFE0F", 9 to "\uD83D\uDEA9",
)

private fun categorySymbol(index: Int) = categoryGlyphs[index].orEmpty()
