package com.coder.agents.conversation

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

class FileEditsTest {
    private fun entry(vararg edits: String) =
        JSONObject("""{"path":"a.go","edits":[${edits.joinToString(",")}]}""")

    @Test fun `each side prefers the current field and falls back only on wrong or missing type`() {
        assertEquals(listOf(FileEdit("a", "b")), entry("""{"old_text":"a","new_text":"b"}""").fileEdits())
        assertEquals(listOf(FileEdit("a", "b")), entry("""{"search":"a","replace":"b"}""").fileEdits())
        assertEquals(listOf(FileEdit("a", "b")), entry("""{"old_text":"a","replace":"b"}""").fileEdits())
        assertEquals(listOf(FileEdit("a", "b")), entry("""{"search":"a","new_text":"b"}""").fileEdits())
        assertEquals(listOf(FileEdit("a", "b")), entry("""{"old_text":"a","search":"z","new_text":"b","replace":"y"}""").fileEdits())
        assertEquals(listOf(FileEdit("a", "b")), entry("""{"old_text":5,"search":"a","new_text":true,"replace":"b"}""").fileEdits())
        assertEquals(listOf(FileEdit("a", "b")), entry("""{"old_text":null,"search":"a","replace":"b"}""").fileEdits())
    }

    @Test fun `empty search is rejected empty replacement and raw whitespace are kept`() {
        assertEquals(emptyList<FileEdit>(), entry("""{"old_text":"","new_text":"b"}""").fileEdits())
        assertEquals(emptyList<FileEdit>(), entry("""{"search":"","replace":"b"}""").fileEdits())
        assertEquals(listOf(FileEdit("a", "")), entry("""{"old_text":"a","new_text":""}""").fileEdits())
        assertEquals(listOf(FileEdit(" a\n", " b ")), entry("""{"old_text":" a\n","new_text":" b "}""").fileEdits())
        assertEquals(emptyList<FileEdit>(), entry("""{"old_text":"a"}""").fileEdits())
        assertEquals(emptyList<FileEdit>(), entry("""{"search":"a","replace":7}""").fileEdits())
    }

    @Test fun `malformed bodies and entries are skipped in order`() {
        assertEquals(emptyList<FileEdit>(), JSONObject("""{"path":"a.go"}""").fileEdits())
        assertEquals(emptyList<FileEdit>(), JSONObject("""{"path":"a.go","edits":"nope"}""").fileEdits())
        assertEquals(emptyList<FileEdit>(), JSONObject("""{"path":"a.go","edits":[1,"x",{}]}""").fileEdits())
        assertEquals(listOf(FileEdit("one", "1"), FileEdit("two", "2")),
            entry("""{"search":"one","replace":"1"}""", """{"search":"two","replace":"2"}""").fileEdits())
    }

    @Test fun `server diffs trim paths keep empty diffs and keep the first duplicate path`() {
        assertEquals(emptyMap<String, String>(), serverEditDiffs(null))
        assertEquals(emptyMap<String, String>(), serverEditDiffs(JSONObject("{}")))
        assertEquals(emptyMap<String, String>(), serverEditDiffs(JSONObject("""{"files":"nope"}""")))
        assertEquals(mapOf("a.go" to ""), serverEditDiffs(JSONObject("""{"files":[{"path":"a.go","diff":""}]}""")))
        val result = JSONObject("""{"files":[
            {"path":" a.go ","diff":""},
            {"path":" a.go ","diff":"real"},
            {"path":"b.go"},
            {"path":"  ","diff":"x"},
            {"path":9,"diff":"y"},
            {"path":"c.go","diff":3}
        ]}""")
        assertEquals(linkedMapOf("a.go" to "", "b.go" to "", "c.go" to ""), serverEditDiffs(result))
    }
}
