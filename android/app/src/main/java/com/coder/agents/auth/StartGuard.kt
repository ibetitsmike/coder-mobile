package com.coder.agents.auth

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import androidx.core.content.edit

private const val openedKey = "opened"
private const val failedKey = "failed"

internal class StartGuard(context: Context) {
    private val context = context.applicationContext
    private val preferences = context.getSharedPreferences("start_guard", Context.MODE_PRIVATE)
    private val activityManager = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager

    fun opening() {
        preferences.edit(commit = true) { putLong(openedKey, System.currentTimeMillis()) }
    }

    fun holds(): Boolean {
        val crashes = activityManager.getHistoricalProcessExitReasons(context.packageName, 0, 0)
            .filter { exit ->
                exit.processName == context.packageName &&
                    (exit.reason == ApplicationExitInfo.REASON_CRASH ||
                        exit.reason == ApplicationExitInfo.REASON_CRASH_NATIVE ||
                        exit.reason == ApplicationExitInfo.REASON_ANR)
            }
            .map { it.timestamp }
        val failed = failedStarts(
            preferences.getInt(failedKey, 0), preferences.getLong(openedKey, 0L),
            crashes,
        )
        val hold = failed >= 2
        preferences.edit(commit = true) {
            putInt(failedKey, if (hold) 0 else failed)
            if (hold) remove(openedKey)
        }
        return hold
    }
}

internal fun failedStarts(before: Int, opened: Long, crashes: List<Long>): Int =
    if (opened != 0L && crashes.any { it - opened in 0..30_000 }) before + 1 else 0
