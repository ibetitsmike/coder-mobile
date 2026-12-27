package com.coder.agents.files

import okio.ByteString.Companion.decodeBase64
import okio.ByteString.Companion.encodeUtf8
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

class CksumTest {
    private val fixture = JSONObject(javaClass.getResourceAsStream("/contracts/workspace-files.json")!!
        .bufferedReader().use { it.readText() })

    @Test fun `fixture checksum cases match POSIX cksum`() {
        val cases = fixture.getJSONArray("cases")
        fun case(name: String) = (0 until cases.length()).asSequence().map { cases.getJSONObject(it) }
            .single { it.getString("case") == name }
        val read = case("the first block of a file")
        val readLine = read.getJSONArray("answer").getString(0)
        val readBytes = readLine.split(' ', limit = 3)[2].decodeBase64()!!.toByteArray()
        val upload = case("a part of an upload")
        val uploadBytes = upload.getString("data").decodeBase64()!!.toByteArray()
        val contents = mapOf("a checksum" to readBytes, "the checksum of the upload" to uploadBytes)

        for (index in 0 until cases.length()) {
            val row = cases.getJSONObject(index)
            val result = row.optJSONObject("result") ?: continue
            if (!result.has("sum")) continue
            val expected = result.getString("sum")
            val content = contents.getValue(row.getString("case"))
            assertEquals(expected, Cksum().apply { update(content) }.result())
        }
    }

    @Test fun `empty input and split updates have the same result`() {
        assertEquals("4294967295 0", Cksum().result())
        val bytes = "hello\n".encodeUtf8().toByteArray()
        val one = Cksum().apply { update(bytes) }.result()
        val many = Cksum().apply {
            for (byte in bytes) update(byteArrayOf(byte))
        }.result()
        assertEquals(one, many)
    }
}
