package com.coder.agents.ui

import androidx.annotation.DrawableRes
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

@Composable
fun OnboardingPage(sidePadding: Dp = 24.dp, content: @Composable ColumnScope.() -> Unit) {
    BoxWithConstraints(
        Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing.union(WindowInsets(top = 44.dp))),
        contentAlignment = Alignment.TopCenter,
    ) {
        Column(
            modifier = Modifier.widthIn(max = 520.dp).fillMaxWidth()
                .verticalScroll(rememberScrollState()).heightIn(min = maxHeight)
                .padding(horizontal = sidePadding).padding(bottom = 16.dp),
            content = content,
        )
    }
}

@Composable
fun CoderButton(text: String, onClick: () -> Unit, outlined: Boolean = false, enabled: Boolean = true) {
    val colors = CoderTheme.colors
    Button(
        onClick = onClick,
        enabled = enabled,
        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
        shape = RoundedCornerShape(8.dp),
        border = if (outlined) BorderStroke(1.dp, colors.borderDefault) else null,
        colors = ButtonDefaults.buttonColors(
            containerColor = if (outlined) Color.Transparent else colors.surfaceInvert,
            contentColor = if (outlined) colors.contentPrimary else colors.contentInvert,
            disabledContainerColor = colors.surfaceTertiary,
            disabledContentColor = colors.contentSecondary,
        ),
    ) {
        Text(text, textAlign = TextAlign.Center, style = if (outlined) CoderTheme.type.listTitle else CoderTheme.type.button)
    }
}

@Composable
fun OnboardingNote(@DrawableRes icon: Int, text: String) {
    Row(Modifier.padding(bottom = 20.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(painterResource(icon), null, Modifier.size(20.dp), tint = CoderTheme.colors.contentSecondary)
        Text(text, style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
    }
}

@Composable
fun CoderSpinner(
    size: Dp = 18.dp,
    tint: Color = CoderTheme.colors.contentPrimary,
    label: String? = stringResource(R.string.working),
    periodMillis: Int = 900,
) {
    val colors = CoderTheme.colors
    val angle = if (android.animation.ValueAnimator.areAnimatorsEnabled()) rememberInfiniteTransition().animateFloat(
        initialValue = 0f, targetValue = 360f,
        animationSpec = infiniteRepeatable(tween(periodMillis, easing = LinearEasing)),
    ) else null
    Canvas(Modifier.size(size).padding(1.dp).semantics { if (label != null) contentDescription = label }) {
        val stroke = Stroke(2.dp.toPx())
        drawCircle(colors.surfaceQuaternary, style = stroke)
        drawArc(tint, (angle?.value ?: 0f) - 135f, 90f, false, style = stroke)
    }
}
