package com.coder.agents.alerts

internal class WaitingFlags {
    private val flags = object : LinkedHashMap<String, Boolean>(128, 0.75f, true) {
        override fun removeEldestEntry(eldest: Map.Entry<String, Boolean>) = size > 1_000
    }

    fun update(flags: Map<String, Boolean>, known: (String) -> Boolean): Map<String, Boolean> {
        val changed = linkedMapOf<String, Boolean>()
        for ((chat, waiting) in flags) {
            if (!known(chat)) continue
            val remembered = this.flags.containsKey(chat)
            val previous = this.flags[chat]
            this.flags[chat] = waiting
            if ((!remembered && !waiting) || (remembered && previous == waiting)) continue
            changed[chat] = waiting
        }
        return changed
    }
}
