package com.coder.agents.chats

import android.icu.lang.UCharacter
import android.icu.lang.UProperty
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONArray
import org.json.JSONObject

// The icon field's emoji and icons (IconField/emojiData.ts), read from
// EmojiPickerData.json, which tools/emoji/build_emoji_data.py writes. An
// entry is [emoji, category, label, tags, skins?]; icons carry /icon/<file>.
internal data class EmojiCategory(val index: Int, val label: String)

internal class EmojiEntry(
    val emoji: String,
    val category: Int,
    val label: String,
    val tags: List<String>,
    // Light to dark; present only when all five ship.
    val skins: List<String>? = null,
) {
    val isIcon: Boolean get() = emoji.startsWith("/")

    // The emoji shown for tone, as frimousse's list picks it.
    fun emojiFor(tone: SkinTone): String {
        val skins = skins ?: return emoji
        val index = SkinTone.tones.indexOf(tone)
        return if (index < 0) emoji else skins[index]
    }
}

// One cell of the grid: the entry's own value as id, what the cell draws,
// and the icon value a pick stores (EmojiPickerData.Item).
internal class PickerItem(val id: String, val emoji: String, val label: String) {
    val isIcon: Boolean get() = emoji.startsWith("/")
    val value: String get() = if (isIcon) emoji else emojiValue(emoji)
}

internal class PickerSection(val category: EmojiCategory, val items: List<PickerItem>)

internal enum class SkinTone(val raw: String) {
    None("none"), Light("light"), MediumLight("medium-light"), Medium("medium"),
    MediumDark("medium-dark"), Dark("dark");

    companion object {
        // The tone cycle skips None (EmojiPicker.tsx:119-136).
        val tones = listOf(Light, MediumLight, Medium, MediumDark, Dark)

        fun of(raw: String?): SkinTone? = entries.firstOrNull { it.raw == raw }
    }
}

internal class EmojiPickerData(
    val categories: List<EmojiCategory>,
    val entries: List<EmojiEntry>,
) {
    // Emoji the device's font cannot draw never reach the grid.
    fun drawable(hasGlyph: (String) -> Boolean): EmojiPickerData =
        EmojiPickerData(categories, entries.filter { it.isIcon || hasGlyph(it.emoji) })

    // frimousse's search and grouping: a label containing the query scores
    // 10 and each tag containing it 1, the results sort by score and stay
    // tied in the data's order, and they group by category in category order.
    fun sections(query: String, tone: SkinTone): List<PickerSection> {
        val needle = query.lowercase().trim()
        val matches = if (needle.isEmpty()) entries else entries.mapNotNull { entry ->
            var score = if (entry.label.lowercase().contains(needle)) 10 else 0
            score += entry.tags.count { it.lowercase().contains(needle) }
            if (score > 0) entry to score else null
        }.sortedWith(compareByDescending<Pair<EmojiEntry, Int>> { it.second }).map { it.first }
        val grouped = matches.groupBy { it.category }
        return categories.mapNotNull { category ->
            val group = grouped[category.index].orEmpty()
            if (group.isEmpty()) null
            else PickerSection(category, group.map { PickerItem(it.emoji, it.emojiFor(tone), it.label) })
        }
    }
}

internal fun decodeEmojiData(body: String): EmojiPickerData {
    val file = JSONObject(body)
    val categories = file.getJSONArray("categories").let { rows ->
        List(rows.length()) { index ->
            val row = rows.getJSONObject(index)
            EmojiCategory(row.getInt("index"), row.getString("label"))
        }
    }
    val entries = file.getJSONArray("emojis").let { rows ->
        List(rows.length()) { index -> decodeEntry(rows.getJSONArray(index)) }
    }
    return EmojiPickerData(categories, entries)
}

private fun decodeEntry(row: JSONArray): EmojiEntry {
    val emoji = row.getString(0)
    val category = row.getInt(1)
    val label = row.getString(2)
    val tags = row.getJSONArray(3).let { list -> List(list.length()) { list.getString(it) } }
    val skins = row.optJSONArray(4)?.let { list -> List(list.length()) { list.getString(it) } }
    return EmojiEntry(emoji, category, label, tags, skins)
}

