package com.coder.agents.files

import okio.ByteString.Companion.toByteString
import org.junit.Assert.assertTrue
import org.junit.Test

class FileScriptsTest {
    @Test fun `browse script contains common and browse scripts in order`() {
        fun read(name: String): ByteArray = requireNotNull(javaClass.getResourceAsStream("/$name")).use { it.readBytes() }
        val common = read("common.sh")
        val browse = read("browse.sh")
        val script = fileScript("browse", ::read)
        assertTrue(script.startsWith(common.toByteString()))
        assertTrue(script.endsWith(browse.toByteString()))
    }
}
