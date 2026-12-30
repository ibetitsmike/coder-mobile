package com.coder.agents.wire

import java.time.Instant
import java.time.format.DateTimeParseException
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject

// What several features need to read and write the server's JSON, ids and URLs.
// Nothing here may import a feature.

internal const val nilUuid = "00000000-0000-0000-0000-000000000000"

internal fun validResourceId(id: String) = id.isNotBlank() && id != "." && id != ".." && id.none { it in "/\\?#" }

internal fun JSONObject.optional(key: String): String? = if (isNull(key)) null else optString(key)

private const val maxJsDateSeconds = 8_640_000_000_000L

internal fun Instant.jsDateOrNull(): Instant? = takeIf { it.epochSecond in -maxJsDateSeconds..maxJsDateSeconds }

internal fun JSONObject.partTime(key: String): Instant? {
    val stamp = optional(key) ?: return null
    return try {
        Instant.parse(stamp).jsDateOrNull()
    } catch (_: DateTimeParseException) {
        null
    }
}

internal fun JSONObject.jsonBody() = toString().toRequestBody("application/json".toMediaType())

internal fun String.webLink(): HttpUrl? = toHttpUrlOrNull()?.takeIf { it.username.isEmpty() && it.password.isEmpty() }

internal fun HttpUrl.authCheck(checks: JSONObject): Request =
    Request.Builder().url(resolve("/api/v2/authcheck")!!).post(JSONObject().put("checks", checks).jsonBody()).build()

internal fun featureVisible(body: String, name: String): Boolean {
    val entitlements = JSONObject(body)
    val feature = entitlements.optJSONObject("features")?.optJSONObject(name) ?: return false
    val limit = feature.optLong("limit")
    val actual = feature.optLong("actual")
    return entitlements.optBoolean("has_license") && feature.optBoolean("enabled") &&
        feature.optString("entitlement") in setOf("entitled", "grace_period") &&
        (limit == 0L || actual == 0L || limit >= actual)
}
