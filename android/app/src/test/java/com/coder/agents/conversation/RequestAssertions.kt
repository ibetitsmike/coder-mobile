package com.coder.agents.conversation

import okhttp3.Request
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals

internal fun Request.assertBody(expected: String) {
    val sent = Buffer().also { body?.writeTo(it) }.readUtf8()
    if (expected.isEmpty()) assertEquals("", sent) else {
        assertEquals("application/json", body?.contentType()?.toString()?.substringBefore(';'))
        assertEquals(fields(JSONObject(expected)), fields(JSONObject(sent)))
    }
}

private fun fields(value: Any?): Any? = when (value) {
    is JSONObject -> value.keys().asSequence().associateWith { fields(value.get(it)) }
    is JSONArray -> List(value.length()) { fields(value.get(it)) }
    else -> value
}
