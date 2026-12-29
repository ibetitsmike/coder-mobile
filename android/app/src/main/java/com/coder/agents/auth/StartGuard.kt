package com.coder.agents.auth

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context

private const val openedKey = "opened"
private const val failedKey = "failed"
private const val lastExitKey = "lastExit"

internal class StartGuard(context: Context) {
    private val context = context.applicationContext
    private val preferences = context.getSharedPreferences("start_guard", Context.MODE_PRIVATE)
    private val activityManager = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager

    fun opening() {
        preferences.edit().putLong(openedKey, System.currentTimeMillis()).commit()
    }

    fun holds(): Boolean {
        val exit = activityManager.getHistoricalProcessExitReasons(
            context.packageName, Int.MAX_VALUE, ApplicationExitInfo.REASON_UNKNOWN,
        ).filter { it.processName == context.packageName }.maxByOrNull { it.timestamp }
        val ended = exit?.timestamp ?: 0L
        if (ended == preferences.getLong(lastExitKey, 0L)) return false
        val failed = failedStarts(
            preferences.getInt(failedKey, 0), preferences.getLong(openedKey, 0L),
            exit?.reason == ApplicationExitInfo.REASON_CRASH ||
                exit?.reason == ApplicationExitInfo.REASON_CRASH_NATIVE ||
                exit?.reason == ApplicationExitInfo.REASON_ANR,
            ended,
        )
        preferences.edit().putInt(failedKey, failed).putLong(lastExitKey, ended).commit()
        if (failed < 2) return false
        preferences.edit().putInt(failedKey, 0).commit()
        return true
    }
}

internal fun failedStarts(before: Int, opened: Long, crashed: Boolean, ended: Long): Int =
    if (opened != 0L && crashed && ended - opened in 0..30_000) before + 1 else 0
