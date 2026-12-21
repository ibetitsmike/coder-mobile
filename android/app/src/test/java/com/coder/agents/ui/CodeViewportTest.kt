package com.coder.agents.ui

import androidx.compose.ui.graphics.Color
import com.coder.agents.ui.theme.CoderDarkPalette
import com.coder.agents.ui.theme.CoderLightPalette
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class CodeViewportTest {
    private fun fixture(path: String) = requireNotNull(javaClass.getResourceAsStream("/$path"))
        .bufferedReader().use { it.readText() }

    @Test fun `file names follow Pierre exact, compound and final extension precedence`() {
        val types = JSONObject(fixture("filetypes.json")).getJSONObject("types")
        assertEquals("dockerfile", types.fileLanguage("Dockerfile"))
        assertEquals("angular-ts", types.fileLanguage("src.v2/home.component.ts"))
        assertEquals("typescript", types.fileLanguage("src/home.test.ts"))
        assertEquals("kotlin", types.fileLanguage("dir\\src\\Chat.kt"))
        assertNull(types.fileLanguage("dir.go/README"))
        assertNull(types.fileLanguage("script.PY"))
        assertNull(types.fileLanguage("README.unknown"))
    }

    @Test fun `shared Kotlin goldens keep the source intact and distinguish light and dark keywords`() {
        val source = fixture("Corpus/kotlin.txt").removeSuffix("\n")
        val themes = JSONObject(fixture("Goldens/kotlin.json"))
        for ((name, keyword) in listOf("github-light" to Color(0xffd73a49), "github-dark-high-contrast" to Color(0xffff9492))) {
            val palette = if (name == "github-light") CoderLightPalette else CoderDarkPalette
            val rendered = requireNotNull(shikiTokens(source, themes.getJSONObject(name).toString(), palette))
            assertEquals(source, rendered.text)
            val first = rendered.spanStyles.first()
            assertEquals("data", source.substring(first.start, first.end))
            assertEquals(keyword, first.item.color)
        }
    }

    @Test fun `light parameters use the readable orange without changing other syntax tokens`() {
        val source = fixture("Corpus/javascript.txt").removeSuffix("\n")
        val theme = JSONObject(fixture("Goldens/javascript.json")).getJSONObject("github-light")
        val result = requireNotNull(shikiTokens(source, theme.toString(), CoderLightPalette))
        val parameters = result.spanStyles.filter { it.item.color == CoderLightPalette.contentWarning }
        assertEquals("fn", source.substring(parameters.first().start, parameters.first().end))
    }
}