// The value the web stores for a picked emoji (emojiData.ts:31-47): the
// Apple PNG's file name, which keeps FE0F only after characters that
// default to text presentation. The check reads the ICU emoji properties;
// tests inject it.
internal fun emojiValue(emoji: String, presentation: (Int) -> Boolean = ::hasEmojiPresentation): String {
    val scalars = emoji.codePoints().toArray()
    val kept = scalars.withIndex().filter { indexed ->
        !(indexed.value == 0xFE0F && indexed.index > 0 && presentation(scalars[indexed.index - 1]))
    }.map { indexed -> indexed.value }
    val hex = kept.map { value ->
        val digits = value.toString(16)
        "0".repeat(maxOf(0, 4 - digits.length)) + digits
    }
    return "/emojis/${hex.joinToString("-")}.png"
}

// The emoji a stored icon path draws (IconURL.emoji): /emojis/<code
// points>.png on the deployment, no query, lowercase hex parts. Null when
// the value is not one, including the deployment's own /icon paths.
internal fun emojiFromIconPath(value: String, emojiCheck: (Int) -> Boolean = ::isEmojiScalar): String? {
    if (!value.startsWith("/emojis/") || !value.endsWith(".png")) return null
    val hex = value.removePrefix("/emojis/").removeSuffix(".png")
    val parts = hex.split("-")
    if (parts.isEmpty() || parts.any { it.isEmpty() }) return null
    val scalars = IntArray(parts.size)
    for ((index, part) in parts.withIndex()) {
        if (part.length !in 1..6 || part.any { it !in "0123456789abcdef" }) return null
        val scalar = part.toIntOrNull(16) ?: return null
        if (!Character.isValidCodePoint(scalar) || Character.isSurrogate(scalar.toChar())) return null
        scalars[index] = scalar
    }
    if (!emojiCheck(scalars.first())) return null
    return String(scalars, 0, scalars.size)
}

private fun hasEmojiPresentation(codePoint: Int) =
    UCharacter.hasBinaryProperty(codePoint, UProperty.EMOJI_PRESENTATION)

private fun isEmojiScalar(codePoint: Int) =
    UCharacter.hasBinaryProperty(codePoint, UProperty.EMOJI)

// The picker's state (IconField/EmojiPicker.tsx): the search, the category
// in view and the skin tone, which the caller keeps across launches as
// frimousse keeps it in localStorage.
internal class EmojiPickerModel(
    val data: EmojiPickerData,
    tone: SkinTone = SkinTone.None,
    private val saveTone: (SkinTone) -> Unit = {},
) {
    companion object {
        // The skin-tone button's sample, as useSkinTone("\u{270B}").
        val skinToneSample = "\u270B\uFE0F"
    }

    private var queryState = mutableStateOf("")
    var query: String
        get() = queryState.value
        set(value) {
            queryState.value = value
            sections = data.sections(value, skinTone)
        }
    var skinTone by mutableStateOf(tone)
        private set
    var sections by mutableStateOf(data.sections("", tone))
        private set
    // The item at the top of the grid, which a category pick moves to.
    var topItem by mutableStateOf<String?>(null)
        private set
    private val categoryOfItem = HashMap<String, Int>()
    private val positionOfItem = HashMap<String, Int>()

    init {
        for ((position, entry) in data.entries.withIndex()) {
            categoryOfItem.putIfAbsent(entry.emoji, entry.category)
            positionOfItem.putIfAbsent(entry.emoji, position)
        }
    }

    // The category marked in the bar: the one in view, none while searching.
    val currentCategory: Int?
        get() = if (query.isNotBlank()) null else topItem?.let { categoryOfItem[it] }
            ?: data.categories.firstOrNull()?.index

    // Follows the grid's scrolling: the first of the visible items in the
    // grid's order becomes the top item.
    fun showVisibleItems(ids: List<String>) {
        val first = ids.minByOrNull { positionOfItem[it] ?: Int.MAX_VALUE } ?: return
        topItem = first
    }

    // Clears the search and moves the grid to the category.
    fun showCategory(category: Int): String? {
        query = ""
        val first = sections.firstOrNull { it.category.index == category }?.items?.firstOrNull()?.id
        topItem = first
        return first
    }

    val skinToneSample: String
        get() {
            val sample = EmojiPickerModel.skinToneSample
            return data.entries.firstOrNull { it.emoji == sample }?.emojiFor(skinTone) ?: sample
        }

    // The next tone, after dark back to none.
    fun cycleSkinTone() {
        val tones = SkinTone.entries
        skinTone = tones[(tones.indexOf(skinTone).coerceAtLeast(0) + 1) % tones.size]
        saveTone(skinTone)
        sections = data.sections(query, skinTone)
    }
}
