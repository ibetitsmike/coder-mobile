package com.coder.agents.auth

import android.content.Context
import android.content.SharedPreferences
import okio.ByteString.Companion.encodeUtf8

internal const val appLockKey = "lock"
internal const val keepChatsKey = "keep_chats"
internal const val configuredKey = "configured"

internal fun Context.preferences(account: Account): SharedPreferences =
    getSharedPreferences(account.preferenceKey.encodeUtf8().sha256().hex(), Context.MODE_PRIVATE)
