package com.coder.agents.conversation

import kotlin.math.roundToLong

internal fun receiptDuration(ms: Long?): String? = ms?.takeIf { it >= 1000 }?.let(::liveElapsed)

internal fun liveElapsed(ms: Long): String {
    val seconds = (ms.coerceAtLeast(0) / 1000.0).roundToLong()
    fun pad(value: Long) = value.toString().padStart(2, '0')
    return when {
        seconds >= 3600 -> "${seconds / 3600}h ${pad(seconds / 60 % 60)}m"
        seconds >= 60 -> "${seconds / 60}m ${pad(seconds % 60)}s"
        else -> "${seconds}s"
    }
}

internal fun workedDuration(ms: Long): String {
    val value = ms.coerceAtLeast(0)
    val seconds = if (value >= 3_600_000 && value % 3_600_000 >= 60_000) {
        (value / 60_000.0).roundToLong() * 60
    } else (value / 1000.0).roundToLong()
    if (seconds == 0L) return "0s"
    return listOfNotNull(
        if (seconds >= 3600) "${seconds / 3600}h" else null,
        if (seconds / 60 % 60 != 0L) "${seconds / 60 % 60}m" else null,
        if (seconds % 60 != 0L) "${seconds % 60}s" else null,
    ).joinToString(" ")
}
