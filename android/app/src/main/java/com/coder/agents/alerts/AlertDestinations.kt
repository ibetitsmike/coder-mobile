package com.coder.agents.alerts

import android.content.Context
import android.content.SharedPreferences
import androidx.core.content.edit
import com.coder.agents.auth.Deployments
import com.coder.agents.auth.preferences
import org.json.JSONObject

internal fun Deployments.alertOwner(context: Context, token: String) = accounts.singleOrNull {
    AlertDestinations(context.preferences(it)).find(token) != null
}

// An exported activity receives only an opaque, single-use lookup key. Never
// accept a deployment, chat ID or build ID from the incoming intent itself.
internal class AlertDestinations(private val prefs: SharedPreferences) {
    private val key = "background_destinations"
    private fun entries() = JSONObject(prefs.getString(key, null) ?: "{}")

    fun find(token: String): Destination? = entries().optJSONObject(token)?.let {
        Destination(it.getString("id"), it.optString("build").ifEmpty { null })
    }

    fun token(chat: String): String? {
        val entries = entries()
        return entries.keys().asSequence().firstOrNull { entries.getJSONObject(it).getString("id") == chat }
    }

    fun remember(alert: Alert, cancel: (String) -> Unit) {
        val entries = entries()
        val destination = JSONObject().put("id", alert.id)
        if (alert is BuildAlert) destination.put("build", alert.row.build.id)
        for (token in entries.keys().asSequence().toList()) {
            if (entries.length() >= 20 || entries.getJSONObject(token).getString("id") == alert.id) {
                entries.remove(token)
                cancel(token)
            }
        }
        entries.put(alert.key, destination)
        prefs.edit { putString(key, entries.toString()) }
    }

    fun consume(token: String) {
        val entries = entries()
        entries.remove(token)
        prefs.edit { putString(key, entries.toString()) }
    }

    fun clear(cancel: (String) -> Unit) {
        entries().keys().forEach(cancel)
        prefs.edit { remove(key) }
    }
}

internal data class Destination(val id: String, val build: String?)
