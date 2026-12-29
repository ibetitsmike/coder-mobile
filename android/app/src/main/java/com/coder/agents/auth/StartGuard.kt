package com.coder.agents.auth

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.content.SharedPreferences
import androidx.core.content.edit

private const val openedKey = "opened"
private const val failedKey = "failed"

internal class StartGuard(
    private val preferences: SharedPreferences,
    private val crashes: () -> List<Long>,
    private val now: () -> Long = System::currentTimeMillis,
) {
    constructor(context: Context) : this(
        context.applicationContext.getSharedPreferences("start_guard", Context.MODE_PRIVATE),
        {
            val app = context.applicationContext
            val activityManager = app.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            activityManager.getHistoricalProcessExitReasons(app.packageName, 0, 0)
                .filter { exit ->
                    exit.processName == app.packageName &&
                        (exit.reason == ApplicationExitInfo.REASON_CRASH ||
                            exit.reason == ApplicationExitInfo.REASON_CRASH_NATIVE ||
                            exit.reason == ApplicationExitInfo.REASON_ANR)
                }
                .map { it.timestamp }
        },
    )

    fun opening() {
        preferences.edit(commit = true) { putLong(openedKey, now()) }
    }

    fun release() {
        preferences.edit(commit = true) {
            putInt(failedKey, 0)
            remove(openedKey)
        }
    }

    fun holds(): Boolean {
        val before = preferences.getInt(failedKey, 0)
        if (before >= 2) return true
        val opened = preferences.getLong(openedKey, 0L)
        val crashTimes = crashes()
        // A normal end does not clear a crash count. A crash outside the window does.
        val failed = if (opened != 0L && crashTimes.none { it >= opened }) {
            before
        } else {
            failedStarts(before, opened, crashTimes)
        }
        preferences.edit(commit = true) { putInt(failedKey, failed) }
        return failed >= 2
    }
}

internal fun failedStarts(before: Int, opened: Long, crashes: List<Long>): Int =
    if (opened != 0L && crashes.any { it - opened in 0..30_000 }) before + 1 else 0
