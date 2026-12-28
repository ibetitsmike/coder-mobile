package com.coder.agents.news

import android.content.SharedPreferences

internal class FakeSharedPreferences : SharedPreferences {
    private val values = mutableMapOf<String, Any?>()

    override fun getAll(): Map<String, *> = values.toMap()

    override fun getString(key: String, defValue: String?): String? = values[key] as? String ?: defValue

    @Suppress("UNCHECKED_CAST")
    override fun getStringSet(key: String, defValues: Set<String>?): Set<String>? =
        values[key] as? Set<String> ?: defValues

    override fun getInt(key: String, defValue: Int): Int = values[key] as? Int ?: defValue
    override fun getLong(key: String, defValue: Long): Long = values[key] as? Long ?: defValue
    override fun getFloat(key: String, defValue: Float): Float = values[key] as? Float ?: defValue
    override fun getBoolean(key: String, defValue: Boolean): Boolean = values[key] as? Boolean ?: defValue
    override fun contains(key: String): Boolean = values.containsKey(key)
    override fun edit(): SharedPreferences.Editor = FakeEditor()
    override fun registerOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
    override fun unregisterOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit

    private inner class FakeEditor : SharedPreferences.Editor {
        private val updates = mutableMapOf<String, Any?>()
        private val removed = mutableSetOf<String>()
        private var clear = false

        override fun putString(key: String, value: String?): SharedPreferences.Editor = apply { updates[key] = value }
        override fun putStringSet(key: String, value: Set<String>?): SharedPreferences.Editor =
            apply { updates[key] = value?.toSet() }
        override fun putInt(key: String, value: Int): SharedPreferences.Editor = apply { updates[key] = value }
        override fun putLong(key: String, value: Long): SharedPreferences.Editor = apply { updates[key] = value }
        override fun putFloat(key: String, value: Float): SharedPreferences.Editor = apply { updates[key] = value }
        override fun putBoolean(key: String, value: Boolean): SharedPreferences.Editor = apply { updates[key] = value }
        override fun remove(key: String): SharedPreferences.Editor = apply {
            updates.remove(key)
            removed += key
        }
        override fun clear(): SharedPreferences.Editor = apply { clear = true }
        override fun commit(): Boolean {
            applyChanges()
            return true
        }
        override fun apply() = applyChanges()

        private fun applyChanges() {
            if (clear) values.clear()
            removed.forEach(values::remove)
            values.putAll(updates)
            updates.clear()
            removed.clear()
            clear = false
        }
    }
}
