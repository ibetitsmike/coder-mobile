package com.coder.agents.conversation

// acpHarnessIcon.ts, in its order.
private val harnessIcons = listOf(
    "claude" to "claude",
    "codex" to "openai-codex",
    "gemini" to "gemini",
    "copilot" to "github-copilot",
    "open[\\s_-]?code" to "opencode",
    "goose" to "goose",
    "(?:^|[^a-z0-9])amp(?:$|[^a-z0-9])" to "amp",
    "aider" to "aider",
    "cursor" to "cursor",
    "kiro" to "kiro",
    "auggie" to "auggie",
    "crush" to "charm-crush",
    "junie" to "junie",
    "kilo" to "kilo-code",
    "roo[\\s_-]?code" to "roo-code",
    "amazon[\\s_-]?q" to "amazon-q",
    "devin" to "devin",
    "(?:^|[^a-z0-9])pi(?:$|[^a-z0-9])" to "pi",
    "windsurf" to "windsurf",
    "(?:^|[^a-z0-9])zed(?:$|[^a-z0-9])" to "zed",
).map { (pattern, icon) -> Regex(pattern, RegexOption.IGNORE_CASE) to "/icon/$icon.svg" }

/** The deployment's logo for a known agent. Its harness ID decides before its display name. */
internal fun acpHarnessIcon(harness: String, name: String): String? = listOf(harness, name).firstNotNullOfOrNull { value ->
    harnessIcons.firstOrNull { (pattern) -> pattern.containsMatchIn(value) }?.second
}
