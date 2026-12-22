package com.coder.agents.conversation

import okhttp3.HttpUrl
import okhttp3.Request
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
    fun collapse(on: Boolean) = preference("collapse_assistant_steps", on)
    fun shortcut(modifier: Boolean) = preference("agent_chat_send_shortcut", if (modifier) "modifier_enter" else "enter")

    fun prompt(text: String) = Request.Builder().url(userPrompt)
        .put(JSONObject().put("custom_prompt", text).jsonBody()).build()
}

internal val JSONObject.modifierEnter get() = optString("agent_chat_send_shortcut") == "modifier_enter"

internal fun parsePreferences(json: JSONObject, defaultShell: String = DisplayPreferences.Auto) = DisplayPreferences(
    thinking = json.optString("thinking_display_mode", DisplayPreferences.Auto),
    shell = json.optString("shell_tool_display_mode", defaultShell),
    diff = json.optString("code_diff_display_mode", DisplayPreferences.Auto),
    collapseSteps = if (json.has("collapse_assistant_steps")) json.optBoolean("collapse_assistant_steps") else null,
    modifierEnter = json.modifierEnter,
)

internal fun parseUserPrompt(json: JSONObject) = json.optString("custom_prompt")
