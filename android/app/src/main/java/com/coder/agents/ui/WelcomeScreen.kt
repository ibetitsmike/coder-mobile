package com.coder.agents.ui

import android.animation.ValueAnimator
import androidx.annotation.StringRes
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.traversalIndex
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.min
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import kotlin.math.max
import kotlin.math.min

private val margin = 24.dp
private val gap = 12.dp
private val bottomGap = 16.dp
private val contentMax = 520.dp
private val logoHeight = 20.dp
private val paneMin = 376.dp
private const val largestFigure = 1.1f
private const val smallestFigure = 0.6f

/** What has to fit above the content for the eyes to show. */
private val eyesRoom = 350.dp

/** How many times its type size the longest line of the headline is wide, with some room. */
private const val headlineEms = 8.3f

/** The start page (DECISIONS P131): the figure, the headline and the ways in. Time stands still while it is [covered]. */
@Composable
internal fun WelcomeScreen(
    start: StartAnimation, onConnect: () -> Unit, onAbout: () -> Unit, onDemo: () -> Unit,
    onSwitch: (() -> Unit)? = null, covered: Boolean = false,
) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var still by remember { mutableStateOf(!ValueAnimator.areAnimatorsEnabled()) }
    val exploring = touchExplorationEnabled()
    val insets = WindowInsets.safeDrawing.asPaddingValues()
    val direction = LocalLayoutDirection.current
    val density = LocalDensity.current
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val height = maxHeight
        val left = insets.calculateLeftPadding(direction)
        val room = maxWidth - left - insets.calculateRightPadding(direction)
        val beside = room >= paneMin * 2
        val pane = if (beside) min(room / 2, (StartFigure.width * largestFigure).dp) else min(room, contentMax)
        var contentHeight by remember { mutableIntStateOf(0) }
        // These read the measured height, so only the draw phase and derived state may call them.
        fun contentTop(): Dp {
            val content = with(density) { contentHeight.toDp() }
            return (if (beside) (height - content) / 2 else height - insets.calculateBottomPadding() - bottomGap - content).coerceAtLeast(0.dp)
        }
        fun figureEnd() = if (beside) height else contentTop()
        fun figureScale() = minOf((if (beside) pane else room) / StartFigure.width.dp, largestFigure, figureEnd() / eyesRoom)
        val fits by remember(height, room, insets, density) { derivedStateOf { figureScale() >= smallestFigure } }

        LaunchedEffect(lifecycle, start, covered, fits) {
            if (covered) return@LaunchedEffect
            lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
                still = !ValueAnimator.areAnimatorsEnabled()
                if (still) start.end() else if (fits) start.run()
            }
        }

        // Nobody waits for an animation that they cannot see.
        val atOnce = exploring || still || !fits
        fun shown(index: Float) = if (atOnce) 1f else start.shown(index)
        fun Modifier.rises(index: Float) = graphicsLayer {
            translationY = (1 - shown(index)) * max(380.dp.toPx(), (height - contentTop()).toPx())
        }

        val line = CoderTheme.colors.contentPrimary
        val ground = CoderTheme.colors.surfacePrimary
        if (fits) Canvas(Modifier.fillMaxSize().clipToBounds()) {
            val scale = figureScale()
            val figure = StartFigure.width * scale * this.density
            val inset = (room - if (beside) pane * 2 else pane) / 2
            val x = if (layoutDirection == LayoutDirection.Ltr) (left + inset).toPx() else (left + room - inset).toPx() - figure
            drawFigure(start.pose, line, scale * this.density, Offset(x, (1 - shown(1.5f)) * 64.dp.toPx()))
            val end = figureEnd().toPx()
            val fade = min(268.dp.toPx() * scale, end * 0.46f)
            val top = end - fade + (1 - shown(0f)) * 600.dp.toPx()
            if (top < size.height) drawRect(
                Brush.verticalGradient(listOf(ground.copy(alpha = 0f), ground), top, top + fade),
                Offset(0f, top), Size(size.width, size.height - top),
            )
        }

        val logo = @Composable {
            Box(Modifier.padding(top = 24.dp).clipToBounds()) {
                Icon(
                    painterResource(R.drawable.coder_wordmark), stringResource(R.string.wordmark),
                    Modifier.height(logoHeight).graphicsLayer { translationY = (1 - shown(6f)) * size.height * 1.1f },
                )
            }
        }
        val content = @Composable {
            StartContent(
                Modifier.onSizeChanged { contentHeight = it.height }, pane - margin * 2, { rises(it) },
                onConnect, onSwitch, onDemo, onAbout,
            )
        }
        val moves = !still && fits
        if (beside) Row(Modifier.fillMaxSize().screenInsets(), horizontalArrangement = Arrangement.Center) {
            Box(Modifier.width(pane).fillMaxHeight()) {
                if (moves) FigureTap(start, Modifier.matchParentSize())
                Box(Modifier.padding(horizontal = margin)) { logo() }
            }
            Column(
                Modifier.width(pane).fillMaxHeight().verticalScroll(rememberScrollState()).padding(horizontal = margin, vertical = bottomGap),
                verticalArrangement = Arrangement.Center,
            ) { content() }
        } else BoxWithConstraints(Modifier.fillMaxSize().screenInsets()) {
            val viewport = maxHeight
            Box(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).heightIn(min = viewport), Alignment.TopCenter) {
                if (moves) FigureTap(start, Modifier.matchParentSize())
                Column(
                    Modifier.width(pane).heightIn(min = viewport).padding(horizontal = margin).padding(bottom = bottomGap),
                    verticalArrangement = Arrangement.SpaceBetween,
                ) {
                    logo()
                    Box(Modifier.padding(top = 40.dp)) { content() }
                }
            }
        }
    }
}

