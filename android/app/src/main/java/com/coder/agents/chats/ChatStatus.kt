package com.coder.agents.chats

/** A chat's status as the server sends it. [Unknown] keeps the text of a status this version does not know. */
internal sealed class ChatStatus(val wire: String) {
    data object RequiresAction : ChatStatus("requires_action")
    data object Error : ChatStatus("error")
    data object Running : ChatStatus("running")
    data object Interrupting : ChatStatus("interrupting")
    data object Waiting : ChatStatus("waiting")
    data object Paused : ChatStatus("paused")
    data class Unknown(val text: String) : ChatStatus(text)

    /** The agent is at work. An interrupted turn still runs until the server ends it. */
    val working get() = this == Running || this == Interrupting

    /** The turn is not over: the agent works or waits for an answer. */
    val active get() = working || this == RequiresAction

    /** The turn ended without an error. */
    val finished get() = this == Waiting || this == Paused

    companion object {
        fun of(wire: String) = when (wire) {
            "requires_action" -> RequiresAction
            "error" -> Error
            "running" -> Running
            "interrupting" -> Interrupting
            "waiting" -> Waiting
            "paused" -> Paused
            else -> Unknown(wire)
        }
    }
}
