package com.coder.agents.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.ui.LinkQuestion
import com.coder.agents.ui.LinkQuestionDialog
import com.coder.agents.ui.LocalLinkQuestion

private val LocalPalette = staticCompositionLocalOf { CoderLightPalette }

internal const val largeTextScale = 1.3f

object CoderTheme {
    val colors: CoderPalette @Composable get() = LocalPalette.current
    val type = CoderType
}

object CoderType {
    private val geist = FontFamily(
        Font(R.font.geist_regular),
        Font(R.font.geist_medium, FontWeight.Medium),
        Font(R.font.geist_semibold, FontWeight.SemiBold),
    )
    private val geistMono = FontFamily(Font(R.font.geist_mono_regular))

    val body = TextStyle(fontFamily = geist, fontSize = 16.sp, lineHeight = 24.sp)
    val prose = body.copy(textDirection = TextDirection.Content)
    val display = body.copy(fontSize = 32.sp, lineHeight = 37.sp, fontWeight = FontWeight.SemiBold, letterSpacing = (-0.02).em)
    val title = display.copy(fontSize = 24.sp, lineHeight = 30.sp, letterSpacing = (-0.01).em)
    val heading = body.copy(fontSize = 20.sp, lineHeight = 25.sp, fontWeight = FontWeight.SemiBold)
    val barTitle = body.copy(lineHeight = 22.sp, fontWeight = FontWeight.SemiBold)
    val listTitle = body.copy(fontSize = 15.sp, lineHeight = 21.sp, fontWeight = FontWeight.Medium)
    val button = listTitle.copy(fontWeight = FontWeight.SemiBold)
    val bodySmall = body.copy(fontSize = 14.sp, lineHeight = 20.sp)
    val listSupporting = body.copy(fontSize = 13.sp, lineHeight = 18.sp)
    val caption = body.copy(fontSize = 12.sp, lineHeight = 16.sp)
    val label = caption.copy(fontWeight = FontWeight.Medium)
    val mono = caption.copy(fontFamily = geistMono, textDirection = TextDirection.Ltr)
    val code = listSupporting.copy(fontFamily = geistMono, textDirection = TextDirection.Ltr)
    val diff = mono.copy(fontSize = 12.5.sp, lineHeight = 22.sp)
}

@Composable
fun CoderTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val palette = if (dark) CoderDarkPalette else CoderLightPalette
    val scheme = if (dark) darkColorScheme() else lightColorScheme()
    val question = rememberSaveable(saver = LinkQuestion.saver) { LinkQuestion() }
    CompositionLocalProvider(LocalPalette provides palette, LocalLinkQuestion provides question) {
        MaterialTheme(
            colorScheme = scheme.copy(
                primary = palette.surfaceInvert,
                onPrimary = palette.contentInvert,
                secondary = palette.contentSecondary,
                secondaryContainer = palette.surfaceSelected,
                onSecondaryContainer = palette.contentPrimary,
                surfaceVariant = palette.surfaceTertiary,
                surfaceContainer = palette.surfaceSecondary,
                surfaceContainerHigh = palette.surfaceSecondary,
                surfaceContainerHighest = palette.surfaceTertiary,
                surfaceTint = palette.surfacePrimary,
                background = palette.surfacePrimary,
                onBackground = palette.contentPrimary,
                surface = palette.surfacePrimary,
                onSurface = palette.contentPrimary,
                inverseSurface = palette.surfaceInvert,
                inverseOnSurface = palette.contentInvert,
                inversePrimary = palette.contentInvert,
                onSurfaceVariant = palette.contentSecondary,
                outline = palette.borderDefault,
                error = palette.contentDestructive,
            ),
            content = {
                content()
                LinkQuestionDialog(question)
            },
        )
    }
}
