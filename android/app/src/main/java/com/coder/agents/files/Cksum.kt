package com.coder.agents.files

internal class Cksum {
    private var crc = 0
    private var length = 0L

    fun update(bytes: ByteArray) {
        for (byte in bytes) crc = updateByte(crc, byte.toInt() and 0xff)
        length += bytes.size
    }

    fun result(): String {
        var final = crc
        var remaining = length
        while (remaining > 0) {
            final = updateByte(final, (remaining and 0xff).toInt())
            remaining = remaining ushr 8
        }
        final = final.inv()
        return "${final.toLong() and 0xffffffffL} $length"
    }

    private companion object {
        const val polynomial = 0x04C11DB7
        val table = IntArray(256) { value ->
            var crc = value shl 24
            repeat(8) {
                crc = if (crc and Int.MIN_VALUE != 0) (crc shl 1) xor polynomial else crc shl 1
            }
            crc
        }

        fun updateByte(crc: Int, byte: Int): Int =
            (crc shl 8) xor table[((crc ushr 24) xor byte) and 0xff]
    }
}
