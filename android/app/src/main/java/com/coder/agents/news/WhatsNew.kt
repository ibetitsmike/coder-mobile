package com.coder.agents.news

import android.content.Context
import android.content.SharedPreferences
import android.content.pm.PackageManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import java.time.LocalDate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray

internal data class NewsEntry(
    val number: Int,
    val date: LocalDate,
    val text: String,
    val tip: String?,
)

internal fun decodeNews(body: String): List<NewsEntry> {
    val array = JSONArray(body)
    return List(array.length()) { index ->
        val value = array.getJSONObject(index)
        val tip = if (value.has("try") && !value.isNull("try")) value.getString("try") else null
        NewsEntry(
            number = value.getInt("number"),
            date = LocalDate.parse(value.getString("date")),
            text = value.getString("text"),
            tip = tip,
        )
    }
}

internal fun readNews(context: Context): List<NewsEntry> =
    context.assets.open("whats-new.json").bufferedReader().use { decodeNews(it.readText()) }

internal suspend fun loadNews(context: Context): List<NewsEntry> = withContext(Dispatchers.IO) {
    readNews(context)
}

internal class WhatsNew(
    private val prefs: SharedPreferences,
    private val entries: List<NewsEntry>,
    private val installed: Long,
    private val updated: Long,
) {
    var unseen by mutableStateOf<List<NewsEntry>>(emptyList())
        private set

    private var started = false

    fun start(hasAccount: Boolean) {
        if (started) return
        started = true
        val stored = if (prefs.contains("seen")) prefs.getInt("seen", 0) else null
        unseen = when {
            stored != null -> entries.filter { it.number > stored }
            hasAccount && updated > installed -> entries
            else -> {
                entries.maxOfOrNull { it.number }?.let { highest ->
                    prefs.edit { putInt("seen", highest) }
                }
                emptyList()
            }
        }
    }

    fun close() {
        entries.maxOfOrNull { it.number }?.let { highest ->
            prefs.edit { putInt("seen", highest) }
        }
        unseen = emptyList()
        started = true
    }
}

/** Keeps the loaded model and its Compose state while Android recreates the activity. */
internal class WhatsNewViewModel : ViewModel() {
    var news by mutableStateOf<WhatsNew?>(null)
        private set
    private var started = false

    fun start(context: Context, hasAccount: Boolean) {
        if (started) return
        started = true
        viewModelScope.launch {
            val loaded = withContext(Dispatchers.IO) {
                val entries = readNews(context)
                val info = context.packageManager.getPackageInfo(context.packageName,
                    PackageManager.PackageInfoFlags.of(0))
                Triple(entries, info.firstInstallTime, info.lastUpdateTime)
            }
            val model = WhatsNew(context.getSharedPreferences("whats-new", Context.MODE_PRIVATE),
                loaded.first, loaded.second, loaded.third)
            model.start(hasAccount)
            news = model
        }
    }
}
