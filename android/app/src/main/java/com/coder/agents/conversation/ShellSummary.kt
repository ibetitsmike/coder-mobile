package com.coder.agents.conversation

import java.math.BigDecimal
import java.math.RoundingMode
import org.json.JSONArray

private val multiVerbTools = setOf(
    "git", "gh", "kubectl", "docker", "podman", "npm", "pnpm", "yarn",
    "go", "cargo", "make", "helm", "terraform", "systemctl", "brew",
)

internal fun summarizeParsedCommands(parsed: JSONArray?): String {
    if (parsed == null) return ""
    val labels = mutableListOf<String>()
    for (index in 0 until parsed.length()) {
        val entry = parsed.opt(index) as? JSONArray ?: continue
        val prog = (entry.opt(0) as? String)?.takeIf { it.isNotEmpty() } ?: continue
        val verb = entry.opt(1) as? String
        val label = if (prog in multiVerbTools && !verb.isNullOrEmpty()) "$prog $verb" else prog
        if (labels.lastOrNull() != label) labels.add(label)
    }
    return labels.joinToString(", ")
}

internal fun formatShellDurationMs(durationMs: Double?): String {
    if (durationMs == null || durationMs < 0 || !durationMs.isFinite()) return ""
    if (durationMs < 1000) return "${Math.round(durationMs)}ms"
    fun rounded(unit: Double) = BigDecimal(durationMs / unit).setScale(1, RoundingMode.HALF_UP).stripTrailingZeros()
    val seconds = rounded(1000.0)
    if (seconds.toDouble() < 60) return "${seconds.toPlainString()}s"
    val minutes = rounded(60_000.0)
    if (minutes.toDouble() < 60) return "${minutes.toPlainString()}m"
    return "${rounded(3_600_000.0).toPlainString()}h"
}
