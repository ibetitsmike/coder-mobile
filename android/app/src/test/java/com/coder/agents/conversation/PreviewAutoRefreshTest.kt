package com.coder.agents.conversation

import com.coder.agents.R
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PreviewAutoRefreshTest {
    private val cases = JSONObject(requireNotNull(javaClass.getResourceAsStream("/contracts/live-previews.json"))
        .bufferedReader().use { it.readText() }).getJSONArray("auto_refresh")

    @Test fun `every shared auto refresh case`() {
        assertTrue(cases.length() > 0)
        for (index in 0 until cases.length()) {
            val item = cases.getJSONObject(index)
            val refresh = PreviewAutoRefresh()
            val steps = item.getJSONArray("steps")
            for (stepIndex in 0 until steps.length()) {
                val step = steps.getJSONObject(stepIndex)
                when (step.getString("event")) {
                    "open" -> refresh.open()
                    "message" -> refresh.message(step.getString("revision"), step.optBoolean("truncated"))
                    "disconnect" -> refresh.disconnect()
                    "close" -> if (step.has("http_status")) refresh.close(httpStatus = step.getInt("http_status"))
                    else refresh.close(code = step.getInt("code"))
                    "off" -> refresh.on = false
                    "on" -> refresh.on = true
                    "reopen" -> refresh.reopened()
                    else -> error("unknown step")
                }
                val context = "${item.getString("name")}, step $stepIndex"
                val expectedLabel = when (step.opt("label") as? String) {
                    "Auto-refresh" -> R.string.preview_auto_refresh
                    "Auto-refresh (partial)" -> R.string.preview_auto_refresh_partial
                    "Auto-refresh (reconnecting)" -> R.string.preview_auto_refresh_reconnecting
                    else -> null
                }
                assertEquals(context, expectedLabel, if (refresh.offered) refresh.label else null)
                assertEquals(context, step.getInt("changes"), refresh.changes)
                assertEquals(context, step.getBoolean("watches"), refresh.shouldWatch)
            }
        }
    }

    @Test fun `an ordinary drop retries and an empty revision is ignored`() {
        val refresh = PreviewAutoRefresh()
        refresh.close(code = 1006)
        assertEquals(PreviewAutoRefresh.Status.Reconnecting, refresh.status)
        assertTrue(refresh.shouldWatch)
        refresh.close(httpStatus = 503)
        assertEquals(PreviewAutoRefresh.Status.Reconnecting, refresh.status)
        refresh.open()
        refresh.message("")
        assertFalse(refresh.offered)
        assertNull(refresh.help)
    }
}
