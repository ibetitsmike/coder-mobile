package com.coder.agents.assistant

import androidx.appfunctions.AppFunctionSerializable
import com.coder.agents.chats.ChatSummary
import com.coder.agents.wire.withoutHidden

private const val listedChats = 20
private const val titleLength = 100

/** One of the user's Coder chats. */
@AppFunctionSerializable(isDescribedByKDoc = true)
class AgentChat(
    /** The chat's title. */
    val title: String,
    /** One of "needs_you", "failed" and "working". */
    val state: String,
)

/** What the user's Coder agents are doing now. */
@AppFunctionSerializable(isDescribedByKDoc = true)
class AgentsReport(
    /** How many chats wait for an answer or a decision from the user. */
    val needsYou: Int,
    /** How many chats failed in the last day, or failed earlier and are still unread. */
    val failed: Int,
    /** How many chats are still working. */
    val working: Int,
    /** How many recent chats could not be checked for an open question. */
    val unchecked: Int,
    /** True when the titles are left out because the phone or the app is locked. */
    val titlesHidden: Boolean,
    /** The chats that need the user, then the failed ones, then the working ones. */
    val chats: List<AgentChat>,
)

/** One short line, because an assistant reads the title beside the user's own words. */
internal fun assistantTitle(title: String): String {
    val line = withoutHidden(title).replace(Regex("[\\s\\p{Cntrl}]+"), " ").trim()
    if (line.codePointCount(0, line.length) <= titleLength) return line
    return line.substring(0, line.offsetByCodePoints(0, titleLength - 1)).trimEnd() + "…"
}

internal fun AgentsDigest.report(hideTitles: Boolean): AgentsReport {
    fun List<ChatSummary>.listed(state: String) = map { AgentChat(assistantTitle(it.title), state) }
    val chats = if (hideTitles) emptyList() else needsYou.listed("needs_you") + failed.listed("failed") + working.listed("working")
    return AgentsReport(needsYou.size, failed.size, working.size, unchecked, hideTitles, chats.take(listedChats))
}
