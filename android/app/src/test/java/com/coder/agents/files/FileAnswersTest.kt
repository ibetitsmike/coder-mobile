package com.coder.agents.files

import okio.ByteString.Companion.decodeBase64
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FileAnswersTest {
    private val fixture = JSONObject(javaClass.getResourceAsStream("/contracts/workspace-files.json")!!
        .bufferedReader().use { it.readText() })

    @Test fun `all fixture answers preserve their values and bytes`() {
        val cases = fixture.getJSONArray("cases")
        for (index in 0 until cases.length()) {
            val row = cases.getJSONObject(index)
            val answer = answer(row)
            val result = row.getJSONObject("result")
            assertEquals(row.getString("case"), FileEnd.fromWord(result.getString("end")), answer.end)
            assertEquals("", answer.detail)

            if (result.has("path")) assertEquals(result.getString("path"), answer.path?.utf8())
            if (result.has("text")) assertEquals(result.getString("text"), answer.data?.utf8())
            if (result.has("count")) assertEquals(result.getInt("count"), answer.count)
            if (result.has("sum")) assertEquals(result.getString("sum"), answer.sum)
            if (result.has("target")) {
                val target = result.getJSONObject("target")
                assertEquals(FileStat(target.getLong("size"), target.getLong("modified")), answer.target)
            }

            val expected = result.optJSONArray("entries")
            if (expected == null) {
                assertNull(row.getString("case"), answer.entries)
            } else {
                val entries = answer.entries
                assertTrue(row.getString("case"), entries != null)
                assertEquals(row.getString("case"), expected.length(), entries!!.size)
                for (index in 0 until expected.length()) {
                    val wanted = expected.getJSONObject(index)
                    val actual = entries[index]
                    assertEquals(wanted.getString("bytes").decodeBase64(), actual.name)
                    assertEquals(kind(wanted.getString("kind")), actual.kind)
                    assertEquals(wanted.getBoolean("link"), actual.link)
                    assertEquals(wanted.getLong("size"), actual.size)
                    assertEquals(wanted.getLong("modified"), actual.modified)
                }
            }
        }
    }

    @Test fun `every end word maps back to its enum entry`() {
        for (end in FileEnd.entries) {
            assertEquals(end, FileEnd.fromWord(end.name.lowercase()))
        }
    }

    @Test fun `unknown endings and damaged or inconsistent parts are safe`() {
        assertEquals(FileEnd.Failed, FileEnd.fromWord("not-an-ending"))
        val case = fixture.getJSONArray("cases").getJSONObject(2)
        val values = values(case)
        assertNull(FileAnswer(FileEnd.Ok, "", values + ("kinds" to "f")).entries)
        assertNull(FileAnswer(FileEnd.Ok, "", values + ("names" to "!!!!")).entries)
        assertNull(FileAnswer(FileEnd.Ok, "", values + ("stats" to "!!!!")).entries)
        assertNull(FileAnswer(FileEnd.Ok, "", values + ("stats" to "bmFk")).entries)
    }

    private fun answer(case: JSONObject): FileAnswer {
        val values = values(case)
        val end = case.getJSONArray("answer").let { lines ->
            val line = lines.getString(lines.length() - 1)
            val value = line.split(" ", limit = 3)[2]
            value.split(" ", limit = 2)[0]
        }
        return FileAnswer(FileEnd.fromWord(end), "", values)
    }

    private fun values(case: JSONObject): Map<String, String> {
        val values = mutableMapOf<String, String>()
        for (index in 0 until case.getJSONArray("answer").length()) {
            val fields = case.getJSONArray("answer").getString(index).split(" ", limit = 3)
            if (fields[1] != "end") values[fields[1]] = fields.getOrElse(2) { "" }
        }
        return values
    }

    private fun kind(value: String): FileKind = when (value) {
        "folder" -> FileKind.Folder
        "file" -> FileKind.File
        else -> FileKind.Other
    }
}
