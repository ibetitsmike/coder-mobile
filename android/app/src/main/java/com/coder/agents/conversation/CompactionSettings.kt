package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.R
import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import com.coder.agents.wire.Organization
import com.coder.agents.wire.decodeOrganizations
import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.validResourceId
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONObject

internal fun parseThreshold(draft: String): Int? = draft.trim().takeIf { text -> text.all { it in '0'..'9' } }
    ?.toIntOrNull()?.takeIf { it in 0..100 }

internal fun HttpUrl.changeThreshold(model: String, percent: Int?): Request {
    require(validResourceId(model))
    val request = Request.Builder().url(compactionThresholds.newBuilder().addPathSegment(model).build())
    if (percent == null) return request.delete().build()
    require(percent in 0..100)
    return request.put(JSONObject().put("threshold_percent", percent).jsonBody()).build()
}

internal data class CompactionGroup(val catalog: ModelCatalog, val settings: ContextSettings) {
    fun effective(model: ChatModel, percent: Int?): Compaction? {
        val override = catalog.model(settings.overrideModel)?.takeIf { it.providerId in catalog.availableProviderIds }
        val preview = settings.copy(overrideModel = override?.id,
            personal = if (percent == null) emptyMap() else mapOf(model.id to percent.toDouble()))
        return preview.resolve(catalog, model.id, model.contextLimit)
    }
}

internal suspend fun Session.compactionGroups(): Map<Organization, CompactionGroup?> = coroutineScope {
    val origin = account.origin
    val thresholds = async { JSONObject(get(origin.compactionThresholds)) }
    val organizations = decodeOrganizations(get(NewChatRequests(origin).organizations))
    organizations.sortedByDescending { it.default }.map { org -> async {
        val overrides = async { optionalRequest { JSONObject(get(origin.contextOverrides(org.id))) } }
        // Settings lists every enabled model, even those awaiting a personal provider key.
        val catalog = optionalRequest {
            val all = modelCatalog(org.id, includeUnavailable = true)
            all.copy(options = all.options.filter { validResourceId(it.id) })
        }
        org to catalog?.let { CompactionGroup(it, ContextSettings.decode(thresholds.await(), overrides.await())) }
    } }.awaitAll().toMap().filterValues { it == null || it.catalog.options.isNotEmpty() }
}

internal class CompactionModel(private val session: Session) {
    // An organization without a group failed to load.
    var groups by mutableStateOf<Map<Organization, CompactionGroup?>?>(null)
        private set
    var failed by mutableStateOf(false)
        private set
    var saving by mutableStateOf(false)
        private set
    /** What is typed and not saved, by model. */
    var drafts by mutableStateOf<Map<String, String>>(emptyMap())
        private set
    /** The model and the message of the save that failed. */
    var failure by mutableStateOf<Pair<String, Int>?>(null)
        private set

    suspend fun load() {
        failed = false
        val previous = groups
        val loaded = optionalRequest { session.compactionGroups() }
        // A save that ended in the meantime is newer.
        if (previous != groups) return
        if (loaded != null) groups = loaded else failed = true
    }

    /** The model that the page opens with, so a draft is never hidden behind another one. */
    fun drafted(group: CompactionGroup?): String? = group?.catalog?.options?.firstOrNull { it.id in drafts }?.id

    /** Null drops the draft. */
    fun edit(model: String, text: String?) {
        drafts = if (text == null) drafts - model else drafts + (model to text)
        failure = failure?.takeUnless { it.first == model }
    }

    // Null returns the model to its default. The answer confirms the value, so nothing loads again.
    suspend fun save(model: String, percent: Int?) {
        if (saving) return
        val draft = drafts[model]
        saving = true
        failure = null
        try {
            if (optionalRequest { session.request(session.account.origin.changeThreshold(model, percent)) } == null) {
                failure = model to if (percent == null) R.string.threshold_reset_failed else R.string.threshold_save_failed
                return
            }
            groups = groups?.mapValues { (_, group) ->
                group?.copy(settings = group.settings.withPersonal(model, percent))
            }
            if (drafts[model] == draft) drafts -= model
        } finally {
            saving = false
        }
    }
}
