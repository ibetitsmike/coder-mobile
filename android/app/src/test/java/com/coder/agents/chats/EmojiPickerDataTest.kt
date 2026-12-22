package com.coder.agents.chats

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class EmojiPickerDataTest {
    // The code points the conversion tests need. The heart (2764) defaults to
    // text presentation, so its FE0F stays in the stored path.
    private val presentation = setOf(0x1F916, 0x1F93C, 0x1F44B)
    private val emojiCheck = presentation::contains

    private val data = decodeEmojiData(
        """{"categories":[{"index":0,"label":"Smileys & emotion"},{"index":1,"label":"People & body"},
            {"index":100,"label":"Icons"}],
           "emojis":[
            ["\uD83D\uDE00",0,"grinning face",["face","grin"]],
            ["\uD83E\uDD16",0,"robot",["bot","face"]],
            ["\uD83D\uDC4B",1,"waving hand",["hand","wave"]],
            ["/icon/aider.svg",100,"aider",["aider"]]]}""",
    )

    @Test fun `decode reads categories, entries and skins`() {
        assertEquals(listOf(0, 1, 100), data.categories.map { it.index })
        assertEquals("Smileys & emotion", data.categories[0].label)
        assertEquals(4, data.entries.size)
        assertEquals("/icon/aider.svg", data.entries[3].emoji)
        assertTrue(data.entries[3].isIcon)
        assertFalse(data.entries[0].isIcon)
        assertEquals(listOf("face", "grin"), data.entries[0].tags)
    }

    @Test fun `the shipped data has a tone for each skin and keeps its icons`() {
        val shipped = decodeEmojiData(javaClass.classLoader!!.getResource("EmojiPickerData.json")!!.readText())
        assertEquals("\uD83D\uDC4B\uD83C\uDFFF", shipped.entries.first { it.label == "waving hand" }.emojiFor(SkinTone.Dark))
        assertTrue(shipped.entries.mapNotNull { it.skins }.all { it.size == SkinTone.tones.size })
        assertEquals(147, shipped.drawable { false }.entries.size)
    }

    @Test fun `an entry without skins keeps its emoji at every tone`() {
        val entry = EmojiEntry("\uD83E\uDD16", 0, "robot", emptyList())
        for (tone in SkinTone.entries) assertEquals("\uD83E\uDD16", entry.emojiFor(tone))
    }

    @Test fun `skins answer the five tones and stay at none`() {
        val entry = EmojiEntry("\uD83D\uDC4B", 1, "waving hand", emptyList(),
            skins = listOf("\uD83D\uDC4B\uD83C\uDFFB", "\uD83D\uDC4B\uD83C\uDFFC", "\uD83D\uDC4B\uD83C\uDFFD", "\uD83D\uDC4B\uD83C\uDFFE", "\uD83D\uDC4B\uD83C\uDFFF"))
        assertEquals("\uD83D\uDC4B", entry.emojiFor(SkinTone.None))
        assertEquals("\uD83D\uDC4B\uD83C\uDFFB", entry.emojiFor(SkinTone.Light))
        assertEquals("\uD83D\uDC4B\uD83C\uDFFF", entry.emojiFor(SkinTone.Dark))
    }

    @Test fun `a picked emoji stores the Apple path and drops redundant FE0F`() {
        assertEquals("/emojis/1f916.png", emojiValue("\uD83E\uDD16", emojiCheck))
        // FE0F after a character that defaults to text presentation stays.
        assertEquals("/emojis/2764-fe0f.png", emojiValue("\u2764\uFE0F", emojiCheck))
    }

    @Test fun `skin tones and ZWJ sequences land in the stored path`() {
        assertEquals("/emojis/1f44b-1f3fd.png", emojiValue("\uD83D\uDC4B\uD83C\uDFFD", emojiCheck))
        assertEquals(
            "/emojis/1f93c-200d-2642-fe0f.png",
            emojiValue("\uD83E\uDD3C\u200D\u2642\uFE0F", emojiCheck),
        )
        assertEquals("/emojis/0023-fe0f-20e3.png", emojiValue("#\uFE0F\u20E3", emojiCheck))
    }

    @Test fun `a stored emoji path parses back to its emoji`() {
        assertEquals("\uD83E\uDD16", emojiFromIconPath("/emojis/1f916.png", emojiCheck))
        assertEquals("\uD83D\uDC4B\uD83C\uDFFD", emojiFromIconPath("/emojis/1f44b-1f3fd.png", emojiCheck))
        assertEquals("\uD83E\uDD3C\u200D\u2642\uFE0F", emojiFromIconPath("/emojis/1f93c-200d-2642-fe0f.png", emojiCheck))
    }

    @Test fun `anything that is not a stored emoji path is rejected`() {
        for (value in listOf(
            "", "/icon/docker.svg", "https://coder.example.com/emojis/1f916.png", "/emojis/1F916.png",
            "/emojis/110000.png", "/emojis/zz.png", "/emojis/d83d.png", "/emojis/1f916.png?x",
            "/emojis/1f916.svg", "/emojis/-1f916.png", "/emojis/.png", "/emojis/41.png",
        )) {
            assertNull(emojiFromIconPath(value, emojiCheck))
        }
    }

    @Test fun `a path whose first code point is not an emoji is rejected`() {
        assertNull(emojiFromIconPath("/emojis/200d-1f916.png", emojiCheck))
    }

    @Test fun `the grid groups by category in category order`() {
        val sections = data.sections("", SkinTone.None)
        assertEquals(listOf(0, 1, 100), sections.map { it.category.index })
        assertEquals(listOf("\uD83D\uDE00", "\uD83E\uDD16"), sections[0].items.map { it.emoji })
        assertEquals("\uD83D\uDE00", sections[0].items[0].id)
        assertEquals("/emojis/1f916.png", sections[0].items[1].value)
        assertEquals("/icon/aider.svg", sections[2].items[0].value)
        assertTrue(sections[2].items[0].isIcon)
    }

    @Test fun `search ranks label matches over tag matches and keeps ties in order`() {
        val sections = data.sections("face", SkinTone.None)
        // The label match outranks the tag matches.
        assertEquals(listOf("\uD83D\uDE00", "\uD83E\uDD16"), sections.single().items.map { it.emoji })
        val hands = data.sections("hand", SkinTone.None).single().items
        assertEquals(listOf("\uD83D\uDC4B"), hands.map { it.emoji })
        // No match at all: no sections, so the sheet shows its empty text.
        assertTrue(data.sections("nothing", SkinTone.None).isEmpty())
    }

    @Test fun `search is case and whitespace insensitive`() {
        assertEquals(1, data.sections("  ROBOT  ", SkinTone.None).single().items.size)
        assertEquals(1, data.sections("Aider", SkinTone.None).single().items.size)
    }

    @Test fun `a pick stores the emoji in the chosen tone`() {
        val waved = EmojiEntry("\uD83D\uDC4B", 1, "waving hand", emptyList(),
            skins = listOf("\uD83D\uDC4B\uD83C\uDFFB", "\uD83D\uDC4B\uD83C\uDFFC", "\uD83D\uDC4B\uD83C\uDFFD", "\uD83D\uDC4B\uD83C\uDFFE", "\uD83D\uDC4B\uD83C\uDFFF"))
        val data = EmojiPickerData(listOf(EmojiCategory(1, "People & body")), listOf(waved))
        val dark = data.sections("", SkinTone.MediumDark).single().items.single()
        assertEquals("\uD83D\uDC4B\uD83C\uDFFE", dark.emoji)
        assertEquals("/emojis/1f44b-1f3fe.png", dark.value)
    }

    @Test fun `drawable drops emoji the device cannot draw and keeps the icons`() {
        val kept = data.drawable { it == "\uD83E\uDD16" }
        assertEquals(listOf("\uD83E\uDD16", "/icon/aider.svg"), kept.entries.map { it.emoji })
        assertEquals(listOf(0, 100), kept.sections("", SkinTone.None).map { it.category.index })
    }

    @Test fun `the model follows the search, the categories and the skin tone`() {
        val model = EmojiPickerModel(data)
        assertEquals(0, model.currentCategory)
        model.query = "robot"
        assertNull(model.currentCategory)
        assertEquals(listOf("\uD83E\uDD16"), model.sections.single().items.map { it.emoji })
        model.query = ""
        assertEquals(0, model.currentCategory)
        // A category pick clears the search and moves the grid to it.
        assertEquals("/icon/aider.svg", model.showCategory(100))
        assertEquals(100, model.currentCategory)
        model.showVisibleItems(listOf("\uD83D\uDE00"))
        assertEquals(0, model.currentCategory)
    }

    @Test fun `the skin tone cycles through the five tones and back and persists`() {
        val saved = mutableListOf<SkinTone>()
        val model = EmojiPickerModel(data, SkinTone.None) { saved.add(it) }
        val expected = listOf(SkinTone.Light, SkinTone.MediumLight, SkinTone.Medium, SkinTone.MediumDark, SkinTone.Dark, SkinTone.None)
        for (tone in expected) {
            model.cycleSkinTone()
            assertEquals(tone, model.skinTone)
        }
        assertEquals(expected, saved)
    }

    @Test fun `the skin tone button shows the sample in the chosen tone`() {
        val waved = EmojiEntry("\u270B\uFE0F", 1, "raised hand", emptyList(),
            skins = listOf("\u270B\uD83C\uDFFB", "\u270B\uD83C\uDFFC",
                "\u270B\uD83C\uDFFD", "\u270B\uD83C\uDFFE", "\u270B\uD83C\uDFFF"))
        val data = EmojiPickerData(listOf(EmojiCategory(1, "People & body")), listOf(waved))
        assertEquals("\u270B\uFE0F", EmojiPickerModel(data).skinToneSample)
        assertEquals("\u270B\uD83C\uDFFD", EmojiPickerModel(data, SkinTone.Medium).skinToneSample)
        // Without the sample entry the raw sample still shows.
        assertEquals("\u270B\uFE0F", EmojiPickerModel(this.data).skinToneSample)
    }

    @Test fun `tones restore from their saved raw values`() {
        assertEquals(SkinTone.MediumLight, SkinTone.of("medium-light"))
        assertEquals(SkinTone.Dark, SkinTone.of("dark"))
        assertNull(SkinTone.of(null))
        assertNull(SkinTone.of("sepia"))
    }
}
