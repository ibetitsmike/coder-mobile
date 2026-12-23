package com.coder.agents.conversation

// Matches what the user said to a question's options (iOS SpokenAnswer.swift).
// The words are English, as the app's strings are; digits match in any language.

private val yesPhrases = listOf("yes", "yeah", "yep", "yup", "sure", "correct", "right", "confirm", "ok", "okay", "do it", "send it", "go ahead")
private val noPhrases = listOf("no", "nope", "nah", "wrong", "cancel", "not that")
private val fillerWords = setOf("option", "number", "the", "choice", "answer", "pick", "choose", "please", "i", "want", "go", "with", "um", "uh")
private val numberWords = listOf("two", "three", "four", "five", "six", "seven", "eight", "nine", "ten").withIndex()
    .associate { (index, word) -> word to (index + 2).toString() }
private val ordinalWords = listOf("first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth")
private val ordinalDigits = Regex("(\\d+)(st|nd|rd|th)")

/**
 * The option an answer names, by label or by number ("2", "two", "the second one", "option 2").
 * Null when nothing, or more than one option, matches.
 */
internal fun matchSpokenOption(spoken: String, labels: List<String>): Int? {
    val heard = canonical(spoken)
    if (heard.isEmpty()) return null
    val options = labels.map(::canonical)
    fun only(matches: (String) -> Boolean) = options.indices.filter { options[it].isNotEmpty() && matches(options[it]) }.singleOrNull()

    only { it == heard }?.let { return it }
    val words = heard.split(' ')
    val numbered = numberedOption(words, labels.size)
    if (numbered != null && words.all { it in fillerWords || ordinal(it) != null || cardinal(it) != null }) return numbered
    return only { " $heard ".contains(" $it ") }
        ?: (if (heard.length >= 3) only { " $it ".contains(" $heard ") } else null)
        ?: numbered
}

/** "Yes" to the option repeated back, with no "no" in it. */
internal fun isSpokenYes(spoken: String) = says(spoken, yesPhrases) && !isSpokenNo(spoken)

internal fun isSpokenNo(spoken: String) = says(spoken, noPhrases)

private fun says(spoken: String, phrases: List<String>): Boolean {
    val heard = " ${canonical(spoken)} "
    return phrases.any { heard.contains(" $it ") }
}

// Number words from two up become digits, so "Two workers" matches the label
// "2 workers". "One" stays a word, as in "the second one".
private fun canonical(text: String): String = text.lowercase().replace("'", "").replace("’", "")
    .map { if (it.isLetterOrDigit()) it else ' ' }.joinToString("")
    .split(' ').filter { it.isNotEmpty() }
    .joinToString(" ") { numberWords[it] ?: it }

private fun ordinal(word: String): Int? =
    ordinalWords.indexOf(word).takeIf { it >= 0 }?.plus(1) ?: ordinalDigits.matchEntire(word)?.groupValues?.get(1)?.toIntOrNull()

private fun cardinal(word: String): Int? = if (word == "one") 1 else word.toIntOrNull()

// An ordinal wins over the "one" of "the second one".
private fun numberedOption(words: List<String>, count: Int): Int? {
    val ordinals = words.mapNotNull(::ordinal).distinct()
    val chosen = if (ordinals.isEmpty()) words.mapNotNull(::cardinal).distinct().singleOrNull() else ordinals.singleOrNull()
    return chosen?.takeIf { it in 1..count }?.minus(1)
}
