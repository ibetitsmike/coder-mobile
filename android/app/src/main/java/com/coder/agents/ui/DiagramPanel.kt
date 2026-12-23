package com.coder.agents.ui

import android.graphics.Bitmap
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.onVisibilityChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderDarkPalette
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun DiagramPreview(source: String, incomplete: Boolean, fallback: @Composable () -> Unit) {
    val context = LocalContext.current.applicationContext
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val dark = CoderTheme.colors == CoderDarkPalette
    val cache = LocalRenderCache.current?.diagrams
    key(source, dark, incomplete) {
        var visible by remember { mutableStateOf(false) }
        val cacheKey = remember { DiagramKey(source, dark) }
        var result by remember { mutableStateOf<DiagramResult?>(if (incomplete) null else cache?.get(cacheKey)) }
        LaunchedEffect(visible, lifecycle) {
            if (incomplete || !visible || result != null) return@LaunchedEffect
            lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
                if (result == null) result = renderDiagram(context, source, dark)
                    .also { if (it is DiagramResult.Image) cache?.put(cacheKey, it) }
            }
        }
        Box(Modifier.fillMaxWidth().onVisibilityChanged { visible = it }) {
            DiagramPanel(result, fallback)
        }
    }
}

@Composable
private fun DiagramPanel(result: DiagramResult?, fallback: @Composable () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val shape = RoundedCornerShape(8.dp)
    val border = BorderStroke(1.dp, colors.borderDefault)
    when (result) {
        is DiagramResult.Error -> Surface(
            shape = shape,
            color = colors.surfacePrimary,
            border = border,
            modifier = Modifier.fillMaxWidth(),
        ) {
            Column {
                Row(
                    Modifier.fillMaxWidth().background(colors.badgeOrangeSurface)
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Icon(painterResource(R.drawable.ic_error), null,
                        Modifier.padding(top = 1.dp).size(14.dp), tint = colors.contentWarning)
                    Column(Modifier.weight(1f)) {
                        Text(stringResource(R.string.diagram_error), style = type.label, color = colors.contentWarning)
                        Text(result.message.trim(), style = type.mono, color = colors.contentWarning)
                    }
                }
                fallback()
            }
        }
        null -> Surface(
            shape = shape,
            color = colors.surfacePrimary,
            border = border,
            modifier = Modifier.fillMaxWidth().heightIn(min = 160.dp),
        ) {
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    CoderSpinner(label = null)
                    Text(stringResource(R.string.diagram_pending), style = type.caption, color = colors.contentSecondary)
                }
            }
        }
        is DiagramResult.Image -> {
            var open by remember { mutableStateOf(false) }
            val view = stringResource(R.string.diagram_view)
            Surface(
                onClick = { open = true },
                shape = shape,
                color = colors.surfacePrimary,
                border = border,
                modifier = Modifier.fillMaxWidth().semantics { onClick(label = view, action = null) },
            ) {
                Image(result.bitmap.asImageBitmap(), result.description.ifBlank { view },
                    Modifier.padding(16.dp).heightIn(max = 360.dp))
            }
            if (open) DiagramDialog(result.bitmap, result.description) { open = false }
        }
    }
}

@Composable
private fun DiagramDialog(bitmap: Bitmap, description: String, dismiss: () -> Unit) {
    val colors = CoderTheme.colors
    val title = stringResource(R.string.diagram_title)
    Dialog(onDismissRequest = dismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        BoxWithConstraints {
            Surface(
                shape = RoundedCornerShape(8.dp),
                color = colors.surfacePrimary,
                border = BorderStroke(1.dp, colors.borderDefault),
                modifier = Modifier.fillMaxWidth(0.9f).heightIn(max = maxHeight * 0.85f).semantics { paneTitle = title },
            ) {
                Column(Modifier.padding(8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Image(bitmap.asImageBitmap(), description.ifBlank { title },
                        Modifier.weight(1f, fill = false).aspectRatio(bitmap.width.toFloat() / bitmap.height))
                    Spacer(Modifier.size(8.dp))
                    TextButton(dismiss) { Text(stringResource(R.string.back)) }
                }
            }
        }
    }
}
