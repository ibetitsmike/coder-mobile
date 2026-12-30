package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/** The chat overview's sections that the user can collapse and move (iOS OverviewSections.swift). */
internal enum class OverviewSection(val id: String) {
    Automations("automations"),
    Repositories("repositories"),
    Branches("pull_requests"),
    Subagents("subagents"),
    Attachments("attachments");

    companion object {
        /** Every section, the [stored] ones first. */
        fun ordered(stored: List<String>) = (stored.mapNotNull { id -> entries.find { it.id == id } } + entries).distinct()
    }
}

/**
 * The order after [section] moves by [step] among the [shown] ones, or null at the end of the list.
 * A section with nothing to show keeps its place.
 */
internal fun List<OverviewSection>.moving(section: OverviewSection, step: Int, shown: List<OverviewSection>): List<OverviewSection>? {
    val from = shown.indexOf(section)
    if (from < 0 || from + step !in shown.indices) return null
    val moved = shown.toMutableList().apply { add(from + step, removeAt(from)) }.iterator()
    return map { if (it in shown) moved.next() else it }
}

internal const val collapsedKey = "agents.overview-card-collapsed-sections"
private const val expandedBranches = "expanded:pull_requests"
private const val keptChats = 100

/** The sections one chat shows collapsed. Branches start that way. */
internal class CollapsedSections(private val chatId: String, private val read: (String) -> String?, private val save: (String, String?) -> Unit) {
    private var stored by mutableStateOf(chats().lastOrNull { it.first == chatId }?.second.orEmpty())

    operator fun contains(section: OverviewSection) =
        if (section == OverviewSection.Branches) expandedBranches !in stored else section.id in stored

    fun toggle(section: OverviewSection) {
        val id = if (section == OverviewSection.Branches) expandedBranches else section.id
        stored = if (id in stored) stored - id else stored + id
        val others = chats().filter { it.first != chatId }
        val chats = if (stored.isEmpty()) others else others + (chatId to stored)
        save(collapsedKey, JSONArray(chats.takeLast(keptChats).map { (chat, sections) ->
            JSONObject().put("chatID", chat).put("sections", JSONArray(sections))
        }).toString())
    }

    private fun chats(): List<Pair<String, Set<String>>> = try {
        JSONArray(read(collapsedKey) ?: "[]").objects().map { it.getString("chatID") to it.getJSONArray("sections").strings().toSet() }
    } catch (_: JSONException) {
        emptyList()
    }
}
