package com.coder.agents.news

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import androidx.lifecycle.ViewModel
import java.time.LocalDate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray

data class NewsEntry(
    val number: Int,
    val date: LocalDate,
    val text: String,
    val tip: String?,
)

fun decodeNews(body: String): List<NewsEntry> {
    val array = JSONArray(body)
    return List(array.length()) { index ->
        val value = array.getJSONObject(index)
        val tip = when {
            value.has("try") && !value.isNull("try") -> value.getString("try")
            value.has("tip") && !value.isNull("tip") -> value.getString("tip")
            else -> null
        }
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

class WhatsNew(
    private val prefs: SharedPreferences,
    private val entries: () -> List<NewsEntry>,
    private val installed: Long,
    private val updated: Long,
) {
    var unseen by mutableStateOf<List<NewsEntry>>(emptyList())
        private set

    private var started = false

    fun start(hasAccount: Boolean) {
        if (started) return
        started = true
        val all = entries()
        val stored = if (prefs.contains("seen")) prefs.getInt("seen", 0) else null
        unseen = when {
            stored != null -> all.filter { it.number > stored }
            hasAccount && updated > installed -> all
            else -> {
                all.maxOfOrNull { it.number }?.let { highest ->
                    prefs.edit { putInt("seen", highest) }
                }
                emptyList()
            }
        }
    }

    fun close() {
        entries().maxOfOrNull { it.number }?.let { highest ->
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
    var loaded by mutableStateOf(false)
        private set

    fun initialize(prefs: SharedPreferences, entries: List<NewsEntry>, installed: Long, updated: Long) {
        if (loaded) return
        news = WhatsNew(prefs, { entries }, installed, updated)
        loaded = true
    }
}
