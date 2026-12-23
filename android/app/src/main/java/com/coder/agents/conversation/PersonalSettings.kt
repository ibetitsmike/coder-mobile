package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import com.coder.agents.wire.jsonBody
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject

internal val HttpUrl.userPreferences get() = resolve("/api/v2/users/me/preferences")!!

internal class PersonalSettingsRequests(origin: HttpUrl) {
    val preferences = origin.userPreferences
    val userPrompt = origin.resolve("/api/v2/chats/config/user-prompt")!!

    private fun preference(field: String, value: Any) = Request.Builder().url(preferences)
        .put(JSONObject().put(field, value).jsonBody()).build()

    fun thinking(mode: String) = preference("thinking_display_mode", mode)
    fun shell(mode: String) = preference("shell_tool_display_mode", mode)
    fun diff(mode: String) = preference("code_diff_display_mode", mode)
    fun shortcut(modifier: Boolean) = preference("agent_chat_send_shortcut", if (modifier) "modifier_enter" else "enter")
    fun overviewOrder(sections: List<OverviewSection>) = preference("chat_overview_section_order", JSONArray(sections.map { it.id }))

    fun prompt(text: String) = Request.Builder().url(userPrompt)
        .put(JSONObject().put("custom_prompt", text).jsonBody()).build()
}

internal val JSONObject.modifierEnter get() = optString("agent_chat_send_shortcut") == "modifier_enter"

internal fun parsePreferences(json: JSONObject, defaultShell: String = DisplayPreferences.Auto) = DisplayPreferences(
    thinking = json.optString("thinking_display_mode", DisplayPreferences.Auto),
    shell = json.optString("shell_tool_display_mode", defaultShell),
    diff = json.optString("code_diff_display_mode", DisplayPreferences.Auto),
    modifierEnter = json.modifierEnter,
    overviewOrder = json.optJSONArray("chat_overview_section_order")?.let { OverviewSection.ordered(it.strings()) },
)

internal fun parseUserPrompt(json: JSONObject) = json.optString("custom_prompt")

internal class PersonalInstructions(private val session: Session) {
    private val requests = PersonalSettingsRequests(session.account.origin)
    var stored by mutableStateOf<String?>(null)
        private set
    // Null while the text equals the stored one.
    var draft by mutableStateOf<String?>(null)
        private set
    var failed by mutableStateOf(false)
        private set
    var saving by mutableStateOf(false)
        private set
    var saveFailed by mutableStateOf(false)
        private set
    // The page hides the confirmation after a while.
    var saved by mutableStateOf(false)

    suspend fun load() {
        if (saving) return
        failed = false
        val previous = stored
        val loaded = optionalRequest { parseUserPrompt(JSONObject(session.get(requests.userPrompt))) }
        // A save that ended in the meantime is newer.
        if (saving || previous != stored) return
        if (loaded != null) stored = loaded else failed = true
    }

    fun edit(value: String) {
        draft = value.takeUnless { it == stored }
        saved = false
        saveFailed = false
    }

    suspend fun save() {
        val text = draft ?: return
        if (saving) return
        saving = true
        saveFailed = false
        try {
            val result = optionalRequest { parseUserPrompt(JSONObject(session.request(requests.prompt(text)))) }
            if (result == null) saveFailed = true else {
                stored = result
                draft = null
                failed = false
                saved = true
            }
        } finally {
            saving = false
        }
    }
}

internal class DisplaySettings(private val session: Session) {
    val requests = PersonalSettingsRequests(session.account.origin)
    var current by mutableStateOf<DisplayPreferences?>(null)
        private set
    var failed by mutableStateOf(false)
        private set
    var saving by mutableStateOf(false)
        private set
    // The message of the choice that was not saved.
    var saveError by mutableStateOf<Int?>(null)
        private set

    suspend fun load() {
        if (saving) return
        failed = false
        val previous = current
        val loaded = optionalRequest { parsePreferences(JSONObject(session.get(requests.preferences))) }
        if (saving || previous != current) return
        if (loaded != null) current = loaded else failed = true
    }

    // Each answer returns all fields, so overlapping writes could restore an older snapshot.
    suspend fun save(request: Request, failure: Int) {
        if (saving) return
        saving = true
        saveError = null
        try {
            val updated = optionalRequest { parsePreferences(JSONObject(session.request(request))) }
            if (updated == null) saveError = failure else {
                current = updated
                failed = false
            }
        } finally {
            saving = false
        }
    }
}
