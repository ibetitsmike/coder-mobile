package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONObject

internal const val maxSkills = 8

internal data class SkillInvocation(val start: Int, val alias: String, val source: SkillSource, val name: String) {
    val end get() = start + alias.length
    fun part(): JSONObject = JSONObject().put("type", "skill-invocation").put("skill_source", source.prefix).put("skill_name", name)
}

internal data class SlashTrigger(val start: Int, val query: String) {
    val end get() = start + query.length + 1
}

internal fun ComposerDraft.trigger(caret: Int): SlashTrigger? {
    if (caret !in 1..text.length) return null
    var start = caret
    while (start > 0 && !text[start - 1].isWhitespace()) start--
    if (start == caret || text[start] != '/' || skills.any { start < it.end && caret > it.start }) return null
    if (comments.any { it.position > start && it.position < caret }) return null
    return SlashTrigger(start, text.substring(start + 1, caret))
}

internal fun ComposerDraft.closedAlias(previous: String, caret: Int): SlashTrigger? {
    val growth = text.length - previous.length
    if (growth <= 0 || caret < growth || text.getOrNull(caret - 1)?.isWhitespace() != true) return null
    val trigger = trigger(caret - 1) ?: return null
    if (caret - growth < trigger.start || text.removeRange(caret - growth, caret) != previous) return null
    return trigger
}

internal fun ComposerDraft.changed(next: String): ComposerDraft {
    if (text == next) return this
    if (skills.isEmpty() && comments.isEmpty()) return copy(text = next, sharedTextRemoved = false)
    val common = minOf(next.length, text.length)
    var left = 0
    while (left < common && text[left] == next[left]) left++
    var right = 0
    while (right < common - left && text[text.lastIndex - right] == next[next.lastIndex - right]) right++
    return replaced(next, left, right)
}

private fun ComposerDraft.replaced(next: String, left: Int, right: Int): ComposerDraft {
    return copy(text = next, sharedTextRemoved = false, comments = comments.map {
        when {
            it.position <= left -> it
            it.position >= text.length - right -> it.copy(position = it.position + next.length - text.length)
            else -> it.copy(position = left)
        }
    }, skills = skills.mapNotNull {
        when {
            it.end <= left -> it
            it.start >= text.length - right -> it.copy(start = it.start + next.length - text.length)
            else -> null
        }
    })
}

internal fun ComposerDraft.includes(skill: Skill) = skills.any { it.source == skill.source && it.name == skill.name }

internal fun ComposerDraft.insert(trigger: SlashTrigger, option: SkillOption): ComposerDraft {
    if (trigger(trigger.end) != trigger || skills.size >= maxSkills || includes(option.skill)) return this
    return replaceWithSkill(trigger.start, trigger.end, option, addSpace = false)
}

private fun ComposerDraft.replaceWithSkill(from: Int, to: Int, option: SkillOption, addSpace: Boolean): ComposerDraft {
    val token = SkillInvocation(from, option.alias, option.skill.source, option.skill.name)
    val replacement = if (addSpace) "${option.alias} " else option.alias
    val updated = replaced(text.replaceRange(from, to, replacement), from, text.length - to)
    return updated.copy(skills = (updated.skills + token).sortedBy { it.start })
}

internal data class SkillChipResult(val draft: ComposerDraft, val caret: Int, val atLimit: Boolean = false)

internal fun ComposerDraft.insertSkill(from: Int, to: Int, option: SkillOption): SkillChipResult {
    val duplicate = includes(option.skill)
    if (duplicate || skills.size >= maxSkills) {
        return SkillChipResult(removeSelection(from, to), from, atLimit = !duplicate)
    }
    val inserted = replaceWithSkill(from, to, option, addSpace = text.getOrNull(to)?.isWhitespace() != true)
    return SkillChipResult(inserted, from + option.alias.length + 1)
}

// A text diff can mistake an adjacent literal alias for the selected chip.
private fun ComposerDraft.removeSelection(from: Int, to: Int) =
    if (from == to) this else replaced(text.removeRange(from, to), from, text.length - to)

internal fun ComposerDraft.dropSkills(sources: Set<SkillSource>): ComposerDraft {
    var draft = this
    for (token in skills.asReversed()) {
        if (token.source in sources) draft = draft.removeSelection(token.start, token.end)
    }
    return draft
}

internal fun ComposerDraft.restoredWith(current: ComposerDraft): ComposerDraft {
    val prior = text.takeIf { it.isNotBlank() }.orEmpty()
    val typed = current.text.takeIf { it.isNotBlank() }.orEmpty()
    val restored = when {
        prior.isEmpty() -> current.text
        typed.isEmpty() -> text
        else -> "$prior\n\n$typed"
    }
    val shift = restored.length - current.text.length
    return current.copy(text = restored, files = files + current.files,
        skills = skills + current.skills.map { it.copy(start = it.start + shift) },
        comments = comments.map { if (prior.isEmpty()) it.copy(position = 0) else it } +
            current.comments.map { it.copy(position = if (typed.isEmpty()) restored.length else it.position + shift) })
}

internal fun TurnInput.composerParts(): JSONArray {
    val parts = JSONArray()
    fun append(value: String) {
        if (value.isBlank()) return
        val previous = parts.optJSONObject(parts.length() - 1)
        if (previous?.optString("type") == "text") previous.put("text", previous.getString("text") + "\n" + value)
        else parts.put(JSONObject().put("type", "text").put("text", value))
    }
    if (skills.isEmpty() && comments.isEmpty()) {
        append(text.trim())
        return parts
    }
    require(skills.size <= maxSkills)
    var offset = 0
    var nextComment = 0
    fun insertComments(until: Int) {
        while (nextComment < comments.size && comments[nextComment].position <= until) {
            val comment = comments[nextComment++]
            require(comment.position >= offset)
            append(text.substring(offset, comment.position))
            parts.put(comment.reference.part())
            append(comment.note)
            offset = comment.position
        }
    }
    for (item in skills) {
        insertComments(item.start)
        require(item.start >= offset && text.startsWith(item.alias, item.start))
        append(text.substring(offset, item.start))
        parts.put(item.part())
        offset = item.end
    }
    insertComments(text.length)
    require(nextComment == comments.size)
    append(text.substring(offset))
    return parts
}
