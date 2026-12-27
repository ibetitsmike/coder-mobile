package com.coder.agents.files

import okio.ByteString
import okio.ByteString.Companion.toByteString

internal fun fileScript(name: String, read: (String) -> ByteArray): ByteString =
    (read("common.sh") + read("$name.sh")).toByteString()
