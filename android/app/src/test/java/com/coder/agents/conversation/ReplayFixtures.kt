package com.coder.agents.conversation

import java.io.IOException
import org.json.JSONArray
import org.json.JSONObject

internal object ReplayFixtures {
    fun page(name: String): JSONObject {
        val raw = read("chat-stream/$name.page.json")
        return JSONObject(raw)
    }

    fun frames(name: String): List<String> {
        val raw = JSONArray(read("chat-stream/$name.json"))
        return List(raw.length()) { index -> raw.getJSONArray(index).toString() }
    }

    private fun read(path: String): String =
        ReplayFixtures::class.java.getResourceAsStream("/$path")
            ?.bufferedReader()?.use { it.readText() }
            ?: throw IOException("Missing fixture $path")
}
