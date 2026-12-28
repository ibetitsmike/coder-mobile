package com.coder.agents.automations

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import okhttp3.Request

internal class AutomationForms(
    private val feed: AutomationFeed,
    private val send: suspend (Request) -> String,
    private val scope: CoroutineScope,
) {
    var open by mutableStateOf<AutomationEditor?>(null)
        private set

    fun create(organization: String, zone: String) {
        if (open?.saving == true) return
        open = AutomationEditor(feed, send, scope, AutomationForm.new(organization, zone))
    }

    fun edit(automation: Automation) {
        if (open?.saving == true) return
        open = AutomationEditor(
            feed,
            send,
            scope,
            AutomationForm.of(automation),
            Edited(
                AutomationRef(automation.organizationId, automation.id),
                automation.kind,
                automation.enabled,
                automation.ownerId,
            ),
        )
    }

    fun close() {
        open = null
    }

    fun saved(): String? = open?.saved()

    fun restore(text: String) {
        if (open != null) return
        open = AutomationEditor.restore(text, feed, send, scope)
    }
}