@Composable
private fun StartContent(
    modifier: Modifier, width: Dp, rises: Modifier.(Float) -> Modifier,
    onConnect: () -> Unit, onSwitch: (() -> Unit)?, onDemo: () -> Unit, onAbout: () -> Unit,
) {
    val size = with(LocalDensity.current) { min(40.sp.toPx(), width.toPx() / headlineEms).toSp() }
    val headline = CoderTheme.type.body.copy(fontSize = size, lineHeight = 1.2.em, fontWeight = FontWeight.Medium)
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(gap)) {
        Column(Modifier.padding(bottom = 48.dp - gap).semantics(mergeDescendants = true) { heading() }) {
            listOf(R.string.welcome_line_1, R.string.welcome_line_2, R.string.welcome_line_3).forEachIndexed { index, line ->
                Text(stringResource(line), Modifier.rises(index.toFloat()), style = headline)
            }
        }
        StartButton(R.string.connect, onConnect, Modifier.fillMaxWidth().rises(3f), primary = true)
        if (onSwitch != null) StartButton(R.string.switch_deployment, onSwitch, Modifier.fillMaxWidth().rises(3.5f))
        SideBySide {
            StartButton(R.string.demo_try, onDemo, Modifier.rises(4f))
            StartButton(R.string.about_coder, onAbout, Modifier.rises(5f)) {
                Icon(painterResource(R.drawable.ic_external), null, Modifier.size(16.dp), CoderTheme.colors.contentSecondary)
            }
        }
    }
}

@Composable
private fun StartButton(
    @StringRes text: Int, onClick: () -> Unit, modifier: Modifier, primary: Boolean = false, trailing: (@Composable () -> Unit)? = null,
) {
    val colors = CoderTheme.colors
    val style = CoderTheme.type.body.copy(
        fontSize = if (primary) 22.sp else 18.sp, lineHeight = 28.sp, textAlign = TextAlign.Center,
        fontWeight = if (primary) FontWeight.SemiBold else FontWeight.Medium,
    )
    Button(
        onClick, modifier.heightIn(min = if (primary) 60.dp else 48.dp),
        shape = RoundedCornerShape(if (primary) 10.dp else 6.dp),
        border = if (primary) null else BorderStroke(1.dp, colors.borderSecondary),
        colors = ButtonDefaults.buttonColors(
            if (primary) colors.surfaceInvert else colors.surfacePrimary,
            if (primary) colors.contentInvert else colors.contentPrimary,
        ),
        contentPadding = PaddingValues(8.dp),
    ) {
        Text(stringResource(text), Modifier.weight(1f, fill = false), style = style)
        if (trailing != null) {
            Spacer(Modifier.width(8.dp))
            trailing()
        }
    }
}

/** Two equal columns, or one below the other where a label does not fit in half the width. */
@Composable
private fun SideBySide(content: @Composable () -> Unit) = Layout(content) { buttons, constraints ->
    val space = gap.roundToPx()
    val half = (constraints.maxWidth - space) / 2
    val fits = buttons.all { it.maxIntrinsicWidth(Constraints.Infinity) <= half }
    val width = if (fits) half else constraints.maxWidth
    val placed = buttons.map { it.measure(Constraints(minWidth = width, maxWidth = width)) }
    layout(constraints.maxWidth, if (fits) placed.maxOf { it.height } else placed.sumOf { it.height } + space * (placed.size - 1)) {
        var at = 0
        placed.forEach {
            if (fits) it.placeRelative(at, 0) else it.placeRelative(0, at)
            at += space + if (fits) width else it.height
        }
    }
}

/** Not a button, which would take the focus of a keyboard for the whole page. */
@Composable
private fun FigureTap(start: StartAnimation, modifier: Modifier) {
    val label = stringResource(if (start.resting) R.string.welcome_replay else R.string.welcome_skip)
    Box(modifier.pointerInput(start) { detectTapGestures { start.skipOrReplay() } }.semantics {
        contentDescription = label
        role = Role.Button
        traversalIndex = 1f
        onClick { start.skipOrReplay(); true }
    })
}

private fun DrawScope.drawFigure(pose: StartAnimation.Pose, color: Color, scale: Float, origin: Offset) {
    val lines = StartFigure.edges(pose.pull, pose.swing, pose.open)
    for (at in lines.indices step StartFigure.edgeSize) {
        fun color(index: Int) = color.copy(alpha = (lines[at + index] * pose.opacity).coerceIn(0f, 1f))
        val from = origin + Offset(lines[at], lines[at + 1]) * scale
        val to = origin + Offset(lines[at + 2], lines[at + 3]) * scale
        drawLine(Brush.linearGradient(listOf(color(4), color(5)), from, to), from, to, 1.dp.toPx(), StrokeCap.Round)
    }
}

@Composable
internal fun LineCounts(added: Int, deleted: Int) {
    Text(lineCountsText(added, deleted), style = CoderTheme.type.mono)
}

@Composable
internal fun lineCountsText(added: Int, deleted: Int, bright: Boolean = false): AnnotatedString {
    val colors = CoderTheme.colors
    return buildAnnotatedString {
        withStyle(SpanStyle(color = if (bright) colors.contentSuccess else colors.gitAdded)) { append("+$added") }
        append(" ")
        withStyle(SpanStyle(color = if (bright) colors.badgeRedContent else colors.gitDeleted)) { append("−$deleted") }
    }
}
