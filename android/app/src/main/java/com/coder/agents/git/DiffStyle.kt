package com.coder.agents.git

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

internal const val styleKey = "agents.diff-view-style"

/** Whether wide diffs show both sides, under the web's key (DiffViewer.tsx). */
internal class DiffStyle(read: (String) -> String? = { null }, private val save: (String, String?) -> Unit = { _, _ -> }) {
    var split by mutableStateOf(read(styleKey) == "split")
        private set
    var wraps by mutableStateOf(false)

    fun choose(split: Boolean) {
        this.split = split
        save(styleKey, if (split) "split" else "unified")
    }
}
