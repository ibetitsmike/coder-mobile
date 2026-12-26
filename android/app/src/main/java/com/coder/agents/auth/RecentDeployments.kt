package com.coder.agents.auth

import android.content.Context
import androidx.core.content.edit

private const val keptDeployments = 5

/** The hosts this device signed out of, with the time. Saved deployments are in the switcher instead. */
internal class RecentDeployments(context: Context) {
    private val prefs = context.getSharedPreferences("recent_deployments", Context.MODE_PRIVATE)
    val all get() = latest(prefs.all)

    fun add(host: String, now: Long = System.currentTimeMillis()) {
        val kept = latest(prefs.all + (host to now))
        prefs.edit {
            clear()
            kept.forEach { (host, signedOut) -> putLong(host, signedOut) }
        }
    }

    fun remove(host: String) = prefs.edit { remove(host) }
}

internal fun latest(hosts: Map<String, *>): List<Pair<String, Long>> =
    hosts.mapNotNull { (host, time) -> (time as? Long)?.let { host to it } }.sortedByDescending { it.second }.take(keptDeployments)
