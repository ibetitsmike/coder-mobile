package com.coder.agents.ui

import okhttp3.HttpUrl

private val brightnessPattern = Regex("[0-9]+(?:[.][0-9]+)?%?")

// Only called for same-origin icons. As in theme/externalImages.ts, any nonempty
// query replaces the built-in mode, even if it contains no recognized options.
internal fun deploymentIconFilter(url: HttpUrl, dark: Boolean): String? {
    val parameters = if (url.encodedQuery.isNullOrEmpty()) {
        val defaults = builtinParameters[url.encodedPath] ?: return null
        url.newBuilder().encodedQuery(defaults).build()
    } else url
    val modes = parameters.queryParameterNames
    val invert = when {
        "monochrome" in modes -> {
            val level = if (dark) 250 else 40
            return "grayscale(100%) contrast(0%) brightness($level%)"
        }
        "whiteWithColor" in modes -> !dark
        "blackWithColor" in modes -> dark
        else -> false
    }
    if (!invert) return null
    val base = "invert(1) hue-rotate(180deg)"
    val brightness = parameters.queryParameter("brightness")?.takeIf(brightnessPattern::matches) ?: return base
    return "$base brightness($brightness)"
}

private val builtinParameters: Map<String, String> = buildMap {
    val monochrome = listOf(
        "amp", "apple", "apple-black", "auggie", "anthropic", "auto-dev-server",
        "aws-monochrome", "coder", "container", "delta", "database", "devcontainers",
        "devin", "docker-white", "folder", "gemini-monochrome", "github", "image",
        "linear", "memory", "mux", "okta", "openai-codex", "openai", "openrouter",
        "openwebui", "rust", "tasks", "terminal", "widgets", "windsurf", "xum", "zed",
    )
    val whiteWithColor = listOf("github-copilot", "kasmvnc", "kiro", "nixos-trans", "opencode", "roo-code", "vercel")
    val blackWithColor = listOf("copyparty", "jupyter", "kilo-code", "nexus-repository")
    for (name in monochrome) put("/icon/$name.svg", "monochrome")
    for (name in whiteWithColor) put("/icon/$name.svg", "whiteWithColor")
    for (name in blackWithColor) put("/icon/$name.svg", "blackWithColor")
    put("/icon/aws.svg", "whiteWithColor&brightness=1.5")
    put("/icon/aws.png", "whiteWithColor&brightness=1.5")
}
